# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.ReturnsTest do
  use ExUnit.Case, async: true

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
end
