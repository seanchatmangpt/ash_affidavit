# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits a passkey
# recovery coordinator (dual-key hardware-prf enrollment, k-of-n RONR break-glass quorum,
# offboarding rotation record). Recorded in HANDWRITTEN.md.

defmodule AshAffidavit.Recovery do
  @moduledoc """
  Pure passkey recovery coordinator for Seat AS-01 production activation and break-glass
  recovery. Three laws, no state, no cloud:

    * `enroll/1` refuses Seat AS-01 production activation unless the caller presents
      hardware FIDO2 prf commitments for BOTH enrollment roles (`primary_hw` and
      `backup_hw`) from DISTINCT authenticator ids. The same authenticator id twice is
      refused.
    * `verify_break_glass_quorum/1` verifies a k-of-n RONR quorum over officer
      commitments with `credential_role: "break_glass_vault"`: fewer than k distinct
      officers is refused, one officer committing twice is refused, and a replayed
      commitment (reused within the request, or already seen by a prior ceremony via
      `prior_commitment_hexes`) is refused. The request must also name the `seat`
      (only this module's seat is served), a `ceremony_epoch` and the
      `departed_lease_id`; all three are bound - length-prefixed and domain-separated -
      into the `quorum_digest`, so a quorum proof minted for one seat, one ceremony or
      one departed lease verifies nowhere else.
    * `offboard/2` derives the rotation inputs for a departed key (the replacement prf
      commitment and the departed-lease nullifier burned through the fmam `0x0505` .aod
      seal op) and emits the break-glass record: `FLAG_BREAK_GLASS` (`1 <<< 6`) for the
      `0x0701` policy surface, a critical OCEL 2.0 event struct for the `0x0404` alert
      ring, and an `odrl:Duty` requiring a post-incident RONR review due within 24 h.
      The `break_glass_quorum` field must carry the quorum EVIDENCE - the officer
      commitments, `k`, the seat and the minted `quorum_digest`. Offboard recomputes
      the digest through `verify_break_glass_quorum/1` against its own ceremony epoch
      and departed lease and refuses (seat mismatch, the verifier's own refusal, or
      `quorum_digest_mismatch`) anything not recomputed from real officer commitments.
      A bare `%{quorum_met: true, quorum_digest: ...}` assertion with no evidence is
      never accepted.

  ## Scope (what this module does not claim)

  It verifies the STRUCTURE of commitments - presence, role closure, distinctness, hex
  well-formedness - and binds every record to real digest bytes. It does not execute
  WebAuthn ceremonies and does not verify hardware attestation signatures: no WebAuthn
  verifier exists in this library's dependency closure. Officer "signatures" are
  commitment bytes checked for RONR structure (count, distinctness, no replay), not
  cryptographically. Digests come from the repo's digest primitive (`:crypto.hash/2`
  over domain-separated, length-prefixed real input bytes); no digest is canned.

  There is no cloud KMS and no IdP path: `credential_role` is closed to `primary_hw`,
  `backup_hw` and `break_glass_vault`, and any other role - cloud or otherwise - is
  refused by construction, not by policy.

  `odrl:due` on the emitted duty is this profile's deadline field for the 24 h review
  window; ODRL 2.2 itself does not standardize a deadline property on duties.

  Credential and officer ids are normalized (trimmed and case-folded) before
  distinctness and before any digest: ids differing only by case or surrounding
  whitespace are ONE credential, never two. Options-surface inputs are typed too:
  an `offboard/2` `:now` that is not a `DateTime` is a typed refusal, not a raise.

  ## Outcomes

  Every function returns the library's typed outcomes: `{:ok, map()}` or
  `{:refused, %AshAffidavit.Refusal{}}` (class `:refused_input`; the refusal `details`
  carry a typed `"reason"`). This coordinator grants no authority: an `{:ok, _}` quorum
  result is evidence presented by the caller, not an authorization.
  """

  alias AshAffidavit.Refusal

  import Bitwise

  @seat "AS-01"
  @enrollment_mode "production_activation"

  # The contract's credential_role closure (fmam ash_host Boundary). Closed here so a
  # cloud KMS or IdP role is refused by construction.
  @credential_roles ~w(primary_hw backup_hw break_glass_vault)
  @enrollment_roles ~w(primary_hw backup_hw)
  @officer_role "break_glass_vault"

  # fmam surfaces the emitted records target.
  @policy_opcode 0x0701
  @ocel_alert_opcode 0x0404
  @aod_seal_opcode 0x0505
  @flag_break_glass 1 <<< 6

  # The break-glass odrl:Duty review deadline: within 24 h of the assertion.
  @review_window_seconds 24 * 60 * 60

  @typedoc "A hardware prf commitment as presented by the caller."
  @type commitment :: %{
          required(:authenticator_id | :officer_id) => String.t(),
          required(:credential_role) => String.t(),
          required(:prf_commitment_hex) => String.t()
        }

  @typedoc "A verified k-of-n RONR quorum over break_glass_vault officer commitments."
  @type quorum :: %{
          required(:quorum_met) => true,
          required(:required) => pos_integer(),
          required(:distinct) => pos_integer(),
          required(:seat) => String.t(),
          required(:ceremony_epoch) => String.t() | non_neg_integer(),
          required(:departed_lease_id) => String.t(),
          required(:quorum_digest) => String.t()
        }

  @spec enroll(term()) :: {:ok, map()} | {:refused, Refusal.t()}
  def enroll(request) when is_map(request) do
    with {:ok, raw} <- fetch(request, :commitments),
         {:ok, commitments} <- normalize_all(raw, :authenticator_id, @enrollment_roles),
         :ok <- assert_distinct_ids(commitments),
         :ok <- assert_roles_present(commitments, @enrollment_roles) do
      digest =
        digest("ash_affidavit.recovery.enroll", [
          {"seat", @seat},
          {"mode", @enrollment_mode}
          | Enum.flat_map(commitments, &commitment_fields/1)
        ])

      {:ok,
       %{
         seat: @seat,
         mode: @enrollment_mode,
         commitments: commitments,
         enrollment_digest: digest
       }}
    end
  end

  def enroll(other), do: {:refused, missing_request(other)}

  @spec verify_break_glass_quorum(term()) :: {:ok, quorum()} | {:refused, Refusal.t()}
  def verify_break_glass_quorum(request) when is_map(request) do
    with {:ok, raw} <- fetch(request, :officer_commitments),
         {:ok, officers} <- normalize_all(raw, :officer_id, [@officer_role]),
         {:ok, k} <- fetch_k(request),
         {:ok, seat} <- fetch_seat(request),
         {:ok, epoch} <- fetch_ceremony_epoch(request),
         {:ok, lease_id} <- fetch_nonempty_binary(request, :departed_lease_id),
         {:ok, prior} <- fetch_prior_commitments(request),
         :ok <- assert_one_signature_per_officer(officers),
         :ok <- assert_no_replayed_commitment(officers, prior),
         :ok <- assert_k_met(officers, k) do
      digest =
        digest("ash_affidavit.recovery.break_glass_quorum", [
          {"k", k},
          {"seat", seat},
          {"ceremony_epoch", epoch},
          {"departed_lease_id", lease_id}
          | Enum.flat_map(officers, &commitment_fields/1)
        ])

      {:ok,
       %{
         role: @officer_role,
         required: k,
         distinct: length(officers),
         quorum_met: true,
         seat: seat,
         ceremony_epoch: epoch,
         departed_lease_id: lease_id,
         quorum_digest: digest
       }}
    end
  end

  def verify_break_glass_quorum(other), do: {:refused, missing_request(other)}

  @spec offboard(term(), keyword()) :: {:ok, map()} | {:refused, Refusal.t()}
  def offboard(request, opts \\ [])

  def offboard(request, opts) when is_map(request) and is_list(opts) do
    with {:ok, replacement_hex} <- normalize_hex_field(request, :replacement_prf_commitment_hex),
         {:ok, lease_id} <- fetch_nonempty_binary(request, :departed_lease_id),
         {:ok, epoch} <- fetch_ceremony_epoch(request),
         {:ok, quorum_digest} <- verified_quorum_digest(request, lease_id, epoch),
         {:ok, now} <- now(opts) do
      nullifier = digest("ash_affidavit.recovery.lease_nullifier", [{"lease_id", lease_id}])

      event =
        break_glass_event(%{
          "lease_id" => lease_id,
          "nullifier" => nullifier,
          "quorum_digest" => quorum_digest,
          "replacement" => replacement_hex,
          "now" => now
        })

      duty = %{
        "@type" => "odrl:Duty",
        "odrl:action" => "postIncidentRonrReview",
        "odrl:due" => now |> DateTime.add(@review_window_seconds, :second) |> DateTime.to_iso8601(),
        "odrl:target" => event["ocel:id"]
      }

      {:ok,
       %{
         seat: @seat,
         rotation: %{
           replacement_prf_commitment_hex: replacement_hex,
           departed_lease_nullifier_hex: nullifier,
           burn_opcode: @aod_seal_opcode
         },
         break_glass_record: %{
           policy_opcode: @policy_opcode,
           flag: "FLAG_BREAK_GLASS",
           flag_value: @flag_break_glass,
           alert_opcode: @ocel_alert_opcode,
           ocel_v2_event: event,
           duty: duty
         }
       }}
    end
  end

  def offboard(other, _opts), do: {:refused, missing_request(other)}

  # --- enrollment and quorum helpers -------------------------------------------

  defp normalize_all(elements, id_key, allowed_roles, field \\ "commitments")

  defp normalize_all(elements, id_key, allowed_roles, _field)
       when is_list(elements) and elements != [] do
    elements
    |> Enum.reduce_while({:ok, []}, &reduce_commitment(&1, &2, id_key, allowed_roles))
    |> normalize_reduced()
  end

  defp normalize_all([], _id_key, _allowed_roles, field) do
    {:refused, Refusal.new(:missing_field, nil, %{"field" => field})}
  end

  defp normalize_all(_other, _id_key, _allowed_roles, field) do
    {:refused, Refusal.new(:bad_field, nil, %{"field" => field, "reason" => "not_a_list"})}
  end

  defp normalize_reduced({:ok, reversed}), do: {:ok, Enum.reverse(reversed)}
  defp normalize_reduced(other), do: other

  defp reduce_commitment(element, {:ok, acc}, id_key, allowed_roles) do
    case normalize_commitment(element, id_key, allowed_roles) do
      {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
      {:refused, _refusal} = refused -> {:halt, refused}
    end
  end

  defp normalize_commitment(element, id_key, allowed_roles) when is_map(element) do
    with {:ok, raw_id} <- require_nonempty_binary_field(element, id_key),
         {:ok, id} <- normalize_id(raw_id, id_key),
         {:ok, role} <- require_role(element, allowed_roles),
         {:ok, hex_lower, bytes} <- require_commitment_bytes(element) do
      normalized =
        %{credential_role: role, prf_commitment_hex: hex_lower, prf_commitment: bytes}
        |> Map.put(id_key, id)

      {:ok, normalized}
    end
  end

  defp normalize_commitment(_element, id_key, _allowed_roles) do
    {:refused, Refusal.new(:bad_field, nil, %{"field" => Atom.to_string(id_key), "reason" => "not_a_map"})}
  end

  # Credential ids are normalized (trimmed, case-folded) BEFORE distinctness and before
  # any digest, so ids differing only by case or surrounding whitespace resolve to ONE
  # credential, never two.
  defp normalize_id(raw_id, id_key) do
    normalized = raw_id |> String.trim() |> String.downcase()

    if normalized == "" do
      {:refused,
       Refusal.new(:bad_field, nil, %{
         "field" => Atom.to_string(id_key),
         "reason" => "blank_after_normalize"
       })}
    else
      {:ok, normalized}
    end
  end

  defp require_role(element, allowed_roles) do
    case grab(element, :credential_role) do
      role when is_binary(role) and role in @credential_roles ->
        if role in allowed_roles do
          {:ok, role}
        else
          {:refused,
           Refusal.new(:bad_field, nil, %{
             "field" => "credential_role",
             "reason" => "not_admissible_on_this_surface",
             "value" => role,
             "admissible" => allowed_roles
           })}
        end

      role when is_binary(role) ->
        {:refused,
         Refusal.new(:bad_field, nil, %{
           "field" => "credential_role",
           "reason" => "outside_closed_set",
           "value" => role,
           "closed_set" => @credential_roles
         })}

      _ ->
        {:refused, Refusal.new(:missing_field, nil, %{"field" => "credential_role"})}
    end
  end

  defp require_commitment_bytes(element) do
    case grab(element, :prf_commitment_hex) do
      hex when is_binary(hex) ->
        case Base.decode16(hex, case: :mixed) do
          {:ok, bytes} when byte_size(bytes) > 0 ->
            {:ok, Base.encode16(bytes, case: :lower), bytes}

          _ ->
            {:refused, Refusal.new(:bad_field, nil, %{"field" => "prf_commitment_hex", "reason" => "not_hex"})}
        end

      _ ->
        {:refused, Refusal.new(:missing_field, nil, %{"field" => "prf_commitment_hex"})}
    end
  end

  defp assert_distinct_ids(commitments) do
    ids = Enum.map(commitments, &commitment_id/1)

    if Enum.uniq(ids) == ids do
      :ok
    else
      repeated = Enum.find(ids, fn id -> Enum.count(ids, &(&1 == id)) > 1 end)

      {:refused,
       Refusal.new(:bad_field, nil, %{
         "reason" => "duplicate_authenticator_id",
         "field" => "commitments",
         "authenticator_id" => repeated
       })}
    end
  end

  defp assert_roles_present(commitments, required_roles) do
    present = MapSet.new(Enum.map(commitments, & &1.credential_role))

    if Enum.all?(required_roles, &(&1 in present)) do
      :ok
    else
      absent = Enum.find(required_roles, &(&1 not in present))

      {:refused,
       Refusal.new(:missing_field, nil, %{
         "field" => "commitments",
         "reason" => "required_credential_role_absent",
         "credential_role" => absent
       })}
    end
  end

  defp fetch_k(request) do
    case grab(request, :k) do
      k when is_integer(k) and k >= 1 ->
        {:ok, k}

      _ ->
        {:refused, Refusal.new(:bad_field, nil, %{"field" => "k", "reason" => "not_a_positive_integer"})}
    end
  end

  # Only this module's seat is served; a quorum minted for another seat is refused here
  # and, independently, cannot recompute to the carried digest (the seat is bound into
  # the digest bytes).
  defp fetch_seat(request) do
    case grab(request, :seat) do
      @seat ->
        {:ok, @seat}

      nil ->
        {:refused, Refusal.new(:missing_field, nil, %{"field" => "seat"})}

      other ->
        {:refused,
         Refusal.new(:bad_field, nil, %{
           "field" => "seat",
           "reason" => "seat_mismatch",
           "expected" => @seat,
           "value" => other
         })}
    end
  end

  defp fetch_ceremony_epoch(request) do
    case grab(request, :ceremony_epoch) do
      epoch when is_binary(epoch) and epoch != "" -> {:ok, epoch}
      epoch when is_integer(epoch) and epoch >= 0 -> {:ok, epoch}
      nil -> {:refused, Refusal.new(:missing_field, nil, %{"field" => "ceremony_epoch"})}
      other -> {:refused, not_field("ceremony_epoch", other)}
    end
  end

  defp fetch_prior_commitments(request) do
    case grab(request, :prior_commitment_hexes) do
      nil ->
        {:ok, []}

      hexes when is_list(hexes) ->
        if Enum.all?(hexes, &valid_hex?/1) do
          {:ok, Enum.map(hexes, fn hex -> Base.decode16!(hex, case: :mixed) |> Base.encode16(case: :lower) end)}
        else
          {:refused,
           Refusal.new(:bad_field, nil, %{
             "field" => "prior_commitment_hexes",
             "reason" => "not_hex"
           })}
        end

      _other ->
        {:refused, Refusal.new(:bad_field, nil, %{"field" => "prior_commitment_hexes", "reason" => "not_a_list"})}
    end
  end

  defp assert_one_signature_per_officer(officers) do
    ids = Enum.map(officers, &commitment_id/1)

    if Enum.uniq(ids) == ids do
      :ok
    else
      repeated = Enum.find(ids, fn id -> Enum.count(ids, &(&1 == id)) > 1 end)

      {:refused,
       Refusal.new(:bad_field, nil, %{
         "field" => "officer_commitments",
         "reason" => "duplicate_officer_signature",
         "officer_id" => repeated
       })}
    end
  end

  defp assert_no_replayed_commitment(officers, prior_lower_hexes) do
    hexes = Enum.map(officers, & &1.prf_commitment_hex)

    cond do
      Enum.uniq(hexes) != hexes ->
        {:refused, Refusal.new(:bad_field, nil, %{"field" => "officer_commitments", "reason" => "replayed_commitment"})}

      Enum.any?(hexes, &(&1 in prior_lower_hexes)) ->
        {:refused, Refusal.new(:bad_field, nil, %{"field" => "officer_commitments", "reason" => "replayed_commitment"})}

      true ->
        :ok
    end
  end

  defp assert_k_met(officers, k) do
    distinct = length(officers)

    if distinct >= k do
      :ok
    else
      {:refused,
       Refusal.new(:bad_field, nil, %{
         "field" => "officer_commitments",
         "reason" => "quorum_not_met",
         "required" => k,
         "distinct" => distinct
       })}
    end
  end

  # --- offboarding helpers ------------------------------------------------------

  # The break-glass record is emitted only over a quorum RECOMPUTED from real officer
  # evidence. The presented map must carry the evidence (officer commitments, k, seat)
  # plus the digest minted by verify_break_glass_quorum/1 for THIS seat, THIS ceremony
  # epoch and THIS departed lease; offboard re-verifies and refuses anything else.
  defp verified_quorum_digest(request, lease_id, epoch) do
    with {:ok, evidence} <- fetch_quorum_evidence(request),
         :ok <- assert_evidence_seat(evidence),
         {:ok, quorum} <- recompute_quorum(evidence, lease_id, epoch),
         :ok <- assert_quorum_digest_matches(evidence, quorum) do
      {:ok, quorum.quorum_digest}
    end
  end

  defp fetch_quorum_evidence(request) do
    case grab(request, :break_glass_quorum) do
      {:ok, evidence} when is_map(evidence) and not is_struct(evidence) ->
        {:ok, evidence}

      evidence when is_map(evidence) and not is_struct(evidence) ->
        {:ok, evidence}

      evidence when is_struct(evidence) ->
        {:refused,
         Refusal.new(:bad_field, nil, %{
           "field" => "break_glass_quorum",
           "reason" => "quorum_not_verified"
         })}

      _ ->
        {:refused,
         Refusal.new(:missing_field, nil, %{
           "field" => "break_glass_quorum",
           "reason" => "break_glass_requires_verified_quorum"
         })}
    end
  end

  defp assert_evidence_seat(evidence) do
    case grab(evidence, :seat) do
      @seat ->
        :ok

      other ->
        {:refused,
         Refusal.new(:bad_field, nil, %{
           "field" => "break_glass_quorum",
           "reason" => "seat_mismatch",
           "expected" => @seat,
           "value" => other
         })}
    end
  end

  defp recompute_quorum(evidence, lease_id, epoch) do
    verification_request =
      %{
        "officer_commitments" => grab(evidence, :officer_commitments),
        "k" => grab(evidence, :k),
        "seat" => @seat,
        "ceremony_epoch" => epoch,
        "departed_lease_id" => lease_id
      }
      |> maybe_put_prior_commitments(evidence)

    verify_break_glass_quorum(verification_request)
  end

  defp maybe_put_prior_commitments(request, evidence) do
    case grab(evidence, :prior_commitment_hexes) do
      nil -> request
      prior -> Map.put(request, "prior_commitment_hexes", prior)
    end
  end

  defp assert_quorum_digest_matches(evidence, quorum) do
    carried = grab(evidence, :quorum_digest)

    if carried == quorum.quorum_digest do
      :ok
    else
      {:refused,
       Refusal.new(:bad_field, nil, %{
         "field" => "break_glass_quorum",
         "reason" => "quorum_digest_mismatch",
         "expected" => quorum.quorum_digest,
         "value" => carried
       })}
    end
  end

  defp break_glass_event(ctx) do
    event_id =
      digest("ash_affidavit.recovery.break_glass_event", [
        {"lease_id", ctx["lease_id"]},
        {"nullifier", ctx["nullifier"]},
        {"quorum_digest", ctx["quorum_digest"]},
        {"time", DateTime.to_iso8601(ctx["now"])}
      ])

    %{
      "ocel:id" => event_id,
      "ocel:type" => "BreakGlassAssertion",
      "ocel:time" => DateTime.to_iso8601(ctx["now"]),
      "ocel:attributes" => [
        %{"name" => "severity", "value" => "critical"},
        %{"name" => "alert_opcode", "value" => @ocel_alert_opcode},
        %{"name" => "policy_opcode", "value" => @policy_opcode},
        %{"name" => "flag", "value" => "FLAG_BREAK_GLASS"},
        %{"name" => "flag_value", "value" => @flag_break_glass},
        %{"name" => "seat", "value" => @seat},
        %{"name" => "departed_lease_id", "value" => ctx["lease_id"]},
        %{"name" => "departed_lease_nullifier", "value" => ctx["nullifier"]},
        %{"name" => "replacement_prf_commitment", "value" => ctx["replacement"]},
        %{"name" => "quorum_digest", "value" => ctx["quorum_digest"]}
      ],
      "ocel:relationships" => [
        %{"ocel:oid" => "seat:" <> @seat, "ocel:qualifier" => "seat"},
        %{"ocel:oid" => "lease:" <> ctx["lease_id"], "ocel:qualifier" => "departed_lease"}
      ]
    }
  end

  defp now(opts) do
    case Keyword.get(opts, :now) do
      nil ->
        {:ok, DateTime.utc_now()}

      %DateTime{} = dt ->
        {:ok, dt}

      other ->
        {:refused,
         Refusal.new(:bad_field, nil, %{
           "field" => "now",
           "reason" => "not_a_datetime",
           "value" => inspect(other)
         })}
    end
  end

  # --- field helpers ------------------------------------------------------------

  defp fetch(request, key) do
    case grab(request, key) do
      nil ->
        {:refused, Refusal.new(:missing_field, nil, %{"field" => Atom.to_string(key)})}

      "" ->
        {:refused, Refusal.new(:missing_field, nil, %{"field" => Atom.to_string(key), "reason" => "empty"})}

      value ->
        {:ok, value}
    end
  end

  defp fetch_nonempty_binary(request, key) do
    case fetch(request, key) do
      {:ok, value} when is_binary(value) -> {:ok, value}
      {:ok, value} -> {:refused, not_field(Atom.to_string(key), value)}
      refused -> refused
    end
  end

  defp normalize_hex_field(request, key) do
    case fetch(request, key) do
      {:ok, hex} when is_binary(hex) ->
        case Base.decode16(hex, case: :mixed) do
          {:ok, bytes} when byte_size(bytes) > 0 -> {:ok, Base.encode16(bytes, case: :lower)}
          _ -> {:refused, Refusal.new(:bad_field, nil, %{"field" => Atom.to_string(key), "reason" => "not_hex"})}
        end

      {:ok, value} ->
        {:refused, not_field(Atom.to_string(key), value)}

      refused ->
        refused
    end
  end

  defp require_nonempty_binary_field(map, key) do
    case grab(map, key) do
      value when is_binary(value) and value != "" -> {:ok, value}
      nil -> {:refused, Refusal.new(:missing_field, nil, %{"field" => Atom.to_string(key)})}
      value -> {:refused, not_field(Atom.to_string(key), value)}
    end
  end

  defp grab(map, key) when is_atom(key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp not_field(field, value) do
    Refusal.new(:bad_field, nil, %{"field" => field, "reason" => "not_a_nonempty_string", "value" => value})
  end

  defp missing_request(other) do
    Refusal.new(:missing_field, nil, %{"field" => "request", "reason" => "not_a_map", "value" => other})
  end

  defp commitment_id(%{authenticator_id: id}), do: id
  defp commitment_id(%{officer_id: id}), do: id

  defp commitment_fields(%{authenticator_id: id, credential_role: role, prf_commitment: bytes}) do
    [{"authenticator_id", id}, {"credential_role", role}, {"prf_commitment", bytes}]
  end

  defp commitment_fields(%{officer_id: id, credential_role: role, prf_commitment: bytes}) do
    [{"officer_id", id}, {"credential_role", role}, {"prf_commitment", bytes}]
  end

  defp valid_hex?(hex) when is_binary(hex) do
    case Base.decode16(hex, case: :mixed) do
      {:ok, bytes} when byte_size(bytes) > 0 -> true
      _ -> false
    end
  end

  defp valid_hex?(_), do: false

  # Digest primitive: the repo's digest convention (:crypto.hash over real input bytes),
  # domain-separated and length-prefixed so no two field sequences share a pre-image.
  @spec digest(String.t(), [{String.t(), term()}]) :: String.t()
  defp digest(domain, fields) do
    :crypto.hash(:sha256, encode([{"domain", domain} | fields]))
    |> Base.encode16(case: :lower)
  end

  defp encode(fields) do
    Enum.reduce(fields, <<>>, fn {name, value}, acc ->
      name_bytes = to_string(name)
      value_bytes = if is_binary(value), do: value, else: to_string(value)

      acc <>
        <<byte_size(name_bytes)::32>> <>
        name_bytes <>
        <<byte_size(value_bytes)::32>> <>
        value_bytes
    end)
  end
end
