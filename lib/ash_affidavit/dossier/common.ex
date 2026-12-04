# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier builders.

defmodule AshAffidavit.Dossier.Common do
  @moduledoc """
  Shared field gate for the dossier builders. Every builder refuses with a typed
  `AshAffidavit.Refusal` (`:missing_field` / `:bad_field`) naming the first absent or blank field.

      iex> {:refused, r} = AshAffidavit.Dossier.Common.require_fields(%{"a" => "x"}, ["a", "b"])
      iex> {r.code, r.details}
      {:missing_field, %{field: "b"}}

      iex> AshAffidavit.Dossier.Common.require_fields(%{"a" => "x"}, ["a"])
      :ok
  """

  alias AshAffidavit.Refusal

  @spec require_fields(map(), [String.t()]) :: :ok | {:refused, Refusal.t()}
  def require_fields(input, fields) when is_map(input) do
    Enum.find_value(fields, :ok, fn field ->
      case Map.get(input, field) do
        nil -> refuse(:missing_field, field)
        "" -> refuse(:missing_field, field)
        [] -> refuse(:missing_field, field)
        _ -> nil
      end
    end)
  end

  def require_fields(_input, _fields), do: {:refused, Refusal.new(:missing_field, "dossier input must be a map")}

  @spec bad(String.t(), String.t()) :: {:refused, Refusal.t()}
  def bad(field, why), do: {:refused, Refusal.new(:bad_field, "#{field}: #{why}", %{field: field})}

  defp refuse(code, field),
    do: {:refused, Refusal.new(code, "#{field}: #{code} in dossier input", %{field: field})}
end
