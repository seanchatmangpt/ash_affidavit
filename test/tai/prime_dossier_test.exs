defmodule Tai.Affidavit.PrimeDossierTest do
  use ExUnit.Case, async: false

  alias Tai.Affidavit.PrimeDossier
  alias AshAffidavit.Refusal

  defmodule RealPort do
    @behaviour AshAffidavit.Dossier.FmamPort
    @impl true
    def seal_aod(bytes), do: {:ok, "aod:" <> bytes}
    @impl true
    def seal_pccf(bytes), do: {:ok, "pccf:" <> bytes}
  end

  @targets [%{"name" => "alpha"}, %{"name" => "beta"}]
  defp opts(extra), do: [fmam_port: RealPort] ++ extra

  # Digest derivation goes through the live engine (AshAffidavit.Host); needs a running host.
  @tag :engine
  test "accepts permitted rails and seals each target" do
    if Process.whereis(AshAffidavit.Pool) == nil do
      start_supervised!({AshAffidavit.Pool, size: 1})
    end

    assert {:ok, [c1, c2]} =
             PrimeDossier.seal_scope_matched_capsules(
               @targets,
               opts(
                 rails: [:azure_macc_private_offer, :commercial_subcontract_po],
                 phase: :phase1,
                 subcontract_share: 0.33
               )
             )

    assert c1.target == %{"name" => "alpha"}
    assert c2.seal.sealed == "aod:" <> c2.seal.canonical_bytes
  end

  test "wrong rail refused" do
    assert {:error, %Refusal{code: :bad_field}} =
             PrimeDossier.seal_scope_matched_capsules(@targets, opts(rails: [:gsa_schedule]))
  end

  test "share caps refused" do
    assert {:error, %Refusal{code: :bad_field}} =
             PrimeDossier.seal_scope_matched_capsules(
               @targets,
               opts(rails: [:azure_macc_private_offer], phase: :phase1, subcontract_share: 0.34)
             )

    assert {:error, %Refusal{code: :bad_field}} =
             PrimeDossier.seal_scope_matched_capsules(
               @targets,
               opts(rails: [:azure_macc_private_offer], phase: :phase2, subcontract_share: 0.51)
             )
  end
end
