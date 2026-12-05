# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier builders.

defmodule AshAffidavit.Dossier.CycloneDx do
  @moduledoc """
  Builds a canonical CycloneDX 1.6 BOM map from an SBOM receipt.

  Input (string keys): `"serial_number"` (urn:uuid:...), `"timestamp"` (RFC 3339), `"components"`
  (each `"bom_ref"`, `"name"`, `"version"`, optional `"purl"`, `"licenses"`, `"hashes"`),
  optional `"dependencies"` (`"dependent"`, `"depends_on"`). Output keys are string-keyed and
  deterministic (components sorted by `bom-ref`).

      iex> {:ok, bom} = AshAffidavit.Dossier.CycloneDx.build(%{
      ...>   "serial_number" => "urn:uuid:11111111-1111-1111-1111-111111111111",
      ...>   "timestamp" => "2026-12-03T00:00:00Z",
      ...>   "components" => [%{"bom_ref" => "a", "name" => "a", "version" => "1"}]})
      iex> {bom["bomFormat"], bom["specVersion"]}
      {"CycloneDX", "1.6"}
  """

  alias AshAffidavit.Dossier.Common
  alias AshAffidavit.Refusal

  @spec build(map()) :: {:ok, map()} | {:refused, Refusal.t()}
  def build(input) do
    with :ok <- Common.require_fields(input, ["serial_number", "timestamp", "components"]),
         :ok <- serial(input["serial_number"]),
         {:ok, components} <- components(input["components"]) do
      {:ok,
       %{
         "bomFormat" => "CycloneDX",
         "specVersion" => "1.6",
         "serialNumber" => input["serial_number"],
         "version" => Map.get(input, "version", 1),
         "metadata" => %{"timestamp" => input["timestamp"]},
         "components" => components,
         "dependencies" => dependencies(Map.get(input, "dependencies", []))
       }}
    end
  end

  defp serial("urn:uuid:" <> _ = s) when byte_size(s) == 45, do: :ok
  defp serial(_), do: Common.bad("serial_number", "must be urn:uuid:<uuid>")

  defp components(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn c, {:ok, acc} ->
      case Common.require_fields(c, ["bom_ref", "name", "version"]) do
        :ok -> {:cont, {:ok, [component(c) | acc]}}
        err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.sort_by(acc, & &1["bom-ref"])}
      err -> err
    end
  end

  defp components(_), do: Common.bad("components", "must be a list")

  defp component(c) do
    base = %{
      "type" => Map.get(c, "type", "library"),
      "bom-ref" => c["bom_ref"],
      "name" => c["name"],
      "version" => c["version"]
    }

    Enum.reduce(["purl", "licenses", "hashes"], base, fn k, acc ->
      case c[k] do
        nil -> acc
        [] -> acc
        v -> Map.put(acc, k, v)
      end
    end)
  end

  defp dependencies(deps) do
    deps
    |> Enum.map(&%{"ref" => &1["dependent"], "dependsOn" => Enum.sort(&1["depends_on"] || [])})
    |> Enum.sort_by(& &1["ref"])
  end
end
