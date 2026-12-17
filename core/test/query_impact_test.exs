# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.QueryImpactTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmCore.Query
  alias SdmCore.Query.{Flow, Index}
  alias SdmSdk.{Element, Link}
  alias SdmSpec.Contract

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
    el("method", "o.#{class}##{name}(Ljava/lang/String;)V",
      name: "#{name}(String)",
      parent: el("class", "o.#{class}", name: class).id,
      attributes: if(flow, do: %{"control_flow" => flow}, else: %{})
    )
  end

  defp package, do: el("package", "o", name: "o")

  defp key(class, name), do: "o.#{class}##{name}(Ljava/lang/String;)V"

  def map do
    classes =
      for c <-
            ~w(Controller Checkout Service Customers Inventory Stock Payments Orders Events Audit Shipping),
          do: el("class", "o.#{c}", name: c)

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

  test "downstream: effects under the decisions they depend on, a loop, a throw, receivers" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    assert shape(r.downstream) == [
             {"call active(String)", ["reads customers"]},
             {"if !active",
              [
                {"true", nil, [{"call rejected(String)", ["publishes orders.rejected"]}]},
                {"false", nil,
                 [
                   {"loop 35",
                    [
                      {"call reserve(String)",
                       [
                         {"call available(String)", ["reads inventory"]},
                         {"if available(…)",
                          [
                            {"true", nil, [{"call take(String)", ["writes inventory"]}]},
                            {"false", nil,
                             [{"call rejected(String)", ["publishes orders.rejected"]}]}
                          ]}
                       ]}
                    ]},
                   {"call charge(String)", ["requests POST /payments"]},
                   {"if status == null",
                    [
                      {"true", :throw, []},
                      {"false", nil,
                       [
                         {"call save(String)", ["writes orders"]},
                         {"if express()",
                          [
                            {"true", nil,
                             [
                               {"call placed(String)",
                                [
                                  {"publishes orders.placed",
                                   [{"listens on(String)", ["writes shipments"]}]}
                                ]}
                             ]},
                            {"false", nil, []}
                          ]}
                       ]}
                    ]}
                 ]}
              ]}
           ]
  end

  test "upstream: the entries that reach the element, with the decisions on the way" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    assert [
             %{entry: %{name: "cart.checked-out"}} = cart,
             %{entry: %{name: "POST /orders"}} = post
           ] =
             r.upstream

    assert [%{handler: %{element: %{name: "on(String)"}}, items: items}] = cart.paths
    assert shape(items) == [{"must complete() true", ["false"], [["target place(String)"]]}]

    assert [%{items: items}] = post.paths

    assert shape(items) == [
             "writes audit_log",
             {"must isEmpty() false", ["true"], [["target place(String)"]]}
           ]
  end

  test "an entry that is the element itself comes first, with whether code uses it" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, "POST /orders", [])
    assert [%{self: true, called: false}] = r.upstream
    assert [%{kind: :handler, element: %{name: "place(String)"}}] = r.downstream

    {:ok, r} = Query.impact(elements, links, "orders.placed", [])
    assert [%{self: true, called: true} | rest] = r.upstream
    assert Enum.map(rest, & &1.entry.name) == ["cart.checked-out", "POST /orders"]
    assert shape(r.downstream) == [{"listens on(String)", ["writes shipments"]}]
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

  test "depth bounds the tree; a class is no start" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), depth: 1)
    assert inspect(shape(r.downstream)) =~ "cut depth"

    {:ok, r} = Query.path(elements, links, "POST /orders", "orders.placed", depth: 2)
    assert r.paths == []

    assert {:error, {:no_start, %{type: "package"}}} =
             Query.impact(elements ++ [package()], links, "package:o", [])
  end

  test "a class, a bean and a data type stand for their methods and operations" do
    {elements, links} = map()

    for ref <- ["class:o.Service", "component:o.Service"] do
      {:ok, r} = Query.impact(elements, links, ref, [])
      assert Enum.map(r.starts, & &1.name) == ["place(String)"]
      assert [%{kind: :start, element: %{name: "place(String)"}, items: [_ | _]}] = r.downstream
      assert Enum.map(r.upstream, & &1.entry.name) == ["cart.checked-out", "POST /orders"]
    end

    {:ok, r} = Query.impact(elements, links, "OrderRequest", [])
    assert Enum.map(r.starts, & &1.name) == ["POST /orders"]
    assert [%{self: true, entry: %{name: "POST /orders"}}] = r.upstream
    assert [%{kind: :start, items: [%{kind: :handler}]}] = r.downstream

    {:ok, r} = Query.path(elements, links, "OrderRequest", "component:o.Service", [])
    assert [%{from: %{name: "POST /orders"}, items: items}] = r.paths
    assert inspect(shape(items)) =~ "target place(String)"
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
  end

  test "every effect downstream is on some path to it, and paths keep within impact" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, service_key(), [])

    for name <- ~w(customers orders.rejected inventory orders orders.placed shipments) do
      {:ok, p} = Query.path(elements, links, service_key(), name, [])
      assert p.paths != [], "no path to #{name}"
    end

    assert {:ok, %{paths: []}} = Query.path(elements, links, service_key(), "audit_log", [])
    assert r.downstream != []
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
      assert Flow.analyze(%{"nodes" => [], "edges" => []}) == nil
      assert Flow.analyze(Map.put(service.attributes["control_flow"], "truncated", true)) == nil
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
