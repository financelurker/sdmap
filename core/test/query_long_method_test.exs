# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.QueryLongMethodTest do
  # Counts the calls of the functions of the modules, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Abstract, Aspects, Impact, Index, Latest}
  alias SdmapReach.{Concurrent, Dominators, Flow, Order}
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

  test "a method that calls the same in both ways of its decisions is read nearly with its steps" do
    # Within one decision: if (a) { x1(); w1(); } else w1(); if (b) …
    count = fn n ->
      calls =
        for i <- 1..n,
            node <- [%{"kind" => "decision"}, {:plain, i}, {:write, i}, {:write, i}],
            do: node

      ways =
        for i <- 0..(n - 1),
            d = 4 * i + 2,
            way <- [
              {d, d + 1, "true"},
              {d, d + 3, "false"},
              {d + 1, d + 2},
              {d + 2, d + 4},
              {d + 3, d + 4}
            ],
            do: way

      edges =
        for way <- [{0, 1}, {1, 2, "true"}, {1, 4 * n + 2, "false"} | ways] do
          case way do
            {from, to, guard} -> Map.put(edge(from, to), "guard", guard)
            {from, to} -> edge(from, to)
          end
        end

      writes = shop([%{"kind" => "decision", "condition" => "open"} | calls], edges)

      calls(fn ->
        assert writes |> uses() |> Enum.map(& &1.condition) |> Enum.uniq() == [["if open"]]
      end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  # n loops, each with a check that leaves it, a write behind a decision and
  # a check that throws.
  defp loops(n) do
    nodes =
      Enum.flat_map(1..n, fn i ->
        decide = &%{"kind" => "decision", "condition" => "#{&1}#{i}"}

        [decide.("more"), decide.("left"), decide.("write"), {:write, i}, decide.("bad")] ++
          [%{"kind" => "throw"}]
      end)

    edges =
      Enum.flat_map(0..(n - 1), fn i ->
        [more, left, write, call, bad, throw] = for j <- 1..6, do: 6 * i + j
        next = 6 * i + 7

        yes_no = fn from, yes, no ->
          [Map.put(edge(from, yes), "guard", "true"), Map.put(edge(from, no), "guard", "false")]
        end

        yes_no.(more, left, next) ++
          yes_no.(left, next, write) ++
          yes_no.(write, call, bad) ++ [edge(call, bad)] ++ yes_no.(bad, throw, more)
      end)

    shop(nodes, [edge(0, 1) | edges])
  end

  test "a path through a method grows with its decisions and loops" do
    [one, two] =
      for n <- [60, 120] do
        {_place, elements, links} = loops(n)
        ask = fn -> Query.path(elements, links, "POST /orders", "t#{n}", []) end
        {:ok, %{paths: [%{items: [_ | _]}], least: nil}} = ask.()

        SdmapTest.CallCount.total(
          [Query, Impact, Index, Flow, Dominators, Enum, Map, MapSet],
          ask
        )
      end

    assert two / one < 2.5
  end

  test "when a method takes its steps grows with its decisions and loops" do
    [one, two] =
      for n <- [60, 120] do
        {_place, elements, links} = loops(n)
        ask = fn -> Query.chain(elements, links, "POST /orders", limit: 10_000) end
        {:ok, _, page} = ask.()
        assert Enum.count(page.items, &(&1.condition != nil and &1.repeated)) == n

        SdmapTest.CallCount.total(
          [Query, Query.Chain, Flow, Dominators, SdmapReach.Blocks, SdmapReach.MethodRun] ++
            [Enum, Map, MapSet],
          ask
        )
      end

    assert two / one < 2.5, "#{one} and #{two}"
  end

  test "a path that needs more links says how many" do
    {_place, elements, links} = shop([{:write, 1}], [edge(0, 1), edge(1, 2)])
    ask = &Query.path(elements, links, &1, &2, depth: 1)
    assert {:ok, %{paths: [], least: 3, reverse: false}} = ask.("POST /orders", "t1")
    assert {:ok, %{paths: [], least: nil}} = ask.("t1", "POST /orders")
  end

  # A request whose code, `size` methods one after the other, sends to `queues`
  # channels. The listener of each, whose link names its call, runs the same code.
  # Each method also calls one that does nothing; the last of them has a gap.
  defp queued(queues, size) do
    [methods, plain, listeners] =
      for {name, n} <- [m: size, plain: size - 1, on: queues],
          do: for(i <- 1..n, do: method("#{name}#{i}"))

    gap = method("gap", %{"diagnostics" => [%{"code" => "external_call"}]})
    channels = for i <- 1..queues, do: contract("channel", "queue", "q#{i}")
    start = contract("operation", "http", "POST /orders")
    [first | next] = methods

    link = fn type, froms, tos ->
      Enum.zip_with(froms, tos, &Link.new(type, &1.id, &2.id))
    end

    heard =
      for {l, c} <- Enum.zip(listeners, channels),
          do: Link.new("listens", l.id, c.id, %{"calls" => %{l.id => [first.id]}})

    links =
      link.("exposes", [first], [start]) ++
        link.("calls", methods, next) ++
        link.("calls", methods, plain ++ [gap]) ++
        link.("publishes", List.duplicate(List.last(methods), queues), channels) ++
        link.("calls", listeners, List.duplicate(first, queues)) ++ heard

    {[start, gap | methods] ++ plain ++ listeners ++ channels, links}
  end

  test "the effects of code behind many channels grow with the channels and with the code" do
    [one, channels, code] =
      for {queues, size} <- [{6, 60}, {12, 60}, {6, 120}] do
        {elements, links} = queued(queues, size)
        index = Index.new(elements, links)
        ask = fn -> Query.impact(index, [], "POST /orders", []) end
        {:ok, r} = ask.()

        assert length(r.downstream) == queues
        # Each of the listeners sends to all channels: that stands once.
        assert length(r.repeated) == queues
        assert length(r.same) == queues - 1
        assert [%{name: "gap"}] = r.gaps
        SdmapTest.CallCount.total([Impact, SdmapCore.Query.Ways], ask)
      end

    assert channels / one < 2.5
    assert code / one < 2.5
  end

  # What `Flow.decision/2` says of how a branch ends, with a search each.
  defp ends(kinds, edges, final, d, guard) do
    ways = Enum.map(edges, fn {f, t, _} -> {f, t} end)
    on = Enum.reject(ways, fn {f, _} -> elem(kinds, f) == "throw" end)

    [mine, others] =
      for same <- [true, false], do: for({^d, t, g} <- edges, g != nil, g == guard == same, do: t)

    reached = fn edges, from, avoid -> reached(edges, from -- [avoid, avoid], avoid, []) end
    seen = reached.(ways, mine, d)
    kinds = Enum.map(seen, &elem(kinds, &1))
    shared = Enum.filter(reached.(on, others, d) -- [final], &(&1 in seen))

    [again?, others_again?] = for from <- [mine, others], do: d in reached.(on, from, nil)

    case {"throw" in kinds and "return" not in kinds, again?, others_again?, shared} do
      {true, _, _, _} -> :throw
      {_, false, true, []} -> :return
      _ -> nil
    end
  end

  defp reached(_edges, [], _avoid, seen), do: Enum.uniq(seen)

  defp reached(edges, [x | rest], avoid, seen) do
    next = for {^x, t} <- edges, x not in seen, t != avoid, do: t
    reached(edges, next ++ rest, avoid, [x | seen])
  end

  property "how a branch ends is what a search from it finds" do
    kinds = StreamData.member_of(~w(decision decision call throw return))

    check all(
            inner <- StreamData.list_of(kinds, min_length: 2, max_length: 12),
            to <- StreamData.list_of(StreamData.integer(1..13), length: 24),
            max_runs: 300
          ) do
      final = length(inner) + 1
      kinds = List.to_tuple(["initial"] ++ inner ++ ["final"])

      # Each node leads back or on; every way on leads to the final node.
      edges =
        inner
        |> Enum.with_index(1)
        |> Enum.flat_map(fn
          {"decision", i} -> [{i, i + 1, "true"}, {i, min(Enum.at(to, i), final), "false"}]
          {"throw", i} -> if rem(Enum.at(to, i), 3) == 0, do: [{i, i + 1, nil}], else: []
          {"return", i} -> [{i, final, nil}]
          {"call", i} -> [{i, i + 1, nil}]
        end)

      edges = [{0, 1, nil} | edges]
      nodes = for i <- 0..final, do: %{"kind" => elem(kinds, i)}

      flow = %{
        "nodes" => nodes,
        "edges" => for({f, t, g} <- edges, do: %{"from" => f, "to" => t, "guard" => g})
      }

      read = Flow.analyze(flow)

      for {"decision", d} <- Enum.with_index(inner, 1),
          {guard, found} <- Flow.decision(read, d).ends,
          do: assert(found == ends(kinds, edges, final, d, guard))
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

  test "what runs later on a first way and at once on a second is followed twice at most" do
    count = fn n ->
      methods = for i <- 1..n, do: method("m#{i}")
      last = contract("dataset", "sql", "t")

      links =
        for [a, b] <- Enum.chunk_every(methods, 2, 1, :discard), do: Link.new("calls", a.id, b.id)

      # Starts the first method in a thread, then calls it.
      starts = %{"kind" => "call", "handed" => [hd(methods).key], "parallel" => true}
      call = %{"kind" => "call", "method" => hd(methods).key}
      nodes = [%{"kind" => "initial"}, starts, call, %{"kind" => "final"}]
      edges = for i <- 0..2, do: %{"from" => i, "to" => i + 1}
      start = method("start", %{"control_flow" => %{"nodes" => nodes, "edges" => edges}})
      first = Link.new("calls", start.id, hd(methods).id)
      links = [first, Link.new("writes", List.last(methods).id, last.id) | links]
      index = Index.new([start, last | methods], links)

      SdmapTest.CallCount.total([Impact, SdmapCore.Query.Ways], fn ->
        assert {:ok, %{downstream: [%{later: []}]}} = Query.impact(index, [], start.key, [])
      end)
    end

    assert count.(400) / count.(200) < 2.2
  end

  test "a chain over events to its end grows with their number" do
    count = fn n ->
      events = for i <- 1..n, do: contract("channel", "event", "e#{i}")
      methods = for i <- 0..n, do: method("m#{i}")

      sent = for {m, e} <- Enum.zip(methods, events), do: Link.new("publishes", m.id, e.id)
      heard = for {m, e} <- Enum.zip(tl(methods), events), do: Link.new("listens", m.id, e.id)
      index = Index.new(events ++ methods, sent ++ heard)
      opts = [depth: :all, limit: :all, abstract: fn _ -> nil end]
      modules = [Query, SdmapCore.Query.Steps, SdmapCore.Query.Ways, SdmapReach | modules()]

      SdmapTest.CallCount.total(modules, fn ->
        assert {:ok, _, %{total: total, items: steps}} =
                 Query.chain(index, [], hd(methods).key, opts)

        assert total == 2 * n and not Enum.any?(steps, & &1.cut)
      end)
    end

    assert count.(400) / count.(200) < 2.2
  end

  defp calls(run), do: SdmapTest.CallCount.total(modules(), run)
  defp modules, do: [Abstract, Flow, Latest, Concurrent, Dominators, Order]
end
