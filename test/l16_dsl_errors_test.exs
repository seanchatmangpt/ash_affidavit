defmodule AshAffidavit.L16DslErrorsTest do
  use ExUnit.Case, async: true

  alias AshAffidavit.Resource.Verify
  alias ExUnit.CaptureIO

  defp compile(body) do
    name = "L16Res#{System.unique_integer([:positive])}"

    modules =
      Code.compile_string("""
      defmodule #{name} do
        use Ash.Resource, data_layer: :embedded, extensions: [AshAffidavit.Resource]
        #{body}
      end
      """)

    {Module.concat([name]), modules}
  end

  # Schema-stage refusals: the Spark schema raises a Spark.Error.DslError while the entity is
  # built, so compilation itself fails.
  defp capture_compile_error(body) do
    CaptureIO.capture_io(:stderr, fn ->
      send(self(), {:result, catch_error(compile(body))})
    end)

    receive do
      {:result, e} -> e
    end
  end

  # Cross-field refusals are verifier-stage: compilation succeeds (the verifier error surfaces
  # only as a compile warning) and the verifier returns the error over the compiled DSL state.
  defp verifier_error(body) do
    parent = self()

    CaptureIO.capture_io(:stderr, fn ->
      send(parent, {:result, compile(body)})
    end)

    {module, _modules} =
      receive do
        {:result, result} -> result
      end

    {:error, error} = Verify.verify(module.spark_dsl_config())
    error
  end

  test "valid declaration compiles" do
    {mod, modules} =
      compile("""
      affidavit do
        runtime do
          timeout_ms 100
          trusted_keys [String.duplicate("a", 64)]
        end
        operation :commit
      end
      """)

    # The schema's custom option types compile one companion Ash type module alongside the
    # resource; the resource module itself must be among the compiled modules.
    assert Enum.any?(modules, fn {m, _bin} -> m == mod end)
  end

  test "schema rejects bad ceiling, timeout and key declaratively" do
    for body <- [
          "affidavit do\n operation :commit, ceiling: :god\n end",
          "affidavit do\n runtime do\n timeout_ms 0\n end\n end",
          "affidavit do\n runtime do\n trusted_keys [\"zz\"]\n end\n end"
        ] do
      assert %Spark.Error.DslError{} = capture_compile_error(body)
    end
  end

  test "cross-field refusal carries a precise path and module" do
    error =
      verifier_error("""
      affidavit do
        runtime do
          singleton false
        end
      end
      """)

    assert %Spark.Error.DslError{path: path, message: message} = error
    assert path == [:affidavit, :runtime, :server]
    assert message =~ "singleton false requires a server"
  end

  test "unknown operation refusal carries its explicit entity path" do
    error = verifier_error("affidavit do\n operation :no_such_op_xyz\n end")

    assert %Spark.Error.DslError{path: [:affidavit, :operation, "no_such_op_xyz"], message: message} = error
    assert message =~ "unknown_operation"
  end
end
