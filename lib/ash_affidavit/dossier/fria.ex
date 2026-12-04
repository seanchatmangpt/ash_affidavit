# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits dossier builders.

defmodule AshAffidavit.Dossier.Fria do
  @moduledoc """
  Builds an EU AI Act Art. 27 fundamental-rights impact assessment (FRIA) map.

  Required: `"deployer"`, `"process_description"`, `"period"`, `"affected_categories"`,
  `"risks"`, `"human_oversight"`, `"governance_measures"`. Section 5.1 (deviation) is required:
  `"deviation"` is a map with `"occurred"` (boolean); when `true` it must carry `"description"`
  and a non-empty `"compensating_controls"` list. A deviation without compensating controls is
  refused.

      iex> {:refused, r} = AshAffidavit.Dossier.Fria.build(%{"deployer" => "d"})
      iex> r.code
      :missing_field
  """

  alias AshAffidavit.Dossier.Common
  alias AshAffidavit.Refusal

  @required ~w(deployer process_description period affected_categories risks human_oversight governance_measures)

  @spec build(map()) :: {:ok, map()} | {:refused, Refusal.t()}
  def build(input) do
    with :ok <- Common.require_fields(input, @required ++ ["deviation"]),
         {:ok, deviation} <- deviation(input["deviation"]) do
      {:ok,
       %{
         "framework" => "EU-AI-Act-Art27-FRIA",
         "sections" => %{
           "1_deployer" => input["deployer"],
           "2_process" => input["process_description"],
           "3_period" => input["period"],
           "4_affected_categories" => input["affected_categories"],
           "4_risks" => input["risks"],
           "4_human_oversight" => input["human_oversight"],
           "4_governance_measures" => input["governance_measures"],
           "5_1_deviation" => deviation
         }
       }}
    end
  end

  defp deviation(%{"occurred" => false}), do: {:ok, %{"occurred" => false, "compensating_controls" => []}}

  defp deviation(%{"occurred" => true} = d) do
    with :ok <- Common.require_fields(d, ["description", "compensating_controls"]) do
      controls = d["compensating_controls"]

      if is_list(controls) and Enum.all?(controls, &(is_binary(&1) and &1 != "")),
        do: {:ok, %{"occurred" => true, "description" => d["description"], "compensating_controls" => controls}},
        else: Common.bad("compensating_controls", "must be a list of nonempty strings")
    end
  end

  defp deviation(_), do: Common.bad("deviation", "must be a map with boolean `occurred`")
end
