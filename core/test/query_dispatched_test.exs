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

  defp code(nodes \\ []), do: %{"control_flow" => %{"nodes" => nodes, "edges" => []}}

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
    end

    # The shared method itself may save either.
    {:ok, %{downstream: effects}} = Query.impact(index, [], "r.Base#update()V", [])

    assert effects |> Enum.map(&{&1.element.name, &1.possible}) |> Enum.sort() ==
             [{"Orders", true}, {"Tags", true}]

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
