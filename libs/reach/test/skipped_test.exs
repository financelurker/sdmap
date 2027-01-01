# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.SkippedTest do
  # Counts calls of the modules.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.{Dominators, Skipped}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  defp flow(kinds, edges, regions) do
    %{
      "nodes" => for(kind <- kinds, do: %{"kind" => kind}),
      "edges" => for({from, to} <- edges, do: %{"from" => from, "to" => to}),
      "regions" =>
        for({at, h, e} <- regions, do: %{"nodes" => at, "handler" => h, "exception" => e})
    }
  end

  defp read(flow, checks? \\ true), do: Skipped.read(flow, on(flow), checks?)

  # The edges on which the flow goes on.
  defp on(%{"nodes" => nodes, "edges" => edges}) do
    for %{"from" => from, "to" => to} <- edges,
        Enum.at(nodes, from)["kind"] != "throw",
        do: {from, to}
  end

  # try { 1 check(); 2 save(); } catch (E) { 3 log(); } 4
  @kinds ~w(initial call call call merge final)
  @edges [{0, 1}, {1, 2}, {2, 4}, {3, 4}, {4, 5}]

  test "a call before the node in the same range may throw" do
    read = read(flow(@kinds, @edges, [{[1, 2], 3, "E"}]))
    assert Skipped.of(read, 2, [2]) == [{1, 3, "E"}]
    # Its own exception does not count, nor one that the way comes back from.
    for node <- [1, 3, 4], do: assert(Skipped.of(read, node, [node]) == [])
  end

  test "a call that throws nothing skips nothing, unless other code goes round it" do
    flow = flow(@kinds, @edges, [{[1, 2], 3, "E"}])
    call = %{"kind" => "call", "method" => "A#next()", "throws" => false}
    flow = put_in(flow["nodes"], List.replace_at(flow["nodes"], 1, call))
    assert Skipped.of(read(flow), 2, [2]) == []

    method = &Element.new("function", "s", &1, attributes: &2)
    caller = method.("A#run()", %{"control_flow" => flow})

    [next, above, sub] =
      for key <- ["A#next()", "Port#next()", "Sub#next()"], do: method.(key, %{})

    commit = Element.new("component", "s", "aspect", attributes: %{"aspect" => %{}})
    elements = [caller, next, above, sub, commit]
    by_id = Map.new(elements, &{&1.id, &1})
    settled = &Skipped.settled(elements, &1, by_id)
    intercepts = &Link.new("intercepts", commit.id, &1, &2)

    assert settled.([]) == %{}
    assert settled.([intercepts.(above.id, %{})]) == %{}

    for links <- [
          [intercepts.(next.id, %{})],
          [intercepts.(sub.id, %{}), Link.new("implements", sub.id, next.id)],
          [intercepts.(caller.id, %{"scope" => %{"nodes" => [1]}})]
        ] do
      assert %{attributes: %{"control_flow" => flow}} = settled.(links)[caller.id]
      assert Skipped.of(read(flow), 2, [2]) == [{1, 3, "E"}]
    end
  end

  test "what the handler does as well is not skipped" do
    read = read(flow(@kinds, @edges, [{[1, 2], 3, nil}]))
    assert Skipped.of(read, 2, [2, 3]) == []
  end

  test "a handler that throws again skips nothing" do
    edges = [{0, 1}, {1, 2}, {2, 4}, {4, 5}]
    read = read(flow(~w(initial call call throw merge final), edges, [{[1, 2], 3, "E"}]))
    assert Skipped.of(read, 2, [2]) == []
  end

  test "a throw counts from the decision before it" do
    # try { 1 if (closed) 2 throw …; 3 save(); } catch (E) { 4 log(); }
    kinds = ~w(initial decision throw call call final)
    edges = [{0, 1}, {1, 2}, {1, 3}, {2, 4}, {3, 5}, {4, 5}]
    flow = flow(kinds, edges, [{[1, 2, 3], 4, "E"}])
    assert Skipped.of(read(flow), 3, [3]) == [{1, 4, "E"}]
    assert Skipped.of(read(flow, false), 3, [3]) == []
  end

  test "of many exceptions, the later ones are not told apart" do
    regions = for i <- 1..12, do: {[1, 2], 3, "E#{i + 10}"}
    skips = Skipped.of(read(flow(@kinds, @edges, regions)), 2, [2])
    assert length(skips) == 9
    assert List.last(skips) == {1, :more, "…"}
  end

  defp graph do
    gen all(
          size <- integer(2..9),
          kinds <- list_of(member_of(~w(call call decision throw merge)), length: size),
          jumps <- list_of({integer(1..3), integer(0..11), integer(1..10)}, length: size),
          regions <-
            list_of(
              {list_of(integer(1..size), min_length: 1, max_length: 5), integer(1..size),
               member_of(~w(E F))},
              max_length: 3
            )
        ) do
      final = size + 1
      caught = for {at, h, _} <- regions, i <- at, do: {i, h}

      edges =
        for {i, kind, {near, any, back}} <- Enum.zip([1..size, kinds, jumps]),
            to <-
              to(
                kind,
                i,
                min(i + near, final),
                if(any == 0, do: min(back, final), else: min(i + any, final)),
                caught
              ),
            uniq: true,
            do: {i, to}

      flow(["initial"] ++ kinds ++ ["final"], [{0, 1} | edges], regions)
    end
  end

  defp to("decision", _i, near, far, _caught), do: [near, far]
  defp to("throw", i, _near, _far, caught), do: for({^i, h} <- caught, do: h) |> Enum.take(1)
  defp to(_kind, _i, near, _far, _caught), do: [near]

  # What `next` leads to from `from`, past nodes for which `on?` holds.
  defp reach(next, from, on? \\ fn _ -> true end), do: go(next, Enum.filter(from, on?), on?, [])
  defp go(_next, [], _on?, seen), do: seen

  defp go(next, [x | rest], on?, seen) do
    if x in seen,
      do: go(next, rest, on?, seen),
      else: go(next, Enum.filter(next[x] || [], on?) ++ rest, on?, [x | seen])
  end

  defp next(edges), do: Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))

  # The exceptions by trying all ways.
  defp slow(%{"nodes" => nodes, "edges" => all, "regions" => regions} = flow, t) do
    final = length(nodes) - 1
    on = on(flow)
    kind = fn i -> Enum.at(nodes, i)["kind"] end
    throws = for %{"from" => i, "to" => h} <- all, kind.(i) == "throw", do: {i, h}

    calls =
      for %{"nodes" => at, "handler" => h} <- regions, i <- at, kind.(i) == "call", do: {i, h}

    caught = throws ++ calls
    ways = next(on ++ throws)
    passes? = fn i, h -> i == h or final not in reach(ways, [h], &(&1 != i)) end
    all = next(on ++ caught)
    dominators = Dominators.tree(all, 0)

    for %{"nodes" => at, "handler" => h, "exception" => e} <- regions,
        final in reach(ways, [h]),
        i <- at,
        {i, h} in caught,
        i in reach(all, [0]),
        # The node has not run before.
        t != i and i in reach(all, [0], &(&1 != t)),
        from = leaves(dominators, next(on), final, i),
        starts = Enum.reject(next(on)[from] || [], &passes?.(&1, h)),
        t in reach(all, starts, &(not passes?.(&1, h))),
        uniq: true,
        do: {h, e}
  end

  defp leaves(_dominators, _on, _final, nil), do: nil

  defp leaves(dominators, on, final, i),
    do:
      if(final in reach(on, [i]),
        do: i,
        else: leaves(dominators, on, final, Dominators.parent(dominators, i))
      )

  property "the skips are those that trying all ways gives" do
    check all(flow <- graph(), max_runs: 1500) do
      read = read(flow)

      for t <- 1..(length(flow["nodes"]) - 1) do
        found = for {_, h, e} <- Skipped.of(read, t, []), do: {h, e}

        assert Enum.sort(found) == Enum.sort(slow(flow, t)),
               "node #{t}: #{inspect(found)} #{inspect(slow(flow, t))}"
      end
    end
  end

  property "the skips do not depend on the order of the edges and regions" do
    check all(flow <- graph(), seed <- integer()) do
      :rand.seed(:exsss, seed)

      other = %{
        flow
        | "edges" => Enum.shuffle(flow["edges"]),
          "regions" => Enum.shuffle(flow["regions"])
      }

      for t <- 0..(length(flow["nodes"]) - 1),
          do: assert(Skipped.of(read(flow), t, []) == Skipped.of(read(other), t, []))
    end
  end

  # n times one behind the other: try { check(); save(); } catch (E) { return; }
  defp long(n) do
    kinds = ["initial"] ++ List.duplicate(~w(call call return), n) ++ ["final"]

    edges =
      for i <- 0..(n - 1),
          at = 3 * i + 1,
          edge <- [{at, at + 1}, {at + 1, at + 3}, {at + 2, 3 * n + 1}],
          do: edge

    flow(
      List.flatten(kinds),
      [{0, 1} | edges],
      for(i <- 0..(n - 1), at = 3 * i + 1, do: {[at, at + 1], at + 2, "E#{rem(i, 20)}"})
    )
  end

  test "the work grows with the size of the method" do
    count = fn n ->
      flow = long(n)
      CallCount.total([Skipped, Dominators], fn -> read(flow) end)
    end

    assert count.(400) < 2.5 * count.(200)
  end

  # n methods that each call the one before, in n classes one above the other; all are
  # intercepted.
  test "what may throw after all is found with work that grows with the methods" do
    count = fn n ->
      methods =
        for i <- 1..n do
          nodes = [%{"kind" => "call", "method" => "C#{i - 1}#m()", "throws" => false}]
          attributes = %{"control_flow" => %{"nodes" => nodes, "edges" => []}}
          Element.new("function", "s", "C#{i}#m()", attributes: attributes)
        end

      links =
        for(
          [a, b] <- Enum.chunk_every(methods, 2, 1, :discard),
          do: Link.new("implements", b.id, a.id)
        ) ++
          for(m <- methods, do: Link.new("intercepts", hd(methods).id, m.id))

      by_id = Map.new(methods, &{&1.id, &1})

      {settled, counts} =
        CallCount.by_function([Skipped], fn -> Skipped.settled(methods, links, by_id) end)

      assert map_size(settled) == n - 1
      counts |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    end

    assert count.(400) < 2.5 * count.(200)
  end
end
