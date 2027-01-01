# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryDispatchedTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Dispatched, Index}
  alias SdmapReach.{CallTargets, Dispatch}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp class(key, attributes \\ %{}), do: el("unit", key, name: key, attributes: attributes)

  defp method(class, name, attributes) do
    el("function", "#{class.key}##{name}", name: name, parent: class.id, attributes: attributes)
  end

  defp contract(type, technology, address) do
    el(type, Contract.key(technology, nil, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, nil, address)
      }
    )
  end

  defp code(nodes \\ []) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
    %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
  end

  defp call(method, more),
    do: Map.merge(%{"kind" => "call", "method" => method.key, "dispatch" => true}, more)

  # GET /go runs Caller.go(), which calls Api.run() on an Impl: that runs
  # Impl.run() or Sub.run() below it, not Other.run(). Proxied is an
  # interface below Api that the map has no class for. Caller.any() makes
  # the same call on any Api. Api.handle(Object) is implemented by the
  # bridge of Impl, which calls Impl.handle(String).
  defp map do
    api = class("a.Api", %{"kind" => "interface"})
    impl = class("a.Impl", %{"interfaces" => ["a.Api"]})
    sub = class("a.Sub", %{"super" => "a.Impl"})
    other = class("a.Other", %{"interfaces" => ["a.Api"]})
    proxied = class("a.Proxied", %{"kind" => "interface", "interfaces" => ["a.Api"]})
    caller = class("a.Caller")
    abstract = %{"access" => ["public", "abstract"]}

    run = method(api, "run()V", abstract)
    handle = method(api, "handle(Ljava/lang/Object;)V", abstract)
    impl_run = method(impl, "run()V", code())
    sub_run = method(sub, "run()V", code())
    other_run = method(other, "run()V", code())
    proxied_run = method(proxied, "run()V", abstract)
    typed = method(impl, "handle(Ljava/lang/String;)V", code())

    bridge =
      method(
        impl,
        "handle(Ljava/lang/Object;)V",
        Map.put(code(), "access", ["public", "synthetic", "bridge"])
      )

    go = method(caller, "go()V", code([call(run, %{"receiver" => "a.Impl", "line" => 3})]))
    any = method(caller, "any()V", code([call(run, %{"line" => 7})]))
    pass = method(caller, "pass()V", code([call(handle, %{"line" => 9})]))

    entries = for path <- ~w(/go /any /pass), do: contract("operation", "http", "GET " <> path)
    tables = for name <- ~w(impl sub other proxied typed), do: contract("dataset", "sql", name)
    [get_go, get_any, get_pass] = entries
    [t_impl, t_sub, t_other, t_proxied, t_typed] = tables

    links = [
      Link.new("exposes", go.id, get_go.id),
      Link.new("exposes", any.id, get_any.id),
      Link.new("exposes", pass.id, get_pass.id),
      Link.new("calls", go.id, run.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", any.id, run.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", pass.id, handle.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", bridge.id, typed.id, %{"order" => 0}),
      Link.new("implements", impl_run.id, run.id),
      Link.new("implements", other_run.id, run.id),
      Link.new("implements", bridge.id, handle.id),
      Link.new("overrides", sub_run.id, impl_run.id),
      Link.new("overrides", proxied_run.id, run.id),
      Link.new("writes", impl_run.id, t_impl.id),
      Link.new("writes", sub_run.id, t_sub.id),
      Link.new("writes", other_run.id, t_other.id),
      Link.new("reads", proxied_run.id, t_proxied.id),
      Link.new("writes", typed.id, t_typed.id)
    ]

    elements =
      [api, impl, sub, other, proxied, caller, run, handle, impl_run, sub_run, other_run] ++
        [proxied_run, typed, bridge, go, any, pass] ++ entries ++ tables

    {Enum.sort_by(elements, & &1.id), Enum.sort_by(links, &Link.sort_key/1)}
  end

  defp id(elements, key), do: Enum.find(elements, &(&1.key == key)).id

  defp keys(elements, ids),
    do: elements |> Enum.filter(&(&1.id in ids)) |> Enum.map(& &1.key) |> Enum.sort()

  defp reached(page), do: page.items |> Enum.map(&{&1.element.key, &1.dispatch}) |> Enum.sort()

  defp effects(elements, links, ref) do
    {:ok, result} = Query.impact(elements, links, ref, [])
    result.downstream |> Enum.map(&{&1.link.type, &1.element.name}) |> Enum.sort()
  end

  defp triggers(elements, links, ref) do
    {:ok, result} = Query.impact(elements, links, ref, [])
    result.upstream.items |> Enum.map(& &1.entry.name) |> Enum.sort()
  end

  defp mark(elements, links), do: Dispatched.mark(links, CallTargets.find(elements, links))

  test "mark puts on a dispatched call what its places reach; split takes it off again" do
    {elements, links} = map()
    marked = mark(elements, links)
    {plain, reaches} = Dispatched.split(marked)

    assert plain == links
    assert mark(elements, marked) == marked

    go = id(elements, "a.Caller#go()V")
    run = id(elements, "a.Api#run()V")
    assert keys(elements, reaches[{go, run}]) == ["a.Impl#run()V", "a.Sub#run()V"]
    assert reaches[{go, run}] == Enum.sort(reaches[{go, run}])

    # A bridge stands for the method it calls.
    pass = id(elements, "a.Caller#pass()V")
    handle = id(elements, "a.Api#handle(Ljava/lang/Object;)V")
    assert keys(elements, reaches[{pass, handle}]) == ["a.Impl#handle(Ljava/lang/String;)V"]

    # The same as the resolution gives for the places of the call.
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    assert reaches == Dispatch.reached(index, elements)
  end

  test "a chain follows what a method does for the constant of a call" do
    # drop() { finish(true); }: finish(b) { if (b) remove(); else close(); }
    app = class("a.App")
    tables = for name <- ~w(removed closed), do: contract("dataset", "sql", name)

    [remove, close] =
      for name <- ~w(remove close), do: method(app, "#{name}()V", code())

    given = &%{"tests" => %{"parameter" => 0}, &1 => [%{"constant" => "0"}]}
    called = for m <- [remove, close], do: %{"kind" => "call", "method" => m.key}
    ends = [%{"kind" => "initial"}, %{"kind" => "decision"}] ++ called ++ [%{"kind" => "final"}]

    edges = [
      %{"from" => 0, "to" => 1},
      %{"from" => 1, "to" => 2, "guard" => "true", "given" => given.("not_in")},
      %{"from" => 1, "to" => 3, "guard" => "false", "given" => given.("in")},
      %{"from" => 2, "to" => 4},
      %{"from" => 3, "to" => 4}
    ]

    finish =
      method(app, "finish(Z)V", %{"control_flow" => %{"nodes" => ends, "edges" => edges}})

    give = %{"kind" => "call", "method" => finish.key, "from" => [%{"constant" => "1"}]}
    drop = method(app, "drop()V", code([give]))

    links =
      [Link.new("calls", drop.id, finish.id, %{"order" => 0})] ++
        for(
          {m, i} <- [{remove, 0}, {close, 1}],
          do: Link.new("calls", finish.id, m.id, %{"order" => i})
        ) ++
        for({m, t} <- Enum.zip([remove, close], tables), do: Link.new("writes", m.id, t.id))

    elements = Enum.sort_by([app, remove, close, finish, drop | tables], & &1.id)
    links = links |> Enum.sort_by(&Link.sort_key/1) |> then(&mark(elements, &1))

    assert effects(elements, links, drop.id) == [{"writes", "removed"}]
    assert effects(elements, links, finish.id) == [{"writes", "closed"}, {"writes", "removed"}]
    {:ok, up} = Query.impact(elements, links, List.last(tables).id, [])
    refute drop.key in Enum.map(up.upstream.items, & &1.entry.key)

    index = Index.new(elements, links)
    assert Index.shown(index, drop.id) == drop
    assert [%{to: variant}] = Index.followed(index, drop.id)
    assert variant != finish.id
    assert [%{to: only}] = Index.followed(index, variant)
    assert only == remove.id
    assert Index.followed(index, close.id) == Index.links(index, :out, close.id)
    assert {:ok, %{element: ^drop}} = Query.show(index, [], drop.id)
    Index.delete(index)
  end

  test "a chain follows what the constant of a call picks" do
    # close() { run("close"); } run(name) { jobs.get(name).run(); }
    app = class("a.App")
    tables = for name <- ~w(opened closed), do: contract("dataset", "sql", name)
    jobs = for name <- ~w(openJob closeJob), do: method(app, "#{name}()V", code())

    of =
      for {m, k} <- Enum.zip(jobs, ~w(open close)),
          do: %{"is" => %{"constant" => k}, "runs" => m.key}

    call = %{
      "kind" => "call",
      "method" => "java.lang.Runnable#run()V",
      "handed" => Enum.map(jobs, & &1.key),
      "picks" => %{"tests" => %{"parameter" => 0}, "of" => of}
    }

    run = method(app, "run(Ljava/lang/String;)V", code([call]))
    give = %{"kind" => "call", "method" => run.key, "from" => [%{"constant" => "close"}]}
    close = method(app, "close()V", code([give]))

    links =
      [Link.new("calls", close.id, run.id, %{"order" => 0})] ++
        for(m <- jobs, do: Link.new("calls", run.id, m.id, %{"order" => 0, "handed" => true})) ++
        for({m, t} <- Enum.zip(jobs, tables), do: Link.new("writes", m.id, t.id))

    elements = Enum.sort_by([app, run, close | jobs ++ tables], & &1.id)
    links = links |> Enum.sort_by(&Link.sort_key/1) |> then(&mark(elements, &1))

    assert effects(elements, links, run.id) == [{"writes", "closed"}, {"writes", "opened"}]
    {:ok, result} = Query.impact(elements, links, close.id, [])
    assert [%{possible: false, element: %{name: "closed"}}] = result.downstream
  end

  test "no answer shows the mark" do
    {elements, links} = map()
    marked = mark(elements, links)
    index = Index.new(elements, marked)

    for %Element{id: id} <- elements do
      opts = [direction: :both, depth: 2]
      assert Query.links(elements, marked, id, opts) == Query.links(elements, links, id, opts)
      assert Query.links(index, [], id, opts) == Query.links(elements, links, id, opts)
      assert Query.show(elements, marked, id) == Query.show(elements, links, id)

      with {:ok, _, page} <- Query.chain(elements, marked, id, []) do
        assert Enum.all?(page.items, &(&1.link in links))
      end
    end

    Index.delete(index)
  end

  test "merged joins the marks of calls that become one link" do
    marked = &Link.new("calls", "f", "t", %{"dispatch" => true, "sdmap.reaches" => &1})
    open = Link.new("calls", "f", "t", %{"dispatch" => true})
    direct = Link.new("calls", "f", "t", %{})
    ids = fn links -> links |> Dispatched.split() |> elem(1) |> Map.get({"f", "t"}) end
    join = &[%{open | attributes: Dispatched.merged(%{"dispatch" => true}, &1, "t")}]

    assert ids.(join.([marked.(["b"]), marked.(["a", "b"])])) == ["a", "b"]
    # A call that is not dispatched reaches the called method itself.
    assert ids.(join.([marked.(["a"]), direct])) == ["a", "t"]
    # One call that may reach every method: so may the link.
    assert ids.(join.([marked.(["a"]), open])) == nil
    assert ids.(join.([direct])) == nil
    # A link that is not dispatched has no mark.
    assert Dispatched.merged(%{"sdmap.reaches" => ["a"]}, [marked.(["a"])], "t") == %{}
  end

  # Base.on() listens to a channel and calls handle() on `this`; First and
  # Second extend Base, and the handle() of each writes a table.
  defp listener_map(beans) do
    base = class("b.Base", %{"access" => ["abstract"]})
    [first, second] = for key <- ["b.First", "b.Second"], do: class(key, %{"super" => "b.Base"})
    handle = method(base, "handle()V", %{"access" => ["abstract"]})
    [first_handle, second_handle] = for c <- [first, second], do: method(c, "handle()V", code())
    on = method(base, "on()V", code([call(handle, %{"this" => true})]))
    channel = contract("channel", "events", "b.Event")
    [a, b] = for name <- ["a", "b"], do: contract("dataset", "sql", name)

    links = [
      Link.new("listens", on.id, channel.id, beans),
      Link.new("calls", on.id, handle.id, %{"order" => 0, "dispatch" => true}),
      Link.new("implements", first_handle.id, handle.id),
      Link.new("implements", second_handle.id, handle.id),
      Link.new("writes", first_handle.id, a.id),
      Link.new("writes", second_handle.id, b.id)
    ]

    elements = [base, first, second, handle, first_handle, second_handle, on, channel, a, b]
    {Enum.sort_by(elements, & &1.id), Enum.sort_by(links, &Link.sort_key/1)}
  end

  test "what a method entered on several beans reaches on this is sure for each bean" do
    possible = fn beans, more ->
      {elements, links} = listener_map(beans)
      links = Enum.sort_by(links ++ more.(elements), &Link.sort_key/1)
      marked = mark(elements, links)
      assert {^links, _reaches} = Dispatched.split(marked)

      {:ok, result} = Query.impact(elements, marked, "b.Event", [])
      Enum.sort(for e <- result.downstream, do: {e.element.name, e.possible})
    end

    none = fn _elements -> [] end
    assert possible.(%{}, none) == [{"a", true}, {"b", true}]
    assert possible.(%{"beans" => ["b.First", "b.Second"]}, none) == [{"a", false}, {"b", false}]
    assert possible.(%{"beans" => ["b.First"]}, none) == [{"a", false}, {"b", true}]

    # Code that calls the method too may do so on any object.
    called = fn elements ->
      [Link.new("calls", id(elements, "b.First#handle()V"), id(elements, "b.Base#on()V"))]
    end

    assert possible.(%{"beans" => ["b.First", "b.Second"]}, called) == [{"a", true}, {"b", true}]
  end

  test "a call that serves a contract which several applications offer is as sure as without them" do
    {elements, links} = listener_map(%{"beans" => ["b.First", "b.Second"]})
    [channel] = for %{type: "channel"} = e <- elements, do: e

    copy =
      Element.new(
        "channel",
        "other",
        channel.key,
        Map.to_list(Map.take(channel, [:name, :attributes]))
      )

    send = method(class("b.Sender"), "send()V", code())
    sent = for c <- [channel, copy], do: Link.new("publishes", send.id, c.id)

    elements = Enum.sort_by([copy, send | elements], & &1.id)
    links = Enum.sort_by(sent ++ links, &Link.sort_key/1)
    {:ok, result} = Query.impact(elements, mark(elements, links), "b.Sender#send()V", [])

    found =
      for %{element: %{type: "dataset"}} = e <- result.downstream,
          do: {e.element.name, e.possible}

    assert Enum.sort(found) == [{"a", false}, {"b", false}]
  end

  test "a chain follows only the calls that serve its entry, forwards and backwards" do
    {elements, links} = listener_map(%{"beans" => ["b.First"]})
    on = id(elements, "b.Base#on()V")
    other = contract("channel", "events", "b.Other")
    elements = Enum.sort_by([other | elements], & &1.id)
    links = [Link.new("listens", on, other.id, %{"beans" => ["b.Second"]}) | links]

    by_id = Map.new(elements, &{&1.id, &1})
    {_elements, links, targets, reach} = CallTargets.settled(elements, links, by_id)

    links =
      links
      |> SdmapReach.Entries.calls(targets, reach)
      |> elem(0)
      |> Enum.sort_by(&Link.sort_key/1)

    index = Index.new(elements, mark(elements, links))

    effects = fn ref ->
      {:ok, result} = Query.impact(index, [], ref, [])
      for e <- result.downstream, do: {e.element.name, e.possible}
    end

    assert effects.("b.Event") == [{"a", false}]
    assert effects.("b.Other") == [{"b", false}]
    # The method itself runs on both.
    assert effects.("b.Base#on()V") |> Enum.map(&elem(&1, 0)) |> Enum.sort() == ["a", "b"]

    assert triggers(elements, links, "a") == ["b.Event"]
    assert triggers(elements, links, "b") == ["b.Other"]
    assert triggers(elements, links, "b.Base#on()V") == ["b.Event", "b.Other"]

    paths = fn to ->
      {:ok, found} = Query.path(index, [], "b.Event", to, [])
      length(found.paths)
    end

    assert {paths.("a"), paths.("b")} == {1, 0}

    for {data, links} <- [{index, []}, {elements, links}],
        {event, table} <- [{"b.Event", "a"}, {"b.Other", "b"}],
        opts <- [[], [abstract: fn _id -> nil end]] do
      {:ok, _, page} = Query.chain(data, links, event, opts)
      assert for(%{element: %{type: "dataset", name: n}} <- page.items, do: n) == [table]
    end

    Index.delete(index)
  end

  # The contracts of an entry, each with the condition of its use.
  defp conditions({elements, links}, entry) do
    index = Index.new(elements, links)
    opts = [abstract: fn _id -> nil end]
    {:ok, _, page} = Query.chain(index, [], entry, opts)
    assert {:ok, _, ^page} = Query.chain(elements, links, entry, opts)
    Index.delete(index)

    for %{element: %{type: "dataset", name: name}} = step <- page.items,
        do: {name, step.condition, for(%{method: nil, condition: c} <- step.path, do: c)}
  end

  test "with abstractions, what one of several methods does is under a condition" do
    {elements, links} = map()
    links = mark(elements, links)
    may = fn n -> {String.downcase(n), [goes_to(n)], [[goes_to(n)]]} end

    assert conditions({elements, links}, "GET /any") ==
             for(n <- ~w(Impl Other Proxied Sub), do: may.(n))

    assert conditions({elements, links}, "GET /go") ==
             for(n <- ~w(Impl Proxied Sub), do: may.(n))

    # The map does not know on what object: `impact` calls it possible too.
    assert conditions({elements, links}, "GET /pass") == [
             {"typed", [goes_to("Impl")], [[goes_to("Impl")]]}
           ]
  end

  test "classes of the same name are told apart, and a condition is said once" do
    {elements, links} = map()
    names = %{"a.Impl" => "Impl", "a.Other" => "Impl", "a.Sub" => "Sub"}
    elements = for e <- elements, do: %{e | name: names[e.key] || e.name}

    # Sub.run() makes the same call on any Api again.
    [sub, run, other] = for key <- ~w(a.Sub a.Api a.Other), do: id(elements, "#{key}#run()V")
    api = Enum.find(elements, &(&1.id == run))
    again = code([call(api, %{"line" => 9})])
    elements = for e <- elements, do: if(e.id == sub, do: %{e | attributes: again}, else: e)
    links = [Link.new("calls", sub, run, %{"order" => 0, "dispatch" => true}) | links]

    # Only it leads to Other.run() now.
    links = mark(elements, Enum.reject(links, &(&1.from == other and &1.type == "writes")))

    found =
      for {name, condition, _path} <- conditions({elements, links}, "GET /any"),
          do: {name, condition}

    # Sub.run() leads to Impl.run() too, and to itself.
    assert {"impl", ["if the call goes to Sub or a.Impl"]} in found
    assert {"sub", ["if the call goes to Sub"]} in found
  end

  test "code round every method that a call may run is as sure as the call" do
    {elements, links} = map()
    [round, audit] = for n <- ~w(round audit), do: el("function", "x.Aspect##{n}()V", name: n)
    logs = for n <- ~w(all_log one_log), do: contract("dataset", "sql", n)
    runs = for n <- ~w(Impl Other Proxied Sub), do: id(elements, "a.#{n}#run()V")
    around = &SdmapSdk.Aspect.intercepts(&1.id, &2, phase: "before", mechanism: "proxy")
    [all, one] = logs

    links =
      [
        Link.new("writes", round.id, all.id),
        Link.new("writes", audit.id, one.id),
        around.(audit, hd(runs)) | Enum.map(runs, &around.(round, &1))
      ] ++ links

    elements = [round, audit | logs] ++ elements
    found = conditions({elements, mark(elements, links)}, "GET /any")

    assert {"all_log", :always, []} in found
    assert {"one_log", [goes_to("Impl")], [[goes_to("Impl")]]} in found
  end

  # A map of the methods of `go`: `calls` as `{from, to}`, or `{from, to, :if}`
  # where the method decides whether it makes the call, `runs` as `{from,
  # the classes that its call of Port.run() may go to}`, and what writes.
  defp shared(calls, runs, writes) do
    port = method(class("s.Port", %{"kind" => "interface"}), "run()V", %{})
    classes = for {_, to} <- runs, c <- to, uniq: true, do: c
    units = Map.new(classes, &{&1, %{class("s.#{&1}") | name: &1}})

    names =
      Enum.uniq(
        ["go" | writes] ++
          Enum.map(runs, &elem(&1, 0)) ++
          Enum.flat_map(calls, &[elem(&1, 0), elem(&1, 1)]) ++ classes
      )

    key = &if units[&1], do: "s.#{&1}#run()V", else: "s.M##{&1}()V"

    methods =
      Map.new(names, fn name ->
        run = for {^name, _} <- runs, do: {call(port, %{}), nil}

        to =
          for call <- calls, elem(call, 0) == name do
            {%{"kind" => "call", "method" => key.(elem(call, 1))}, tuple_size(call) == 3}
          end

        code = decided(run ++ to)
        parent = if units[name], do: units[name].id
        {name, el("function", key.(name), name: name, parent: parent, attributes: code)}
      end)

    tables = Map.new(writes, &{&1, contract("dataset", "sql", "t_#{&1}")})
    links = links(calls, runs, methods, port) ++ implemented(classes, methods, port)
    links = for({w, t} <- tables, do: Link.new("writes", methods[w].id, t.id)) ++ links
    {[port] ++ Enum.flat_map([units, methods, tables], &Map.values/1), links}
  end

  # Code that makes each call, or only if something holds.
  defp decided(calls) do
    {nodes, edges} =
      for {{call, if?}, i} <- Enum.with_index(calls), reduce: {[%{"kind" => "initial"}], []} do
        {nodes, edges} ->
          [at, decision, run, to] = for n <- 0..3, do: 3 * i + n

          kind =
            if if?, do: %{"kind" => "decision", "condition" => "x"}, else: %{"kind" => "merge"}

          guard = if if?, do: %{"guard" => "true"}, else: %{}
          past = if if?, do: [%{"from" => decision, "to" => to, "guard" => "false"}], else: []

          {nodes ++ [kind, call, %{"kind" => "merge"}],
           [
             %{"from" => at, "to" => decision},
             Map.merge(%{"from" => decision, "to" => run}, guard)
           ] ++
             past ++ [%{"from" => run, "to" => to} | edges]}
      end

    last = %{"from" => length(nodes) - 1, "to" => length(nodes)}
    flow = %{"nodes" => nodes ++ [%{"kind" => "final"}], "edges" => [last | edges]}
    %{"control_flow" => flow}
  end

  defp links(calls, runs, methods, port) do
    for(c <- calls, do: Link.new("calls", methods[elem(c, 0)].id, methods[elem(c, 1)].id)) ++
      for {from, to} <- runs do
        reaches = to |> Enum.map(&methods[&1].id) |> Enum.sort()
        more = %{"dispatch" => true, "sdmap.reaches" => reaches}
        Link.new("calls", methods[from].id, port.id, more)
      end
  end

  defp implemented(classes, methods, port),
    do: for(c <- classes, do: Link.new("implements", methods[c].id, port.id))

  defp said(calls, runs, writes) do
    map = shared(calls, runs, writes)
    for {name, condition, _path} <- conditions(map, "s.M#go()V"), do: {name, condition}
  end

  test "what several of the methods of a call lead to is said of them all" do
    runs = [{"go", ~w(A B C)}]
    all = for c <- ~w(A B C), do: {c, "log"}

    # Whichever it runs, it writes.
    assert said(all, runs, ["log"]) == [{"t_log", :always}]

    # Two of three do, or one by way of another.
    either = [{"t_log", ["if the call goes to A or B"]}]
    assert said(tl(Enum.reverse(all)), runs, ["log"]) == either
    assert said([{"A", "log"}, {"B", "help"}, {"help", "log"}], runs, ["log"]) == either

    # What leads there besides the call.
    assert said([{"A", "log"}, {"go", "help"}, {"help", "log"}], runs, ["log"]) ==
             [{"t_log", :always}]

    # A call further in has a condition of its own, also where several methods
    # make it.
    runs = [{"go", ~w(A B C)}, {"help", ~w(D E)}]
    calls = [{"A", "help"}, {"B", "help"}, {"D", "log"}]
    further = [{"t_log", ["if the call goes to A or B", "if the call goes to D"]}]
    assert said(calls, runs, ["log"]) == further
    runs = [{"go", ~w(A B C)}, {"A", ~w(D E)}, {"B", ~w(D E)}]
    assert said([{"D", "log"}], runs, ["log"]) == further

    many = Enum.map(~w(A B C D E F), &{&1, "log"})
    text = "if the call goes to A, B, C or 3 others"
    assert said(many, [{"go", ~w(A B C D E F G)}], ["log"]) == [{"t_log", [text]}]
  end

  test "code that all classes lead to is not said to run always where one decides it" do
    runs = [{"go", ~w(A B C)}]
    log = &said(&1, runs, ["log"])
    unknown = [{"t_log", nil}]

    assert log.([{"A", "log"}, {"B", "log", :if}, {"C", "log"}]) == unknown
    assert log.([{"A", "log"}, {"go", "help", :if}, {"help", "log"}]) == unknown
    # Also where the chain has gone through what the others lead to.
    assert log.([{"A", "log"}, {"B", "log"}, {"C", "help"}, {"help", "log", :if}]) == unknown
    calls = [{"A", "log"}, {"B", "log", :if}, {"go", "help"}, {"help", "log"}]
    assert log.(calls) == [{"t_log", :always}]
  end

  property "a condition names the classes that lead to it, unless something else does" do
    classes = ~w(A B C)
    code = classes ++ ~w(h1 h2 h3 h4 w1 w2)
    call = {member_of(["go" | code]), member_of(code)}

    check all(
            calls <- list_of(one_of([call, {elem(call, 0), elem(call, 1), :if}]), max_length: 16),
            max_runs: 300
          ) do
      # The chain shows what `go` calls itself once more there.
      calls =
        calls
        |> Enum.uniq_by(&{elem(&1, 0), elem(&1, 1)})
        |> Enum.reject(&(elem(&1, 0) == "go" and elem(&1, 1) in ~w(w1 w2)))

      found = calls |> said([{"go", classes}], ~w(w1 w2)) |> Map.new()
      sure = for {a, b} <- calls, do: {a, b}
      all = for c <- calls, do: {elem(c, 0), elem(c, 1)}

      for w <- ~w(w1 w2) do
        by = Enum.filter(classes, &leads?(&1, w, all, []))
        besides = leads?("go", w, all, [])
        always = leads?("go", w, sure, []) or Enum.all?(classes, &leads?(&1, w, sure, []))
        assert is_map_key(found, "t_#{w}") == (besides or by != [])
        condition = found["t_#{w}"]
        only = for "if the call" <> _ = text <- List.wrap(condition), do: text

        if besides or by in [[], classes],
          do: assert(only == []),
          else: assert(only == [goes_to(by)])

        if condition == :always, do: assert(always)
        if condition == nil and is_map_key(found, "t_#{w}"), do: refute(always)
      end
    end
  end

  property "what the chain says to run always does, whichever class each call goes to" do
    code = ~w(A B C D h1 h2 h3 h4 w)
    call = {member_of(["go" | code]), member_of(code)}
    sites = [{"go", ~w(A B)}, {"h1", ~w(C D)}, {"h2", ~w(A C)}]

    check all(
            calls <- list_of(one_of([call, {elem(call, 0), elem(call, 1), :if}]), max_length: 16),
            max_runs: 300
          ) do
      calls = Enum.uniq_by(calls, &{elem(&1, 0), elem(&1, 1)}) -- [{"go", "w"}, {"go", "w", :if}]
      sure = for {a, b} <- calls, do: {a, b}

      always =
        for a <- ~w(A B), b <- ~w(C D), c <- ~w(A C) do
          leads?("go", "w", [{"go", a}, {"h1", b}, {"h2", c} | sure], [])
        end

      for {"t_w", :always} <- said(calls, sites, ["w"]), do: assert(Enum.all?(always))
    end
  end

  defp goes_to(names) when is_list(names), do: "if the call goes to " <> Enum.join(names, " or ")
  defp goes_to(name), do: "if the call goes to a.#{name}"

  defp leads?(to, to, _calls, _seen), do: true

  defp leads?(from, to, calls, seen) do
    Enum.any?(calls, fn {a, b} ->
      a == from and b not in seen and leads?(b, to, calls, [from | seen])
    end)
  end

  # The controller of each of two services calls update() of their super
  # class, which saves with a repository: an interface of which a framework
  # makes the object, and whose methods the map has no code for.
  defp repositories do
    repo = class("r.Repo", %{"kind" => "interface"})
    save = method(repo, "save()V", %{"inherited" => ["r.Repo"]})
    field = %{"name" => "repo", "type" => "r.Repo", "access" => ["private"]}
    base = class("r.Base", %{"access" => ["abstract"], "fields" => [field]})
    on = %{"on" => %{"field" => "repo", "of" => %{"this" => true}}}
    update = method(base, "update()V", code([call(save, on)]))

    services =
      for name <- ["Orders", "Tags"] do
        unit = class("r.#{name}", %{"kind" => "interface", "interfaces" => ["r.Repo"]})
        own = method(unit, "save()V", %{"inherited" => ["r.Repo"]})
        service = class("r.#{name}Service", %{"super" => "r.Base"})
        node = update |> call(%{"this" => true}) |> Map.delete("dispatch")
        go = method(service, "go()V", code([node]))
        [bean, made] = for u <- [unit, service], do: el("component", u.key, name: u.key)
        get = contract("operation", "http", "GET /" <> name)
        table = contract("dataset", "sql", name)
        points = [%{"field" => "repo", "beans" => [unit.key]}]

        {[unit, own, service, go, bean, made, get, table],
         [
           Link.new("represents", bean.id, unit.id),
           Link.new("represents", made.id, service.id),
           Link.new("injects", service.id, unit.id, %{"points" => points}),
           Link.new("implements", own.id, save.id),
           Link.new("calls", go.id, update.id),
           Link.new("exposes", go.id, get.id, %{"beans" => [service.key]}),
           Link.new("writes", own.id, table.id)
         ]}
      end

    {elements, links} = Enum.unzip(services)
    links = [Link.new("calls", update.id, save.id, %{"dispatch" => true}) | Enum.concat(links)]
    {[repo, save, base, update | Enum.concat(elements)], links}
  end

  test "an entry whose service holds one repository runs the methods of that alone" do
    {elements, links} = repositories()
    by_id = Map.new(elements, &{&1.id, &1})
    {_elements, links, targets, reach} = CallTargets.settled(elements, links, by_id)
    {links, []} = SdmapReach.Entries.calls(links, targets, reach)
    links = Enum.sort_by(links, &Link.sort_key/1)
    elements = Enum.sort_by(elements, & &1.id)
    marked = mark(elements, links)
    index = Index.new(elements, marked)

    for data <- [{index, []}, {elements, marked}], name <- ["Orders", "Tags"] do
      {first, second} = data
      {:ok, %{downstream: effects}} = Query.impact(first, second, "GET /" <> name, [])
      assert for(e <- effects, do: {e.element.name, e.possible}) == [{name, false}]

      {:ok, %{upstream: %{items: items}}} = Query.impact(first, second, "sql - " <> name, [])
      assert for(i <- items, do: i.entry.name) == ["GET /" <> name]

      {:ok, _, page} = Query.chain(first, second, "GET /" <> name, [])
      assert for(%{element: %{type: "dataset", name: n}} <- page.items, do: n) == [name]
      assert conditions({elements, marked}, "GET /" <> name) == [{name, :always, []}]
    end

    # The shared method itself may save either.
    {:ok, %{downstream: effects}} = Query.impact(index, [], "r.Base#update()V", [])

    assert effects |> Enum.map(&{&1.element.name, &1.possible}) |> Enum.sort() ==
             [{"Orders", true}, {"Tags", true}]

    assert [{"Orders", ["if the call goes to r.Orders"], _}, {"Tags", _, [_]}] =
             conditions({elements, marked}, "r.Base#update()V")

    Index.delete(index)
  end

  test "what one of several repositories does stands at the caller that has chosen it" do
    # No entry names what its calls run: what `go` of each service writes is on `go`.
    {elements, links} = repositories()
    named = &Enum.find(elements, fn e -> e.key == &1 end)

    own =
      for name <- ["Orders", "Tags"],
          do: Link.new("writes", named.("r.#{name}Service#go()V").id, named.("sql - #{name}").id)

    # Code round the method of one repository runs if that is the one.
    audit = method(class("r.Audit"), "audit()V", code())
    log = contract("dataset", "sql", "log")

    round = [
      Link.new("writes", audit.id, log.id),
      SdmapSdk.Aspect.intercepts(audit.id, named.("r.Tags#save()V").id,
        phase: "before",
        mechanism: "proxy"
      )
    ]

    elements = Enum.sort_by([audit, log | elements], & &1.id)
    links = Enum.sort_by(links ++ own ++ round, &Link.sort_key/1)
    marked = mark(elements, links)
    index = Index.new(elements, marked)

    for data <- [{index, []}, {elements, marked}], name <- ["Orders", "Tags"] do
      {first, second} = data
      get = "GET /" <> name
      {:ok, %{downstream: effects}} = Query.impact(first, second, get, [])

      assert effects |> Enum.map(&{&1.element.name, &1.possible}) |> Enum.sort() ==
               [{name, false}, {"log", true}]

      {:ok, %{upstream: %{items: items}}} = Query.impact(first, second, "sql - " <> name, [])
      assert for(i <- items, do: i.entry.name) == [get]
      {:ok, %{upstream: %{items: items}}} = Query.impact(first, second, "sql - log", [])
      assert for(i <- items, do: i.entry.name) == ["GET /Orders", "GET /Tags"]

      {:ok, _, page} = Query.chain(first, second, get, [])
      reached = for %{element: %{type: "dataset", name: n}} <- page.items, uniq: true, do: n
      assert Enum.sort(reached) == [name, "log"]
      assert {name, :always, []} in conditions({elements, marked}, get)
      refute Enum.any?(conditions({elements, marked}, get), &(elem(&1, 0) not in [name, "log"]))

      # A path to the method of any repository is there, and none goes on from it.
      for other <- ["Orders", "Tags"] do
        {:ok, %{paths: paths}} = Query.path(first, second, get, "r.#{other}#save()V", [])
        assert [_ | _] = paths

        {:ok, %{upstream: %{items: items}}} =
          Query.impact(first, second, "r.#{other}#save()V", [])

        assert get in for(i <- items, do: i.entry.name)
        {:ok, %{paths: paths}} = Query.path(first, second, get, "sql - " <> other, [])
        assert paths != [] == (other == name)

        {:ok, %{paths: paths}} =
          Query.path(first, second, "r.Base#update()V", "sql - " <> other, [])

        assert [_ | _] = paths
      end
    end

    Index.delete(index)
  end

  test "split takes off what a call reaches for sure; a link of several calls never says it" do
    marks = %{"dispatch" => true, "sdmap.reaches" => ["a", "b"], "sdmap.certain" => ["b"]}
    sure = Link.new("calls", "f", "t", marks)

    assert Dispatched.certain([sure]) == %{{"f", "t"} => ["b"]}
    assert {[plain], %{{"f", "t"} => ["a", "b"]}} = Dispatched.split([sure])
    assert plain.attributes == %{"dispatch" => true}

    joined = %{sure | attributes: Dispatched.merged(marks, [sure, sure], "t")}
    assert Dispatched.certain([joined]) == %{}
    assert {[_], %{{"f", "t"} => ["a", "b"]}} = Dispatched.split([joined])

    # But that one of them reaches nothing for sure stays.
    unsure = %{sure | attributes: %{marks | "sdmap.reaches" => ["b"], "sdmap.certain" => []}}
    one = %{sure | attributes: %{"dispatch" => true, "sdmap.reaches" => ["b"]}}
    joined = %{sure | attributes: Dispatched.merged(marks, [one, unsure], "t")}
    assert Dispatched.certain([joined]) == %{{"f", "t"} => []}
  end

  test "chain follows a marked call to the methods its places reach" do
    {elements, links} = map()
    marked = mark(elements, links)

    {:ok, _, page} = Query.chain(elements, links, "a.Caller#go()V", depth: 1)

    assert reached(page) == [
             {"a.Api#run()V", false},
             {"a.Impl#run()V", true},
             {"a.Other#run()V", true},
             {"a.Proxied#run()V", true},
             {"a.Sub#run()V", true}
           ]

    # The called method and the one below it that have no code stay.
    {:ok, _, page} = Query.chain(elements, marked, "a.Caller#go()V", depth: 1)

    assert reached(page) == [
             {"a.Api#run()V", false},
             {"a.Impl#run()V", true},
             {"a.Proxied#run()V", true},
             {"a.Sub#run()V", true}
           ]

    # On any Api, the call reaches every class.
    {:ok, _, page} = Query.chain(elements, marked, "a.Caller#any()V", depth: 1)
    assert length(page.items) == 5

    # Through the bridge to the method it stands for.
    {:ok, _, page} = Query.chain(elements, marked, "a.Caller#pass()V", depth: 1)

    assert reached(page) == [
             {"a.Api#handle(Ljava/lang/Object;)V", false},
             {"a.Impl#handle(Ljava/lang/String;)V", true}
           ]
  end

  test "impact names the effects behind a marked call, and the entries from the other end" do
    {elements, links} = map()
    marked = mark(elements, links)

    assert effects(elements, links, "GET /go") ==
             [{"reads", "proxied"}, {"writes", "impl"}, {"writes", "other"}, {"writes", "sub"}]

    assert effects(elements, marked, "GET /go") ==
             [{"reads", "proxied"}, {"writes", "impl"}, {"writes", "sub"}]

    assert effects(elements, marked, "GET /pass") == [{"writes", "typed"}]

    assert triggers(elements, links, "sql - other") == ["GET /any", "GET /go"]
    assert triggers(elements, marked, "sql - other") == ["GET /any"]
    assert triggers(elements, marked, "sql - impl") == ["GET /any", "GET /go"]
    assert triggers(elements, marked, "sql - proxied") == ["GET /any", "GET /go"]
    # Back through the method that the bridge stands for.
    assert triggers(elements, marked, "sql - typed") == ["GET /pass"]
  end

  test "both directions of impact agree, marked or not" do
    {elements, links} = map()

    for links <- [links, mark(elements, links)] do
      entries = for %Element{type: "operation"} = e <- elements, do: e.name

      forward =
        for entry <- entries,
            {_type, table} <- effects(elements, links, entry),
            do: {entry, table}

      backward =
        for %Element{type: "dataset"} = table <- elements,
            entry <- triggers(elements, links, table.id),
            do: {entry, table.name}

      assert Enum.sort(forward) == Enum.sort(backward)
    end
  end

  test "a view's index shows what a call reaches as the view shows the methods" do
    {elements, links} = map()
    marked = mark(elements, links)
    go = id(elements, "a.Caller#go()V")
    run = id(elements, "a.Api#run()V")
    impl = id(elements, "a.Impl")
    hidden = [id(elements, "a.Impl#run()V"), id(elements, "a.Sub#run()V")]

    # The class a.Impl shadows both methods.
    shadows = for id <- hidden, do: {{:shadow, id}, impl}
    index = Index.new(Enum.reject(elements, &(&1.id in hidden)), marked, shadows)

    any = id(elements, "a.Caller#any()V")
    assert Index.reaches(index, go, run) == [impl]
    assert impl in Index.reaches(index, any, run)
    assert Index.reaches(index, run, go) == nil
    Index.delete(index)
  end

  @tag :tmp_dir
  property "lists, an index in memory and one in files answer alike, in any order", %{
    tmp_dir: tmp
  } do
    {elements, links} = map()
    marked = mark(elements, links)
    refs = for %Element{type: type} = e <- elements, type != "unit", do: e.id

    expected =
      for ref <- refs,
          do: {Query.chain(elements, marked, ref, []), Query.impact(elements, marked, ref, [])}

    check all(
            e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            l <- StreamData.constant(marked) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      dir = Path.join(tmp, "index")
      File.rm_rf!(dir)
      File.mkdir_p!(dir)
      {:ok, _} = Index.write(dir, e, l)
      sizes = Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size})
      {:ok, on_disk} = Index.open(dir, sizes)
      in_memory = Index.new(e, l)

      for index <- [in_memory, on_disk] do
        assert for(
                 ref <- refs,
                 do: {Query.chain(index, [], ref, []), Query.impact(index, [], ref, [])}
               ) ==
                 expected
      end

      assert for(ref <- refs, do: {Query.chain(e, l, ref, []), Query.impact(e, l, ref, [])}) ==
               expected

      Index.delete(in_memory)
      Index.delete(on_disk)
    end
  end
end
