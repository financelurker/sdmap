# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.Query.MapsTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query.Maps

  @not_found {:not_found, "x"}

  test "the one map that answers is chosen" do
    assert Maps.pick([{"a", {:error, @not_found, []}}, {"b", {:ok, 1}}, {"c", :skipped}]) ==
             {:ok, "b", 1}
  end

  test "several maps that answer: none is chosen, all are named in order" do
    assert Maps.pick([{"a", {:ok, 1}}, {"b", {:error, @not_found}}, {"c", {:ok, 2}}]) ==
             {:error, {:several, ["a", "c"]}}
  end

  test "two elements in two maps lie apart, unless one map knows both" do
    a = {"a", {:error, {:no_path, 1}, [true, false]}}
    b = {"b", {:error, @not_found, [false, true]}}
    assert Maps.pick([a, b]) == {:error, {:different_maps, "a", "b"}}
    assert Maps.pick([b, a]) == {:error, {:different_maps, "a", "b"}}

    c = {"c", {:error, {:no_path, 2}, [true, true]}}
    assert Maps.pick([a, b, c]) == {:error, {"a", {:no_path, 1}}}
  end

  test "otherwise the first reason other than not found, with its map, or not found" do
    assert Maps.pick([{"a", {:error, @not_found}}, {"b", {:error, {:ambiguous, 2}}}]) ==
             {:error, {"b", {:ambiguous, 2}}}

    assert Maps.pick([{"a", {:error, @not_found, []}}, {"b", :skipped}]) ==
             {:error, :not_found}

    assert Maps.pick([]) == {:error, :not_found}
  end

  test "the calls grow linearly with the number of maps" do
    outcomes = fn n ->
      for i <- 1..n, do: {"m#{i}", {:error, @not_found, [false, false]}}
    end

    counts =
      for n <- [500, 1000] do
        maps = outcomes.(n)
        SdmapTest.CallCount.total([Maps], fn -> Maps.pick(maps) end)
      end

    [small, large] = counts
    assert large <= 2.5 * small
  end
end
