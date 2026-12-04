# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.Dossier.FmamPortTest do
  use ExUnit.Case, async: true

  alias AshAffidavit.Dossier.FmamPort
  alias AshAffidavit.Refusal

  defmodule RealPort do
    @moduledoc false
    @behaviour AshAffidavit.Dossier.FmamPort
    @impl true
    def seal_aod(bytes), do: {:ok, "AOD:" <> bytes}
    @impl true
    def seal_pccf(bytes), do: {:ok, "PCCF:" <> bytes}
  end

  test "RealPort implements the behaviour and returns its bytes" do
    assert {:ok, "AOD:x"} = RealPort.seal_aod("x")
    assert {:ok, "PCCF:x"} = RealPort.seal_pccf("x")
    assert FmamPort in (RealPort.module_info(:attributes)[:behaviour] || [])
  end

  test "default adapter returns a typed refusal when FmamOtp is absent" do
    refute Code.ensure_loaded?(FmamOtp.AlephCliRuntime)

    assert {:error, %Refusal{code: :host_not_started, class: :blocked_resource}} =
             FmamPort.Default.seal_aod("x")

    assert {:error, %Refusal{code: :host_not_started}} = FmamPort.Default.seal_pccf("x")
  end
end
