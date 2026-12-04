defmodule AshAffidavit.L16EngineLoadConcurrencyTest do
  use ExUnit.Case, async: false

  alias AshAffidavit.EngineLoad

  setup do
    EngineLoad.purge_cache()
    on_exit(&EngineLoad.purge_cache/0)
  end

  test "concurrent put_capped calls lose no entries up to the cap" do
    n = EngineLoad.cache_cap()
    keys = for i <- 1..n, do: {:l16_key, i}

    keys
    |> Task.async_stream(&EngineLoad.put_capped(&1, :entry), max_concurrency: n, ordered: false)
    |> Stream.run()

    assert EngineLoad.cache_size() == n
    assert Enum.all?(keys, &(:persistent_term.get(&1, nil) == :entry))
    Enum.each(keys, &:persistent_term.erase/1)
  end

  test "concurrent overflow keeps the index at the cap and consistent with stored keys" do
    n = EngineLoad.cache_cap() * 3
    keys = for i <- 1..n, do: {:l16_over, i}

    keys
    |> Task.async_stream(&EngineLoad.put_capped(&1, :entry), max_concurrency: 32, ordered: false)
    |> Stream.run()

    assert EngineLoad.cache_size() == EngineLoad.cache_cap()
    present = Enum.count(keys, &(:persistent_term.get(&1, nil) == :entry))
    assert present == EngineLoad.cache_cap()
    Enum.each(keys, &:persistent_term.erase/1)
  end

  test "sequential overflow never exceeds the cap, evicts oldest, keeps newest" do
    cap = EngineLoad.cache_cap()
    extra = 5
    keys = for i <- 1..(cap + extra), do: {:l16_seq, i}

    for key <- keys do
      EngineLoad.put_capped(key, :entry)
      assert EngineLoad.cache_size() <= cap
    end

    assert EngineLoad.cache_size() == cap
    {evicted, kept} = Enum.split(keys, extra)
    assert Enum.all?(evicted, &(:persistent_term.get(&1, nil) == nil))
    assert Enum.all?(kept, &(:persistent_term.get(&1, nil) == :entry))
    assert :persistent_term.get(List.last(keys), nil) == :entry
    Enum.each(keys, &:persistent_term.erase/1)
  end
end
