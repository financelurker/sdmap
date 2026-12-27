# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.QueryLongMethodTest do
  # Counts the calls of the functions of the modules, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Abstract, Aspects, Flow, Impact, Index, Latest}
  alias SdmapReach.{Concurrent, Dominators, Order}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSpec.Contract

  defp contract(type, technology, name) do
    attribute = Contract.attribute(Contract.concept(type), technology, nil, name)
    key = Contract.key(technology, nil, name)
    Element.new(type, "app", key, name: name, attributes: %{"contract" => attribute})
  end

  defp method(name, attributes \\ %{}),
    do: Element.new("function", "app", "o.Shop##{name}()V", name: name, attributes: attributes)

  # A request whose method has the `nodes` and `edges` (with an initial and a
  # final node around them). A node `{:write, i}` calls a method that writes the
  # table `ti`, `{:plain, i}` one that does nothing.
  defp shop(nodes, edges) do
    calls =
      for {kind, i} when kind in [:write, :plain] <- nodes, do: {kind, method("#{kind}#{i}"), i}

    nodes = [%{"kind" => "initial"}] ++ Enum.map(nodes, &step/1) ++ [%{"kind" => "final"}]
    place = method("place", %{"control_flow" => %{"nodes" => nodes, "edges" => edges}})
    post = contract("operation", "http", "POST /orders")
    tables = for {:write, m, i} <- calls, do: {m, contract("dataset", "sql", "t#{i}")}

    links =
      [Link.new("exposes", place.id, post.id)] ++
        for({_, m, _} <- calls, do: Link.new("calls", place.id, m.id)) ++
        for({m, t} <- tables, do: Link.new("writes", m.id, t.id))

    elements = [post, place] ++ for({_, m, _} <- calls, do: m) ++ for({_, t} <- tables, do: t)
    {place, elements, links}
  end

  defp step({kind, i}), do: %{"kind" => "call", "method" => "o.Shop##{kind}#{i}()V"}
  defp step(node), do: node

  defp uses({_place, elements, links}) do
    opts = [abstract: fn _ -> nil end, limit: 10_000]
    {:ok, _, page} = Query.chain(elements, links, "POST /orders", opts)
    for %{link: %{type: "writes"}} = step <- page.items, do: step
  end

  defp at(%{path: [%{nodes: [at]} | _]}), do: at

  defp edge(from, to), do: %{"from" => from, "to" => to}

  property "what a use comes after is what comparing it with each earlier one gives" do
    check all(
            n <- integer(2..25),
            kinds <- list_of(member_of([:write, :write, :plain, :decision]), length: n),
            jumps <- list_of({integer(1..3), integer(1..4), integer(0..n)}, length: n),
            max_runs: 200
          ) do
      steps = Enum.zip([1..n, kinds, jumps])

      nodes =
        for {i, k, _} <- steps, do: if(k == :decision, do: %{"kind" => "decision"}, else: {k, i})

      edges =
        Enum.flat_map(steps, fn {i, kind, {near, far, any}} ->
          far = if rem(any, 5) == 0, do: any, else: min(i + far, n + 1)
          near = edge(i, min(i + near, n + 1))
          if kind == :decision, do: [near, edge(i, far)], else: [near]
        end)

      {place, _, _} = shop = shop(nodes, [edge(0, 1) | edges])
      flow = Flow.read(place.attributes["control_flow"])
      uses = uses(shop)
      assert Enum.map(uses, &at/1) == for({i, :write, _} <- steps, do: i)

      for {use, k} <- Enum.with_index(uses) do
        earlier = uses |> Enum.take(k) |> Enum.reverse()
        last = Enum.find(earlier, &Flow.before?(flow, at(&1), at(use)))
        assert use.then == (last && last.element)

        names = for {i, :plain, _} <- steps, i < at(use), do: "plain#{i}"
        more = if length(names) > 5, do: ["…"], else: []
        assert use.after == Enum.take(names, 5) ++ more
      end
    end
  end

  property "the value for a number is the one put last" do
    check all(
            n <- integer(1..40),
            puts <- list_of({integer(0..(n - 1)), integer(0..(n - 1))}, max_length: 20)
          ) do
      puts = Enum.with_index(puts)

      latest =
        for {{a, b}, i} <- puts, reduce: Latest.new(n), do: (l -> Latest.put(l, a, b, i, i))

      for x <- 0..(n - 1) do
        last = puts |> Enum.filter(fn {{a, b}, _} -> x in a..b//1 end) |> List.last()
        assert Latest.at(latest, x) == (last && {elem(last, 1), elem(last, 1)})
      end
    end
  end

  test "the chain through a method grows nearly with its steps" do
    # Each step under a condition of its own, or one after the other, with a
    # call that does nothing before each.
    branches = fn n ->
      nodes = for i <- 1..n, node <- [%{"kind" => "decision"}, {:plain, i}, {:write, i}], do: node

      edges =
        for i <- 0..(n - 1),
            d = 3 * i + 1,
            e <- [{d, d + 1}, {d, d + 3}, {d + 1, d + 2}, {d + 2, d + 3}],
            do: e

      shop(nodes, [edge(0, 1) | for({a, b} <- edges, do: edge(a, b))])
    end

    line = fn n ->
      nodes = for i <- 1..n, node <- [{:plain, i}, {:write, i}], do: node
      shop(nodes, for(i <- 0..(2 * n), do: edge(i, i + 1)))
    end

    # A step after a check that throws, and one in a loop without an end.
    checks = fn n ->
      throw = %{"kind" => "throw"}
      decision = %{"kind" => "decision"}

      nodes =
        for i <- 1..n//2,
            node <- [decision, throw, {:write, i}, decision, {:write, i + 1}],
            do: node

      edges =
        for i <- 0..(div(n, 2) - 1),
            d = 5 * i + 1,
            {from, to, guard} <-
              [{d, d + 1, "true"}, {d, d + 2, "false"}, {d + 2, d + 3, nil}] ++
                [{d + 3, d + 4, "true"}, {d + 3, d + 5, "false"}, {d + 4, d + 4, nil}],
            do: if(guard, do: Map.put(edge(from, to), "guard", guard), else: edge(from, to))

      shop(nodes, [edge(0, 1) | edges])
    end

    for shape <- [branches, line, checks] do
      count = fn n -> calls(fn -> assert length(uses(shape.(n))) == n end) end
      assert count.(200) / count.(100) < 2.5
    end
  end

  test "the effects of a call grow with the methods it may run and what intercepts them" do
    modules = [Query, Aspects, Impact, Index, SdmapReach.Interceptions, SdmapSdk.Aspect.Index]

    # A call that may run any of n methods, each with an advice before it,
    # which itself has one.
    count = fn n ->
      [declared, audit, guard] = for n <- ~w(run audit guard), do: method(n)
      place = method("place", %{"control_flow" => %{"nodes" => [], "edges" => []}})
      log = contract("dataset", "sql", "log")
      runs = for i <- 1..n, do: method("run#{i}", %{"control_flow" => %{"nodes" => []}})

      links =
        [
          Link.new("calls", place.id, declared.id, %{"dispatch" => true}),
          Link.new("writes", audit.id, log.id),
          Aspect.intercepts(guard.id, audit.id, phase: "before")
        ] ++
          for(r <- runs, do: Link.new("implements", r.id, declared.id)) ++
          for(r <- runs, do: Aspect.intercepts(audit.id, r.id, phase: "before"))

      elements = [place, declared, audit, guard, log | runs]

      SdmapTest.CallCount.total(modules, fn ->
        {:ok, r} = Query.impact(elements, links, place.key, [])
        assert [%{possible: false}] = r.downstream
      end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  defp calls(run) do
    modules = [Abstract, Flow, Latest, Concurrent, Dominators, Order]
    SdmapTest.CallCount.total(modules, run)
  end
end
