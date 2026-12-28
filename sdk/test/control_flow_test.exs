# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ControlFlowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.ControlFlow

  doctest ControlFlow

  test "handlers, ends and truncated flows are reached" do
    nodes = for kind <- ~w(initial call throw call final), do: %{"kind" => kind}
    edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}]
    flow = %{"nodes" => nodes, "edges" => edges}

    assert ControlFlow.unreached(flow) == MapSet.new([3, 4])

    regions = [%{"nodes" => [1], "handler" => 3, "exception" => "any"}]
    assert ControlFlow.unreached(Map.put(flow, "regions", regions)) == MapSet.new([4])

    # Code in a region may throw though it is no node.
    regions = [%{"nodes" => [], "handler" => 3, "exception" => "any"}]
    assert ControlFlow.unreached(Map.put(flow, "regions", regions)) == MapSet.new([4])

    # Nothing leads to 3, so nothing gets on from there, unless nodes are cut.
    onward = %{flow | "edges" => [%{"from" => 3, "to" => 4} | edges]}
    assert ControlFlow.unreached(onward) == MapSet.new([3, 4])
    assert ControlFlow.unreached(Map.put(onward, "truncated", true)) == MapSet.new()

    assert flow |> Map.put("truncated", true) |> ControlFlow.nodes() == nodes
    assert ControlFlow.nodes(%{"nodes" => nodes, "edges" => []}) == nodes
    assert ControlFlow.nodes(nil) == []
  end

  property "every node that no way leads to is unreached, and no other" do
    check all(
            n <- integer(2..7),
            pairs <- list_of({integer(0..(n - 1)), integer(0..(n - 1))}, max_length: 12)
          ) do
      nodes = List.duplicate(%{"kind" => "call"}, n)
      edges = for {from, to} <- pairs, do: %{"from" => from, "to" => to}

      reached =
        Enum.reduce(1..n, MapSet.new([0]), fn _, reached ->
          for {from, to} <- pairs, from in reached, into: reached, do: to
        end)

      assert ControlFlow.unreached(%{"nodes" => nodes, "edges" => edges}) ==
               MapSet.difference(MapSet.new(0..(n - 1)), reached)
    end
  end

  test "code behind a call that never returns may run, other unreached code not" do
    nodes = for kind <- ~w(initial call throw call final), do: %{"kind" => kind}
    direct = %{"nodes" => nodes, "edges" => [%{"from" => 0, "to" => 2}]}
    assert ControlFlow.nodes(direct) == [Enum.at(nodes, 0), Enum.at(nodes, 2)]

    behind = %{direct | "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}]}
    assert ControlFlow.nodes(behind) == nodes
  end
end
