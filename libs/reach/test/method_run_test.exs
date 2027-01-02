# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.MethodRunTest do
  # Counts the calls of functions, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.{Blocks, Concurrent, MethodRun}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  defp call(key, line), do: %{"kind" => "call", "method" => key, "line" => line}
  defp edge(from, to), do: %{"from" => from, "to" => to}
  defp edge(from, to, guard), do: Map.put(edge(from, to), "guard", guard)

  # if (ok()) return a(); return b();
  defp returning do
    %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "ok()", "line" => 1},
        call("X#a()V", 2),
        %{"kind" => "return", "line" => 2},
        call("X#b()V", 3),
        %{"kind" => "return", "line" => 3},
        %{"kind" => "final"}
      ],
      "edges" =>
        [edge(0, 1), edge(1, 2, "true"), edge(1, 4, "false")] ++
          [edge(2, 3), edge(3, 6), edge(4, 5), edge(5, 6)],
      "regions" => [],
      "truncated" => false
    }
  end

  test "what the framework does after a method is behind it, or behind the returns it names" do
    method = Element.new("function", "app", "X#go()V", name: "go()")
    declared = put_in(method.attributes["access"], ["abstract"])
    read = MethodRun.read(put_in(method.attributes["control_flow"], returning()))
    use = fn type, attributes -> Link.new(type, method.id, "contract", attributes) end

    after_return = use.("publishes", %{"phase" => "after_returning"})
    assert MethodRun.use(read, after_return, method) == {[6], :always}
    assert MethodRun.use(MethodRun.read(method), after_return, method) == {[], :always}

    forward = use.("requests", %{"phase" => "after_returning", "lines" => [2]})
    assert MethodRun.use(read, forward, method) == {[3], ["if ok()"]}

    # The nodes of the method have no part in what follows an exception.
    dead = use.("publishes", %{"phase" => "after_throwing", "runs" => "possible"})
    assert MethodRun.use(read, dead, method) == {[], ["if it fails"]}

    # Nor are there conditions for a method that always fails.
    dead = use.("publishes", %{"phase" => "after_throwing"})
    assert MethodRun.use(read, dead, method) == {[], :always}

    # The calls of the method itself, and what belongs to it as a whole.
    assert MethodRun.use(read, use.("publishes", %{"lines" => [2]}), method) == {[2], ["if ok()"]}
    assert MethodRun.use(read, use.("publishes", %{}), method) == {[], nil}
    assert MethodRun.use(read, use.("writes", %{}), method) == {[], :always}
    assert MethodRun.use(read, use.("requests", %{}), declared) == {[], :always}
  end

  # A step that starts at its node; `beside?` if the method goes on beside it.
  defp step(node, name, beside? \\ false),
    do: {if(is_integer(node), do: node), beside?, {node, name, name}}

  defp method(flow),
    do: Element.new("function", "app", "X#go()V", attributes: %{"control_flow" => flow})

  defp arrange(method, steps),
    do: MethodRun.arrange(method, Concurrent.read(method.attributes["control_flow"]), steps)

  test "steps stand in the blocks of the code, and those without a place beside them" do
    method = method(returning())
    steps = [step(nil, :first), step(2, :a), step(4, :b), step(:again, :a), step(nil, :last)]

    assert [
             {:apart, [:first]},
             {:blocks, [{:choice, [{_, [{:node, 2}]}, {_, [{:node, 4}]}]}],
              %{2 => [:a], 4 => [:b]}},
             {:apart, [:last]}
           ] = arrange(method, steps)

    assert arrange(method, [step(nil, :a), step(:again, :b)]) == [{:row, [:a, :b]}]
    assert arrange(nil_flow(method), [step(2, :a), step(4, :b)]) == [{:jumps, [:a, :b]}]
  end

  defp nil_flow(method), do: put_in(method.attributes["control_flow"]["truncated"], true)

  test "a step that stands in a block is left out where the code never runs" do
    flow = returning()
    nodes = List.insert_at(flow["nodes"], -2, call("X#c()V", 9))
    method = method(%{flow | "nodes" => nodes, "edges" => to_end(flow["edges"])})

    parts = arrange(method, [step(2, :a), step(6, :a), step(6, :c)])
    assert [{:blocks, _, %{2 => [:a]}}, {:apart, [:c]}] = parts
  end

  # The same edges with one node more before the last, which nothing leads to.
  defp to_end(edges), do: for(e <- edges, do: if(e["to"] == 6, do: %{e | "to" => 7}, else: e))

  test "what runs beside the method is in blocks of its own" do
    method = method(returning())

    assert [{:parallel, [{:task, [{:blocks, _, %{2 => [:a]}}]}, {:rest, [{:blocks, _, at}]}]}] =
             arrange(method, [step(2, :a, true), step(4, :b)])

    assert at == %{4 => [:b]}
  end

  test "what a loop does is repeated" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "more()"},
        call("X#a()V", 1),
        call("X#b()V", 2),
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(2, 1),
        edge(1, 3, "false"),
        edge(3, 4)
      ]
    }

    assert MethodRun.repeated?(method(flow), [2])
    refute MethodRun.repeated?(method(flow), [3])
  end

  # N is the number of steps, each at a node of its own; one of them runs beside the others.
  test "the work to arrange steps grows with them" do
    count = fn n ->
      nodes = [%{"kind" => "initial"}] ++ for(i <- 1..n, do: call("X#a()V", i))
      edges = for i <- 0..n, do: edge(i, i + 1)
      method = method(%{"nodes" => nodes ++ [%{"kind" => "final"}], "edges" => edges})
      steps = for i <- 1..n, do: step(i, i, i == 1)
      CallCount.total([Blocks, Concurrent, MethodRun], fn -> arrange(method, steps) end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  # N is the number of steps, half of them tasks that run beside the others.
  test "the work to arrange many tasks of one method grows with them" do
    count = fn n ->
      nodes =
        for i <- 1..n,
            do:
              "X#a()V"
              |> call(i)
              |> Map.merge(if rem(i, 2) == 1, do: %{"parallel" => true}, else: %{})

      edges = for i <- 0..n, do: edge(i, i + 1)
      nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
      method = method(%{"nodes" => nodes, "edges" => edges})
      steps = for i <- 1..n, do: step(i, i, rem(i, 2) == 1)
      CallCount.total([Blocks, Concurrent, MethodRun], fn -> arrange(method, steps) end)
    end

    assert count.(400) < 2.5 * count.(200)
  end
end
