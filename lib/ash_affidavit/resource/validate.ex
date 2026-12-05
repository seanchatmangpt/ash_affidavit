# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; ash-extension-pack emits the verifier shell
# (`aex:validateDelegateModule`) but not the legality checks. Recorded in HANDWRITTEN.md.

defmodule AshAffidavit.Resource.Validate do
  @moduledoc """
  Cross-field legality checks the generated `AshAffidavit.Resource.Verify` delegates to
  (`aex:validateDelegateModule`). The verifier raises a `Spark.Error.DslError` at compile time for

    * an `operation` whose name is not in `AshAffidavit.ops/0` (the engine's capability registry),
    * `singleton false` without a `server`.

  Per-field constraints (`ceiling` in `:observe | :select | :construct`, `timeout_ms` a positive
  integer, `trusted_keys` entries 64 hex characters) are enforced declaratively by the Spark schema
  in `AshAffidavit.Resource`, so they are not re-checked here.

  Every refusal is `%{code, detail, path}`: `path` is the DSL path of the offending entity or option
  and `detail` is the human message. Path elements are atoms or strings: Normalize stores
  operation names as strings, so an operation refusal path ends in the binary name (never
  converted to an atom). Declaring a ceiling grants no authority.
  """

  @type refusal :: %{code: atom(), detail: String.t(), path: [atom() | String.t()]}

  @doc "Checks the compiled declaration; `:ok` or `{:error, [refusal]}` listing every violation."
  @spec validate(%{runtime: struct() | nil, operations: [struct()]}) :: :ok | {:error, [refusal()]}
  def validate(%{runtime: runtime, operations: operations}) do
    case runtime_refusals(runtime) ++ operation_refusals(operations) do
      [] -> :ok
      refusals -> {:error, refusals}
    end
  end

  defp operation_refusals(operations) do
    known = registry_ops()

    for op <- operations, op.name not in known do
      refusal(
        :unknown_operation,
        [:affidavit, :operation, op.name],
        "unknown operation #{inspect(op.name)}; the engine offers #{inspect(known)}"
      )
    end
  end

  # Engine op names come from the capability registry. The root module (and the whole wasm
  # host) is not compiled under FMAM_POPCORN=1, so the names are read through the engine
  # seam's byte-source resolver — the same injected registry bytes `AshAffidavit.ops/0` uses
  # on the host build. With no bytes supplied this is refused, never an empty registry.
  defp registry_ops do
    case AshAffidavit.Engine.source_bytes(:capability_registry) do
      {:ok, bytes} -> bytes |> Jason.decode!() |> Map.fetch!("ops") |> Enum.map(& &1["name"])
      {:refused, code, message} -> raise ArgumentError, "AshAffidavit.Resource.Validate refused (:#{code}): #{message}"
    end
  end

  defp runtime_refusals(nil), do: []

  defp runtime_refusals(runtime) do
    if runtime.singleton == false and is_nil(runtime.server),
      do: [
        refusal(:singleton_without_server, [:affidavit, :runtime, :server], "singleton false requires a server")
      ],
      else: []
  end

  defp refusal(code, path, detail), do: %{code: code, detail: detail, path: path}
  @doc false
  # Spark.Options custom type: a 64-character hex string.
  def hex_key(key) do
    if is_binary(key) and String.match?(key, ~r/\A[0-9a-fA-F]{64}\z/),
      do: {:ok, key},
      else: {:error, "trusted_keys entries must be 64 hex characters, got #{inspect(key)}"}
  end
end
