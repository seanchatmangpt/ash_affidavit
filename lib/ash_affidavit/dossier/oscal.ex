# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier builders.

defmodule AshAffidavit.Dossier.Oscal do
  @moduledoc """
  Builds an OSCAL `assessment-results` document map from control findings.

  Input: `"uuid"`, `"title"`, `"timestamp"`, `"findings"` (each `"uuid"`, `"control_id"`,
  `"status"` = `satisfied | not-satisfied`, `"description"`). Findings are sorted by uuid.

      iex> {:ok, d} = AshAffidavit.Dossier.Oscal.build(%{"uuid" => "u", "title" => "t",
      ...>   "timestamp" => "2026-12-03T00:00:00Z", "findings" => [%{"uuid" => "f",
      ...>   "control_id" => "ac-1", "status" => "satisfied", "description" => "ok"}]})
      iex> Map.keys(d)
      ["assessment-results"]
  """

  alias AshAffidavit.Dossier.Common
  alias AshAffidavit.Refusal

  @spec build(map()) :: {:ok, map()} | {:refused, Refusal.t()}
  def build(input) do
    with :ok <- Common.require_fields(input, ["uuid", "title", "timestamp", "findings"]),
         {:ok, findings} <- findings(input["findings"]) do
      {:ok,
       %{
         "assessment-results" => %{
           "uuid" => input["uuid"],
           "metadata" => %{
             "title" => input["title"],
             "last-modified" => input["timestamp"],
             "version" => Map.get(input, "version", "1.0.0"),
             "oscal-version" => "1.1.2"
           },
           "results" => [
             %{
               "uuid" => input["uuid"] <> "-result",
               "title" => input["title"],
               "start" => input["timestamp"],
               "findings" => findings
             }
           ]
         }
       }}
    end
  end

  defp findings(list) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, []}, fn f, {:ok, acc} ->
      with :ok <- Common.require_fields(f, ["uuid", "control_id", "status", "description"]),
           true <-
             f["status"] in ["satisfied", "not-satisfied"] or Common.bad("status", "must be satisfied | not-satisfied") do
        {:cont,
         {:ok,
          [
            %{
              "uuid" => f["uuid"],
              "title" => f["control_id"],
              "description" => f["description"],
              "target" => %{
                "type" => "objective-id",
                "target-id" => f["control_id"],
                "status" => %{"state" => f["status"]}
              }
            }
            | acc
          ]}}
      else
        {:refused, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.sort_by(acc, & &1["uuid"])}
      err -> err
    end
  end

  defp findings(_), do: Common.bad("findings", "must be a list")
end
