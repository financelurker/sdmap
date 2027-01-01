# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.ReturnsTest do
  use ExUnit.Case, async: false

  alias SdmapReach.{CallTargets, Dispatch, Returns, Surely}
  alias SdmapSdk.{Element, Link}

  ## Controller.handle: try { service.run(); next.run(); }
  ##                    catch (<caught> e) { other.run(); }  log.run();
  ## service.run() always throws <thrown>, or returns; an aspect may be
  ## round it.

  @ends "java.lang.IllegalStateException"

  defp class(name), do: Element.new("unit", "app", "o." <> name)

  defp method(class, name, flow) do
    Element.new("function", "app", "#{class.key}##{name}()V",
      parent: class.id,
      attributes: if(flow, do: %{"control_flow" => flow}, else: %{})
    )
  end

  defp edge(from, to), do: %{"from" => from, "to" => to}

  defp flow(nodes, edges, regions \\ []),
    do: %{"nodes" => nodes, "edges" => edges, "regions" => regions, "truncated" => false}

  test "a method always throws if each way ends with an error, also one of a call" do
    throws = fn nodes, edges ->
      nodes = for kind <- nodes, do: %{"kind" => kind}
      Returns.always_throws?(method(class("S"), "run", flow(nodes, edges)))
    end

    assert Returns.always_throws?(method(class("S"), "run", throwing(@ends)))

    both = ~w(initial decision throw throw final)
    assert throws.(both, [edge(0, 1), edge(1, 2), edge(1, 3)])

    # It may return, by a statement or at its end.
    refute throws.(~w(initial decision throw return final), [edge(0, 1), edge(1, 2), edge(1, 3)])
    refute throws.(~w(initial decision throw final), [edge(0, 1), edge(1, 2), edge(1, 3)])

    # It never ends, or what throws is not reached.
    refute throws.(~w(initial call final), [edge(0, 1), edge(1, 1)])
    refute throws.(~w(initial return throw final), [edge(0, 1), edge(1, 3)])
    refute Returns.always_throws?(method(class("S"), "run", nil))
    refute Returns.always_throws?(nil)

    cut = put_in(throwing(@ends)["truncated"], true)
    refute Returns.always_throws?(method(class("S"), "run", cut))
  end

  test "what a framework sends after a failure is sure where the method always fails" do
    sent = fn flow, aspects, more ->
      listener = method(class("L"), "on", flow)
      others = for {flow, i} <- Enum.with_index(aspects), do: advice(flow, i)

      links = [
        Link.new("publishes", listener.id, "dead", Map.put(more, "phase", "after_throwing"))
        | for(a <- others, do: Link.new("intercepts", a.id, listener.id, %{"phase" => "around"}))
      ]

      [l | _] = Returns.after_failures(links, Map.new([listener | others], &{&1.id, &1}))
      l.attributes["runs"]
    end

    assert sent.(throwing(@ends), [], %{}) == nil
    assert sent.(nil, [], %{}) == "possible"
    # The framework may do something else with what failed.
    assert sent.(throwing(@ends), [], %{"runs" => "possible"}) == "possible"
    # Code around it may keep the error.
    assert sent.(throwing(@ends), [catching(@ends)], %{}) == "possible"
  end

  defp throwing(class) do
    flow(
      [
        %{"kind" => "initial"},
        %{"kind" => "create", "class" => class},
        %{"kind" => "throw"},
        %{"kind" => "final"}
      ],
      [edge(0, 1), edge(1, 2)]
    )
  end

  # Advice that goes on in a try and ends in the handler with a return, or
  # throws another exception.
  defp catching(class, rethrown \\ nil) do
    {last, edges} =
      if rethrown,
        do:
          {[%{"kind" => "create", "class" => rethrown}, %{"kind" => "throw"}],
           [edge(3, 4), edge(4, 5)]},
        else: {[%{"kind" => "return"}], [edge(3, 4), edge(4, 5)]}

    last = if rethrown, do: last, else: [%{"kind" => "update"} | last]

    nodes =
      [%{"kind" => "initial"}, %{"kind" => "call"}, %{"kind" => "return"}] ++
        last ++ [%{"kind" => "final"}]

    flow(nodes, [edge(0, 1), edge(1, 2), edge(2, 5) | edges], [
      %{"nodes" => [1], "handler" => 3, "exception" => class}
    ])
  end

  # The map with `throws`, what the called method always throws (nil: it
  # returns), and `aspects`, the interceptors from the outside in, each
  # `{flow, or the concern of a framework, attributes}`.
  defp map(throws, aspects, opts \\ []) do
    caught = opts[:caught] || @ends
    [controller, service, next, other, log] = Enum.map(~w(C S Next Other Log), &class/1)
    run = method(service, "run", if(throws, do: throwing(throws), else: nil))
    [next_run, other_run, log_run] = for c <- [next, other, log], do: method(c, "run", nil)
    call = &%{"kind" => "call", "method" => &1.key}

    {nodes, edges, returning, inside, handler} =
      if throws do
        {[%{"kind" => "initial"}, call.(run), %{"kind" => "throw"}, call.(next_run)],
         [edge(0, 1), edge(1, 2), edge(2, 4), edge(4, 5), edge(5, 6), edge(6, 7)],
         [edge(1, 3), edge(3, 5)], [1, 2, 3], 4}
      else
        {[%{"kind" => "initial"}, call.(run), call.(next_run)],
         [edge(0, 1), edge(1, 2), edge(2, 4), edge(3, 4), edge(4, 5), edge(5, 6)], [], [1, 2], 3}
      end

    nodes =
      nodes ++ [call.(other_run), call.(log_run), %{"kind" => "return"}, %{"kind" => "final"}]

    flow =
      nodes
      |> flow(edges, [%{"nodes" => inside, "handler" => handler, "exception" => caught}])
      |> Map.merge(if returning == [], do: %{}, else: %{"returning" => returning})

    handle = method(controller, "handle", flow)

    {advice, links} =
      aspects
      |> Enum.with_index()
      |> Enum.map(fn {{code, attributes}, i} ->
        advice = advice(code, i)
        attributes = Map.merge(%{"phase" => "around", "order" => [i, 0]}, attributes)
        {advice, Link.new("intercepts", advice.id, run.id, attributes)}
      end)
      |> Enum.unzip()

    calls =
      for {m, i} <- Enum.with_index([run, next_run, other_run, log_run]),
          do: Link.new("calls", handle.id, m.id, %{"order" => i})

    elements = [controller, service, next, other, log, handle, run, next_run, other_run, log_run]
    {elements ++ advice, calls ++ links}
  end

  defp advice(%{"regions" => regions} = code, i) do
    advice = method(class("A#{i}"), "around", code)
    step = %{"kind" => "proceed", "nodes" => [1], "from" => 1, "to" => 1}
    if regions == [], do: advice, else: put_in(advice.attributes["steps"], [step])
  end

  defp advice(concern, _i), do: framework(concern)

  defp framework(concern),
    do:
      Element.new("component", "app", "aspect spring #{concern}",
        attributes: %{"aspect" => %{"concerns" => [concern]}}
      )

  defp settle(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    Returns.settle(elements, links, CallTargets.find(elements, links), by_id)
  end

  # What runs of the methods next, other and log: `yes`, `maybe` or none.
  defp runs({elements, links}) do
    {elements, links} =
      case settle(elements, links) do
        nil -> {elements, links}
        {elements, links, _changed, _gone} -> {elements, links}
      end

    refute Enum.any?(elements, &get_in(&1.attributes, ["control_flow", "returning"]))
    keys = Map.new(elements, &{&1.id, &1.key})

    for %{type: "calls"} = l <- links, key = keys[l.to], key != "o.S#run()V", into: %{} do
      name = key |> String.split(["o.", "#"]) |> Enum.at(1)
      {name, if(l.attributes["runs"] == "possible", do: :maybe, else: :yes)}
    end
  end

  test "what calls run is the same as found again after the change" do
    maps = [
      map(nil, []),
      map(@ends, []),
      map(@ends, [{catching(@ends), %{}}]),
      map(@ends, [{catching("any"), %{}}]),
      map(nil, [{throwing("o.Denied"), %{"phase" => "before", "proceeds" => "never"}}]),
      map(nil, [{throwing("o.Denied"), %{"phase" => "before", "heuristic" => true}}])
    ]

    for {elements, links} <- maps do
      by_id = Map.new(elements, &{&1.id, &1})
      {now, left, targets, index} = CallTargets.settled(elements, links, by_id)

      {elements, links} =
        case settle(elements, links) do
          nil -> {elements, links}
          {elements, links, _changed, _gone} -> {elements, links}
        end

      assert {now, left} == {elements, links}
      conditional = Surely.conditional_links(elements, links)
      targets = CallTargets.with_conditional(targets, conditional)
      assert targets == CallTargets.find(elements, links)
      assert index == Dispatch.index_of(elements, links, Map.new(elements, &{&1.id, &1}))
    end
  end

  test "without an aspect, what comes after a call that always throws does not run" do
    assert runs(map(@ends, [])) == %{"Other" => :yes, "Log" => :yes}
  end

  test "a use whose nodes never run is gone, whatever else its line holds" do
    {elements, links} = map(@ends, [])
    [from] = for %{key: "o.C#" <> _} = e <- elements, do: e.id

    uses =
      for {to, nodes} <- [{"before", [1]}, {"behind", [3]}, {"both", [1, 3]}],
          do: Link.new("publishes", from, to, %{"lines" => [5], "nodes" => nodes})

    {_, settled, _, gone} = settle(elements, links ++ uses)
    assert for(%{type: "publishes"} = l <- settled, do: l.to) == ["before", "both"]
    assert "behind" in Enum.map(gone, & &1.to)
  end

  test "advice that catches the very exception lets the caller go on" do
    # Nothing else throws in the try, but the handler may still run.
    assert %{"Next" => :yes, "Log" => :yes} = runs(map(@ends, [{catching(@ends), %{}}]))
  end

  test "advice that catches a class above, or holds only sometimes, may let it go on" do
    maybe = %{"Next" => :maybe, "Other" => :maybe, "Log" => :yes}
    assert runs(map(@ends, [{catching("java.lang.Exception"), %{}}])) == maybe
    assert runs(map(@ends, [{catching("any"), %{}}])) == maybe
    assert runs(map(@ends, [{catching(@ends), %{"heuristic" => true}}])) == maybe
  end

  test "advice that throws another exception keeps the caller from the handler" do
    advice = {catching(@ends, "o.Mapped"), %{}}
    assert runs(map(@ends, [advice], caught: "o.Mapped")) == %{"Other" => :yes, "Log" => :yes}
  end

  test "an interceptor of a framework lets the exception pass, answers it, or may do so" do
    passes = %{"Other" => :yes, "Log" => :yes}
    assert runs(map(@ends, [{"transaction", %{}}])) == passes
    assert %{"Next" => :yes} = runs(map(@ends, [{"transaction", %{}}, {catching(@ends), %{}}]))
    assert %{"Next" => :yes, "Log" => :yes} = runs(map(@ends, [{"async", %{}}]))
    assert %{"Next" => :maybe, "Log" => :yes} = runs(map(@ends, [{"retry", %{}}]))
  end

  test "advice before a call that always throws keeps what comes after from running" do
    before = {throwing("o.Denied"), %{"phase" => "before", "proceeds" => "never"}}
    {elements, links} = denied = map(nil, [before], caught: "o.Denied")
    assert runs(denied) == %{"Other" => :yes, "Log" => :yes}

    {elements, _, changed, _} = settle(elements, links)
    assert changed == for(%{key: "o.C#" <> _} = e <- elements, do: e)
    [flow] = for %{key: "o.C#" <> _} = e <- elements, do: e.attributes["control_flow"]
    assert %{"from" => 1, "to" => 3, "guard" => "exception"} in flow["edges"]

    maybe = {throwing("o.Denied"), %{"phase" => "before", "heuristic" => true}}
    assert %{"Next" => :maybe, "Log" => :yes} = runs(map(nil, [maybe], caught: "o.Denied"))
  end

  test "advice that only runs beside the call changes nothing" do
    {elements, links} = map(nil, [{throwing("o.X"), %{"phase" => "after_throwing"}}])
    assert settle(elements, links) == nil
  end

  test "the result does not depend on the order of elements and links" do
    {elements, links} = map(@ends, [{catching("any"), %{}}])
    {e1, l1, _, _} = settle(elements, links)
    {elements, links} = {Enum.reverse(elements), Enum.reverse(links)}
    {e2, l2, _, _} = settle(elements, links)
    assert {Enum.sort(e1), Enum.sort(l1)} == {Enum.sort(e2), Enum.sort(l2)}
  end

  ## Web.handle: orders.place(); next.run();
  ## Orders.place: try { events.publish(event); saved.run(); } catch (<caught> e) { } log.run();
  ## Listener.on always throws, or returns.
  defp events(listeners, opts \\ []) do
    [web, orders, saved, next, log] = Enum.map(~w(Web Orders Saved Next Log), &class/1)
    [saved, next, log] = for c <- [saved, next, log], do: method(c, "run", nil)
    call = &%{"kind" => "call", "method" => &1}

    {ways, regions} =
      if caught = opts[:caught],
        do: {[edge(2, 3)], [%{"nodes" => [1, 2], "handler" => 3, "exception" => caught}]},
        else: {[edge(2, 3)], []}

    nodes = [%{"kind" => "initial"}, call.("lib.Events#publish()V"), call.(saved.key)]
    nodes = nodes ++ [call.(log.key), %{"kind" => "return"}, %{"kind" => "final"}]

    place =
      method(
        orders,
        "place",
        flow(nodes, [edge(0, 1), edge(1, 2), edge(3, 4), edge(4, 5) | ways], regions)
      )

    nodes = [%{"kind" => "initial"}, call.(place.key), call.(next.key), %{"kind" => "return"}]

    handle =
      method(
        web,
        "handle",
        flow(nodes ++ [%{"kind" => "final"}], for(i <- 0..3, do: edge(i, i + 1)))
      )

    event = Element.new("message", "app", "event")

    on =
      for {{code, attributes}, i} <- Enum.with_index(listeners) do
        listener = method(class("L#{i}"), "on", code)
        {listener, Link.new("listens", listener.id, event.id, attributes)}
      end

    links =
      [
        Link.new(
          "publishes",
          place.id,
          event.id,
          Map.merge(%{"nodes" => [1]}, opts[:sent] || %{})
        )
      ] ++
        for(
          {from, to} <- [{place, saved}, {place, log}, {handle, place}, {handle, next}],
          do: Link.new("calls", from.id, to.id)
        )

    {[web, orders, place, handle, saved, next, log, event | Enum.map(on, &elem(&1, 0))],
     links ++ Enum.map(on, &elem(&1, 1))}
  end

  defp returning,
    do:
      flow([%{"kind" => "initial"}, %{"kind" => "return"}, %{"kind" => "final"}], [
        edge(0, 1),
        edge(1, 2)
      ])

  @at_once %{"synchronous" => true}
  @all %{"Orders" => :yes, "Saved" => :yes, "Next" => :yes, "Log" => :yes}

  test "after an event whose listener always throws, neither the sender nor its callers go on" do
    assert runs(events([{throwing(@ends), @at_once}])) == %{"Orders" => :yes}

    assert runs(events([{returning(), @at_once}, {throwing(@ends), @at_once}])) == %{
             "Orders" => :yes
           }

    assert runs(events([{returning(), @at_once}])) == @all
  end

  test "a sender that catches what a listener throws goes on behind its handler" do
    caught = %{"Orders" => :yes, "Next" => :yes, "Log" => :yes}
    assert runs(events([{throwing(@ends), @at_once}], caught: @ends)) == caught
    assert runs(events([{throwing(@ends), @at_once}], caught: "any")) == caught
  end

  test "a listener that runs later, only possibly, or keeps its errors does not keep the sender from going on" do
    for attributes <- [
          %{},
          %{"synchronous" => false},
          Map.put(@at_once, "errors", "contained"),
          Map.put(@at_once, "phase", "after_commit"),
          Map.put(@at_once, "condition", "#event.paid")
        ],
        do: assert(runs(events([{throwing(@ends), attributes}])) == @all)

    assert runs(events([{throwing(@ends), @at_once}], sent: %{"heuristic" => true})) == @all
  end

  test "code round a listener that catches what it throws, or runs it apart, lets the sender go on" do
    for {code, runs} <- [
          {catching(@ends), @all},
          {"async", @all},
          {"transaction", %{"Orders" => :yes}}
        ] do
      {elements, links} = events([{throwing(@ends), @at_once}])
      listener = Enum.find(elements, &(&1.key == "o.L0#on()V"))
      advice = advice(code, 0)

      round =
        Link.new("intercepts", advice.id, listener.id, %{"phase" => "around", "order" => [0, 0]})

      assert runs({[advice | elements], [round | links]}) == runs
    end
  end

  # A listener that throws, and `n` senders, each of an event that the next one listens to,
  # and all of them of one that all listen to.
  defp senders(n) do
    event = &Element.new("message", "app", "event #{&1}")
    nodes = [%{"kind" => "initial"}, %{"kind" => "call", "method" => "lib.Events#publish()V"}]

    sends =
      flow(
        nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}],
        for(i <- 0..2, do: edge(i, i + 1))
      )

    first = method(class("L"), "on", throwing(@ends))
    methods = [first | for(i <- 1..n, do: method(class("S#{i}"), "on", sends))]
    all = event.("all")

    publishes = fn m, to -> Link.new("publishes", m.id, to.id, %{"nodes" => [1]}) end

    links =
      for {m, i} <- Enum.with_index(methods), to <- [event.(i), all] do
        before = if to == all, do: all, else: event.(i - 1)
        listens = Link.new("listens", m.id, to.id, @at_once)
        if i > 0, do: [listens, publishes.(m, before)], else: [listens]
      end

    {methods ++ [all | for(i <- 0..n, do: event.(i))], List.flatten(links)}
  end

  test "events that lead on to others count once, also in a circle" do
    {elements, links} = senders(5)
    {elements, _, changed, _} = settle(elements, links)
    assert length(changed) == 5

    refute Enum.any?(elements, fn e ->
             Enum.any?(
               get_in(e.attributes, ["control_flow", "edges"]) || [],
               &(&1["to"] == 3 and e.key != "o.L#on()V")
             )
           end)
  end

  test "the work grows with the senders" do
    count = fn n ->
      {elements, links} = senders(n)
      by_id = Map.new(elements, &{&1.id, &1})
      targets = CallTargets.find(elements, links)

      SdmapTest.CallCount.total([Returns], fn ->
        Returns.settle(elements, links, targets, by_id)
      end)
    end

    assert count.(200) / count.(100) < 2.2
  end
end
