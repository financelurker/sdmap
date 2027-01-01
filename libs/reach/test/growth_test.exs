# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.GrowthTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.{CallTargets, Chains, Dispatch, Entries, Flow}
  alias SdmapReach.{Interceptions, MethodRun, Order, Origins, Passing, Returns}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapTest.CallCount

  test "the targets of n callers of an interface with n implementations grow with n" do
    assert growth(&interface/1) < 2.5
  end

  test "what n subclasses run of a method of their super class grows with n" do
    assert growth(&super_class/1) < 2.5
  end

  test "what n calls run for sure, where n classes inherit the one implementation, grows with n" do
    links = &(&1 |> implemented_once() |> elem(1))
    find = &Dispatch.certain(&1, links.(div(map_size(&1.classes), 2) - 1))
    assert growth(&implemented_once/1, Dispatch, find) < 2.5
  end

  test "the objects of n calls on what n callers hand over grow with n" do
    find = fn %{functions: %{"x.Base#step()V" => step}} = index ->
      Passing.find(index, [Aspect.intercepts("a", step.id, phase: "before", mechanism: "proxy")])
    end

    assert growth(&handed/1, Passing, find) < 2.5
  end

  test "for which of n classes a link holds at n calls grows with n" do
    links = &(&1 |> inherited() |> elem(1))
    find = &Passing.find(&1, links.(map_size(&1.classes) - 2))
    assert growth(&inherited/1, Passing, find) < 2.5
  end

  test "the entries of a method that n callers share grow with n" do
    one = fn n ->
      with {methods, steps, entries} <- shared(n), do: {[hd(methods)], steps, entries}
    end

    assert origins(one) < 2.5
  end

  test "the entries of n methods that each serve one of n callers grow with n" do
    assert origins(&narrowed/1) < 2.5
  end

  test "the objects of n variables, each made of the one before in two branches, grow with n" do
    # By a method of the map, and by one outside it, which may give back what it gets.
    for pick <- ["x.App#pick(Lx/Port;Lx/Port;)Lx/Port;", "y.Lib#pick(Lx/Port;Lx/Port;)Lx/Port;"] do
      [small, large] =
        for n <- [4, 8] do
          {elements, links} = one_after_another(n, pick)
          by_id = Map.new(elements, &{&1.id, &1})

          CallCount.total([Dispatch, Entries], fn ->
            {_, links, targets, index} = CallTargets.settled(elements, links, by_id)
            assert {[_ | _], _} = Entries.calls(links, targets, index)
          end)
        end

      assert large / small < 2.5
    end
  end

  test "what sets off an aspect round n methods, each called by n others, grows with n" do
    # Half of the callers call the method on `this`, past the proxy.
    [small, large] =
      for n <- [100, 200] do
        {elements, links} = proxied(n)
        targets = CallTargets.find(elements, links)

        CallCount.total([Interceptions, CallTargets, Chains, Origins], fn ->
          [aspect] = for %{key: "x.Aspect#" <> _, id: id} <- elements, do: id
          entries = for %{key: "x.Caller" <> _} = e <- elements, e.type == "function", do: e
          entries = for e <- entries, do: %{entry: e.key, method: e.id, calls: nil}
          chains = Chains.new(elements, links, targets, entries)
          assert %{found: [_ | _], cut: false} = Origins.find(chains, aspect, 20_000)
        end)
      end

    assert large / small < 2.5
  end

  test "when a method uses n contracts at n places, also after its returns, grows with n" do
    method = Element.new("function", "app", "x.A#go()V", name: "go()")

    [small, large] =
      for n <- [100, 200] do
        # if (a) { b(); return x; } n times: a request at each call, a forward at each return.
        nodes = [%{"kind" => "initial"}] ++ Enum.flat_map(1..n, &returned/1)
        edges = Enum.flat_map(0..(n - 1), &returned(&1, 3 * n + 1))
        edges = [%{"from" => 0, "to" => 1} | edges]
        flow = %{"nodes" => nodes ++ [%{"kind" => "final"}], "edges" => edges, "regions" => []}
        method = %{method | attributes: %{"control_flow" => flow}}

        uses =
          for i <- 1..n, phase <- [%{}, %{"phase" => "after_returning"}] do
            Link.new("requests", method.id, "#{i}", Map.put(phase, "lines", [i]))
          end

        CallCount.total([Flow, MethodRun, Order], fn ->
          read = MethodRun.read(method)
          for use <- uses, do: assert({[_], [_ | _]} = MethodRun.use(read, use, method))
          Order.in_order(Enum.map(uses, &{&1}), flow, & &1)
        end)
      end

    assert large / small < 2.5
  end

  defp returned(i) do
    for {kind, more} <- [
          {"decision", %{"condition" => "a"}},
          {"call", %{"method" => "x.B#b()V"}},
          {"return", %{}}
        ],
        do: Map.merge(%{"kind" => kind, "line" => i}, more)
  end

  defp returned(i, final) do
    at = 3 * i + 1
    edge = &Map.merge(%{"from" => at + &1, "to" => &2}, &3)

    [
      edge.(0, at + 1, %{"guard" => "true"}),
      edge.(0, at + 3, %{"guard" => "false"}),
      edge.(1, at + 2, %{}),
      edge.(2, final, %{})
    ]
  end

  test "where n callers go on after calls that an aspect ends grows with n" do
    [small, large] =
      for n <- [100, 200] do
        {elements, links} = denied(n)
        targets = CallTargets.find(elements, links)
        by_id = Map.new(elements, &{&1.id, &1})

        CallCount.total(Returns, fn ->
          {_elements, _links, _changed, gone} = Returns.settle(elements, links, targets, by_id)
          assert length(gone) == n
        end)
      end

    assert large / small < 2.5
  end

  # n methods, each called by one that then calls another, which advice
  # that always throws keeps from it.
  defp denied(n) do
    [service, caller, aspect] = for c <- ~w(x.Service x.Caller x.Aspect), do: class(c)

    flow = fn nodes ->
      edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
      flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
      %{"control_flow" => flow}
    end

    deny = method(aspect, "deny", flow.([%{"kind" => "initial"}, %{"kind" => "throw"}]))
    last = method(service, "last")

    {elements, links} =
      Enum.map(1..n, fn i ->
        run = method(service, "run#{i}")
        calls = for m <- [run, last], do: %{"kind" => "call", "method" => m.key}
        nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "return"}, %{"kind" => "final"}]
        call = method(caller, "call#{i}", flow.(nodes))

        {[run, call],
         [
           Link.new("calls", call.id, run.id),
           Link.new("calls", call.id, last.id),
           Aspect.intercepts(deny.id, run.id, phase: "before", mechanism: "weaving")
         ]}
      end)
      |> Enum.unzip()

    {[service, caller, aspect, deny, last | Enum.concat(elements)], Enum.concat(links)}
  end

  # The interface of `interface/1`, with an aspect round each implementation, and
  # n methods of its first class that call it on `this`.
  defp proxied(n) do
    {elements, links} = interface(n)
    [run] = for %{key: "x.Port#run" <> _} = e <- elements, do: e

    [first | _] =
      for %{key: "x.Port" <> _, type: "unit"} = e <- elements, e.key != "x.Port", do: e

    own = for i <- 1..n, do: method(first, "own#{i}", calls(run, %{"on" => %{"this" => true}}))
    aspect = class("x.Aspect")
    audit = method(aspect, "audit")
    callers = own ++ for %{key: "x.Caller" <> _, type: "function"} = e <- elements, do: e

    {elements ++ [aspect, audit | own],
     links ++
       for(m <- callers, do: Link.new("calls", m.id, run.id, %{"dispatch" => true})) ++
       for %{type: "implements", from: id} <- links do
         Aspect.intercepts(audit.id, id, phase: "before", mechanism: "proxy")
       end}
  end

  # n callers of an interface, on a field of their own. Every other field names
  # its bean, one of n classes that extend the one that implements it.
  defp implemented_once(n) do
    port = class("x.Port", %{"kind" => "interface"})
    one = class("x.One", %{"interfaces" => ["x.Port"]})
    [run, runs] = for c <- [port, one], do: method(c, "run")
    run = %{run | attributes: %{"access" => ["abstract"]}}
    field = %{"field" => "port", "of" => %{"this" => true}}

    {elements, injects} =
      for i <- 1..n do
        below = class("x.Below#{i}", %{"super" => "x.One"})
        fields = [%{"name" => "port", "type" => "x.Port"}]
        caller = class("x.Caller#{i}", %{"fields" => fields})
        call = method(caller, "go", calls(run, %{"on" => field}))
        points = [%{"field" => "port", "beans" => [below.key]}]
        injects = Link.new("injects", caller.id, port.id, %{"points" => points})
        {[below, caller, call], if(rem(i, 2) == 0, do: [injects], else: [])}
      end
      |> Enum.unzip()

    {[port, one, run, runs | Enum.concat(elements)],
     [Link.new("implements", runs.id, run.id) | Enum.concat(injects)]}
  end

  # An entry that runs Port.run() on the last of n variables: each is what `pick`
  # gives for the one before, taken twice, in one of two branches.
  defp one_after_another(n, pick) do
    [port, app | made] =
      units =
      [class("x.Port", %{"kind" => "interface"}), class("x.App")] ++
        for name <- ["x.A", "x.B"], do: class(name, %{"interfaces" => ["x.Port"]})

    run = method(port, "run", %{"access" => ["abstract"]})
    runs = for c <- made, do: method(c, "run", %{"control_flow" => %{"nodes" => []}})
    before = &%{"one_of" => [%{"node" => 2 * &1}, %{"node" => 2 * &1 + 1}]}

    picks =
      for i <- 1..n, _ <- 1..2 do
        value = before.(i - 1)
        %{"kind" => "call", "method" => pick, "on" => nil, "from" => [value, value]}
      end

    call = %{"kind" => "call", "method" => run.key, "dispatch" => true, "on" => before.(n)}
    new = for c <- made, do: %{"kind" => "create", "class" => c.key}
    go = method(app, "go", %{"control_flow" => %{"nodes" => new ++ picks ++ [call]}})
    either = %{"one_of" => [%{"parameter" => 0}, %{"parameter" => 1}]}
    back = %{"control_flow" => %{"nodes" => [%{"kind" => "return", "value" => either}]}}

    own =
      Element.new("function", "s", "x.App#pick(Lx/Port;Lx/Port;)Lx/Port;",
        name: "pick()",
        parent: app.id,
        attributes: Map.put(back, "parameters", ["x.Port", "x.Port"])
      )

    contract = Element.new("operation", "s", "http GET /", name: "GET /")

    links =
      [
        Link.new("exposes", go.id, contract.id),
        Link.new("calls", go.id, run.id, %{"dispatch" => true})
      ] ++
        for(r <- runs, do: Link.new("overrides", r.id, run.id)) ++
        if(pick == own.key, do: [Link.new("calls", go.id, own.id)], else: [])

    {units ++ [run, go, own, contract | runs], links}
  end

  # As `growth/3`, for the entries that methods are set off from.
  defp origins(calls) do
    [small, large] =
      for n <- [200, 400] do
        {methods, steps, entries} = calls.(n)

        CallCount.total([Chains, Origins], fn ->
          chains = Chains.of_calls(steps, entries, [])
          assert Enum.sum_by(methods, &length(Origins.find(chains, &1, 20_000).found)) == n
        end)
      end

    large / small
  end

  # n entries, whose methods all call `hub`, which calls n methods.
  defp shared(n) do
    steps = Map.new(1..n, &{"c#{&1}", ["hub"]})
    methods = for i <- 1..n, do: "m#{i}"
    entries = for i <- 1..n, do: %{entry: "e#{i}", method: "c#{i}", calls: nil}
    {methods, Map.put(steps, "hub", methods), entries}
  end

  # The same, where the calls of each entry name one of the n methods.
  defp narrowed(n) do
    {methods, steps, entries} = shared(n)
    named = for {e, m} <- Enum.zip(entries, methods), do: %{e | calls: %{"hub" => [m]}}
    {methods, steps, named}
  end

  # How many times as many function calls 200 classes take as 100.
  defp growth(map, module \\ Dispatch, find \\ nil),
    do: count(map.(200), module, find) / count(map.(100), module, find)

  defp count({elements, links}, module, find) do
    CallCount.total(module, fn ->
      index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
      reached = if find, do: find.(index), else: Dispatch.reached(index, elements)
      assert map_size(reached) > 0
      Dispatch.variants(index)
    end)
  end

  # Base.run(), which n classes inherit, with n methods that call it on an
  # object that the map does not place, and an aspect for all of them.
  defp inherited(n) do
    base = class("x.Base")
    run = method(base, "run")
    heirs = for i <- 1..n, do: class("x.Heir#{i}", %{"super" => "x.Base"})
    user = class("x.User")
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true}

    callers =
      for i <- 1..n,
          do: method(user, "go#{i}", %{"control_flow" => %{"nodes" => [call]}})

    objects = [base | heirs] |> Enum.map(& &1.key) |> Enum.sort()

    link =
      Link.new("intercepts", run.id, run.id, %{
        "mechanism" => "proxy",
        "scope" => %{"objects" => objects}
      })

    calls = for c <- callers, do: Link.new("calls", c.id, run.id, %{"dispatch" => true})
    {[base, run, user] ++ heirs ++ callers, [link | calls]}
  end

  # Port.run() with n classes that implement it, and n that call it on an
  # object that the map does not place.
  defp interface(n) do
    port = class("x.Port", %{"kind" => "interface"})
    run = method(port, "run", %{"access" => ["public", "abstract"]})

    implementing =
      for i <- 1..n do
        c = class("x.Port#{i}", %{"interfaces" => ["x.Port"]})
        {c, method(c, "run")}
      end

    calling =
      for i <- 1..n do
        c = class("x.Caller#{i}")
        {c, method(c, "go", calls(run, %{}))}
      end

    links = for {_, m} <- implementing, do: Link.new("implements", m.id, run.id)
    {[port, run | pairs(implementing ++ calling)], links}
  end

  # Base.go() calls step() on `this`, which n subclasses override.
  defp super_class(n) do
    base = class("x.Base", %{"access" => ["public", "abstract"]})
    step = method(base, "step", %{"access" => ["protected", "abstract"]})
    go = method(base, "go", calls(step, %{"this" => true}))

    below =
      for i <- 1..n do
        c = class("x.Sub#{i}", %{"super" => "x.Base"})
        {c, method(c, "step")}
      end

    links = for {_, m} <- below, do: Link.new("overrides", m.id, step.id)
    {[base, step, go | pairs(below)], links}
  end

  # Base.go() calls step() on its object and on what a private method gets,
  # which n methods call with `this`; that one makes n calls on it.
  defp handed(n) do
    base = class("x.Base")
    step = method(base, "step", %{"access" => ["public"]})
    on = %{"kind" => "call", "method" => step.key, "on" => %{"parameter" => 0}}

    nodes = [%{"kind" => "initial"} | List.duplicate(on, n)]

    all =
      Element.new("function", "s", "x.Base#all(Lx/Base;)V",
        name: "all(Base)",
        parent: base.id,
        attributes: %{"access" => ["private"], "control_flow" => %{"nodes" => nodes}}
      )

    callers =
      for i <- 1..n,
          do: method(base, "go#{i}", calls(all, %{"from" => [%{"this" => true}]}))

    sub = class("x.Sub", %{"super" => "x.Base"})
    own = method(sub, "step")

    links = [
      Link.new("overrides", own.id, step.id)
      | for(m <- callers, do: Link.new("calls", m.id, all.id))
    ]

    {[base, sub, step, own, all | callers], links}
  end

  defp pairs(list), do: Enum.flat_map(list, &Tuple.to_list/1)

  defp calls(called, more) do
    call = Map.merge(%{"kind" => "call", "method" => called.key, "dispatch" => true}, more)
    %{"control_flow" => %{"nodes" => [%{"kind" => "initial"}, call]}}
  end

  defp class(key, attributes \\ %{}),
    do: Element.new("unit", "s", key, name: key, attributes: attributes)

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", "#{class.key}##{name}()V",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end
end
