# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier sealing.

defmodule AshAffidavit.Dossier.Seal do
  @moduledoc """
  Binds a dossier's digest to the existing sealing path.

  The dossier maps are canonicalized (sorted-key JSON via `canonical_json/1`) and digested with
  BLAKE3 through the engine's `derive_subject_digest` op (`AshAffidavit.Signing`) under a
  domain tag; the host has no BLAKE3 implementation of its own. The result is the seal input
  for the fmam `.aod` op (`0x0505`) or the PCCf op (`0x0502`); those ops are invoked by the
  caller's existing engine wrapper, never reimplemented here. When an `:envelope` is supplied
  its `subject_digest` must bind the dossier digest (`AshAffidavit.Signing.verify_certified_receipt/4`
  engine-derived binding), else the seal is refused.

  Options: `:engine` (module with `call/2`, default `AshAffidavit.Engine`), `:opcode`
  (`0x0505` default | `0x0502`), `:envelope`, plus `:server`/`:timeout_ms`.
  """

  alias AshAffidavit.Refusal

  @domain_tag "ash-affidavit/dossier/v1"
  @opcodes [0x0505, 0x0502]

  @doc "Deterministic JSON: object keys sorted, no whitespace."
  @spec canonical_json(term()) :: String.t()
  def canonical_json(map) when is_map(map) do
    body =
      map
      |> Enum.sort_by(fn {k, _} -> to_string(k) end)
      |> Enum.map_join(",", fn {k, v} -> Jason.encode!(to_string(k)) <> ":" <> canonical_json(v) end)

    "{" <> body <> "}"
  end

  def canonical_json(list) when is_list(list), do: "[" <> Enum.map_join(list, ",", &canonical_json/1) <> "]"
  def canonical_json(other), do: Jason.encode!(other)

  @doc "Seals `dossier` (a map of named documents, e.g. `%{\"cyclonedx\" => ..., \"fria\" => ...}`)."
  @spec seal(map(), keyword()) ::
          {:ok, %{digest_hex: String.t(), opcode: non_neg_integer(), canonical_bytes: binary(), domain_tag: String.t()}}
          | {:refused | :trap | :unsupported, Refusal.t()}
  def seal(dossier, opts \\ [])

  def seal(dossier, opts) when is_map(dossier) and map_size(dossier) > 0 do
    opcode = Keyword.get(opts, :opcode, 0x0505)

    if opcode in @opcodes do
      bytes = canonical_json(dossier)
      call_opts = Keyword.take(opts, [:server, :timeout_ms])

      with {:ok, %{digest_hex: hex}} <- derive(bytes, call_opts),
           :ok <- bind_envelope(opts[:envelope], hex, bytes, call_opts),
           {:ok, extra} <- fmam_seal(opts, opcode, bytes) do
        {:ok,
         Map.merge(
           %{digest_hex: hex, opcode: opcode, canonical_bytes: bytes, domain_tag: @domain_tag},
           extra
         )}
      end
    else
      {:refused, Refusal.new(:bad_field, "opcode must be 0x0505 (.aod) or 0x0502 (PCCf)", %{field: "opcode"})}
    end
  end

  def seal(_dossier, _opts), do: {:refused, Refusal.new(:missing_field, "dossier must be a nonempty map")}

  defp derive(bytes, opts) do
    request = %{
      "op" => "derive_subject_digest",
      "domain_tag" => @domain_tag,
      "subject_hex" => Base.encode16(bytes, case: :lower)
    }

    case AshAffidavit.Engine.call(request, opts) do
      {:ok, %{"digest_hex" => hex}} -> {:ok, %{digest_hex: hex}}
      {:ok, _} -> {:trap, Refusal.new(:malformed_response, "derive_subject_digest returned no digest_hex")}
      other -> other
    end
  end

  # `:fmam_port` absent/false: no seal op is invoked (prior behavior). `true` selects the default
  # adapter; a module selects that `AshAffidavit.Dossier.FmamPort` implementation.
  defp fmam_seal(opts, opcode, bytes) do
    case Keyword.get(opts, :fmam_port) do
      val when val in [nil, false] ->
        {:ok, %{}}

      true ->
        run_fmam_seal(AshAffidavit.Dossier.FmamPort.Default, opcode, bytes)

      port when is_atom(port) ->
        run_fmam_seal(port, opcode, bytes)

      _other ->
        {:refused, Refusal.new(:bad_field, "fmam_port must be a module atom or boolean", %{field: "fmam_port"})}
    end
  end

  defp run_fmam_seal(port, opcode, bytes) when is_atom(port) and is_integer(opcode) do
    result = if opcode == 0x0505, do: port.seal_aod(bytes), else: port.seal_pccf(bytes)

    case result do
      {:ok, sealed} when is_binary(sealed) -> {:ok, %{sealed: sealed}}
      {:error, %Refusal{} = r} -> {:refused, r}
    end
  end

  defp bind_envelope(nil, _hex, _bytes, _opts), do: :ok

  defp bind_envelope(%{} = envelope, hex, _bytes, opts) do
    case envelope["subject_digest"] do
      d when is_binary(d) and byte_size(d) == 64 ->
        if String.downcase(d) == hex,
          do: :ok,
          else:
            {:refused,
             Refusal.new(:bad_field, "envelope subject_digest does not bind the dossier digest", %{expected: hex})}

      d when is_binary(d) and byte_size(d) == 32 ->
        if Base.encode16(d, case: :lower) == hex,
          do: :ok,
          else:
            {:refused,
             Refusal.new(:bad_field, "envelope subject_digest does not bind the dossier digest", %{expected: hex})}

      _ ->
        _ = opts
        {:refused, Refusal.new(:missing_field, "subject_digest: missing_field in envelope", %{field: "subject_digest"})}
    end
  end
end
