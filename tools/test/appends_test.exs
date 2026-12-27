# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.AppendsTest do
  use ExUnit.Case, async: true
  doctest SdmapTools.Appends
  doctest SdmapTools.Known

  alias SdmapTools.Appends

  test "finds appends to an accumulator, a parameter and a value of a map" do
    code = ~S"""
    defmodule A do
      def a(xs), do: for(x <- xs, reduce: {[], 0}, do: ({one, n} -> {one ++ [x], n}))
      def b([], two), do: two
      def b([x | xs], two) when x != nil, do: b(xs, (two ++ [x]) ++ [x])
      def c(m, x), do: Map.update(m, :c, [x], &(&1 ++ [x]))
      def d(xs), do: xs |> Enum.map_reduce([], fn x, four -> {x, four ++ [x]} end)
    end
    """

    assert Appends.names(code) == ["&1", "four", "one", "two"]
  end

  test "leaves appends out that are in no loop or put the new part first" do
    code = ~S"""
    defmodule A do
      def a(xs, ys), do: xs ++ ys
      def b([x | xs], acc), do: b(xs, x ++ acc)
      def c(xs), do: Enum.reduce(xs, [], fn x, acc -> [x ++ [1] | acc] end)
    end
    """

    assert Appends.names(code) == []
  end
end
