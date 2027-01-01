# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.EachElementTest do
  # Counts the calls of functions, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.{Blocks, EachElement}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  doctest EachElement

  # A method with a chain over `elements` that gives each of `operators` a lambda of its
  # own: these are the nodes 1, 3, 5, …
  defp method(elements, operators, more \\ %{}) do
    count = length(operators)

    nodes =
      for i <- 1..count,
          node <- [
            Map.merge(%{"lambda" => true, "method" => "o.C##{i}()V"}, more[i] || %{}),
            %{"method" => "stream"}
          ],
          do: Map.put(node, "kind", "call")

    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    chain = %{
      "kind" => "chain",
      "nodes" => Enum.to_list(1..(2 * count)),
      "elements" => elements,
      "type" => "o.Order",
      "later" => more[:later] == true,
      "operators" =>
        for {{does, gives}, i} <- Enum.with_index(operators, 1) do
          operator = %{"node" => 2 * i, "nodes" => [2 * i - 1], "elements" => gives}
          operator = Map.put(operator, "type", "o.Order")
          if does, do: Map.put(operator, "does", does), else: operator
        end
    }

    flow = %{"nodes" => nodes, "edges" => edges}
    attributes = %{"control_flow" => flow, "steps" => [chain]}
    Element.new("function", "app", "o.C#go()V", attributes: attributes)
  end

  defp words(method, node),
    do: method.attributes |> EachElement.read() |> EachElement.words([node])

  test "operators in a row run for one element after the other" do
    method = method("many", [{"transform", "many"}, {"for_each", "none"}])
    shown = [{:node, 1}, {:node, 3}]

    assert [{:each, %{element: "o.Order", stops?: false, beside?: false}, ^shown}] =
             Blocks.of(method, [1, 3])
  end

  test "after a sort, a round of its own begins" do
    method = method("many", [{"transform", "many"}, {"sort_by", "many"}, {"for_each", "none"}])
    assert [{:each, %{}, [{:node, 1}]}, {:each, %{}, [{:node, 5}]}] = Blocks.of(method, [1, 5])
  end

  test "the function that compares two elements runs in no round" do
    method = method("many", [{"sort_by", "many"}, {"for_each", "none"}])
    assert words(method, 1) == []
  end

  test "each element may lead to several" do
    method = method("many", [{"expand", "many"}, {"for_each", "none"}])
    assert words(method, 1) == ["for each Order"]
    assert words(method, 3) == ["for each Order", "for each Order"]
  end

  test "an operator without a word may leave out elements" do
    assert words(method("many", [{nil, "many"}, {"for_each", "none"}]), 3) ==
             ["for each Order", "if kept"]
  end

  test "the one element that a chain of several picks may be missing" do
    method = method("many", [{"take_first", "optional"}, {"for_each", "none"}])
    assert words(method, 3) == ["if present"]
  end

  test "only what is surely read is settled" do
    link = &Link.new("calls", "m", "l", Map.merge(%{"runs" => "possible"}, &1))
    settled = &EachElement.settled(&1.attributes, [link.(&2)], %{"l" => "o.C#1()V"})

    assert [_] = settled.(method("many", [{"for_each", "none"}]), %{})
    assert [_] = settled.(method("optional", [{"transform", "optional"}]), %{})
    assert [] = settled.(method("many", [{"transform", "many"}]), %{})
    assert [] = settled.(method("optional", [{"transform", "optional"}], %{later: true}), %{})
    assert [] = settled.(method("many", [{"for_each", "none"}]), %{"handed" => true})
    assert [] = settled.(method("many", [{"for_each", "none"}]), %{"heuristic" => true})
  end

  test "what stands in a loop or runs for several elements is repeated" do
    each = &{:each, &1, [{:node, 2}]}
    several = %{element: nil, stops?: false, beside?: false}
    assert Blocks.repeated([{:node, 1}, each.(several)]) == [2]
    assert Blocks.repeated([each.(:present), {:loop, :before, nil, [{:node, 3}]}]) == [3]
    assert Blocks.repeated([{:each, :present, [each.(several)]}]) == [2]
  end

  # N is the number of operators of a chain.
  test "the blocks of a chain grow with its operators" do
    count = fn n ->
      operators = List.duplicate({"transform", "many"}, n - 1) ++ [{"for_each", "none"}]
      method = method("many", operators)
      nodes = for i <- 1..n, do: 2 * i - 1
      CallCount.total([EachElement, Blocks], fn -> Blocks.of(method, nodes) end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  test "what runs without an element runs once, and what follows it is for another element" do
    method =
      method("optional", [
        {"transform", "optional"},
        {"if_none_instead", "optional"},
        {"transform", "optional"},
        {"if_none", nil}
      ])

    assert for(i <- [1, 3, 5, 7], do: words(method, i)) ==
             [["if present"], ["if none"], ["if present"], ["if none"]]

    assert [
             {:each, :present, [{:node, 1}]},
             {:each, :absent, [{:node, 3}]},
             {:each, :present, [{:node, 5}]},
             {:each, :absent, [{:node, 7}]}
           ] = Blocks.of(method, [1, 3, 5, 7])

    # Also of several elements, whatever they went through before.
    method = method("many", [{"expand", "many"}, {"keep_if", "many"}, {"if_none", "many"}])
    assert words(method, 5) == ["if none"]
  end

  test "a call that runs one lambda or the other gives each of them its own words" do
    method = method("optional", [{"for_each", "none"}, {"if_none", "none"}])
    [chain] = method.attributes["steps"]
    [first, second] = chain["operators"]
    chain = %{chain | "operators" => [%{first | "node" => 4}, second]}
    read = EachElement.read(%{method.attributes | "steps" => [chain]})

    assert for(i <- [1, 3, 4], do: EachElement.words(read, [i])) == [
             ["if present"],
             ["if none"],
             []
           ]
  end
end
