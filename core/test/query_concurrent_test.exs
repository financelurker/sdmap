# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryConcurrentTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query
  alias SdmapCore.Query.Impact
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp method(name, nodes) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    Element.new("function", "app", "o.Shop##{name}()V",
      name: name,
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    )
  end

  defp call(method, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method}, more)

  defp lambda(name), do: call("o.Shop##{name}()V", %{"lambda" => true})

  defp starts(i, more \\ %{}),
    do: call("pool", Map.merge(%{"from" => [%{"node" => i}], "parallel" => true}, more))

  defp waits(on), do: call("wait", %{"waits_for" => on})

  # The chain of a request whose method has `nodes` and calls the methods
  # `a`, `b` and `c`, which each write the table of their name, and `helper`:
  # each contract with what is `then` and `while`.
  defp chain(nodes, more \\ {[], []}) do
    for step <- steps(nodes, more),
        do: {step.element.name, step.then && step.then.name, names(step.while)}
  end

  defp steps(nodes, more \\ {[], []}) do
    contract = fn type, technology, name ->
      attribute = Contract.attribute(Contract.concept(type), technology, nil, name)

      Element.new(type, "app", Contract.key(technology, nil, name),
        name: name,
        attributes: %{"contract" => attribute}
      )
    end

    post = contract.("operation", "http", "POST /orders")
    tables = for t <- ~w(a b c), do: contract.("dataset", "sql", t)
    writers = for t <- ~w(a b c), do: method(t, [call("jdbc")])
    helper = method("helper", [lambda("a"), starts(1)])
    place = method("place", nodes)
    {elements, links} = more

    called = for m <- [helper | writers], Enum.any?(nodes, &(&1["method"] == m.key)), do: m

    links =
      [Link.new("exposes", place.id, post.id), Link.new("calls", helper.id, hd(writers).id)] ++
        for(m <- called, do: Link.new("calls", place.id, m.id)) ++
        for({m, t} <- Enum.zip(writers, tables), do: Link.new("writes", m.id, t.id)) ++ links

    elements = [post, place, helper | tables ++ writers] ++ elements
    {:ok, _, page} = Query.chain(elements, links, "POST /orders", abstract: fn _ -> nil end)

    for %{link: %{type: "writes"}} = step <- page.items, do: step
  end

  defp names(uses), do: Enum.map(uses, &if(is_binary(&1), do: &1, else: &1.name))

  test "what a method starts and does not wait for may still run" do
    assert chain([lambda("a"), starts(1), call("o.Shop#b()V")]) ==
             [{"a", nil, []}, {"b", nil, ["a"]}]
  end

  test "a use tells its place and whether it runs in parallel" do
    steps = steps([lambda("a"), starts(1), call("o.Shop#b()V")])

    assert Enum.map(steps, &{&1.element.name, hd(&1.path).nodes, &1.parallel}) == [
             {"a", [2], true},
             {"b", [3], false}
           ]
  end

  test "what the method has waited for is done" do
    assert chain([lambda("a"), starts(1), call("o.Shop#b()V"), waits([2]), call("o.Shop#c()V")]) ==
             [{"a", nil, []}, {"b", nil, ["a"]}, {"c", "b", []}]

    assert chain([lambda("a"), starts(1), waits([2]), call("o.Shop#b()V")]) ==
             [{"a", nil, []}, {"b", "a", []}]
  end

  test "a callback comes after what it follows, and beside the method" do
    nodes = [lambda("a"), starts(1), lambda("b"), starts(3, waits([2])), call("o.Shop#c()V")]
    assert chain(nodes) == [{"a", nil, []}, {"b", "a", []}, {"c", nil, ["a", "b"]}]
  end

  test "tasks that one call starts and waits for run beside each other" do
    nodes = [
      lambda("a"),
      lambda("b"),
      call("invokeAll", %{"from" => [%{"node" => 1}, %{"node" => 2}]})
      |> Map.merge(%{"parallel" => true, "waits_for" => [3]}),
      call("o.Shop#c()V")
    ]

    assert chain(nodes) == [{"a", nil, []}, {"b", nil, ["a"]}, {"c", "b", []}]
  end

  test "what a helper method starts runs on behind it, unless its caller waits" do
    helper = call("o.Shop#helper()V")
    assert chain([helper, call("o.Shop#b()V")]) == [{"a", nil, []}, {"b", nil, ["a"]}]

    assert chain([helper, waits([1]), call("o.Shop#b()V")]) == [{"a", nil, []}, {"b", "a", []}]
  end

  test "a request without waiting for the answer runs beside the method, up to where it waits" do
    contract = Contract.attribute("call", "grpc", nil, "S/Ask")

    ask =
      Element.new("operation", "app", "grpc - S/Ask",
        name: "ask",
        attributes: %{"contract" => contract}
      )

    key = "o.Shop#place()V"
    [%{id: place}] = [Element.new("function", "app", key)]

    requests = fn nodes, attributes ->
      link = Link.new("requests", place, ask.id, Map.put(attributes, "nodes", [1]))
      chain([call("stub") | nodes], {[ask], [link]})
    end

    b = call("o.Shop#b()V")
    later = %{"synchronous" => false}
    assert requests.([b], %{}) == [{"b", "ask", []}]
    assert requests.([b], later) == [{"b", nil, ["ask"]}]
    assert requests.([waits([1]), b], later) == [{"b", "ask", []}]
  end

  test "impact calls a request without waiting for the answer asynchronous, and what serves it" do
    contract = fn type, technology, name ->
      attribute = Contract.attribute(Contract.concept(type), technology, nil, name)
      attributes = %{"contract" => attribute}
      Element.new(type, "app", Contract.key(technology, nil, name), attributes: attributes)
    end

    ask = contract.("operation", "grpc", "S/Ask")
    table = contract.("dataset", "sql", "a")
    serve = method("serve", [call("jdbc")])

    later = fn nodes ->
      place = method("place", [call("stub") | nodes])

      links = [
        Link.new("requests", place.id, ask.id, %{"synchronous" => false, "nodes" => [1]}),
        Link.new("exposes", serve.id, ask.id),
        Link.new("writes", serve.id, table.id)
      ]

      {:ok, r} = Query.impact([place, ask, table, serve], links, place.key, [])
      for e <- r.downstream, do: {e.link.type, e.later}
    end

    assert later.([]) == [{"requests", ["asynchronous"]}, {"writes", ["asynchronous"]}]
    assert later.([waits([1])]) == [{"requests", []}, {"writes", []}]
  end

  test "what a thread does that nobody waits for happens later, forward, backward and on a path" do
    table = data("a")
    writer = method("a", [call("jdbc")])

    says = fn nodes ->
      place = method("place", nodes)
      links = [Link.new("calls", place.id, writer.id), Link.new("writes", writer.id, table.id)]
      elements = [place, writer, table]
      {:ok, down} = Query.impact(elements, links, place.key, [])
      {:ok, up} = Query.impact(elements, links, table.key, [])
      {:ok, path} = Query.path(elements, links, place.key, table.key, [])
      {:ok, _, chain} = Query.chain(elements, links, place.key, [])
      [effect] = down.downstream

      [effect.later, Impact.left(path.paths)] ++
        for(entry <- up.upstream.items, do: entry.later) ++
        for(%{link: %{type: "calls"}} = step <- chain.items, do: step.later)
    end

    assert Enum.uniq(says.([lambda("a"), starts(1)])) == [["asynchronous"]]
    assert Enum.uniq(says.([lambda("a"), starts(1), waits([2])])) == [[]]
    # The same method also runs at once.
    assert Enum.uniq(says.([lambda("a"), starts(1), call("o.Shop#a()V")])) == [[]]
  end

  test "what an entry does in a thread of its own happens later, forward and backward" do
    event = Contract.attribute(Contract.concept("channel"), "event", nil, "e")
    key = Contract.key("event", nil, "e")
    event = Element.new("channel", "app", key, name: "e", attributes: %{"contract" => event})
    aspect = %{"aspect" => %{"concerns" => ["async"]}}
    async = Element.new("component", "app", "aspect async", attributes: aspect)
    [table, listener] = [data("a"), method("listen", [call("jdbc")])]

    links = [
      Link.new("listens", listener.id, event.id, %{"synchronous" => true}),
      Link.new("writes", listener.id, table.id)
    ]

    says = fn links ->
      elements = [event, async, table, listener]
      {:ok, %{downstream: [effect]}} = Query.impact(elements, links, event.key, [])
      {:ok, %{upstream: %{items: [entry]}}} = Query.impact(elements, links, table.key, [])
      assert entry.received == []
      {effect.later, entry.later}
    end

    assert says.(links) == {[], []}
    runs = Link.new("intercepts", async.id, listener.id, %{"phase" => "around"})
    assert says.([runs | links]) == {["asynchronous"], ["asynchronous"]}
  end

  test "what another map does is as late and as sure as the way there" do
    effect = fn name, more ->
      item = %{possible: false, conditional: false, later: [], element: data(name)}
      Map.merge(Map.put(item, :link, %{type: "requests"}), more)
    end

    there = %{
      answer: %{downstream: [effect.("x", %{conditional: true})], repeated: []},
      onward: %{}
    }

    onward = %{data("o").id => [%{certain: true, then: there}, %{certain: false, then: :cut}]}
    here = %{downstream: [effect.("o", %{later: ["after_commit"]})], repeated: []}

    assert %{onward: onward} = Impact.across(%{answer: here, onward: onward})
    assert [[%{then: %{answer: %{downstream: [found]}}}, %{then: :cut}]] = Map.values(onward)
    assert %{possible: false, conditional: true, later: ["after_commit"]} = found
  end

  defp data(name) do
    attribute = Contract.attribute(Contract.concept("dataset"), "sql", nil, name)
    attributes = %{"contract" => attribute}
    key = Contract.key("sql", nil, name)
    Element.new("dataset", "app", key, name: name, attributes: attributes)
  end

  test "a call that a framework runs asynchronously runs beside its caller" do
    async =
      Element.new("component", "app", "aspect async",
        name: "Asynchronous execution",
        attributes: %{"aspect" => %{"concerns" => ["async"]}}
      )

    a = method("a", [call("jdbc")])
    intercepts = Link.new("intercepts", async.id, a.id, %{"phase" => "around"})

    assert chain([call(a.key), call("o.Shop#b()V")], {[async], [intercepts]}) ==
             [{"a", nil, []}, {"b", nil, ["a"]}]
  end
end
