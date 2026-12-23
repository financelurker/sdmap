# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.StepsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Steps

  @check "java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;"
  @iterator "java.util.List#iterator()Ljava/util/Iterator;"
  @has_next "java.util.Iterator#hasNext()Z"
  @next "java.util.Iterator#next()Ljava/lang/Object;"

  defp call(key, more \\ %{}), do: Map.merge(%{"kind" => "call", "method" => key}, more)
  defp ref(key, more), do: call(key, Map.put(more, "lambda", true))
  defp head, do: %{"kind" => "decision", "for_each" => %{}}

  defp flow(nodes, edges),
    do: %{"nodes" => nodes, "edges" => for({f, t} <- edges, do: %{"from" => f, "to" => t})}

  defp straight(nodes), do: flow(nodes, for(i <- 0..(length(nodes) - 2)//1, do: {i, i + 1}))

  test "a loop over elements has the calls that walk them, past reads of fields" do
    nodes = [
      %{"kind" => "initial"},
      call(@iterator),
      %{"kind" => "merge"},
      call(@has_next),
      head(),
      %{"kind" => "read", "class" => "S", "field" => "repo"},
      call(@next),
      call("R#save()V"),
      %{"kind" => "return"},
      %{"kind" => "final"}
    ]

    edges = [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}, {4, 8}, {5, 6}, {6, 7}, {7, 2}, {8, 9}]

    assert Steps.of(flow(nodes, edges)) == [
             %{"layer" => "java", "kind" => "iteration", "head" => 4, "nodes" => [1, 2, 3, 4, 6]}
           ]
  end

  test "a loop over an array has its head and merge only, and an endless test is no loop" do
    nodes = [%{"kind" => "initial"}, %{"kind" => "merge"}, head(), call("R#save()V")]

    assert Steps.of(flow(nodes, [{0, 1}, {1, 2}, {2, 3}, {3, 1}])) == [
             %{"layer" => "java", "kind" => "iteration", "head" => 2, "nodes" => [1, 2]}
           ]

    while = [%{"kind" => "initial"}, call(@has_next), %{"kind" => "decision"}, call(@next)]
    assert Steps.of(straight(while)) == []
  end

  test "the null check of javac before a bound method reference is mechanics, others are not" do
    on = %{"parameter" => 0}
    checked = call(@check, %{"from" => [on]})
    mechanics = %{"layer" => "java", "kind" => "mechanics", "nodes" => [0]}

    assert Steps.of(straight([checked, ref("R#save()V", %{"on" => on})])) == [mechanics]
    # Neither value is known.
    assert Steps.of(straight([call(@check), ref("R#save()V", %{})])) == [mechanics]

    # Written in the source: another object, a lambda, another call.
    assert Steps.of(straight([checked, ref("R#save()V", %{"on" => %{"parameter" => 1}})])) == []
    assert Steps.of(straight([checked, ref("S#lambda$m$0()V", %{"on" => on})])) == []
    assert Steps.of(straight([checked, call("R#save()V", %{"on" => on})])) == []
  end

  test "reads that lead back to themselves end the search for next()" do
    read = %{"kind" => "read", "class" => "S", "field" => "repo"}
    nodes = [%{"kind" => "merge"}, head(), read, read]

    assert Steps.of(flow(nodes, [{0, 1}, {1, 2}, {2, 3}, {3, 2}])) == [
             %{"layer" => "java", "kind" => "iteration", "head" => 1, "nodes" => [0, 1]}
           ]
  end

  test "a method without code has no steps" do
    assert Steps.of(nil) == []
  end

  property "steps are sorted and share no node, whatever the flow" do
    node =
      member_of([
        head(),
        %{"kind" => "merge"},
        call(@iterator),
        call(@has_next),
        call(@next),
        call(@check),
        ref("R#save()V", %{}),
        %{"kind" => "read"}
      ])

    check all(
            nodes <- list_of(node, min_length: 1, max_length: 12),
            last = length(nodes) - 1,
            edges <- list_of({integer(0..last), integer(0..last)}, max_length: 24)
          ) do
      steps = Steps.of(flow(nodes, edges))
      all = Enum.flat_map(steps, & &1["nodes"])

      assert all == Enum.uniq(all)
      assert steps == Enum.sort_by(steps, & &1["nodes"])
      assert Enum.all?(steps, &(&1["head"] == nil or &1["head"] in &1["nodes"]))
    end
  end
end
