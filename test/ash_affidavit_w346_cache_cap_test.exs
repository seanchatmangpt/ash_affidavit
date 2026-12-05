# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.W346CacheCapTest do
  use ExUnit.Case, async: false

  alias AshAffidavit.EngineLoad
  alias AshAffidavit.WasmConfig

  setup do
    EngineLoad.purge_cache()
    on_exit(&EngineLoad.purge_cache/0)
    :ok
  end

  # A valid wasm module with a distinct digest: the vendored engine plus a trailing custom
  # section (id 0, name "n", 4-byte payload).
  defp variant(base, i) do
    payload = <<i::32>>
    base <> <<0, 1 + 1 + byte_size(payload), 1, ?n>> <> payload
  end

  defp digest(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  test "the real loader caps the compiled cache at 32 and evicts oldest first" do
    base = File.read!(WasmConfig.vendored_path())
    cap = EngineLoad.cache_cap()
    assert cap == 32

    variants = for i <- 1..(cap + 3), do: variant(base, i)

    for bytes <- variants do
      assert {:ok, _} = EngineLoad.admit(bytes, expected_sha256: :unpinned)
    end

    assert EngineLoad.cache_size() == cap

    {evicted, kept} = Enum.split(variants, 3)
    for bytes <- evicted, do: refute(EngineLoad.cached?(digest(bytes)))
    for bytes <- kept, do: assert(EngineLoad.cached?(digest(bytes)))
  end

  test "put_capped refreshes a re-inserted key and never exceeds the cap" do
    keys = for i <- 1..40, do: {EngineLoad, :compiled, "d#{i}", true}
    Enum.each(keys, &EngineLoad.put_capped(&1, %{}))
    assert EngineLoad.cache_size() == 32
    refute :persistent_term.get(hd(keys), nil)

    oldest_kept = Enum.at(keys, 8)
    EngineLoad.put_capped(oldest_kept, %{})
    EngineLoad.put_capped({EngineLoad, :compiled, "extra", true}, %{})
    assert :persistent_term.get(oldest_kept, nil) == %{}
    refute :persistent_term.get(Enum.at(keys, 9), nil)
  end

  test "admit telemetry carries pinned: false for :unpinned" do
    base = File.read!(WasmConfig.vendored_path())
    ref = make_ref()
    id = {__MODULE__, ref}

    :telemetry.attach(
      id,
      [:ash_affidavit, :engine, :admit],
      &__MODULE__.handle_telemetry/4,
      self()
    )

    on_exit(fn -> :telemetry.detach(id) end)

    assert {:ok, _} = EngineLoad.admit(variant(base, 9999), expected_sha256: :unpinned)
    assert_receive {:admit, %{outcome: :admitted, pinned: false}}
  end

  def handle_telemetry(_event, _measurements, meta, pid) do
    send(pid, {:admit, meta})
  end

  test "limits clamp to the hard maximum" do
    assert WasmConfig.limits(max_queue: 999_999_999).max_queue == WasmConfig.hard_max(:max_queue)
    assert WasmConfig.limits().max_queue == 64
  end
end
