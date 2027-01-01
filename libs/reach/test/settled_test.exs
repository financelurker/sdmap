# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.SettledTest do
  # `CallTargets.settled/4` against the same found again from nothing.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.{CallTargets, Dispatch, Surely}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  ## Classes A and B implement Port.run(). The methods of App call each other, run() and
  ## boom(), which always throws: what comes after that runs only if an aspect catches it.

  @port "x.Port#run()V"
  @boom "x.App#boom(I)V"

  defp class(name, attributes \\ %{}),
    do: Element.new("unit", "app", "x." <> name, attributes: attributes)

  defp method(class, name, access, flow) do
    attributes = %{"access" => access}

    Element.new("function", "app", "#{class.key}##{name}",
      parent: class.id,
      attributes: if(flow, do: Map.put(attributes, "control_flow", flow), else: attributes)
    )
  end

  defp edge(from, to), do: %{"from" => from, "to" => to}

  defp flow(nodes, edges, returning \\ []) do
    %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    |> Map.merge(if returning == [], do: %{}, else: %{"returning" => returning})
  end

  # Node 1 makes an A, node 2 a B; what is handed over is one of them, what the caller
  # got, or unknown.
  defp value(:a), do: %{"node" => 1}
  defp value(:b), do: %{"node" => 2}
  defp value(:parameter), do: %{"parameter" => 0}
  defp value(:unknown), do: nil

  defp node(:boom, _keys), do: %{"kind" => "call", "method" => @boom}

  defp node({:try, to}, keys), do: %{"kind" => "call", "method" => elem(keys, to)}

  defp node({:port, on}, _keys),
    do: %{"kind" => "call", "method" => @port, "dispatch" => true, "on" => value(on)}

  defp node({:call, to, given}, keys),
    do: %{"kind" => "call", "method" => elem(keys, to), "from" => [value(given)]}

  # The code of a method: its steps one after the other. After a call of boom() stands the
  # way on as if it returned; what a `:try` catches goes on at the end of the code.
  defp code(steps, keys) do
    nodes = nodes(steps, keys)
    final = length(nodes)
    {throw, handler} = {final + 1, final + 2}
    steps = Enum.with_index(steps, 3)
    returning = for {:boom, i} <- steps, do: edge(i, i + 1)
    booms = for {:boom, i} <- steps, do: edge(i, throw)
    out = for _ <- Enum.take(booms, 1), do: edge(throw, final)
    on = for(i <- 0..(final - 1), do: edge(i, i + 1)) -- returning

    regions =
      for {{:try, _}, i} <- steps,
          do: %{"nodes" => [i], "handler" => handler, "exception" => "any"}

    more = for kind <- ["final", "throw", "update"], do: %{"kind" => kind}
    edges = on ++ booms ++ out ++ [edge(handler, final - 1)]
    %{flow(nodes ++ more, edges, returning) | "regions" => regions}
  end

  defp nodes(steps, keys) do
    creates = for c <- ["x.A", "x.B"], do: %{"kind" => "create", "class" => c}
    calls = for step <- steps, do: node(step, keys)
    [%{"kind" => "initial"} | creates] ++ calls ++ [%{"kind" => "return"}]
  end

  # `methods` has for each its access and steps. An aspect `:catches` what boom() throws, or
  # throws itself before a method of this number runs.
  defp map({methods, aspect_does}) do
    [port, a, b, app, aspect] =
      classes = [
        class("Port", %{"kind" => "interface"}),
        class("A", %{"interfaces" => ["x.Port"]}),
        class("B", %{"interfaces" => ["x.Port"]}),
        class("App"),
        class("Aspect")
      ]

    run = method(port, "run()V", ["public", "abstract"], nil)

    impls =
      for c <- [a, b], do: method(c, "run()V", ["public"], flow([%{"kind" => "initial"}], []))

    throws = [
      %{"kind" => "initial"},
      %{"kind" => "create", "class" => "x.Bad"},
      %{"kind" => "throw"}
    ]

    boom = method(app, "boom(I)V", ["private"], flow(throws, [edge(0, 1), edge(1, 2)]))

    keys = for {_, i} <- Enum.with_index(methods), do: "x.App#m#{i}(Lx/Port;)V"
    keys = List.to_tuple(keys)

    own =
      for {{access, steps}, i} <- Enum.with_index(methods),
          do: method(app, "m#{i}(Lx/Port;)V", access, code(steps, keys))

    around =
      method(aspect, "around()V", ["public"], %{
        flow(
          [
            %{"kind" => "initial"},
            %{"kind" => "call"},
            %{"kind" => "return"},
            %{"kind" => "update"},
            %{"kind" => "return"},
            %{"kind" => "final"}
          ],
          [edge(0, 1), edge(1, 2), edge(2, 5), edge(3, 4), edge(4, 5)]
        )
        | "regions" => [%{"nodes" => [1], "handler" => 3, "exception" => "x.Bad"}]
      })

    denies = method(aspect, "before()V", ["public"], flow(throws, [edge(0, 1), edge(1, 2)]))

    step = %{"kind" => "proceed", "nodes" => [1], "from" => 1, "to" => 1}
    around = put_in(around.attributes["steps"], [step])
    elements = classes ++ [run, boom, around, denies | impls] ++ own
    ids = Map.new(elements, &{&1.key, &1.id})

    calls =
      for m <- own,
          %{"kind" => "call", "method" => key} = n <- m.attributes["control_flow"]["nodes"],
          uniq: true,
          do: Link.new("calls", m.id, ids[key], Map.take(n, ["dispatch"]))

    links =
      for i <- impls, do: Link.new("overrides", i.id, run.id)

    order = %{"order" => [0, 0]}

    aspects =
      case aspect_does do
        nil ->
          []

        :catches ->
          [Link.new("intercepts", around.id, boom.id, Map.put(order, "phase", "around"))]

        i ->
          never = Map.merge(order, %{"phase" => "before", "proceeds" => "never"})
          [Link.new("intercepts", denies.id, Enum.at(own, i).id, never)]
      end

    {elements, calls ++ links ++ aspects}
  end

  defp settled({elements, links}, shared?),
    do: CallTargets.settled(elements, links, Map.new(elements, &{&1.id, &1}), shared?)

  defp whole({elements, links, targets, index}) do
    conditional = Surely.conditional_links(elements, links)
    again = CallTargets.find(elements, links)
    targets = %{CallTargets.with_conditional(targets, conditional) | given: again.given}
    assert targets == again
    assert index == Dispatch.index_of(elements, links, Map.new(elements, &{&1.id, &1}))
  end

  # How often everything is found.
  defp found(map) do
    {_, counts} = CallCount.by_function([Dispatch], fn -> settled(map, false) end)
    counts[{Dispatch, :index_of, 4}]
  end

  defp maps do
    steps = fn n ->
      one_of([
        constant(:boom),
        {constant(:try), integer(0..(n - 1))},
        {constant(:port), member_of([:a, :b, :parameter, :unknown])},
        {constant(:call), integer(0..(n - 1)), member_of([:a, :b, :parameter, :unknown])}
      ])
    end

    gen all(
          n <- integer(1..5),
          access <- constant(member_of([["private"], ["public"], ["public", "bridge"]])),
          methods <- list_of({access, list_of(steps.(n), max_length: 5)}, length: n),
          aspect <- one_of([constant(nil), constant(:catches), integer(0..(n - 1))])
        ) do
      map({methods, aspect})
    end
  end

  property "what calls run once the flows are right is as if found from nothing" do
    online = System.schedulers_online()
    on_exit(fn -> :erlang.system_flag(:schedulers_online, online) end)

    check all(map <- maps(), max_runs: 300) do
      once = settled(map, false)
      whole(once)
      # Nor does it depend on how many processes find it.
      for cores <- [1, System.schedulers()] do
        :erlang.system_flag(:schedulers_online, cores)
        assert settled(map, true) == once
      end
    end
  end

  test "a change of what runs is not a reason to find everything again" do
    # m1 is called from where nothing leads any more.
    map =
      map({[{["public"], [:boom, {:call, 1, :a}]}, {["public"], [{:port, :parameter}]}], nil})

    {elements, _} = map
    {_, links, _, _} = whole_of(map)
    [m0, m1] = for k <- ["m0", "m1"], do: Enum.find(elements, &(&1.key =~ k))
    refute Enum.any?(links, &({&1.from, &1.to} == {m0.id, m1.id}))
    assert found(map) == 1
  end

  test "a call that runs at fewer places reaches what these reach" do
    map =
      map({[{["public"], [{:port, :a}, {:try, 1}, {:port, :b}]}, {["public"], []}], 1})

    {elements, links} = map
    {_, _, targets, _} = whole_of(map)
    id = &by_key(elements, &1).id
    call = {id.("x.App#m0(Lx/Port;)V"), id.(@port)}
    assert CallTargets.reached(targets)[call] == [id.("x.A#run()V")]

    before = elements |> CallTargets.find(links) |> CallTargets.reached()
    assert length(before[call]) == 2
    assert found(map) == 1
  end

  test "all is found again where a call that is gone told what a method gets" do
    # m2 gets an A from m0 and a B from m1, but that call never runs.
    map =
      map(
        {[
           {["public"], [{:call, 2, :a}]},
           {["public"], [:boom, {:call, 2, :b}]},
           {["private"], [{:port, :parameter}]}
         ], nil}
      )

    {elements, links} = map
    {_, _, targets, _} = whole_of(map)
    id = &by_key(elements, &1).id
    call = {id.("x.App#m2(Lx/Port;)V"), id.(@port)}
    assert CallTargets.reached(targets)[call] == [id.("x.A#run()V")]

    before = elements |> CallTargets.find(links) |> CallTargets.reached()
    assert Enum.sort(before[call]) == Enum.sort([id.("x.A#run()V"), id.("x.B#run()V")])
    assert found(map) == 2
  end

  test "all is found again where a call that is gone told what a bridge method stands for" do
    # A.run() is a bridge: it calls one(), which an aspect never lets run, and then two().
    {elements, links} = map({[{["public"], [{:port, :a}]}, {["public"], []}], 1})

    [a, run, denied] =
      for k <- ["x.A", "x.A#run()V", "x.App#m1(Lx/Port;)V"], do: by_key(elements, k)

    empty = flow([%{"kind" => "initial"}], [])
    [one, _two] = called = for n <- ["one()V", "two()V"], do: method(a, n, ["public"], empty)
    calls = for c <- called, do: %{"kind" => "call", "method" => c.key}

    code =
      flow([%{"kind" => "initial"} | calls] ++ [%{"kind" => "return"}], [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3)
      ])

    bridge = %{run | attributes: %{"access" => ["public", "bridge"], "control_flow" => code}}

    links =
      for(c <- called, do: Link.new("calls", run.id, c.id)) ++
        for l <- links,
            do: if(l.to == denied.id, do: Link.new(l.type, l.from, one.id, l.attributes), else: l)

    map = {called ++ [bridge | List.delete(elements, run)], links}
    {elements, _, targets, _} = whole_of(map)
    call = {by_key(elements, "x.App#m0(Lx/Port;)V").id, by_key(elements, @port).id}
    assert CallTargets.reached(targets)[call] == [one.id]
    assert found(map) == 2
  end

  test "what is found again grows with the map" do
    # Each of n methods calls run() behind a call that an aspect ends, and the last one.
    [small, large] =
      for n <- [100, 200] do
        steps = [{:port, :a}, {:try, n}, {:call, n, :a}, {:port, :b}]

        map =
          map(
            {List.duplicate({["public"], steps}, n) ++ [{["private"], [{:port, :parameter}]}], n}
          )

        assert found(map) == 1
        CallCount.total([CallTargets, Dispatch], fn -> settled(map, false) end)
      end

    assert large / small < 2.5
  end

  defp by_key(elements, key), do: Enum.find(elements, &(&1.key == key))

  defp whole_of(map) do
    settled = settled(map, false)
    whole(settled)
    settled
  end
end
