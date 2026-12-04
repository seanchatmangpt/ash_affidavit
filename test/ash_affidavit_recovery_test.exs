# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.RecoveryTest do
  use ExUnit.Case, async: true

  alias AshAffidavit.Recovery
  alias AshAffidavit.Refusal

  @hex_a String.duplicate("a1", 32)
  @hex_b String.duplicate("b2", 32)
  @hex_c String.duplicate("c3", 32)
  @epoch "2026-11-29T12:00:00Z"
  @lease "lease-7f3a"

  defp commitment(role, id, hex) do
    %{
      "authenticator_id" => id,
      "credential_role" => role,
      "prf_commitment_hex" => hex
    }
  end

  defp enrollment_request do
    %{
      "seat" => "AS-01",
      "commitments" => [
        commitment("primary_hw", "roaming-key-1", @hex_a),
        commitment("backup_hw", "roaming-key-2", @hex_b)
      ]
    }
  end

  defp officers(n) do
    hexes = [@hex_a, @hex_b, @hex_c]

    for i <- 1..n do
      %{
        "officer_id" => "officer-#{i}",
        "credential_role" => "break_glass_vault",
        "prf_commitment_hex" => Enum.at(hexes, i - 1)
      }
    end
  end

  defp quorum(k, n, opts \\ []) do
    Recovery.verify_break_glass_quorum(%{
      "officer_commitments" => officers(n),
      "k" => k,
      "seat" => Keyword.get(opts, :seat, "AS-01"),
      "ceremony_epoch" => Keyword.get(opts, :ceremony_epoch, @epoch),
      "departed_lease_id" => Keyword.get(opts, :lease, @lease)
    })
  end

  defp officer_request(officer_list, extra \\ %{}) do
    Map.merge(
      %{
        "officer_commitments" => officer_list,
        "k" => 2,
        "seat" => "AS-01",
        "ceremony_epoch" => @epoch,
        "departed_lease_id" => @lease
      },
      extra
    )
  end

  # The quorum EVIDENCE offboard/2 must be presented: the minted result plus the raw
  # officer commitments and k it was recomputed from.
  defp evidence(k, n, opts \\ []) do
    case quorum(k, n, opts) do
      {:ok, quorum} -> Map.merge(quorum, %{officer_commitments: officers(n), k: k})
      {:refused, refusal} -> refusal
    end
  end

  defp assert_refused(result, code, reason) do
    assert {:refused, %Refusal{code: ^code, class: :refused_input} = refusal} = result
    assert refusal.details["reason"] == reason
    refusal
  end

  describe "enroll/1 - Seat AS-01 production activation" do
    test "accepts distinct primary_hw and backup_hw hardware commitments" do
      assert {:ok, record} = Recovery.enroll(enrollment_request())
      assert record.seat == "AS-01"
      assert record.mode == "production_activation"
      assert record.enrollment_digest =~ ~r/\A[0-9a-f]{64}\z/

      roles = Enum.map(record.commitments, & &1.credential_role)
      assert Enum.sort(roles) == ["backup_hw", "primary_hw"]

      # uppercase hex input is normalized, never rewritten silently
      assert Enum.all?(record.commitments, &(&1.prf_commitment_hex == String.downcase(&1.prf_commitment_hex)))
    end

    test "binds the enrollment digest to the real commitment bytes" do
      {:ok, record} = Recovery.enroll(enrollment_request())

      tampered_byte = String.replace_prefix(@hex_a, "a1", "a2")

      tampered = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "roaming-key-1", tampered_byte),
          commitment("backup_hw", "roaming-key-2", @hex_b)
        ]
      }

      assert {:ok, tampered_record} = Recovery.enroll(tampered)
      assert tampered_record.enrollment_digest != record.enrollment_digest

      # same input bytes twice digest identically (deterministic, not canned)
      assert {:ok, again} = Recovery.enroll(enrollment_request())
      assert again.enrollment_digest == record.enrollment_digest
    end

    test "refuses when backup_hw is absent (single-key activation)" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [commitment("primary_hw", "roaming-key-1", @hex_a)]
      }

      refusal = assert_refused(Recovery.enroll(request), :missing_field, "required_credential_role_absent")
      assert refusal.details["credential_role"] == "backup_hw"
    end

    test "refuses when primary_hw is absent" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [commitment("backup_hw", "roaming-key-2", @hex_b)]
      }

      refusal = assert_refused(Recovery.enroll(request), :missing_field, "required_credential_role_absent")
      assert refusal.details["credential_role"] == "primary_hw"
    end

    test "refuses the same authenticator id twice, even across roles" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "same-key", @hex_a),
          commitment("backup_hw", "same-key", @hex_b)
        ]
      }

      refusal = assert_refused(Recovery.enroll(request), :bad_field, "duplicate_authenticator_id")
      assert refusal.details["authenticator_id"] == "same-key"
    end

    test "treats ids differing by case or surrounding whitespace as ONE credential (C04 A1/A2 falsifier)" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "Roaming-Key-1", @hex_a),
          commitment("backup_hw", "roaming-key-1", @hex_b)
        ]
      }

      refusal = assert_refused(Recovery.enroll(request), :bad_field, "duplicate_authenticator_id")
      assert refusal.details["authenticator_id"] == "roaming-key-1"

      padded = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", " key-1 ", @hex_a),
          commitment("backup_hw", "key-1", @hex_b)
        ]
      }

      assert_refused(Recovery.enroll(padded), :bad_field, "duplicate_authenticator_id")
    end

    test "the normalized id feeds the record and the digest" do
      assert {:ok, record} = Recovery.enroll(enrollment_request())
      assert Enum.map(record.commitments, & &1.authenticator_id) == ["roaming-key-1", "roaming-key-2"]

      cased = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "Roaming-Key-1", @hex_a),
          commitment("backup_hw", "Roaming-Key-2", @hex_b)
        ]
      }

      assert {:ok, cased_record} = Recovery.enroll(cased)
      assert cased_record.enrollment_digest == record.enrollment_digest
    end

    test "refuses an id that is blank after normalization" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "   ", @hex_a),
          commitment("backup_hw", "roaming-key-2", @hex_b)
        ]
      }

      assert_refused(Recovery.enroll(request), :bad_field, "blank_after_normalize")
    end

    test "refuses a role outside the closed set (no cloud KMS or IdP path)" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("cloud_kms", "kms-key-1", @hex_a),
          commitment("backup_hw", "roaming-key-2", @hex_b)
        ]
      }

      refusal = assert_refused(Recovery.enroll(request), :bad_field, "outside_closed_set")
      assert refusal.details["value"] == "cloud_kms"
      assert refusal.details["closed_set"] == ["primary_hw", "backup_hw", "break_glass_vault"]
    end

    test "refuses break_glass_vault commitments on the enrollment surface" do
      request = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("break_glass_vault", "vault-key", @hex_a),
          commitment("backup_hw", "roaming-key-2", @hex_b)
        ]
      }

      assert_refused(Recovery.enroll(request), :bad_field, "not_admissible_on_this_surface")
    end

    test "refuses non-hex commitment bytes and an empty commitment list" do
      bad_hex = %{
        "seat" => "AS-01",
        "commitments" => [
          commitment("primary_hw", "roaming-key-1", "zz-not-hex"),
          commitment("backup_hw", "roaming-key-2", @hex_b)
        ]
      }

      assert_refused(Recovery.enroll(bad_hex), :bad_field, "not_hex")

      assert_refused(
        Recovery.enroll(%{"seat" => "AS-01", "commitments" => []}),
        :missing_field,
        nil
      )
    end

    test "refuses a non-map request" do
      assert {:refused, %Refusal{code: :missing_field}} = Recovery.enroll("nope")
      assert {:refused, %Refusal{code: :missing_field}} = Recovery.enroll(nil)
    end
  end

  describe "verify_break_glass_quorum/1 - k-of-n RONR over break_glass_vault officers" do
    test "accepts exactly k distinct officers and more than k" do
      assert {:ok, at_k} = quorum(3, 3)
      assert at_k.quorum_met == true
      assert at_k.required == 3
      assert at_k.distinct == 3
      assert at_k.quorum_digest =~ ~r/\A[0-9a-f]{64}\z/
      assert at_k.role == "break_glass_vault"
      assert at_k.seat == "AS-01"
      assert at_k.ceremony_epoch == @epoch
      assert at_k.departed_lease_id == @lease

      assert {:ok, above_k} = quorum(2, 3)
      assert above_k.required == 2
      assert above_k.distinct == 3
    end

    test "binds seat, ceremony epoch and departed lease into the quorum digest (C04 F2)" do
      {:ok, base} = quorum(2, 2)
      {:ok, other_epoch} = quorum(2, 2, ceremony_epoch: "2026-11-30T00:00:00Z")
      {:ok, other_lease} = quorum(2, 2, lease: "lease-other")

      assert other_epoch.quorum_digest != base.quorum_digest
      assert other_lease.quorum_digest != base.quorum_digest
    end

    test "refuses a seat other than the module's seat, and a missing seat (C04 B8/B9 falsifier)" do
      assert_refused(quorum(2, 2, seat: "AS-02"), :bad_field, "seat_mismatch")
      assert_refused(quorum(2, 2, seat: nil), :missing_field, nil)
    end

    test "refuses k-1 signatures (quorum not met)" do
      refusal = assert_refused(quorum(3, 2), :bad_field, "quorum_not_met")
      assert refusal.details["required"] == 3
      assert refusal.details["distinct"] == 2
    end

    test "refuses one officer signing twice" do
      officers = [
        %{"officer_id" => "officer-1", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_a},
        %{"officer_id" => "officer-1", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_b}
      ]

      refusal =
        assert_refused(
          Recovery.verify_break_glass_quorum(officer_request(officers)),
          :bad_field,
          "duplicate_officer_signature"
        )

      assert refusal.details["officer_id"] == "officer-1"
    end

    test "treats officer ids differing by case or whitespace as one officer (C04 B7 falsifier)" do
      officers = [
        %{"officer_id" => "x1", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_a},
        %{"officer_id" => "X1 ", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_b}
      ]

      refusal =
        assert_refused(
          Recovery.verify_break_glass_quorum(officer_request(officers)),
          :bad_field,
          "duplicate_officer_signature"
        )

      assert refusal.details["officer_id"] == "x1"
    end

    test "refuses a replayed commitment within the request" do
      officers = [
        %{"officer_id" => "officer-1", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_a},
        %{"officer_id" => "officer-2", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_a}
      ]

      assert_refused(Recovery.verify_break_glass_quorum(officer_request(officers)), :bad_field, "replayed_commitment")
    end

    test "refuses a commitment replayed from a prior ceremony" do
      request = officer_request(officers(2), %{"prior_commitment_hexes" => [@hex_a]})

      assert_refused(Recovery.verify_break_glass_quorum(request), :bad_field, "replayed_commitment")
    end

    test "refuses an empty string in prior_commitment_hexes (C04 F5 falsifier)" do
      request = officer_request(officers(2), %{"prior_commitment_hexes" => [@hex_a, ""]})

      assert_refused(Recovery.verify_break_glass_quorum(request), :bad_field, "not_hex")
    end

    test "refuses an officer commitment whose role is not break_glass_vault" do
      officers = [
        %{"officer_id" => "officer-1", "credential_role" => "primary_hw", "prf_commitment_hex" => @hex_a},
        %{"officer_id" => "officer-2", "credential_role" => "break_glass_vault", "prf_commitment_hex" => @hex_b}
      ]

      assert_refused(
        Recovery.verify_break_glass_quorum(officer_request(officers)),
        :bad_field,
        "not_admissible_on_this_surface"
      )
    end

    test "refuses invalid k and non-hex commitments" do
      assert_refused(quorum(0, 3), :bad_field, "not_a_positive_integer")
      assert_refused(quorum("2", 3), :bad_field, "not_a_positive_integer")

      request =
        officer_request([
          %{"officer_id" => "officer-1", "credential_role" => "break_glass_vault", "prf_commitment_hex" => "nope"}
        ])

      assert_refused(Recovery.verify_break_glass_quorum(request), :bad_field, "not_hex")
    end
  end

  describe "offboard/2 - rotation inputs and the break-glass record" do
    setup do
      {:ok, quorum} = quorum(2, 2)
      evidence = Map.merge(quorum, %{officer_commitments: officers(2), k: 2})
      now = ~U[2026-11-29 12:00:00Z]

      request = %{
        "replacement_prf_commitment_hex" => @hex_c,
        "departed_lease_id" => @lease,
        "ceremony_epoch" => @epoch,
        "break_glass_quorum" => evidence
      }

      {:ok, %{request: request, quorum: quorum, evidence: evidence, now: now}}
    end

    test "emits FLAG_BREAK_GLASS for the 0x0701 policy surface", %{request: request, now: now} do
      assert {:ok, result} = Recovery.offboard(request, now: now)
      record = result.break_glass_record
      assert record.policy_opcode == 0x0701
      assert record.flag == "FLAG_BREAK_GLASS"
      # FLAG_BREAK_GLASS is bit 6 (1 <<< 6); existing fmam flags occupy bits 0..5
      assert record.flag_value == 64
      assert :erlang.band(record.flag_value, 0x3F) == 0
    end

    test "emits a critical OCEL 2.0 event for the 0x0404 alert ring", %{request: request, now: now} do
      assert {:ok, result} = Recovery.offboard(request, now: now)
      event = result.break_glass_record.ocel_v2_event
      assert result.break_glass_record.alert_opcode == 0x0404
      assert event["ocel:type"] == "BreakGlassAssertion"
      assert event["ocel:time"] == "2026-11-29T12:00:00Z"
      assert event["ocel:id"] =~ ~r/\A[0-9a-f]{64}\z/

      attrs = Map.new(event["ocel:attributes"], &{&1["name"], &1["value"]})
      assert attrs["severity"] == "critical"
      assert attrs["alert_opcode"] == 0x0404
      assert attrs["flag"] == "FLAG_BREAK_GLASS"
      assert attrs["quorum_digest"] =~ ~r/\A[0-9a-f]{64}\z/

      oids = Enum.map(event["ocel:relationships"], &{&1["ocel:oid"], &1["ocel:qualifier"]})
      assert {"seat:AS-01", "seat"} in oids
      assert {"lease:lease-7f3a", "departed_lease"} in oids
    end

    test "creates an odrl:Duty for a post-incident RONR review due within 24 h", %{
      request: request,
      now: now
    } do
      assert {:ok, result} = Recovery.offboard(request, now: now)
      duty = result.break_glass_record.duty
      assert duty["@type"] == "odrl:Duty"
      assert duty["odrl:action"] == "postIncidentRonrReview"
      assert duty["odrl:target"] == result.break_glass_record.ocel_v2_event["ocel:id"]

      assert {:ok, due, 0} = DateTime.from_iso8601(duty["odrl:due"])
      assert DateTime.diff(due, now) == 24 * 60 * 60
    end

    test "derives the departed lease nullifier and the 0x0505 burn input", %{
      request: request,
      now: now
    } do
      assert {:ok, result} = Recovery.offboard(request, now: now)
      rotation = result.rotation
      assert rotation.replacement_prf_commitment_hex == @hex_c
      assert rotation.burn_opcode == 0x0505
      assert rotation.departed_lease_nullifier_hex =~ ~r/\A[0-9a-f]{64}\z/

      # same lease bytes -> same nullifier; different lease bytes -> different nullifier
      assert {:ok, same} = Recovery.offboard(request, now: now)
      assert same.rotation.departed_lease_nullifier_hex == rotation.departed_lease_nullifier_hex

      other_lease_evidence =
        Map.merge(evidence(2, 2, lease: "lease-other"), %{officer_commitments: officers(2), k: 2})

      other =
        request
        |> Map.put("departed_lease_id", "lease-other")
        |> Map.put("break_glass_quorum", other_lease_evidence)

      assert {:ok, other_result} = Recovery.offboard(other, now: now)
      assert other_result.rotation.departed_lease_nullifier_hex != rotation.departed_lease_nullifier_hex
    end

    test "refuses offboarding without a verified quorum" do
      {:refused, refused_quorum} = quorum(3, 2)

      assert_refused(
        Recovery.offboard(%{
          "replacement_prf_commitment_hex" => @hex_c,
          "departed_lease_id" => @lease,
          "ceremony_epoch" => @epoch
        }),
        :missing_field,
        "break_glass_requires_verified_quorum"
      )

      assert_refused(
        Recovery.offboard(%{
          "replacement_prf_commitment_hex" => @hex_c,
          "departed_lease_id" => @lease,
          "ceremony_epoch" => @epoch,
          "break_glass_quorum" => refused_quorum
        }),
        :bad_field,
        "quorum_not_verified"
      )
    end

    test "refuses a forged quorum assertion with no officer evidence (C04 F1 falsifier)", %{
      now: now
    } do
      forged = %{"quorum_met" => true, "quorum_digest" => String.duplicate("ab", 32)}

      refusal =
        assert_refused(
          Recovery.offboard(
            %{
              "replacement_prf_commitment_hex" => @hex_c,
              "departed_lease_id" => @lease,
              "ceremony_epoch" => @epoch,
              "break_glass_quorum" => forged
            },
            now: now
          ),
          :bad_field,
          "seat_mismatch"
        )

      assert refusal.details["expected"] == "AS-01"
    end

    test "refuses evidence whose carried digest is not the recomputed digest", %{now: now} do
      forged = Map.merge(evidence(2, 2), %{quorum_digest: String.duplicate("de", 32)})

      assert_refused(
        Recovery.offboard(
          %{
            "replacement_prf_commitment_hex" => @hex_c,
            "departed_lease_id" => @lease,
            "ceremony_epoch" => @epoch,
            "break_glass_quorum" => forged
          },
          now: now
        ),
        :bad_field,
        "quorum_digest_mismatch"
      )
    end

    test "refuses a quorum proof replayed to a different departed lease (C04 C3 falsifier)", %{
      request: request,
      now: now
    } do
      other = Map.put(request, "departed_lease_id", "lease-other")

      assert_refused(Recovery.offboard(other, now: now), :bad_field, "quorum_digest_mismatch")
    end

    test "refuses a quorum proof replayed to a different ceremony epoch", %{
      request: request,
      now: now
    } do
      other = Map.put(request, "ceremony_epoch", "2026-12-01T00:00:00Z")

      assert_refused(Recovery.offboard(other, now: now), :bad_field, "quorum_digest_mismatch")
    end

    test "requires the ceremony epoch on the offboard request", %{request: request, now: now} do
      assert_refused(
        Recovery.offboard(Map.delete(request, "ceremony_epoch"), now: now),
        :missing_field,
        nil
      )
    end

    test "refuses a bad :now instead of raising (C04 F4 falsifier)", %{request: request} do
      assert_refused(Recovery.offboard(request, now: "not-a-datetime"), :bad_field, "not_a_datetime")
      assert_refused(Recovery.offboard(request, now: 1_764), :bad_field, "not_a_datetime")
    end

    test "accepts the quorum in tuple form and refuses bad replacement hex", %{
      evidence: evidence
    } do
      request = %{
        "replacement_prf_commitment_hex" => @hex_c,
        "departed_lease_id" => @lease,
        "ceremony_epoch" => @epoch,
        "break_glass_quorum" => {:ok, evidence}
      }

      assert {:ok, _result} = Recovery.offboard(request, now: ~U[2026-11-29 12:00:00Z])

      assert_refused(
        Recovery.offboard(
          Map.put(request, "replacement_prf_commitment_hex", "not-hex-at-all"),
          now: ~U[2026-11-29 12:00:00Z]
        ),
        :bad_field,
        "not_hex"
      )
    end
  end
end
