# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.SourceLinesTest do
  # Calls are counted in all processes.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapJavaArchive.{ControlFlow, SourceLines}

  doctest SourceLines

  property "the line is that of the last entry at or before the instruction" do
    check all(entries <- list_of({integer(0..40), integer(1..50)}), pc <- integer(0..45)) do
      expected =
        entries
        |> Enum.filter(fn {start, _} -> start <= pc end)
        |> Enum.max_by(fn {start, line} -> {start, -line} end, fn -> {nil, nil} end)
        |> elem(1)

      assert entries |> SourceLines.new() |> SourceLines.at(pc) == expected
    end
  end

  # A method of n calls, each on a line of its own.
  test "the lines of a control flow grow with the nodes" do
    count = fn n ->
      calls = for i <- 0..(n - 1), do: {i * 3, {:call, {"o.A", "m", "()V"}, :static}}
      lines = for i <- 0..(n - 1), do: {i * 3, i + 1}

      {flow, counts} =
        SdmapTest.CallCount.by_function(SourceLines, fn ->
          ControlFlow.build(calls ++ [{n * 3, :return}], n * 3 + 1, [], lines, [])
        end)

      assert flow["nodes"] |> Enum.map(& &1["line"]) |> Enum.reject(&is_nil/1) |> Enum.uniq() ==
               Enum.to_list(1..n)

      counts |> Map.values() |> Enum.sum()
    end

    assert count.(200) < 2.5 * count.(100)
  end
end
