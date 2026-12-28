# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.QueryWholeChainTest do
  # Counts the calls of the functions of the modules, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Abstract, Flow, Index, Ways}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp contract(type, technology, name) do
    attribute = Contract.attribute(Contract.concept(type), technology, nil, name)
    key = Contract.key(technology, nil, name)
    Element.new(type, "app", key, name: name, attributes: %{"contract" => attribute})
  end

  # The map of an operation that method 0 exposes, with the `calls` between
  # methods as `{from, to}` and what they use as `{method, type of link}`.
  defp map(n, calls, uses) do
    methods =
      for i <- 0..n, into: %{} do
        to = for {^i, to} <- calls, do: %{"kind" => "call", "method" => "o.Shop#m#{to}()V"}
        nodes = [%{"kind" => "initial"}] ++ to ++ [%{"kind" => "final"}]
        edges = for k <- 0..length(to), do: %{"from" => k, "to" => k + 1}
        flow = %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
        {i, Element.new("function", "app", "o.Shop#m#{i}()V", name: "m#{i}", attributes: flow)}
      end

    used = %{
      "writes" => &contract("dataset", "sql", "t#{&1}"),
      "reads" => &contract("dataset", "sql", "r#{&1}"),
      "requires" => &contract("config_source", "env", "c#{&1}")
    }

    uses = for {i, type} <- Enum.uniq(uses), do: {i, type, used[type].(i)}
    operation = contract("operation", "http", "GET /all")

    links =
      [Link.new("exposes", methods[0].id, operation.id)] ++
        for({a, b} <- Enum.uniq(calls), do: Link.new("calls", methods[a].id, methods[b].id)) ++
        for({i, type, c} <- uses, do: Link.new(type, methods[i].id, c.id))

    {[operation | Map.values(methods)] ++ for({_, _, c} <- uses, do: c), links}
  end

  defp chain(elements, links) do
    opts = [abstract: fn _ -> nil end, limit: 100_000]
    {:ok, _, page} = Query.chain(elements, links, "GET /all", opts)
    page.items
  end

  test "a chain follows a method that calls more than 400 others to the last one" do
    calls = for i <- 1..1_000, do: {0, i}
    {elements, links} = map(1_000, calls, [{1, "writes"}, {1_000, "requires"}])

    assert [_, %{element: %{name: "t1"}}, last] = chain(Index.new(elements, links), [])
    assert %{element: %{name: "c1000"}, path: [%{nodes: [1_000]}, _]} = last
    assert chain(elements, links) == chain(Index.new(elements, links), [])
  end

  property "leaving out code that leads to no contract changes nothing" do
    check all(
            n <- integer(1..12),
            calls <- list_of({integer(0..n), integer(0..n)}, max_length: 30),
            uses <-
              list_of({integer(0..n), member_of(~w(writes reads requires))}, max_length: 4),
            max_runs: 300
          ) do
      {elements, links} = map(n, calls, uses)
      assert chain(Index.new(elements, links), []) == chain(elements, links)
    end
  end

  test "a chain grows with the methods it comes to, and reads only those that lead on" do
    shapes = [
      # One after the other, each also calling one that leads back.
      back: fn n ->
        calls = for i <- 0..(n - 1), c <- [{i, n + i + 1}, {n + i + 1, i}, {i, i + 1}], do: c
        {2 * n, calls, [{n, "writes"}]}
      end,
      # All in one ring, with one that writes beside it.
      ring: fn n ->
        {n + 1, [{n, 0}, {0, n + 1} | for(i <- 1..n, do: {i - 1, i})], [{n + 1, "writes"}]}
      end
    ]

    for {shape, build} <- shapes do
      count = fn n ->
        {last, calls, uses} = build.(n)
        {elements, links} = map(last, calls, uses)
        index = Index.new(elements, links)
        assert [_, _] = chain(index, [])
        read = SdmapTest.CallCount.total([Flow], fn -> chain(index, []) end)
        {SdmapTest.CallCount.total([Abstract, Ways, Flow], fn -> chain(index, []) end), read}
      end

      [{calls, read}, {calls2, read2}] = Enum.map([100, 200], count)
      assert calls2 < 2.3 * calls
      if shape == :ring, do: assert(read2 < 1.2 * read)
    end
  end
end
