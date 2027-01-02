# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.SequenceParallelTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.Sequence

  defp call(name, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => "p.R##{name}()V"}, more)

  defp lambda(name), do: call(name, %{"lambda" => true})

  defp starts(i, more \\ %{}),
    do: call("pool", Map.merge(%{"from" => [%{"node" => i}], "parallel" => true}, more))

  defp waits(on), do: call("wait", %{"waits_for" => on})

  # The messages and notes of a method with `nodes`, which calls the
  # methods `a`, `b`, `c` and `d` of another class.
  defp drawn(nodes, more \\ {[], []}, edges \\ []) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    line = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
    flow = %{"nodes" => nodes, "edges" => line ++ edges}
    [s, r] = for n <- ~w(S R), do: Element.new("unit", "app", "p." <> n, name: n)

    place =
      Element.new("function", "app", "p.S#place()V",
        name: "place()",
        parent: s.id,
        attributes: %{"control_flow" => flow}
      )

    methods =
      for n <- ~w(a b c d),
          do: Element.new("function", "app", "p.R##{n}()V", name: n <> "()", parent: r.id)

    called = Enum.map(nodes, & &1["method"])
    {elements, links} = more

    links =
      for({m, i} <- Enum.with_index(methods), m.key in called, do: {m, i})
      |> Enum.map(fn {m, i} -> Link.new("calls", place.id, m.id, %{"order" => i}) end)
      |> Kernel.++(links)

    post = Element.new("operation", "app", "http - POST /x", name: "POST /x")
    links = [Link.new("exposes", place.id, post.id) | links]
    [d] = SdmapUml.sequences([post, s, r, place] ++ methods ++ elements, links, 2)

    d.text
    |> String.split("\n", trim: true)
    |> Enum.drop_while(&(not (&1 =~ "place")))
    |> tl()
    |> Enum.map(&(&1 |> String.trim() |> String.replace("#40;#41;", "")))
  end

  test "a task beside what the method does meanwhile, up to where it waits" do
    assert drawn([lambda("a"), starts(1), call("b"), waits([2]), call("c")]) == [
             "par in parallel",
             "p1-)p2: a",
             "and meanwhile",
             "p1->>p2: b",
             "end",
             "Note over p1: waits for a",
             "p1->>p2: c"
           ]
  end

  test "a part for each task, and none for the method if it does nothing meanwhile" do
    assert drawn([lambda("a"), starts(1), lambda("b"), starts(3), waits([2, 4]), call("c")]) == [
             "par in parallel",
             "p1-)p2: a",
             "and in parallel",
             "p1-)p2: b",
             "end",
             "Note over p1: waits for a, b",
             "p1->>p2: c"
           ]
  end

  test "what the method never waits for runs beside the rest of it" do
    assert drawn([call("a"), lambda("b"), starts(2), call("c"), call("d")]) == [
             "p1->>p2: a",
             "par in parallel",
             "p1-)p2: b",
             "and meanwhile",
             "p1->>p2: c",
             "p1->>p2: d",
             "end"
           ]
  end

  test "one task with nothing beside it is only an open arrow" do
    assert drawn([call("a"), lambda("b"), starts(2)]) == ["p1->>p2: a", "p1-)p2: b"]
  end

  test "a request without waiting for the answer is an open arrow, beside the rest" do
    ask = Element.new("operation", "app", "grpc - S/Ask", name: "S/Ask")
    place = Element.new("function", "app", "p.S#place()V")
    link = &Link.new("requests", place.id, ask.id, Map.put(&1, "nodes", [1]))

    assert drawn([call("stub"), call("a")], {[ask], [link.(%{})]}) ==
             ["p1->>p2: S/Ask", "Note right of p2: no provider in the map", "p1->>p3: a"]

    assert drawn(
             [call("stub"), call("a"), waits([1]), call("b")],
             {[ask], [link.(%{"synchronous" => false})]}
           ) == [
             "par in parallel",
             "p1-)p2: S/Ask",
             "Note right of p2: no provider in the map",
             "and meanwhile",
             "p1->>p3: a",
             "end",
             "Note over p1: waits for S/Ask",
             "p1->>p3: b"
           ]
  end

  test "a loop starts several at once" do
    back = [%{"from" => 2, "to" => 1, "guard" => "true"}]

    assert drawn([lambda("a"), starts(1), waits([2]), call("b")], {[], []}, back) == [
             "par in parallel, several at once",
             "loop at least once, while a condition holds",
             "p1-)p2: a",
             "end",
             "end",
             "Note over p1: waits for a",
             "p1->>p2: b"
           ]
  end

  test "a call that a framework runs asynchronously is a task" do
    async =
      Element.new("component", "app", "aspect async",
        name: "Asynchronous execution",
        attributes: %{"aspect" => %{"concerns" => ["async"], "kind" => "framework"}}
      )

    a = Element.new("function", "app", "p.R#a()V", name: "a()")
    intercepts = Link.new("intercepts", async.id, a.id, %{"phase" => "around"})
    lines = drawn([call("a"), call("b")], {[async], [intercepts]})

    assert ["par in parallel" | _] = lines
    assert "p1-)p2: a" in lines
    assert ["and meanwhile", "p1->>p2: b", "end"] = Enum.take(lines, -3)
  end

  test "a note names the first few" do
    assert Sequence.note(:waits, ~w(a b c)) == "waits for a, b, c"
    assert Sequence.note(:starts, ~w(a b a c d)) == "starts a, b, c, …"
  end
end
