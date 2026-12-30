# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.SurelyTest do
  # Counts the calls of functions, so nothing else may run beside it.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.Surely
  alias SdmapSdk.{Element, Link}

  # A flow whose nodes are written as kinds, and calls as the key of their method.
  defp flow(nodes, edges, regions \\ []) do
    nodes =
      for node <- nodes do
        if node in ~w(initial decision throw return final),
          do: %{"kind" => node},
          else: %{"kind" => "call", "method" => node}
      end

    edges = for {from, to} <- edges, do: %{"from" => from, "to" => to}
    %{"nodes" => nodes, "edges" => edges, "regions" => regions, "truncated" => false}
  end

  defp always(flow, nodes), do: flow |> Surely.read() |> Surely.always?(nodes)

  test "a node runs always, in a branch or in a loop only under a condition" do
    flow =
      flow(
        ~w(initial a decision b decision c d final),
        [{0, 1}, {1, 2}, {2, 3}, {2, 4}, {3, 4}, {4, 5}, {5, 4}, {4, 6}, {6, 7}]
      )

    assert for(i <- [1, 3, 5, 6], do: always(flow, [i])) == [true, false, false, true]
    assert always(flow, []) == nil
    assert always(flow, [9]) == nil
    assert always(Map.put(flow, "truncated", true), [1]) == nil
    assert Surely.read(nil) == nil
  end

  test "calls in both branches run always together, not those in one of them" do
    # if (a) { if (b) x(); else y(); } else x();
    edges = [{0, 1}, {1, 2}, {2, 3}, {2, 4}, {1, 5}, {3, 6}, {4, 6}, {5, 6}]
    flow = flow(~w(initial decision decision x y x final), edges)

    assert always(flow, [3, 4, 5])
    refute always(flow, [3, 5])
    refute always(flow, [3, 4])
  end

  test "a check that only throws is no condition, a caught exception is one" do
    edges = [{0, 1}, {1, 2}, {1, 3}, {3, 4}]
    assert always(flow(~w(initial decision throw save final), edges), [3])

    # try { check(); save(); } catch (E e) { log(); }
    flow = flow(~w(initial check save log final), [{0, 1}, {1, 2}, {2, 4}, {3, 4}])
    assert always(flow, [2])
    region = [%{"nodes" => [1, 2], "handler" => 3, "exception" => "E"}]
    flow = %{flow | "regions" => region}
    assert for(i <- 1..3, do: always(flow, [i])) == [true, false, false]
  end

  test "a method that never ends normally has the ways to its exceptions, a loop without an end its round" do
    assert always(flow(~w(initial log throw final), [{0, 1}, {1, 2}]), [1])

    flow =
      flow(~w(initial a decision b c final), [{0, 1}, {1, 2}, {2, 3}, {2, 4}, {3, 4}, {4, 1}])

    assert for(i <- [1, 3, 4], do: always(flow, [i])) == [true, false, true]
  end

  test "links under a condition: calls, uses at their nodes and code at a step" do
    edges = [{0, 1}, {1, 2}, {1, 3}, {2, 3}, {3, 4}]
    flow = flow(~w(initial decision x y final), edges)
    method = fn key, more -> Element.new("function", "s", key, [name: key] ++ more) end
    run = method.("run", attributes: %{"control_flow" => flow})
    [x, y, audit] = for key <- ~w(x y audit), do: method.(key, [])

    links = [
      Link.new("calls", run.id, x.id),
      Link.new("calls", run.id, y.id),
      Link.new("writes", run.id, "t", %{"nodes" => [2]}),
      Link.new("reads", run.id, "t", %{"nodes" => [2, 3]}),
      Link.new("publishes", run.id, "c"),
      Link.new("intercepts", audit.id, run.id, %{"scope" => %{"nodes" => [2]}})
    ]

    conditional = Surely.conditional_links([run, x, y, audit], links)

    assert for(l <- links, Surely.conditional?(conditional, l), do: {l.type, l.to}) ==
             [{"calls", x.id}, {"writes", "t"}, {"intercepts", run.id}]
  end

  property "nodes run always if no way through the flow leads past them" do
    edge = tuple({integer(0..7), integer(1..8)})
    lists = list_of(list_of(integer(0..7), min_length: 1, max_length: 3), length: 6)

    check all(more <- list_of(edge, max_length: 14), lists <- lists, max_runs: 300) do
      # Also a straight way, so that there is an end.
      edges = Enum.uniq(for(i <- 0..7, do: {i, i + 1}) ++ more)
      nodes = ["initial" | for(i <- 1..7, do: "m#{i}")] ++ ["final"]
      read = nodes |> flow(edges) |> Surely.read()

      for list <- lists do
        assert Surely.always?(read, list) == not past?([0], edges, list, [])
      end

      asked = Enum.with_index(lists, &{&2, &1})
      expected = for {i, list} <- asked, not Surely.always?(read, list), do: i
      assert Surely.conditional(read, asked) == expected
    end
  end

  defp past?([], _edges, _avoid, _seen), do: false
  defp past?([8 | _], _edges, _avoid, _seen), do: true

  defp past?([x | rest], edges, avoid, seen) do
    if x in avoid or x in seen,
      do: past?(rest, edges, avoid, seen),
      else: past?(for({^x, to} <- edges, do: to) ++ rest, edges, avoid, [x | seen])
  end

  test "the work grows with the flow, also where both branches make many calls" do
    count = fn n ->
      calls = for i <- 1..n, do: "m#{i}"
      nodes = ["initial", "decision"] ++ calls ++ calls ++ ["final"]
      last = 2 * n + 2
      straight = for i <- 2..(2 * n), i != n + 1, do: {i, i + 1}
      edges = [{0, 1}, {1, 2}, {1, n + 2}, {n + 1, last}, {last - 1, last} | straight]
      flow = flow(nodes, edges)
      method = Element.new("function", "s", "run", attributes: %{"control_flow" => flow})
      called = for key <- calls, do: Element.new("function", "s", key)
      links = for c <- called, do: Link.new("calls", method.id, c.id)
      assert Surely.conditional_links([method | called], links) == %{}

      SdmapTest.CallCount.total([Surely, SdmapReach.Order], fn ->
        Surely.conditional_links([method | called], links)
      end)
    end

    [once, twice] = for n <- [200, 400], do: count.(n)
    assert twice < 2.2 * once
  end
end
