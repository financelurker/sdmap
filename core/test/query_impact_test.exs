# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryImpactTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapReach.Flow
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  ## An order flow: POST /orders and the channel cart.checked-out start
  ## OrderService.place, which reads customers, may reject, reserves each
  ## item in a loop, requests a payment, throws if it fails, writes the
  ## order and announces express orders, which a listener ships.

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp contract(type, technology, namespace, address) do
    concept = Contract.concept(type)

    el(type, Contract.key(technology, namespace, address),
      name: address,
      attributes: %{"contract" => Contract.attribute(concept, technology, namespace, address)}
    )
  end

  defp call(method, line), do: %{"kind" => "call", "method" => method, "line" => line}
  defp decision(c, line), do: %{"kind" => "decision", "condition" => c, "line" => line}

  defp edge(from, to, guard \\ nil),
    do:
      if(guard,
        do: %{"from" => from, "to" => to, "guard" => guard},
        else: %{"from" => from, "to" => to}
      )

  defp flow(nodes, edges), do: %{"nodes" => nodes, "edges" => edges}

  # initial, the calls, return, final.
  defp straight(calls) do
    n = length(calls)

    nodes =
      [%{"kind" => "initial"}] ++
        calls ++ [%{"kind" => "return", "line" => 99}, %{"kind" => "final"}]

    flow(nodes, for(i <- 0..n, do: edge(i, i + 1)))
  end

  defp method(class, name, flow) do
    el("function", "o.#{class}##{name}(Ljava/lang/String;)V",
      name: "#{name}(String)",
      parent: el("unit", "o.#{class}", name: class).id,
      attributes: if(flow, do: %{"control_flow" => flow}, else: %{})
    )
  end

  defp package, do: el("namespace", "o", name: "o")

  defp key(class, name), do: "o.#{class}##{name}(Ljava/lang/String;)V"

  def map do
    classes =
      for c <-
            ~w(Controller Checkout Service Customers Inventory Stock Payments Orders Events Audit Shipping),
          do: el("unit", "o.#{c}", name: c)

    post = contract("operation", "http", nil, "POST /orders")
    payments = contract("operation", "http", "pay", "POST /payments")
    cart = contract("channel", "kafka", nil, "cart.checked-out")
    placed = contract("channel", "kafka", nil, "orders.placed")
    rejected = contract("channel", "kafka", nil, "orders.rejected")

    [customers, orders, inventory, audit, shipments] =
      for t <- ~w(customers orders inventory audit_log shipments),
          do: contract("dataset", "sql", "app", t)

    controller =
      method(
        "Controller",
        "place",
        flow(
          [
            %{"kind" => "initial"},
            call(key("Audit", "record"), 10),
            decision("isEmpty()", 11),
            %{"kind" => "return", "line" => 12},
            call(key("Service", "place"), 13),
            %{"kind" => "return", "line" => 13},
            %{"kind" => "final"}
          ],
          [
            edge(0, 1),
            edge(1, 2),
            edge(2, 3, "true"),
            edge(2, 4, "false"),
            edge(3, 6),
            edge(4, 5),
            edge(5, 6)
          ]
        )
      )

    checkout =
      method(
        "Checkout",
        "on",
        flow(
          [
            %{"kind" => "initial"},
            decision("complete()", 20),
            call(key("Service", "place"), 21),
            %{"kind" => "merge"},
            %{"kind" => "return", "line" => 22},
            %{"kind" => "final"}
          ],
          [
            edge(0, 1),
            edge(1, 2, "true"),
            edge(1, 3, "false"),
            edge(2, 3),
            edge(3, 4),
            edge(4, 5)
          ]
        )
      )

    service =
      method(
        "Service",
        "place",
        flow(
          [
            %{"kind" => "initial"},
            call(key("Customers", "active"), 30),
            decision("!active", 31),
            call(key("Events", "rejected"), 32),
            %{"kind" => "return", "line" => 33},
            %{"kind" => "merge"},
            %{"kind" => "decision", "computed" => true, "line" => 35},
            call(key("Inventory", "reserve"), 36),
            call(key("Payments", "charge"), 38),
            decision("status == null", 39),
            %{"kind" => "create", "class" => "E", "line" => 40},
            %{"kind" => "throw", "line" => 40},
            call(key("Orders", "save"), 42),
            decision("express()", 43),
            call(key("Events", "placed"), 44),
            %{"kind" => "merge"},
            %{"kind" => "return", "line" => 46},
            %{"kind" => "final"}
          ],
          [
            edge(0, 1),
            edge(1, 2),
            edge(2, 3, "true"),
            edge(2, 5, "false"),
            edge(3, 4),
            edge(4, 17),
            edge(5, 6),
            edge(6, 7, "true"),
            edge(6, 8, "false"),
            edge(7, 5),
            edge(8, 9),
            edge(9, 10, "true"),
            edge(9, 12, "false"),
            edge(10, 11),
            edge(12, 13),
            edge(13, 14, "true"),
            edge(13, 15, "false"),
            edge(14, 15),
            edge(15, 16),
            edge(16, 17)
          ]
        )
      )

    reserve =
      method(
        "Inventory",
        "reserve",
        flow(
          [
            %{"kind" => "initial"},
            call(key("Stock", "available"), 50),
            decision("available(…)", 50),
            call(key("Stock", "take"), 51),
            call(key("Events", "rejected"), 53),
            %{"kind" => "merge"},
            %{"kind" => "return", "line" => 54},
            %{"kind" => "final"}
          ],
          [
            edge(0, 1),
            edge(1, 2),
            edge(2, 3, "true"),
            edge(2, 4, "false"),
            edge(3, 5),
            edge(4, 5),
            edge(5, 6),
            edge(6, 7)
          ]
        )
      )

    send = fn line -> straight([call("k.Kafka#send()V", line)]) end
    active = method("Customers", "active", straight([]))
    available = method("Stock", "available", straight([]))
    take = method("Stock", "take", straight([]))
    charge = method("Payments", "charge", straight([call("h.Rest#post()V", 60)]))
    save = method("Orders", "save", straight([]))
    on_rejected = method("Events", "rejected", send.(70))
    on_placed = method("Events", "placed", send.(72))
    record = method("Audit", "record", straight([]))
    ship = method("Shipping", "on", straight([]))

    calls = fn from, tos ->
      for {to, i} <- Enum.with_index(tos),
          do: Link.new("calls", from.id, to.id, %{"order" => i, "dispatch" => true})
    end

    links =
      calls.(controller, [record, service]) ++
        calls.(checkout, [service]) ++
        calls.(service, [active, on_rejected, reserve, charge, save, on_placed]) ++
        calls.(reserve, [available, take, on_rejected]) ++
        [
          Link.new("exposes", controller.id, post.id),
          Link.new("listens", checkout.id, cart.id),
          Link.new("listens", ship.id, placed.id),
          Link.new("reads", active.id, customers.id),
          Link.new("reads", available.id, inventory.id),
          Link.new("writes", take.id, inventory.id),
          Link.new("writes", save.id, orders.id),
          Link.new("writes", record.id, audit.id),
          Link.new("writes", ship.id, shipments.id),
          Link.new("requests", charge.id, payments.id, %{"lines" => [60]}),
          Link.new("publishes", on_rejected.id, rejected.id, %{"lines" => [70]}),
          Link.new("publishes", on_placed.id, placed.id, %{"lines" => [72]})
        ]

    bean = el("component", "o.Service", name: "Service")
    request = el("data_type", "o.OrderRequest", name: "OrderRequest")
    service_class = Enum.find(classes, &(&1.key == "o.Service"))

    links =
      links ++
        [
          Link.new("represents", bean.id, service_class.id),
          Link.new("carries", post.id, request.id, %{"role" => "request"})
        ]

    elements =
      [bean, request] ++
        classes ++
        [post, payments, cart, placed, rejected, customers, orders, inventory, audit, shipments] ++
        [controller, checkout, service, reserve, active, available, take, charge, save] ++
        [on_rejected, on_placed, record, ship]

    {elements, links}
  end

  ## A tree as nested terms, for readable assertions

  defp shape(items) do
    Enum.map(items, fn
      %{kind: :effect, receivers: []} = e ->
        "#{e.link.type} #{e.element.name}"

      %{kind: :effect} = e ->
        {"#{e.link.type} #{e.element.name}", shape(e.receivers)}

      %{kind: :call} = c ->
        {"call #{c.element.name}", shape(c.items)}

      %{kind: :handler} = h ->
        {"#{h.link.type} #{h.element.name}", shape(h.items)}

      %{kind: :loop} = l ->
        {"loop #{l.line}", shape(l.body)}

      %{kind: :target} = t ->
        "target #{t.element.name}"

      %{kind: :cut} = c ->
        "cut #{c.reason}"

      %{kind: :crossing} = c ->
        {"cross #{c.effect.element.name}", Enum.map(c.paths, &shape(&1.items))}

      %{kind: :decision} = d ->
        {"if #{d.condition}", for(b <- d.branches, do: {b.guard, b.ends, shape(b.items)})}

      %{kind: :must} = m ->
        {"must #{m.condition} #{Enum.join(m.guards, ",")}#{if m.every, do: " every", else: ""}",
         Enum.map(m.exits, & &1.guard), Enum.map(m.paths, &shape(&1.items))}
    end)
  end

  defp service_key, do: key("Service", "place")

  defp flat(effects) do
    for e <- effects do
      through = if e.through, do: " after #{e.through.name}", else: ""
      possible = if e.possible, do: " (possible)", else: ""
      via = Enum.map_join(e.via, ",", & &1.name)
      "#{e.link.type} #{e.element.name} via #{via}#{through}#{possible}"
    end
  end

  test "downstream: every effect once, in the order of the code, across contracts" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    assert flat(r.downstream) == [
             "reads customers via active(String)",
             "publishes orders.rejected via rejected(String)",
             "reads inventory via available(String)",
             "writes inventory via take(String)",
             "requests POST /payments via charge(String)",
             "writes orders via save(String)",
             "publishes orders.placed via placed(String)",
             "writes shipments via on(String) after orders.placed"
           ]

    refute r.cut
  end

  test "downstream: an effect that only some ways through the code make is conditional" do
    {elements, links} = map()
    links = Query.Dispatched.mark(links, SdmapReach.CallTargets.find(elements, links))

    conditional = fn from, links ->
      {:ok, r} = Query.impact(elements, links, from, [])
      for e <- r.downstream, e.conditional, do: e.element.name
    end

    # An empty order ends the request before anything else.
    all = ~w(customers orders.rejected inventory inventory) ++ ["POST /payments"]
    all = all ++ ~w(orders orders.placed shipments)
    assert conditional.(key("Controller", "place"), links) == all
    # An inactive customer is rejected.
    assert conditional.(service_key(), links) == all -- ["customers"]
    # A check that only throws is no condition.
    assert conditional.(key("Orders", "save"), links) == []

    # Only possible says more than conditional.
    save = Enum.find(elements, &(&1.name == "save(String)"))

    handed =
      for l <- links,
          do: if(l.to == save.id, do: put_in(l.attributes["handed"], true), else: l)

    assert conditional.(service_key(), handed) == all -- ["customers", "orders"]
  end

  test "downstream: what a handed call reaches is possible" do
    {elements, links} = map()
    take = Enum.find(elements, &(&1.name == "take(String)"))

    links =
      Enum.map(links, fn
        %Link{type: "calls", to: to} = l when to == take.id ->
          %{l | attributes: Map.put(l.attributes, "handed", true)}

        l ->
          l
      end)

    {:ok, r} = Query.impact(elements, links, service_key(), [])
    assert "writes inventory via take(String) (possible)" in flat(r.downstream)
    assert "writes orders via save(String)" in flat(r.downstream)
  end

  test "downstream: a write that a call makes in a transaction that only reads is possible" do
    {elements, links} = map()
    save = Enum.find(elements, &(&1.name == "save(String)"))

    links =
      Enum.map(links, fn
        %Link{type: "calls", to: to} = l when to == save.id ->
          %{l | attributes: Map.put(l.attributes, "persists", "possible")}

        l ->
          l
      end)

    {:ok, r} = Query.impact(elements, links, service_key(), [])
    assert "writes orders via save(String) (possible)" in flat(r.downstream)
    assert "writes inventory via take(String)" in flat(r.downstream)
    write = Enum.find(r.downstream, &(&1.element.name == "orders"))

    assert SdmapReach.stored(write.link) ==
             "in a transaction that only reads or may be rolled back"

    # The method itself does not say so.
    {:ok, r} = Query.impact(elements, links, save.key, [])
    assert "writes orders via save(String)" in flat(r.downstream)
  end

  test "downstream: a write of a listener that a publisher may undo is possible" do
    {elements, links} = map()
    placed = Enum.find(elements, &(&1.name == "orders.placed"))

    links =
      for l <- links,
          do:
            if(l.type == "listens" and l.to == placed.id,
              do: put_in(l.attributes["persists"], "possible"),
              else: l
            )

    {:ok, r} = Query.impact(elements, links, service_key(), [])
    assert "writes shipments via on(String) after orders.placed (possible)" in flat(r.downstream)
  end

  test "upstream: the entries that reach the element, with the methods that receive them" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    assert [
             %{entry: %{name: "cart.checked-out"}, via: [%{name: "on(String)"}], self: false},
             %{entry: %{name: "POST /orders"}, via: [%{name: "place(String)"}], self: false}
           ] = r.upstream.items
  end

  test "an entry that is the element itself comes first, with whether code uses it" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, "POST /orders", [])
    assert [%{self: true, called: false}] = r.upstream.items
    assert hd(flat(r.downstream)) == "writes audit_log via record(String)"

    {:ok, r} = Query.impact(elements, links, "orders.placed", [])
    assert [%{self: true, called: true} | rest] = r.upstream.items
    assert Enum.map(rest, & &1.entry.name) == ["cart.checked-out", "POST /orders"]
    assert flat(r.downstream) == ["writes shipments via on(String)"]
  end

  test "whether code of the map sends to a trigger, and receives a request or a message" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, "shipments", [])

    assert Enum.map(r.upstream.items, &{&1.entry.name, &1.called}) ==
             [{"cart.checked-out", false}, {"orders.placed", true}, {"POST /orders", false}]

    {:ok, r} = Query.impact(elements, links, service_key(), [])

    received = for e <- r.downstream, do: {e.link.type, e.element.name, e.received}

    assert {"publishes", "orders.rejected", false} in received
    assert {"publishes", "orders.placed", true} in received
    assert {"requests", "POST /payments", false} in received
    assert {"reads", "customers", true} in received
  end

  test "path: the effects on the way, the decisions that must hold, the target" do
    {elements, links} = map()
    {:ok, r} = Query.path(elements, links, "POST /orders", "orders.placed", [])
    assert [%{handler: %{element: %{name: "place(String)"}}, items: items}] = r.paths

    assert shape(items) == [
             "writes audit_log",
             {"must isEmpty() false", ["true"],
              [
                [
                  "reads customers",
                  {"must !active false", ["true"],
                   [
                     [
                       {"loop 35",
                        [
                          "reads inventory",
                          {"if available(…)",
                           [
                             {"true", nil, [{"call take(String)", ["writes inventory"]}]},
                             {"false", nil,
                              [{"call rejected(String)", ["publishes orders.rejected"]}]}
                           ]}
                        ]},
                       "requests POST /payments",
                       {"must status == null false", ["true"],
                        [
                          [
                            "writes orders",
                            {"must express() true", ["false"], [["target orders.placed"]]}
                          ]
                        ]}
                     ]
                   ]}
                ]
              ]}
           ]

    assert r.reverse == false
  end

  test "path across a contract, to itself, and where there is none" do
    {elements, links} = map()
    {:ok, r} = Query.path(elements, links, service_key(), "shipments", [])
    [%{items: items}] = r.paths
    assert inspect(shape(items)) =~ ~s|{"cross orders.placed", [["target shipments"]]}|

    {:ok, r} = Query.path(elements, links, "orders.placed", "orders.placed", [])
    assert [%{items: [%{kind: :target}]}] = r.paths

    {:ok, r} = Query.path(elements, links, "orders.placed", "POST /orders", [])
    assert r.paths == [] and r.reverse == true

    {:ok, r} = Query.path(elements, links, "shipments", "customers", [])
    assert r.paths == [] and r.reverse == false
  end

  test "depth bounds a path, not impact; a package is no start" do
    {elements, links} = map()
    {:ok, deep} = Query.impact(elements, links, service_key(), [])
    assert Query.impact(elements, links, service_key(), depth: 1) == {:ok, deep}

    {:ok, r} = Query.path(elements, links, "POST /orders", "orders.placed", depth: 2)
    assert r.paths == []

    assert {:error, {:no_start, %{type: "namespace"}}} =
             Query.impact(elements ++ [package()], links, "namespace:o", [])
  end

  test "a class, a bean and a data type stand for their methods and operations" do
    {elements, links} = map()
    {:ok, method} = Query.impact(elements, links, service_key(), [])

    for ref <- ["unit:o.Service", "component:o.Service"] do
      {:ok, r} = Query.impact(elements, links, ref, [])
      assert Enum.map(r.starts, & &1.name) == ["place(String)"]
      assert r.downstream == method.downstream
      assert Enum.map(r.upstream.items, & &1.entry.name) == ["cart.checked-out", "POST /orders"]
    end

    {:ok, r} = Query.impact(elements, links, "OrderRequest", [])
    assert Enum.map(r.starts, & &1.name) == ["POST /orders"]
    assert [%{self: true, entry: %{name: "POST /orders"}}] = r.upstream.items
    assert hd(flat(r.downstream)) == "writes audit_log via record(String)"

    {:ok, r} = Query.path(elements, links, "OrderRequest", "component:o.Service", [])
    assert [%{from: %{name: "POST /orders"}, items: items}] = r.paths
    assert inspect(shape(items)) =~ "target place(String)"
  end

  test "impact names the information of a class and a table: what carries and presents it" do
    table = contract("dataset", "sql", "ns", "owners")
    owner = el("unit", "o.Owner", name: "Owner")
    form = el("unit", "o.OwnerForm", name: "OwnerForm")
    other = el("unit", "o.Other", name: "Other")
    saved = contract("interaction", "html", "ns", "POST /owners")
    details = el("screen", "ui:details", name: "Owner details")
    name = el("ui_element", "ui:details>name", name: "name")

    elements = [table, owner, form, other, saved, details, name]

    links = [
      Link.new("maps", owner.id, table.id),
      Link.new("copies", form.id, owner.id),
      Link.new("carries", saved.id, form.id, %{"input" => ["lastName"]}),
      Link.new("presents", details.id, owner.id, %{"shows" => ["lastName"]}),
      Link.new("presents", name.id, owner.id, %{"shows" => ["firstName"]}),
      Link.new("presents", details.id, other.id, %{"shows" => ["x"]})
    ]

    information = fn ref ->
      {:ok, r} = Query.impact(elements, links, ref, [])
      Enum.map(r.information, &{&1.class.name, &1.link.type, &1.element.name})
    end

    assert information.("owners") == [
             {"Owner", "presents", "Owner details"},
             {"Owner", "presents", "name"},
             {"OwnerForm", "carries", "POST /owners"}
           ]

    assert information.("unit:o.OwnerForm") == [{"OwnerForm", "carries", "POST /owners"}]
    assert information.("unit:o.Owner") == information.("owners")

    index = Index.new(elements, links)

    try do
      {:ok, r} = Query.impact(index, [], "owners", [])
      {:ok, from_list} = Query.impact(elements, links, "owners", [])
      assert r == from_list
    after
      Index.delete(index)
    end
  end

  property "impact and path do not depend on the order of elements and links, nor on an index" do
    {elements, links} = map()
    {:ok, impact} = Query.impact(elements, links, service_key(), [])
    {:ok, path} = Query.path(elements, links, "cart.checked-out", "shipments", [])

    check all(
            es <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            ls <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 20
          ) do
      assert Query.impact(es, ls, service_key(), []) == {:ok, impact}
      assert Query.path(es, ls, "cart.checked-out", "shipments", []) == {:ok, path}

      index = Index.new(es, ls)

      try do
        assert Query.impact(index, [], service_key(), []) == {:ok, impact}
      after
        Index.delete(index)
      end
    end

    # From files, which the question reads through its cache of rows.
    dir = Path.join(System.tmp_dir!(), "sdmap-impact-#{System.unique_integer([:positive])}")

    try do
      File.mkdir_p!(dir)
      {:ok, _} = Index.write(dir, elements, links)
      sizes = Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size})
      {:ok, files} = Index.open(dir, sizes)
      assert Query.impact(files, [], service_key(), []) == {:ok, impact}
      assert Query.impact(files, [], service_key(), []) == {:ok, impact}
      Index.delete(files)
    after
      File.rm_rf!(dir)
    end
  end

  test "every effect downstream has a path to it, every trigger a path from it" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    for e <- r.downstream do
      {:ok, p} = Query.path(elements, links, service_key(), e.element.key, [])
      assert p.paths != [], "no path to #{e.element.name}"
    end

    for t <- r.upstream.items do
      {:ok, p} = Query.path(elements, links, t.entry.key, service_key(), [])
      assert p.paths != [], "no path from #{t.entry.name}"
    end

    assert {:ok, %{paths: []}} = Query.path(elements, links, service_key(), "audit_log", [])
  end

  describe "Flow" do
    test "a check that throws guards what follows; a loop keeps its body" do
      {elements, _} = map()
      service = Enum.find(elements, &(&1.key == service_key()))
      a = Flow.analyze(service.attributes["control_flow"])

      assert Flow.dependence(a, [12]) == [{2, "false"}, {9, "false"}]
      assert Flow.dependence(a, [7]) == [{2, "false"}, {6, "true"}]
      assert Flow.dependence(a, [1]) == []
      assert Flow.dependence(a, []) == nil
      assert %{loop: ["true"], computed: true, condition: nil} = Flow.decision(a, 6)

      assert %{ends: %{"true" => :throw, "false" => nil}, guards: ["true", "false"]} =
               Flow.decision(a, 9)

      assert Flow.decision(a, 1) == nil
      assert Flow.dependence(Flow.analyze(%{"nodes" => [], "edges" => []}), [0]) == nil
      cut = Map.put(service.attributes["control_flow"], "truncated", true)
      assert Flow.dependence(Flow.analyze(cut), [1]) == nil
    end

    test "an early return inside a loop leaves the method" do
      flow =
        flow(
          [
            %{"kind" => "initial"},
            %{"kind" => "merge"},
            decision("i < n", 1),
            decision("bad()", 2),
            %{"kind" => "return", "line" => 3},
            call("X#a()V", 4),
            %{"kind" => "return", "line" => 5},
            %{"kind" => "final"}
          ],
          [
            edge(0, 1),
            edge(1, 2),
            edge(2, 3, "true"),
            edge(2, 6, "false"),
            edge(3, 4, "true"),
            edge(3, 5, "false"),
            edge(4, 7),
            edge(5, 1),
            edge(6, 7)
          ]
        )

      a = Flow.analyze(flow)
      assert %{loop: ["true"]} = Flow.decision(a, 2)
      assert %{loop: nil, ends: %{"true" => :return, "false" => nil}} = Flow.decision(a, 3)
      assert Flow.guard_text("true") == "yes" and Flow.guard_text("case 1") == "case 1"
    end
  end
end
