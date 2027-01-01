# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryEachElementTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query
  alias SdmapCore.Query.{Impact, Index}
  alias SdmapReach.CallTargets
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp method(name, nodes, more \\ %{}) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    Element.new("function", "app", "o.Shop##{name}()V",
      name: name,
      attributes: Map.put(more, "control_flow", %{"nodes" => nodes, "edges" => edges})
    )
  end

  defp contract(type, technology, name) do
    attribute = Contract.attribute(Contract.concept(type), technology, nil, name)

    Element.new(type, "app", Contract.key(technology, nil, name),
      name: name,
      attributes: %{"contract" => attribute}
    )
  end

  # `go` passes elements through a chain that gives each `operators` its own lambda, the
  # last of which writes the table, and that no one else reads.
  defp map(elements, operators, more \\ %{}) do
    lambda = %{"kind" => "call", "lambda" => true, "line" => 7}
    last = length(operators)

    nodes =
      Enum.flat_map(1..last, fn i ->
        key = if i == last, do: "w()V", else: "#{i}"

        [
          Map.put(lambda, "method", "o.Shop#" <> key),
          Map.merge(%{"kind" => "call", "method" => "stream"}, more)
        ]
      end)

    chain = %{
      "kind" => "chain",
      "nodes" => Enum.to_list(1..(2 * last)),
      "elements" => elements,
      "type" => "o.Order",
      "operators" =>
        for {{does, gives}, i} <- Enum.with_index(operators, 1) do
          %{"does" => does, "node" => 2 * i, "nodes" => [2 * i - 1]}
          |> Map.merge(if gives, do: %{"elements" => gives, "type" => "o.Order"}, else: %{})
        end
    }

    go = method("go", nodes, %{"steps" => [chain]})
    writes = method("w", [%{"kind" => "call", "method" => "jdbc"}])
    [post, table] = [contract("operation", "http", "POST /"), contract("dataset", "sql", "t")]

    {[post, go, writes, table],
     [
       Link.new("exposes", go.id, post.id),
       Link.new("calls", go.id, writes.id, %{"runs" => "possible"}),
       Link.new("writes", writes.id, table.id)
     ]}
  end

  # When the chain writes the table, by the lists and by an index, which agree.
  defp condition({elements, links}) do
    marked = Query.Dispatched.mark(links, CallTargets.find(elements, links))

    [one, one] =
      for {elements, links} <- [{elements, marked}, {Index.new(elements, marked), nil}] do
        {:ok, _, page} = Query.chain(elements, links, "POST /", abstract: fn _ -> nil end)
        [condition] = for %{link: %{type: "writes"}} = s <- page.items, do: s.condition
        condition
      end

    one
  end

  # What a path to the table has on its way.
  defp way({elements, links}) do
    index = Index.new(elements, Query.Dispatched.mark(links, CallTargets.find(elements, links)))
    [post, _go, _w, table] = elements
    [%{items: items}] = Impact.path(post, [table], index, 8)
    kinds(items)
  end

  defp kinds(items) do
    Enum.flat_map(items, fn
      %{kind: :loop} = l ->
        [{:loop, l.condition, kinds(l.body)}]

      %{kind: :must} = m ->
        [{:must, m.condition, m.guards} | Enum.flat_map(m.paths, &kinds(&1.items))]

      %{kind: kind, item: %{possible: possible}} ->
        [{kind, possible}]

      _item ->
        []
    end)
  end

  test "what runs for each element says so, and is not only possible" do
    map = map("many", [{"for_each", "none"}])
    assert condition(map) == ["for each Order"]
    assert way(map) == [{:loop, "for each Order", [{:target, false}]}]
  end

  test "a chain of code says when it takes each step, and whether again and again" do
    taken = fn {elements, links} ->
      marked = Query.Dispatched.mark(links, CallTargets.find(elements, links))

      [one, one] =
        for {elements, links} <- [{elements, marked}, {Index.new(elements, marked), nil}] do
          {:ok, _, page} = Query.chain(elements, links, "POST /", [])
          for s <- page.items, do: {s.link.type, s.condition, s.repeated}
        end

      one
    end

    assert taken.(map("many", [{"for_each", "none"}])) ==
             [
               {"exposes", nil, false},
               {"calls", ["for each Order"], true},
               {"writes", :always, false}
             ]

    assert taken.(map("optional", [{"if_none", "none"}])) ==
             [{"exposes", nil, false}, {"calls", ["if none"], false}, {"writes", :always, false}]

    # A view that hides code says that it has conditions of its own.
    {elements, links} = map("optional", [{"for_each", "none"}])

    hidden =
      for l <- links do
        if l.type == "calls",
          do: %{l | attributes: %{"nodes" => [2], "hidden_conditions" => true}},
          else: l
      end

    assert [_, {"calls", ["if present", "if hidden code gets there"], false}, _] =
             taken.({elements, hidden})
  end

  test "what runs only for the elements that are kept says so" do
    map = map("many", [{"keep_if", "many"}, {"for_each", "none"}])
    assert condition(map) == ["for each Order", "if kept"]

    assert way(map) ==
             [{:loop, "for each Order", [{:must, "kept", ["true"]}, {:target, false}]}]
  end

  test "what runs for the one element there may be is no loop" do
    map = map("optional", [{"for_each", "none"}])
    assert condition(map) == ["if present"]
    assert way(map) == [{:must, "present", ["true"]}, {:target, false}]
  end

  test "a chain that runs several at once says so" do
    assert condition(map("many", [{"for_each", "none"}], %{"parallel" => true})) ==
             ["for each Order, several at once"]
  end

  test "a chain that may leave the rest alone says so" do
    for does <- ~w(check_any check_all check_none),
        do: assert(condition(map("many", [{does, nil}])) == ["for each Order, may stop early"])
  end

  test "what comes after a sort runs in a round of its own" do
    map = map("many", [{"sort_by", "many"}, {"for_each", "none"}])
    assert condition(map) == ["for each Order"]
  end

  test "a chain that is given away runs only if someone reads it" do
    assert ["if intercepting or called code lets it run" | _] =
             condition(map("many", [{"transform", "many"}]))

    assert [{:loop, "for each Order", [{:target, true}]}] =
             way(map("many", [{"transform", "many"}]))
  end

  test "what runs only without an element says so" do
    map = map("optional", [{"transform", "optional"}, {"if_none", nil}])
    assert condition(map) == ["if none"]
    assert way(map) == [{:must, "none", ["true"]}, {:target, false}]
  end

  # What the second of two lambdas of a chain, which write a table each, follows.
  defp follows(operators) do
    {[post, go, writes, table], links} = map("optional", operators)
    [first, other] = [method("1", []), contract("dataset", "sql", "first")]
    go = put_in(go.attributes["control_flow"]["nodes"], named(go, first))

    links = [
      Link.new("calls", go.id, first.id, %{"runs" => "possible"}),
      Link.new("writes", first.id, other.id) | links
    ]

    elements = [post, go, writes, table, first, other]
    marked = Query.Dispatched.mark(links, CallTargets.find(elements, links))
    {:ok, _, page} = Query.chain(elements, marked, "POST /", abstract: fn _ -> nil end)
    [nil, then] = for %{link: %{type: "writes"}} = s <- page.items, do: s.then
    then && then.name
  end

  defp named(go, first) do
    for node <- go.attributes["control_flow"]["nodes"],
        do: if(node["method"] == "o.Shop#1", do: %{node | "method" => first.key}, else: node)
  end

  test "what runs without an element does not follow what runs for one" do
    assert follows([{"also_each", "optional"}, {"if_none", nil}]) == nil
    assert follows([{"also_each", "optional"}, {"for_each", "none"}]) == "first"
  end
end
