defmodule AshAffidavit.Resource.Verify do
  @moduledoc """
  Verifier for `ash_affidavit`: enforces 0 legality
  constraint(s) against the compiled `:ash_affidavit_compiled` state.
  """
  use Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    case Spark.Dsl.Verifier.get_persisted(dsl_state, :ash_affidavit_compiled) do
      nil ->
        {:error,
         Spark.Error.DslError.exception(
           message:
             "ash_affidavit: transformer did not persist :ash_affidavit_compiled -- Persist must run before Verify",
           path: []
         )}

      compiled ->
        # ash_r2rml's exact 2-branch shape (resource.ex:492-511): nil-check stays
        # inline (above), business validation delegates to a separate module's
        # validate function instead of an inline per-verifier chain.
        case AshAffidavit.Resource.Validate.validate(compiled) do
          :ok ->
            :ok

          {:error, refusals} ->
            module = Spark.Dsl.Verifier.get_persisted(dsl_state, :module)
            # Only the FIRST refusal becomes the DslError (its path/message); the remaining
            # refusals appear only as text appended to that message ("; also: ..."). Whether
            # Spark accepts a list of errors from a verifier is unconfirmed, so none is returned.
            [first | rest] = refusals

            {:error, to_error(first, module, rest)}
        end
    end
  end

  defp to_error(%{code: code, detail: detail, path: path}, module, rest) do
    extra =
      case rest do
        [] -> ""
        _ -> "; also: " <> Enum.map_join(rest, "; ", &"#{&1.code} at #{inspect(&1.path)}: #{&1.detail}")
      end

    Spark.Error.DslError.exception(
      module: module,
      message: "#{code}: #{detail}#{extra}",
      path: path
    )
  end
end
