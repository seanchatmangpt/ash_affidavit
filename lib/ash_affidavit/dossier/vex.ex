# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier builders.

defmodule AshAffidavit.Dossier.Vex do
  @moduledoc """
  Builds an OpenVEX document map. Each statement needs `"vulnerability"`, `"products"`, `"status"`
  (`not_affected | affected | fixed | under_investigation`); `not_affected` additionally requires
  a `"justification"`, and `affected` an `"action_statement"` (both OpenVEX MUSTs).

      iex> {:refused, r} = AshAffidavit.Dossier.Vex.build(%{"id" => "i", "author" => "a",
      ...>   "timestamp" => "t", "statements" => [%{"vulnerability" => "CVE-1",
      ...>   "products" => ["p"], "status" => "not_affected"}]})
      iex> r.details.field
      "justification"
  """

  alias AshAffidavit.Dossier.Common
  alias AshAffidavit.Refusal

  @statuses ~w(not_affected affected fixed under_investigation)

  @spec build(map()) :: {:ok, map()} | {:refused, Refusal.t()}
  def build(input) do
    with :ok <- Common.require_fields(input, ["id", "author", "timestamp", "statements"]),
         {:ok, statements} <- statements(input["statements"]) do
      {:ok,
       %{
         "@context" => "https://openvex.dev/ns/v0.2.0",
         "@id" => input["id"],
         "author" => input["author"],
         "timestamp" => input["timestamp"],
         "version" => Map.get(input, "version", 1),
         "statements" => statements
       }}
    end
  end

  defp statements(list) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, []}, fn s, {:ok, acc} ->
      case statement(s) do
        {:ok, v} -> {:cont, {:ok, [v | acc]}}
        err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp statements(_), do: Common.bad("statements", "must be a list")

  defp statement(s) do
    with :ok <- Common.require_fields(s, ["vulnerability", "products", "status"]),
         true <- s["status"] in @statuses or Common.bad("status", "must be one of #{inspect(@statuses)}"),
         :ok <- status_requirement(s) do
      {:ok,
       s
       |> Map.take(["status", "justification", "impact_statement", "action_statement"])
       |> Map.put("vulnerability", %{"name" => s["vulnerability"]})
       |> Map.put("products", Enum.map(s["products"], &%{"@id" => &1}))}
    else
      {:refused, _} = err -> err
    end
  end

  defp status_requirement(%{"status" => "not_affected"} = s),
    do: Common.require_fields(s, ["justification"])

  defp status_requirement(%{"status" => "affected"} = s),
    do: Common.require_fields(s, ["action_statement"])

  defp status_requirement(_), do: :ok
end
