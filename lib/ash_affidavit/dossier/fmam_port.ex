# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits the fmam port.

defmodule AshAffidavit.Dossier.FmamPort do
  @moduledoc """
  Port to the fmam seal ops: `0x0505` CryptoAodSeal (`seal_aod/1`) and `0x0502`
  CryptoPccfSealVerify (`seal_pccf/1`).

  No hard dependency on `fmam_otp`: the default adapter (`AshAffidavit.Dossier.FmamPort.Default`)
  calls `FmamOtp.AlephCliRuntime.execute/2` only when that module is loaded, else it returns a
  typed `AshAffidavit.Refusal` (`:host_not_started`).
  """

  alias AshAffidavit.Refusal

  @callback seal_aod(binary()) :: {:ok, binary()} | {:error, Refusal.t()}
  @callback seal_pccf(binary()) :: {:ok, binary()} | {:error, Refusal.t()}
end

defmodule AshAffidavit.Dossier.FmamPort.Default do
  @moduledoc "Default `AshAffidavit.Dossier.FmamPort` adapter over fmam_otp, when present."

  @behaviour AshAffidavit.Dossier.FmamPort

  alias AshAffidavit.Refusal

  @runtime FmamOtp.AlephCliRuntime

  @impl true
  def seal_aod(bytes) when is_binary(bytes), do: run(["crypto", "aod-seal"], bytes)

  @impl true
  def seal_pccf(bytes) when is_binary(bytes), do: run(["crypto", "pccf-seal-verify"], bytes)

  defp run(argv, bytes) do
    if Code.ensure_loaded?(@runtime) do
      opts = [authorize: true, ceiling: :construct, stdin: bytes]

      case apply(@runtime, :execute, [argv, opts]) do
        {:ok, %{result: sealed}} when is_binary(sealed) ->
          {:ok, sealed}

        {:ok, other} ->
          {:error, Refusal.new(:malformed_response, "fmam returned no binary seal", %{got: inspect(other)})}

        {:error, detail} ->
          {:error, Refusal.new(:engine_unclassified, "fmam refused the seal op", %{detail: inspect(detail)})}
      end
    else
      {:error,
       Refusal.new(:host_not_started, "FmamOtp is not available; fmam seal ops cannot run", %{op: Enum.join(argv, " ")})}
    end
  end
end
