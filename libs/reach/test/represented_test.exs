# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.RepresentedTest do
  # Interfaces of which a framework makes the object, such as the
  # repositories of Spring Data. Counts the calls of functions.
  use ExUnit.Case, async: false

  alias SdmapReach.{
    CallTargets,
    Chains,
    Dispatch,
    Effects,
    Entries,
    Interceptions,
    Origins,
    Places
  }

  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  @inherited %{"inherited" => ["x.Repo"]}

  defp class(key, attributes \\ %{}),
    do: Element.new("unit", "s", key, name: key, attributes: attributes)

  defp method(class, name, attributes) do
    Element.new("function", "s", "#{class.key}##{name}()V",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end

  defp flow(nodes), do: %{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | nodes]}}
  defp call(m, more), do: Map.merge(%{"kind" => "call", "method" => m.key}, more)
  defp represents(unit), do: Element.new("component", "s", unit.key, name: unit.key)

  # Base.update() calls Repo.save() on its field. For each of `names` a
  # service extends Base, whose field holds the interface of that name, a bean
  # that extends Repo; go() of the service, an entry, calls update().
  defp app(names) do
    repo = class("x.Repo", %{"kind" => "interface"})
    save = method(repo, "save", @inherited)
    base = class("x.Base", %{"access" => ["abstract"], "fields" => [field()]})
    on = %{"dispatch" => true, "on" => %{"field" => "repo", "of" => %{"this" => true}}}
    update = method(base, "update", flow([call(save, on)]))

    {elements, links} = names |> Enum.map(&service(&1, update, save)) |> Enum.unzip()

    links = [Link.new("calls", update.id, save.id, %{"dispatch" => true}) | Enum.concat(links)]
    {[repo, save, base, update | Enum.concat(elements)], links}
  end

  defp field, do: %{"name" => "repo", "type" => "x.Repo", "access" => ["private"]}

  defp service(name, update, save) do
    orders = class("x.#{name}", %{"kind" => "interface", "interfaces" => ["x.Repo"]})
    own = method(orders, "save", @inherited)
    service = class("x.#{name}Service", %{"super" => "x.Base"})
    go = method(service, "go", flow([call(update, %{"this" => true})]))
    contract = Element.new("operation", "s", "http #{name}", name: name)
    points = [%{"field" => "repo", "beans" => [orders.key]}]
    beans = Enum.map([orders, service], &represents/1)

    links =
      for({b, c} <- Enum.zip(beans, [orders, service]), do: Link.new("represents", b.id, c.id)) ++
        [
          Link.new("implements", own.id, save.id),
          Link.new("calls", go.id, update.id),
          Link.new("injects", service.id, orders.id, %{"points" => points}),
          Link.new("exposes", go.id, contract.id, %{"beans" => [service.key]})
        ]

    {[orders, own, service, go, contract | beans], links}
  end

  defp settled({elements, links}) do
    by_id = Map.new(elements, &{&1.id, &1})
    {_elements, links, targets, index} = CallTargets.settled(elements, links, by_id)
    {links, cut} = Entries.calls(links, targets, index)
    {links, targets, index, cut}
  end

  defp one(elements, key, type \\ "function"),
    do: Enum.find(elements, &(&1.key == key and &1.type == type))

  defp key(id, index), do: index.by_id[id].key
  defp keys(ids, index), do: ids |> Enum.map(&key(&1, index)) |> Enum.sort()

  test "the methods that an interface with a bean inherits are what the call may run" do
    {_links, targets, index, []} = settled(app(~w(Orders Customers)))
    assert [{{update, save}, ids}] = targets |> CallTargets.reached() |> Enum.to_list()
    assert {key(update, index), key(save, index)} == {"x.Base#update()V", "x.Repo#save()V"}
    assert keys(ids, index) == ["x.Customers#save()V", "x.Orders#save()V"]
  end

  test "each entry runs the method of the interface that its service holds" do
    {links, _targets, index, []} = settled(app(~w(Orders Customers)))

    called =
      for %{type: "exposes", from: from, attributes: a} <- links,
          do:
            {key(from, index),
             Enum.map(a["calls"], fn {m, to} -> {key(m, index), keys(to, index)} end)}

    assert Enum.sort(called) == [
             {"x.CustomersService#go()V",
              [{"x.Base#update()V", ["x.Customers#save()V", "x.Repo#save()V"]}]},
             {"x.OrdersService#go()V",
              [{"x.Base#update()V", ["x.Orders#save()V", "x.Repo#save()V"]}]}
           ]
  end

  test "a method for all its callers leads to what the framework provides only if that is one" do
    follow = fn names ->
      {elements, _links} = app = app(names)
      {links, targets, index, []} = settled(app)
      update = one(elements, "x.Base#update()V")
      call = Enum.find(links, &(&1.type == "calls" and &1.from == update.id))
      implementations = Dispatch.implementations(elements, links)
      ids = CallTargets.reached(targets)[{update.id, call.to}]
      call |> Dispatch.followed_in(ids, implementations, index.by_id) |> keys(index)
    end

    assert "x.Orders#save()V" in follow.(["Orders"])
    assert follow.(~w(Orders Customers)) -- ["x.Repo#save()V"] == []
  end

  # What sets off the `save` of each interface, and what a contract that it writes: the
  # names of the entries, with whether each step of their chains is only possible.
  defp set_off({elements, links}, targets, calls) do
    points =
      for %{type: "exposes", from: from, to: to} <- links,
          do: %{entry: to, method: from, calls: calls.(from)}

    tables = for name <- ~w(Orders Customers), do: Element.new("dataset", "s", name, name: name)

    writes =
      for t <- tables, do: Link.new("writes", one(elements, "x.#{t.name}#save()V").id, t.id)

    chains = Chains.new(elements ++ tables, links ++ writes, targets, points)
    by_id = Map.new(elements, &{&1.id, &1})

    from = fn nodes ->
      for(node <- nodes, f <- Origins.find(chains, node, 50).found, do: f)
      |> Enum.map(&{by_id[&1.entry].name, for({_id, possible} <- &1.chain, do: possible)})
      |> Enum.uniq()
      |> Enum.sort()
    end

    for t <- tables, id = one(elements, "x.#{t.name}#save()V").id, into: %{} do
      {t.name, {from.([id, {:only, id}]), from.([Chains.at(chains, id, t.id)])}}
    end
  end

  test "a caller of a method that all use has chosen the interface: its entry leads to no other" do
    {elements, links} = app = app(~w(Orders Customers))
    {_links, targets, _index, []} = settled(app)

    [update, go, own, other] =
      for key <- ~w(Base#update OrdersService#go Orders#save Customers#save),
          do: one(elements, "x.#{key}()V")

    either = [{"Customers", [false, false, true]}, {"Orders", [false, false, true]}]
    found = set_off(app, targets, fn _method -> nil end)
    assert found == %{"Orders" => {either, []}, "Customers" => {either, []}}

    # An entry that names one of them leads on from that, one that names both from none.
    calls = &if(&1 == go.id, do: %{update.id => Enum.map(&2, fn m -> m.id end)}, else: nil)
    found = set_off(app, targets, &calls.(&1, [own]))
    assert {_, [{"Orders", [false, false, false]}]} = found["Orders"]
    assert found["Customers"] == {[{"Customers", [false, false, true]}], []}
    found = set_off(app, targets, &calls.(&1, [own, other]))
    assert found == %{"Orders" => {either, []}, "Customers" => {either, []}}

    # No caller has chosen one where the method itself is entered.
    start = Element.new("operation", "s", "start", name: "start")
    app = {[start | elements], [Link.new("exposes", update.id, start.id) | links]}
    chain = {"start", [false, true]}

    assert %{"Orders" => {all, [^chain]}, "Customers" => {_, [^chain]}} =
             set_off(app, targets, fn _ -> nil end)

    assert chain in all
    named = &if(&1 == update.id, do: %{update.id => [own.id, other.id]})
    assert %{"Orders" => {_, [^chain]}} = set_off(app, targets, named)
  end

  test "code round the method of one interface counts for every caller, what that does does not" do
    {elements, links} = app = app(~w(Orders Customers))
    {_links, targets, index, []} = settled(app)
    [update, save] = for key <- ~w(Base#update Orders#save), do: one(elements, "x.#{key}()V")

    own =
      for {method, table} <- [{save.id, "orders"}, {"audit", "log"}],
          do: {method, table, Link.new("writes", method, table)}

    # The log is effect 0, the orders effect 1.
    %{own: own, all: {"log", "orders"}} = Effects.numbered(own)

    found =
      Effects.reached(own, links, index.by_id, %{
        implementations: Dispatch.implementations(elements, links),
        reached: CallTargets.reached(targets),
        intercepted: fn _from, to ->
          if to == save.id, do: [{save.id, :always}, {"audit", :always}]
        end
      })

    [log, orders] = for place <- [0, 1], do: Places.new([place])
    assert found.by_method[update.id] == {[], log, {log, [], []}}
    assert found.by_method[save.id] == {orders, orders, {[], [], []}}
  end

  test "an entry that runs too much code to follow it is given back" do
    {elements, links} = app(~w(Orders Customers))
    go = one(elements, "x.OrdersService#go()V")
    update = one(elements, "x.Base#update()V")

    # Methods that call each other on `this`, the last of them update().
    [first | _] =
      long =
      Enum.reduce(1..2_100, [update], fn i, [next | _] = all ->
        [method(class("x.Base"), "step#{i}", flow([call(next, %{"this" => true})])) | all]
      end)

    start = %{go | attributes: flow([call(first, %{"this" => true})])}
    elements = [start | List.delete(elements, go)] ++ Enum.drop(long, -1)

    calls =
      for [a, b] <- Enum.chunk_every([start | long], 2, 1, :discard),
          do: Link.new("calls", a.id, b.id)

    {links, _targets, _index, cut} = settled({elements, links ++ calls})
    assert [%{type: "exposes", from: from} = entry] = cut
    assert from == go.id
    assert entry in links
    refute is_map_key(entry.attributes, "calls")
  end

  test "code that a bean has itself comes before what the framework provides" do
    # A class that provides the method for the interface, as a fragment does.
    {elements, links} = app(["Orders"])
    orders = one(elements, "x.Orders", "unit")
    bean = one(elements, "x.Orders", "component")
    save = one(elements, "x.Repo#save()V")
    fragment = class("x.OrdersImpl", %{"interfaces" => ["x.Orders"]})
    own = method(fragment, "save", flow([]))

    links = [
      Link.new("represents", bean.id, fragment.id),
      Link.new("implements", own.id, save.id) | links
    ]

    {_links, targets, index, []} = settled({[fragment, own | elements], links})
    assert [ids] = targets |> CallTargets.reached() |> Map.values()
    assert keys(ids, index) == [own.key]
    assert MapSet.to_list(index.made) == [orders.id]
  end

  test "which methods count as ones that a call may run" do
    interface = class("x.Orders", %{"kind" => "interface"})
    made = [represents(interface)]
    plain = method(interface, "save", @inherited)

    assert Dispatch.counts?(method(interface, "run", flow([])))
    assert Dispatch.counts?(plain, interface, made)
    refute Dispatch.counts?(plain, interface, [])
    refute Dispatch.counts?(plain, class("x.Orders"), made)
    refute Dispatch.counts?(plain, interface, [interface])
    refute Dispatch.counts?(nil)
  end

  test "whether a method is one of several that a call may run" do
    call = Link.new("calls", "from", "api", %{"dispatch" => true})
    refute Dispatch.one_of?("api", call, nil)
    refute Dispatch.one_of?("api", call, ["api"])
    refute Dispatch.one_of?("api", call, ["impl", "other"])
    assert Dispatch.one_of?("api", call, ["api", "impl"])
    assert Dispatch.one_of?("impl", call, ["impl"])
  end

  test "n services that share a superclass, each with an interface of its own, grow with n" do
    [small, large] =
      for n <- [100, 200] do
        {elements, links} = app(for i <- 1..n, do: "R#{i}")

        CallCount.total([Dispatch, CallTargets, Entries], fn ->
          {links, targets, index, []} = settled({elements, links})
          assert Enum.count(links, &is_map(&1.attributes["calls"])) == n
          places = Interceptions.places(index.by_id, links)
          CallTargets.steps(targets, links, index.by_id, places)
        end)
      end

    assert large / small < 2.5
  end
end
