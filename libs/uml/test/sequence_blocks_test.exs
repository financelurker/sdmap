# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.SequenceBlocksTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.{Element, Link}

  defp call(name, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => "p.R##{name}()"}, more)

  defp decision(text), do: %{"kind" => "decision", "condition" => text}

  defp edge({from, to}), do: %{"from" => from, "to" => to}
  defp edge({from, to, guard}), do: %{"from" => from, "to" => to, "guard" => guard}

  defp flow(nodes, edges, more \\ %{}) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    Map.merge(%{"nodes" => nodes, "edges" => Enum.map(edges, &edge/1)}, more)
  end

  # The diagram of `S.go()` with a control flow. `calls` has what other
  # methods of the class `R` call, by name.
  defp text(flow, calls \\ %{}, more \\ {[], []}) do
    [s, r] = for n <- ~w(S R), do: Element.new("unit", "app", "p." <> n, name: n)
    attributes = %{"control_flow" => flow}
    go = Element.new("function", "app", "p.S#go()", name: "go()", parent: s.id)
    go = %{go | attributes: attributes}

    names =
      for(%{"method" => "p.R#" <> name} <- flow["nodes"], do: String.trim(name, "()")) ++
        Enum.flat_map(calls, fn {from, to} -> [from | to] end)

    methods =
      for n <- Enum.uniq(names),
          into: %{},
          do: {n, Element.new("function", "app", "p.R##{n}()", name: n <> "()", parent: r.id)}

    called = for %{"method" => "p.R#" <> name} <- flow["nodes"], do: String.trim(name, "()")

    links =
      for(
        {n, i} <- called |> Enum.uniq() |> Enum.with_index(),
        do: Link.new("calls", go.id, methods[n].id, %{"order" => i})
      ) ++
        for {from, to} <- calls,
            {n, i} <- Enum.with_index(to),
            do: Link.new("calls", methods[from].id, methods[n].id, %{"order" => i})

    post = Element.new("operation", "app", "http - POST /x", name: "POST /x")
    {elements, uses} = more

    uses =
      for {contract, lines} <- uses,
          do: Link.new("requests", go.id, contract, %{"lines" => lines})

    links = [Link.new("exposes", go.id, post.id) | links ++ uses]
    [d] = SdmapUml.sequences([post, s, r, go] ++ Map.values(methods) ++ elements, links, 3)
    d.text
  end

  defp lines(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.drop_while(&(not (&1 =~ "->>")))
    |> tl()
    |> Enum.map(&(&1 |> String.trim() |> String.replace("#40;#41;", "")))
  end

  test "calls stand in the branches and loops that make them" do
    nodes = [decision("a"), call("x"), decision("more"), call("y"), call("z")]

    edges = [
      {0, 1},
      {1, 2, "true"},
      {1, 3, "false"},
      {2, 3},
      {3, 4, "true"},
      {4, 3},
      {3, 5, "false"},
      {5, 6}
    ]

    assert lines(text(flow(nodes, edges))) == [
             "opt if a",
             "p1->>p2: x",
             "end",
             "loop while more",
             "p1->>p2: y",
             "end",
             "p1->>p2: z"
           ]
  end

  test "what runs for an exception is an option, and a use stands where its line is" do
    pay = Element.new("operation", "app", "http - POST /pay", name: "POST /pay")
    thrown = %{"kind" => "throw"}

    nodes = [
      call("x", %{"line" => 3}),
      decision("ok"),
      call("send", %{"line" => 5}),
      thrown,
      call("y", %{"line" => 8}),
      call("z", %{"line" => 10})
    ]

    edges = [{0, 1}, {1, 2}, {2, 3, "true"}, {2, 4, "false"}, {3, 6}, {4, 5}, {5, 6}, {6, 7}]
    regions = [%{"exception" => "p.E", "handler" => 5, "nodes" => [1, 2, 3, 4]}]
    flow = flow(nodes, edges, %{"regions" => regions})

    assert lines(text(flow, %{}, {[pay], [{pay.id, [5]}]})) == [
             "critical until an exception",
             "p1->>p2: x",
             "opt if ok",
             "p1->>p2: send",
             "p1->>p3: POST /pay",
             "Note right of p3: no provider in the map",
             "end",
             "option if p.E is thrown",
             "p1->>p2: y",
             "end",
             "p1->>p2: z"
           ]
  end

  test "a call made again is drawn again, but what a long one does only once" do
    nodes = [call("x"), call("y"), call("x"), call("y")]
    edges = for i <- 0..4, do: {i, i + 1}
    calls = %{"x" => ["a"], "y" => ["a", "b", "c"]}

    assert lines(text(flow(nodes, edges), calls)) ==
             ["p1->>p2: x", "p2->>p2: a", "p1->>p2: y"] ++
               ["p2->>p2: a", "p2->>p2: b", "p2->>p2: c"] ++
               ["p1->>p2: x", "p2->>p2: a", "p1->>p2: y", "Note right of p2: as above"]
  end

  test "says where the code never runs, and where it does not come in blocks" do
    assert lines(text(flow([call("x"), call("y")], [{0, 1}, {1, 3}]))) ==
             ["p1->>p2: x", "opt condition unknown", "p1->>p2: y", "end"]

    # Two ways into one loop.
    nodes = [decision("a"), call("x"), decision("b"), call("y")]

    edges = [
      {0, 1},
      {1, 2, "true"},
      {1, 3, "false"},
      {2, 3},
      {3, 2, "true"},
      {3, 4, "false"},
      {4, 5}
    ]

    assert lines(text(flow(nodes, edges))) == [
             "Note over p1: in the order of the code, without its branches",
             "p1->>p2: x",
             "p1->>p2: y"
           ]
  end

  test "is no longer than what Mermaid draws, with every call if that is possible" do
    long = &"#{String.duplicate("long", 8)}#{&1}"

    straight = fn n ->
      flow(for(i <- 1..n, do: call(long.(i))), for(i <- 0..n, do: {i, i + 1}))
    end

    text = text(straight.(450))
    assert byte_size(text) <= 50_000
    refute text =~ "more calls not shown"

    nodes =
      for i <- 1..400, node <- [decision(String.duplicate("c", 120)), call(long.(i))], do: node

    edges =
      [{0, 1}] ++
        for i <- 1..400,
            at = 2 * i - 1,
            e <- [{at, at + 1, "true"}, {at, at + 2, "false"}, {at + 1, at + 2}],
            do: e

    text = text(flow(nodes, edges))
    assert byte_size(text) in 30_000..50_000
    assert text =~ "more calls not shown"
  end

  test "the work grows with the code" do
    count = fn n ->
      nodes = for i <- 1..n, node <- [decision("c#{i}"), call("m#{rem(i, 7)}")], do: node

      edges =
        [{0, 1}] ++
          for i <- 1..n,
              at = 2 * i - 1,
              e <- [{at, at + 1, "true"}, {at, at + 2, "false"}, {at + 1, at + 2}],
              do: e

      flow = flow(nodes, edges)

      SdmapTest.CallCount.total([SdmapUml.Sequence, SdmapUml.Frames], fn -> text(flow) end)
    end

    assert count.(200) < 2.5 * count.(100)
  end
end
