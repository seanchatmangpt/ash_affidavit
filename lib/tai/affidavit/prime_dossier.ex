# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits prime dossiers.

defmodule Tai.Affidavit.PrimeDossier do
  @moduledoc """
  Seals scope-matched capsules for admitted targets.

  Allowed rails: `:azure_macc_private_offer`, `:commercial_subcontract_po`. Any other rail is
  refused (`:bad_field`). Prime-subcontract caps: `phase: :phase1` refuses `subcontract_share`
  above 0.33, `phase: :phase2` above 0.50. Each target is sealed with
  `AshAffidavit.Dossier.Seal` (default `:fmam_port` is `AshAffidavit.Dossier.FmamPort.Default`).
  """

  alias AshAffidavit.Dossier.Seal
  alias AshAffidavit.Refusal

  @rails [:azure_macc_private_offer, :commercial_subcontract_po]
  @caps %{phase1: 0.33, phase2: 0.50}

  @type capsule :: %{target: map(), rails: [atom()], seal: map()}

  @spec seal_scope_matched_capsules([map()], keyword()) :: {:ok, [capsule()]} | {:error, Refusal.t()}
  def seal_scope_matched_capsules(admitted, opts \\ []) when is_list(admitted) do
    rails = Keyword.get(opts, :rails, [])

    with :ok <- check_rails(rails),
         :ok <- check_share(Keyword.get(opts, :phase), Keyword.get(opts, :subcontract_share)) do
      seal_opts = Keyword.put_new(opts, :fmam_port, true) |> Keyword.drop([:rails, :phase, :subcontract_share])
      seal_all(admitted, rails, seal_opts, [])
    end
  end

  defp check_rails([_ | _] = rails) do
    case Enum.reject(rails, &(&1 in @rails)) do
      [] -> :ok
      bad -> {:error, Refusal.new(:bad_field, "rail not permitted", %{field: "rails", rails: inspect(bad)})}
    end
  end

  defp check_rails(_), do: {:error, Refusal.new(:missing_field, "rails must be a nonempty list", %{field: "rails"})}

  defp check_share(nil, nil), do: :ok

  defp check_share(phase, share) when is_map_key(@caps, phase) and is_number(share) do
    cap = Map.fetch!(@caps, phase)

    if share > cap,
      do:
        {:error,
         Refusal.new(:bad_field, "subcontract share exceeds #{phase} cap", %{
           field: "subcontract_share",
           cap: cap,
           share: share
         })},
      else: :ok
  end

  defp check_share(_, _),
    do:
      {:error,
       Refusal.new(:bad_field, "phase must be :phase1|:phase2 with numeric subcontract_share", %{field: "phase"})}

  defp seal_all([], _rails, _opts, acc), do: {:ok, Enum.reverse(acc)}

  defp seal_all([target | rest], rails, opts, acc) do
    case Seal.seal(target, opts) do
      {:ok, seal} -> seal_all(rest, rails, opts, [%{target: target, rails: rails, seal: seal} | acc])
      {_tag, %Refusal{} = r} -> {:error, r}
    end
  end
end
