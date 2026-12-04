# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.PopcornGateTestEngine do
  @moduledoc false
  # Receipt-content double for the engine seam under FMAM_POPCORN=1, where no wasm engine can
  # exist (the profile compiles no host). It accepts exactly the real engine-assembled receipt
  # shipped in priv/affidavit/op-examples.json and refuses anything else, so it exercises the
  # DSL verify path's ROUTING through AshAffidavit.Engine — it is not an acceptance verdict
  # about the engine itself, which is proven on the host build by the Wasmex tests.
  @behaviour AshAffidavit.Engine

  @examples Path.expand("../priv/affidavit/op-examples.json", __DIR__) |> File.read!() |> Jason.decode!()

  @real_receipt @examples["examples"]
                |> Enum.find(&(&1["op"] == "verify"))
                |> Map.fetch!("request")
                |> Map.fetch!("receipt")

  @doc "The real engine-assembled receipt carried by the registry's verify example."
  def real_receipt, do: @real_receipt

  @impl true
  def call(%{"op" => "verify", "receipt" => receipt}, _opts) when receipt == @real_receipt do
    {:ok, %{"ok" => true, "op" => "verify", "accepted" => true}}
  end

  def call(%{"op" => "verify", "receipt" => _tampered}, _opts) do
    {:refused, AshAffidavit.Refusal.new(:bad_field, "receipt does not match the admitted engine example")}
  end

  def call(_other, _opts) do
    {:unsupported, AshAffidavit.Refusal.new(:unknown_op, "the seam double implements verify only")}
  end
end

defmodule AshAffidavit.PopcornGateTest do
  # Run with FMAM_POPCORN unset: this suite proves the host build keeps the real engine and
  # that the injected registry loader is byte-equivalent to the file loader. The loader and
  # refusal tests and the DSL verify path also run under FMAM_POPCORN=1 (targeted run), where
  # the host-only test is skipped and the default engine is the configured double.
  use ExUnit.Case, async: false

  alias AshAffidavit.Engine
  alias AshAffidavit.Ops
  alias AshAffidavit.Refusal

  @registry_file Path.expand("../priv/affidavit/capability-registry.json", __DIR__)
  @examples_file Path.expand("../priv/affidavit/op-examples.json", __DIR__)

  # The host-only test needs the pool; the popcorn profile compiles no host modules.
  if System.get_env("FMAM_POPCORN") == "1" do
    @tag :skip
  end

  test "with FMAM_POPCORN unset a real receipt flows through the default engine (the host build keeps the engine)" do
    assert System.get_env("FMAM_POPCORN") != "1"
    assert Engine.impl() == AshAffidavit

    assemble = by_op()["assemble"]
    assert {:ok, assembled} = Engine.call(assemble)
    assert assembled["ok"] == true
    assert is_map(assembled["receipt"])

    assert {:ok, verified} = Engine.call(%{"op" => "verify", "receipt" => assembled["receipt"]})
    assert verified["accepted"] == true

    # determinism, as the op replay court requires
    assert Engine.call(assemble) == {:ok, assembled}
  end

  test "the injected loader produces the same result as the file loader for one input" do
    for key <- Engine.source_keys() do
      {:ok, injected} = Engine.registry_bytes(key)
      {:ok, supplied} = Engine.registry_bytes(key, sources: source_map())
      assert injected == supplied
      assert Jason.decode!(injected) == Jason.decode!(File.read!(registry_file(key)))
    end

    if System.get_env("FMAM_POPCORN") != "1" do
      example = Enum.find(Jason.decode!(File.read!(@examples_file))["examples"], &(&1["op"] == "assemble"))
      assert Ops.example_request("assemble") == example["request"]
    end
  end

  test "with nothing supplied the loader and the call are refused with the existing typed refusal" do
    for key <- Engine.source_keys() do
      assert {:refused, %Refusal{} = refusal} = Engine.registry_bytes(key, sources: %{}, env: false)
      assert refusal.code == :wasm_unreadable
      assert refusal.class == :blocked_resource
      assert Refusal.outcome(refusal) == :refused
      assert refusal.code in Refusal.codes()
      assert refusal.message != ""
    end

    try do
      Application.put_env(:ash_affidavit, :engine, nil)

      assert Engine.impl() == nil

      assert {:refused, %Refusal{code: :host_not_started, class: :blocked_resource}} =
               Engine.call(%{"op" => "capabilities"})
    after
      Application.delete_env(:ash_affidavit, :engine)
    end
  end

  describe "Resource DSL verify path (runs under both profiles)" do
    setup do
      Application.put_env(:ash_affidavit, :engine, AshAffidavit.PopcornGateTestEngine)
      on_exit(fn -> Application.delete_env(:ash_affidavit, :engine) end)
      %{receipt: AshAffidavit.PopcornGateTestEngine.real_receipt()}
    end

    test "a real receipt is admitted through Engine.call", %{receipt: receipt} do
      assert Engine.impl() == AshAffidavit.PopcornGateTestEngine

      assert {:ok, record} =
               AshAffidavit.Test.Build
               |> Ash.Changeset.for_create(:keep, %{name: "w8-admitted", receipt: receipt})
               |> Ash.create()

      assert record.receipt == receipt
    end

    test "a tampered receipt is refused through Engine.call", %{receipt: receipt} do
      tampered = Map.put(receipt, "payload", "tampered-by-the-court")

      assert {:error, changeset} =
               AshAffidavit.Test.Build
               |> Ash.Changeset.for_create(:keep, %{name: "w8-tampered", receipt: tampered})
               |> Ash.create()

      assert inspect(changeset.errors) =~ "receipt verification refused"
    end
  end

  setup_all do
    # The pool exists only on the host build; the popcorn profile compiles no host modules.
    if System.get_env("FMAM_POPCORN") != "1" do
      start_supervised!({AshAffidavit.Pool, size: 2})
    end

    :ok
  end

  defp by_op do
    Jason.decode!(File.read!(@examples_file))["examples"] |> Map.new(&{&1["op"], &1["request"]})
  end

  defp source_map do
    %{capability_registry: File.read!(@registry_file), op_examples: File.read!(@examples_file)}
  end

  defp registry_file(:capability_registry), do: @registry_file
  defp registry_file(:op_examples), do: @examples_file
end
