# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryOrderTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Flow, Index}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp call(method, line, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method, "line" => line}, more)

  defp flow(calls),
    do: %{"nodes" => [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}], "edges" => []}

  defp link(type, to, attributes \\ %{}), do: Link.new(type, "from", to, attributes)

  # The steps as `{type, to}`, ordered by the flow; a call is to the method
  # with its id as key.
  defp ordered(links, flow) do
    for {l} <- Flow.in_order(Enum.map(links, &{&1}), flow, & &1), do: {l.type, l.to}
  end

  defp to("calls", to), do: to
  defp to(_type, to), do: "+#{to}"

  describe "Flow.in_order/3" do
    test "a call stands at its first node, a use at its lines, a use without lines at the end" do
      flow = flow([call("jdbc", 10), call("a", 11), call("jdbc", 12), call("b", 13)])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "b", %{"order" => 1}),
        link("publishes", "reply"),
        link("writes", "t1", %{"lines" => [10]}),
        link("reads", "t2", %{"lines" => [12]})
      ]

      assert ordered(links, flow) == [
               {"writes", "t1"},
               {"calls", "a"},
               {"reads", "t2"},
               {"calls", "b"},
               {"publishes", "reply"}
             ]
    end

    test "a call that no node makes stands at its lines, or else behind the call before it" do
      flow = flow([call("a", 10), call("jdbc", 11), call("helper", 12), call("jdbc", 13)])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "woven", %{"order" => 1}),
        link("calls", "through", %{"order" => 2, "lines" => [12]}),
        link("writes", "t1", %{"lines" => [11]}),
        link("writes", "t2", %{"lines" => [13]})
      ]

      assert ordered(links, flow) == [
               {"calls", "a"},
               {"calls", "woven"},
               {"writes", "t1"},
               {"calls", "through"},
               {"writes", "t2"}
             ]
    end

    test "a step at its line stands at the call of that line that does it" do
      # 10: helper(a(),
      # 11:        b());            the call of `helper` has line 10
      # 12: jdbc.update(c());
      # 13: wrap(d(other()));
      # 14: more(size(), e());
      # 15: f(); g();
      flow =
        [{"a", 10}, {"b", 11}, {"helper", 10}, {"c", 12}, {"jdbc", 12}, {"other", 13}] ++
          [{"d", 13}, {"wrap", 13}, {"size", 14}, {"e", 14}, {"more", 14}, {"f", 15}, {"g", 15}]

      flow = flow(for {method, line} <- flow, do: call(method, line))
      # `helper`, `other` and `more` are hidden: a view gives what they
      # call the line of their call.
      through = %{"through" => 10, "through2" => 13, "through3" => 14}

      calls =
        for {to, i} <- Enum.with_index(~w(a b through c through2 d e through3 f g)) do
          lines = for line <- List.wrap(through[to]), into: %{}, do: {"lines", [line]}
          link("calls", to, Map.put(lines, "order", i))
        end

      uses =
        for {to, line} <- [t1: 10, t2: 12, t3: 15], do: link("writes", to, %{"lines" => [line]})

      assert for({type, to} <- ordered(calls ++ uses, flow), do: to(type, to)) ==
               ~w(a b through +t1 c +t2 through2 d e through3 f +t3 g)
    end

    test "the body of a lambda stands where the lambda is used, also as one of several values" do
      used = %{"on" => %{"node" => 1}}
      given = %{"from" => [nil, %{"one_of" => [%{"node" => 2}, %{"constant" => nil}]}]}

      flow =
        flow([
          call("body", 10, %{"lambda" => true}),
          call("other", 11, %{"lambda" => true}),
          call("a", 12),
          call("Runnable#run", 13, used),
          call("b", 14),
          call("submit", 15, given),
          call("kept", 16, %{"lambda" => true})
        ])

      assert Flow.calls_to(flow, "body") == [4]
      assert Flow.calls_to(flow, "other") == [6]
      assert Flow.calls_to(flow, "kept") == [7]

      links =
        for {to, i} <- Enum.with_index(~w(body other a b)), do: link("calls", to, %{"order" => i})

      assert ordered(links, flow) == for(to <- ~w(a body b other), do: {"calls", to})
    end

    test "a method handed to code outside the map stands at the node that hands it over" do
      create = %{"kind" => "create", "class" => "Task", "method" => "new", "line" => 10}
      execute = call("execute", 12, %{"from" => [%{"node" => 1}], "handed" => ["run"]})
      flow = flow([create, call("jdbc", 11), execute, call("b", 13)])

      links = [
        link("calls", "new", %{"order" => 0}),
        link("calls", "run", %{"order" => 1, "handed" => true}),
        link("calls", "b", %{"order" => 2}),
        link("writes", "t1", %{"lines" => [11]}),
        link("reads", "t2", %{"lines" => [12]})
      ]

      # Behind what the call itself does: the query reads, then the rows are mapped.
      assert ordered(links, flow) ==
               [
                 {"calls", "new"},
                 {"writes", "t1"},
                 {"reads", "t2"},
                 {"calls", "run"},
                 {"calls", "b"}
               ]

      assert Flow.calls_to(flow, "run") == [3]
    end

    test "code that the compiler repeats stands at its last copy" do
      # try { jdbc(10); a(11); } catch { jdbc(13); } finally { jdbc(15); audit(16); }
      flow =
        flow([
          call("jdbc", 10),
          call("a", 11),
          call("jdbc", 15),
          call("audit", 16),
          call("jdbc", 13),
          call("jdbc", 15),
          call("audit", 16),
          call("jdbc", 15),
          call("audit", 16)
        ])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "audit", %{"order" => 1}),
        link("writes", "finally", %{"lines" => [15]}),
        link("writes", "catch", %{"lines" => [13]}),
        link("writes", "try", %{"lines" => [10]})
      ]

      assert ordered(links, flow) == [
               {"writes", "try"},
               {"calls", "a"},
               {"writes", "catch"},
               {"writes", "finally"},
               {"calls", "audit"}
             ]
    end

    test "steps at the same place and steps of a method without nodes keep their order" do
      links = [link("writes", "t2", %{"lines" => [10]}), link("reads", "t1", %{"lines" => [10]})]
      assert ordered(links, flow([call("jdbc", 10)])) == [{"writes", "t2"}, {"reads", "t1"}]
      assert ordered(links, nil) == [{"writes", "t2"}, {"reads", "t1"}]
      assert ordered(links, %{"truncated" => true}) == [{"writes", "t2"}, {"reads", "t1"}]
    end

    property "steps that have a place come in the order of the code, however they are given" do
      calls = for i <- 1..8, do: call("m#{i}", 10 + i)
      links = for i <- 1..8, do: link("calls", "m#{i}", %{"order" => i})
      uses = for i <- 1..8, do: link("writes", "t#{i}", %{"lines" => [10 + i]})

      expected =
        for i <- 1..8,
            type <- ["calls", "writes"],
            do: {type, if(type == "calls", do: "m#{i}", else: "t#{i}")}

      check all(shuffled <- StreamData.constant(uses) |> StreamData.map(&Enum.shuffle/1)) do
        assert ordered(links ++ shuffled, flow(calls)) == expected
      end
    end
  end

  ## Shop.place writes a, calls Stock.reserve (which writes c and sends on
  ## any Port), reads b, publishes the event E, writes `shared`, sends on
  ## the Port that the map proves to be a Post, and replies on the channel
  ## K. A listener of E writes `shared` and d, another one runs after the
  ## commit and writes `late`; the listener of K writes e.

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp contract(type, technology, address) do
    el(type, Contract.key(technology, nil, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, nil, address)
      }
    )
  end

  defp method(class, name, calls) do
    el("function", "o.#{class}##{name}()V",
      name: name,
      parent: el("unit", "o.#{class}", name: class).id,
      attributes: if(calls, do: %{"control_flow" => flow(calls)}, else: %{})
    )
  end

  defp map do
    classes = for c <- ~w(Shop Stock Listeners Port Post Other), do: el("unit", "o.#{c}", name: c)
    post = contract("operation", "http", "POST /orders")
    tables = Map.new(~w(a b c d e f g shared late), &{&1, contract("dataset", "sql", &1)})
    event = contract("channel", "spring_event", "E")
    reply = contract("channel", "kafka", "K")

    send = method("Port", "send", nil)
    reserve = method("Stock", "reserve", [call("jdbc", 20), call(send.key, 21)])
    on = method("Listeners", "on", [call("jdbc", 30), call("jdbc", 31)])
    later = method("Listeners", "after", [call("jdbc", 40)])
    on_reply = method("Listeners", "onReply", [call("jdbc", 50)])
    post_send = method("Post", "send", [call("jdbc", 60)])
    other_send = method("Other", "send", [call("jdbc", 70)])

    place =
      method("Shop", "place", [
        call("jdbc", 10),
        call(reserve.key, 11),
        call("jdbc", 12),
        call("events", 13),
        call("jdbc", 14),
        call(send.key, 15)
      ])

    uses = fn from, type, name, line ->
      Link.new(type, from.id, tables[name].id, %{"lines" => [line]})
    end

    links = [
      Link.new("exposes", place.id, post.id),
      Link.new("calls", place.id, reserve.id, %{"order" => 0}),
      # The map proves that this call reaches a Post.
      Link.new("calls", place.id, send.id, %{
        "order" => 1,
        "dispatch" => true,
        "sdmap.reaches" => [post_send.id]
      }),
      uses.(place, "writes", "a", 10),
      uses.(place, "reads", "b", 12),
      Link.new("publishes", place.id, event.id, %{"lines" => [13]}),
      uses.(place, "writes", "shared", 14),
      Link.new("publishes", place.id, reply.id),
      uses.(reserve, "writes", "c", 20),
      Link.new("calls", reserve.id, send.id, %{"order" => 0, "dispatch" => true}),
      Link.new("listens", on.id, event.id, %{"synchronous" => true}),
      uses.(on, "writes", "shared", 30),
      uses.(on, "writes", "d", 31),
      Link.new("listens", later.id, event.id, %{"phase" => "after_commit"}),
      uses.(later, "writes", "late", 40),
      Link.new("listens", on_reply.id, reply.id),
      uses.(on_reply, "writes", "e", 50),
      Link.new("implements", post_send.id, send.id),
      Link.new("implements", other_send.id, send.id),
      uses.(post_send, "writes", "f", 60),
      uses.(other_send, "writes", "g", 70)
    ]

    methods = [send, reserve, on, later, on_reply, post_send, other_send, place]
    {classes ++ [post, event, reply | Map.values(tables)] ++ methods, links}
  end

  defp flat(effects) do
    for e <- effects do
      through = if e.through, do: " behind #{e.through.name}", else: ""
      notes = Enum.reject([if(e.possible, do: "possible"), e.later], &is_nil/1)
      notes = if notes == [], do: "", else: " (#{Enum.join(notes, ", ")})"
      "#{e.link.type} #{e.element.name}#{through}#{notes}"
    end
  end

  test "impact: effects in the order of the code, each at its nearest place, with when it runs" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, "POST /orders", [])

    assert flat(r.downstream) == [
             "writes a",
             "writes c",
             "writes g (possible)",
             # First found behind a call that may reach any Port, and sure
             # by the call that reaches a Post alone.
             "writes f",
             "reads b",
             "publishes E",
             "writes late behind E (after_commit)",
             "writes d behind E",
             # The listener writes it first, the method itself nearer.
             "writes shared",
             "publishes K",
             "writes e behind K (asynchronous)"
           ]

    assert Enum.find(r.downstream, &(&1.element.name == "shared")).via |> Enum.map(& &1.name) ==
             ["on", "place"]

    # From the message itself, nothing waits for its listeners.
    {:ok, r} = Query.impact(elements, links, "spring_event - E", [])
    assert flat(r.downstream) == ["writes late", "writes shared", "writes d"]
  end

  defp steps({:ok, _start, page}),
    do: for(s <- page.items, do: {s.depth, s.link.type, s.element.name})

  test "chain: the steps of a method in the order of its code, with and without abstractions" do
    {elements, links} = map()
    place = Enum.find(elements, &(&1.name == "place"))
    plain = Query.chain(elements, links, place.key, depth: 1)

    assert steps(plain) == [
             {1, "writes", "a"},
             {1, "calls", "reserve"},
             {1, "publishes", "E"},
             {1, "writes", "shared"},
             {1, "calls", "send"},
             {1, "calls", "send"},
             {1, "publishes", "K"}
           ]

    abstract = Query.chain(elements, links, "POST /orders", abstract: fn _id -> nil end, depth: 2)

    assert for({2, type, name} <- steps(abstract), do: {type, name}) == [
             {"writes", "a"},
             {"writes", "c"},
             {"writes", "g"},
             {"writes", "f"},
             {"reads", "b"},
             {"publishes", "E"},
             {"writes", "shared"},
             {"writes", "f"},
             {"publishes", "K"}
           ]

    index = Index.new(elements, links)

    try do
      assert Query.chain(index, [], place.key, depth: 1) == plain

      assert Query.chain(index, [], "POST /orders", abstract: fn _id -> nil end, depth: 2) ==
               abstract
    after
      Index.delete(index)
    end
  end

  property "impact and chain do not depend on the order of elements and links" do
    {elements, links} = map()
    {:ok, impact} = Query.impact(elements, links, "POST /orders", [])
    chain = Query.chain(elements, links, "POST /orders", depth: 4)

    check all(
            es <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            ls <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 20
          ) do
      assert Query.impact(es, ls, "POST /orders", []) == {:ok, impact}
      assert Query.chain(es, ls, "POST /orders", depth: 4) == chain
    end
  end
end
