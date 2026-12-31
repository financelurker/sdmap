# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.Activity.EffectSetsTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapTest.CallCount
  alias SdmapWebmap.Activity.EffectSets

  # The effects by their places, which the lower half of a number has.
  @digests List.to_tuple(for i <- 0..999, do: Integer.to_string(i))

  defp by_key(sets), do: Map.new(sets, &{key(&1), &1})

  defp key(set), do: set |> Enum.map(&(&1 * 0x10000)) |> EffectSets.key(@digests)

  # Each list again, from its difference to the one before it.
  defp whole(differences) do
    differences
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {{key, {other, added, removed}}, place}, found ->
      base = if other, do: elem(found[other], 1), else: []
      Map.put(found, place, {key, Enum.sort((base -- removed) ++ added)})
    end)
    |> Map.new(fn {_place, {key, set}} -> {key, set} end)
  end

  # What the differences hold in all.
  defp size(differences),
    do:
      Enum.sum_by(differences, fn {_, {_, added, removed}} -> length(added) + length(removed) end)

  property "the differences give each list again, whatever the order" do
    check all(sets <- list_of(list_of(integer(0..30), min_length: 1))) do
      sets = Enum.map(sets, &:ordsets.from_list/1)
      differences = EffectSets.differences(by_key(sets))
      assert whole(differences) == by_key(sets)
      assert differences == EffectSets.differences(sets |> Enum.reverse() |> by_key())
      assert size(differences) <= sets |> Enum.uniq() |> Enum.sum_by(&length/1)
    end
  end

  test "along a chain of calls, each list is what its method adds" do
    # Method i has its own effect, and as a deeper one that of each after it.
    chain = fn n -> for i <- 1..n, do: [i | Enum.map((i + 1)..n//1, &(&1 + n))] end

    for n <- [100, 200],
        do: assert(chain.(n) |> by_key() |> EffectSets.differences() |> size() <= 3 * n)
  end

  test "the work grows with the lists" do
    count = fn n ->
      sets = by_key(for i <- 1..n, do: Enum.to_list(i..(i + 20)))
      CallCount.total(EffectSets, fn -> EffectSets.differences(sets) end)
    end

    assert count.(400) / count.(200) < 2.2
  end
end
