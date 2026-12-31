# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryAspectsTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query
  alias SdmapCore.Query.{Aspects, Dispatched, Index}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSpec.Contract

  ## POST /orders reaches Controller.handle through a security filter;
  ## handle calls Service.place, which calls Service.check in its own
  ## class. A transaction (an interceptor without code) runs round place;
  ## AuditAspect.audit, which writes audit_log, runs round every public
  ## method of Service, as a proxy. Order.stamp runs when an Order is
  ## stored or changed (a JPA callback).

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp contract(type, technology, namespace, address) do
    el(type, Contract.key(technology, namespace, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, namespace, address)
      }
    )
  end

  defp method(class, name, access \\ ["public"]),
    do:
      el("function", "#{class.key}##{name}()V",
        name: "#{name}()",
        parent: class.id,
        attributes: %{"access" => access}
      )

  def map do
    package = el("namespace", "o", name: "o")
    class = &el("unit", "o." <> &1, name: &1, parent: package.id)

    [controller, service, aspect, filter, order] =
      Enum.map(~w(Controller Service AuditAspect Filter Order), class)

    handle = method(controller, "handle")
    place = method(service, "place")
    check = method(service, "check")
    hidden = method(service, "hidden", ["private"])
    audit = method(aspect, "audit")
    guard = method(filter, "guard")
    stamp = method(order, "stamp")

    tx =
      el("component", "aspect spring transaction",
        name: "Transaction",
        attributes: %{"aspect" => %{"concerns" => ["transaction"]}}
      )

    post = contract("operation", "http", nil, "POST /orders")
    audit_log = contract("dataset", "sql", "app", "audit_log")

    proxied = %{"access_none" => ~w(abstract final private static), "initializers" => false}

    links = [
      Link.new("exposes", handle.id, post.id),
      Link.new("calls", handle.id, place.id, %{"order" => 1}),
      Link.new("calls", place.id, check.id, %{"order" => 1}),
      Link.new("calls", place.id, hidden.id, %{"order" => 2}),
      Link.new("writes", audit.id, audit_log.id),
      Aspect.intercepts(guard.id, post.id,
        phase: "before",
        mechanism: "pipeline",
        side: "in",
        stage: "transport"
      ),
      Aspect.intercepts(tx.id, place.id, phase: "around", mechanism: "proxy", order: 1),
      Aspect.intercepts(audit.id, service.id,
        phase: "after_returning",
        mechanism: "proxy",
        scope: %{"methods" => proxied}
      ),
      Aspect.intercepts(stamp.id, order.id,
        phase: "before",
        mechanism: "callback",
        event: ~w(persist update)
      )
    ]

    elements =
      [package, controller, service, aspect, filter, handle, place, check, hidden, audit, guard] ++
        [order, stamp, tx, post, audit_log]

    %{
      elements: elements,
      links: links,
      handle: handle,
      place: place,
      check: check,
      hidden: hidden,
      audit: audit,
      guard: guard,
      tx: tx,
      service: service
    }
  end

  defp both(m, fun) do
    index = Index.new(m.elements, m.links)

    try do
      a = fun.(m.elements, m.links)
      b = fun.(index, [])
      assert a == b
      a
    after
      Index.delete(index)
    end
  end

  defp labels(steps), do: Enum.map(steps, &{&1.depth, &1.link.type, &1.element.name})

  test "a chain passes the code that intercepts each place, from the outside in" do
    m = map()

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

    assert labels(page.items) == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {2, "intercepts", "Transaction"},
             {2, "calls", "place()"},
             # A call within Service passes no proxy: nothing round check.
             {3, "calls", "check()"},
             {3, "calls", "hidden()"},
             # The audit runs after place returns.
             {2, "intercepts", "audit()"},
             {3, "writes", "audit_log"}
           ]
  end

  test "what triggers data that code writes round a method: only calls that pass the proxy" do
    m = map()
    audited = m.elements |> Enum.find(&(&1.name == "audit_log")) |> Map.fetch!(:key)

    triggers = fn m ->
      {:ok, r} = both(m, &Query.impact(&1, &2, audited, []))
      for t <- r.upstream.items, do: {t.entry.name, Enum.map(t.via, fn m -> m.name end)}
    end

    assert triggers.(m) == [{"POST /orders", ["handle()"]}]

    # An endpoint of Service itself, whose call of check passes no proxy; the
    # audit runs round the method of the endpoint.
    [own, hidden] =
      for n <- ["GET /own", "GET /hidden"], do: contract("operation", "http", nil, n)

    call = Link.new("calls", m.hidden.id, m.check.id)
    links = [Link.new("exposes", m.hidden.id, hidden.id), call | m.links]
    m = %{m | elements: [own, hidden | m.elements], links: links}
    assert triggers.(m) == [{"POST /orders", ["handle()"]}]

    m = %{m | links: [Link.new("exposes", m.check.id, own.id) | m.links]}
    assert triggers.(m) == [{"GET /own", ["check()"]}, {"POST /orders", ["handle()"]}]
  end

  test "a call passes a proxy if its object is one that was injected" do
    m = map()
    call = &%{"kind" => "call", "method" => m.check.key, "on" => &1}
    self = %{"field" => "self", "of" => %{"this" => true}}

    injects =
      Link.new("injects", m.service.id, m.service.id, %{
        "points" => [%{"field" => "self", "beans" => [m.service.key]}]
      })

    # What the answers say of the audit where place calls check on these.
    audited = fn objects ->
      flow = %{"nodes" => [%{"kind" => "initial"} | Enum.map(objects, call)]}
      place = put_in(m.place.attributes["control_flow"], flow).place
      elements = for e <- m.elements, do: if(e.id == place.id, do: place, else: e)
      links = [injects | m.links]
      links = Dispatched.mark(links, SdmapReach.CallTargets.find(elements, links))
      m = %{m | elements: elements, links: links}

      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))
      {:ok, _} = both(m, &Query.impact(&1, &2, "POST /orders", []))

      for %{element: %{name: "audit()"}} = s <- page.items,
          do: {s.depth, Map.get(s.link.attributes, "heuristic", false)}
    end

    # The audit round place itself is always there, at depth 2.
    assert audited.([%{"this" => true}]) == [{2, false}]
    assert audited.([self]) == [{3, false}, {2, false}]
    assert audited.([self, %{"this" => true}]) == [{3, true}, {2, false}]
  end

  test "code for the objects of some classes runs where the entry names them" do
    m = map()
    scope = %{"objects" => ["o.A"]}
    link = Aspect.intercepts(m.audit.id, m.handle.id, phase: "before", scope: scope)

    # Whether handle's audit is there, and only possibly, by the beans that
    # the entry names.
    audited = fn beans ->
      links =
        for l <- m.links do
          if l.type == "exposes" and beans != nil,
            do: %{l | attributes: %{"beans" => beans}},
            else: l
        end

      m = %{m | links: [link | links]}
      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

      for %{depth: 1, element: %{name: "audit()"}} = s <- page.items,
          do: Map.get(s.link.attributes, "heuristic", false)
    end

    assert audited.(["o.A"]) == [false]
    assert audited.(["o.B"]) == []
    assert audited.(["o.A", "o.B"]) == [true]
    assert audited.(nil) == [true]
  end

  test "code that runs after a place comes behind what the place does" do
    m = map()
    filter = Enum.find(m.elements, &(&1.key == "o.Filter"))
    log = method(filter, "log")
    post = Enum.find(m.elements, &(&1.name == "POST /orders"))
    orders = contract("dataset", "sql", "app", "orders")
    access_log = contract("dataset", "sql", "app", "access_log")

    links =
      m.links ++
        [
          Link.new("writes", m.place.id, orders.id),
          Link.new("writes", log.id, access_log.id),
          Aspect.intercepts(log.id, post.id,
            phase: "after",
            mechanism: "pipeline",
            side: "in",
            stage: "transport"
          )
        ]

    m = %{m | elements: m.elements ++ [log, orders, access_log], links: links}

    {:ok, r} = both(m, &Query.impact(&1, &2, "POST /orders", []))
    assert Enum.map(r.downstream, & &1.element.name) == ~w(orders audit_log access_log)

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

    assert page.items |> labels() |> Enum.filter(&(elem(&1, 0) == 1)) == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {1, "intercepts", "log()"}
           ]
  end

  test "what code does that runs only where a place fails is a possible effect" do
    m = map()
    filter = Enum.find(m.elements, &(&1.key == "o.Filter"))
    failed = method(filter, "failed")
    post = Enum.find(m.elements, &(&1.name == "POST /orders"))
    errors = contract("dataset", "sql", "app", "errors")
    writes = Link.new("writes", failed.id, errors.id)
    thrown = &Aspect.intercepts(failed.id, &1, [phase: "after_throwing"] ++ &2)

    effects = fn at, start ->
      m = %{m | elements: m.elements ++ [failed, errors], links: m.links ++ [writes, at]}
      {:ok, r} = both(m, &Query.impact(&1, &2, start, []))
      Enum.sort(for e <- r.downstream, do: {e.element.name, e.possible})
    end

    # At the contract that the code offers, and at a method that is called.
    at_contract = thrown.(post.id, mechanism: "pipeline", side: "in", stage: "transport")
    at_method = thrown.(m.place.id, mechanism: "proxy")
    expected = [{"audit_log", false}, {"errors", true}]

    assert effects.(at_contract, "POST /orders") == expected
    assert effects.(at_method, "POST /orders") == expected
    assert effects.(at_method, "o.Controller#handle()V") == expected
    # The code itself writes for sure.
    assert effects.(at_method, "o.Filter#failed()V") == [{"errors", false}]
  end

  test "what is behind code that does not always proceed may run or never runs" do
    m = map()
    orders = contract("dataset", "sql", "app", "orders")
    skips = method(m.service, "skips")

    ask = fn proceeds, opts ->
      links =
        [
          Link.new("writes", m.place.id, orders.id),
          Aspect.intercepts(
            skips.id,
            m.place.id,
            [phase: "around", mechanism: "proxy", order: 0, proceeds: proceeds] ++ opts
          )
          | m.links
        ]

      m = %{m | elements: m.elements ++ [orders, skips], links: links}
      {:ok, r} = both(m, &Query.impact(&1, &2, "POST /orders", []))
      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))
      {:ok, p} = both(m, &Query.path(&1, &2, "POST /orders", orders.key, []))

      {Enum.sort(for e <- r.downstream, do: {e.element.name, e.possible}), labels(page.items),
       p.paths != []}
    end

    assert {[{"audit_log", true}, {"orders", true}], _, true} = ask.("possible", [])
    assert {[{"audit_log", true}, {"orders", true}], _, true} = ask.("never", heuristic: true)
    assert {[], chain, false} = ask.("never", [])

    # The call stays in the chain, without what it would do.
    assert chain == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {2, "intercepts", "skips()"},
             {2, "intercepts", "Transaction"},
             {2, "calls", "place()"},
             {2, "intercepts", "audit()"}
           ]
  end

  test "a call leaves code through the code that intercepts its client, then its contract" do
    m = map()
    client_class = el("unit", "o.Client", name: "Client")
    sign = method(client_class, "sign")
    trace = method(client_class, "trace")
    channel = el("component", "grpc_java channel payments", name: "payments")
    pay = contract("operation", "http", "payments", "POST /pay")

    links =
      m.links ++
        [
          Link.new("requests", m.check.id, pay.id, %{"clients" => [channel.id]}),
          Link.new("requests", m.hidden.id, pay.id),
          Aspect.intercepts(sign.id, channel.id,
            phase: "around",
            mechanism: "pipeline",
            stage: "transport"
          ),
          Aspect.intercepts(trace.id, pay.id, phase: "before", mechanism: "pipeline", side: "out")
        ]

    m = %{m | elements: m.elements ++ [client_class, sign, trace, channel, pay], links: links}
    {:ok, _, page} = both(m, &Query.chain(&1, &2, "o.Service#place()V", []))

    assert labels(page.items) == [
             {1, "calls", "check()"},
             {2, "intercepts", "sign()"},
             {2, "intercepts", "trace()"},
             {2, "requests", "POST /pay"},
             {1, "calls", "hidden()"},
             # Without clients, only the code at the contract runs.
             {2, "intercepts", "trace()"},
             {2, "requests", "POST /pay"}
           ]
  end

  test "with abstractions, the chain reaches the contracts of the code that intercepts" do
    m = map()
    owner = fn _ -> nil end
    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", abstract: owner))

    assert Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.name}) == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {2, "writes", "audit_log"}
           ]
  end

  test "with abstractions, what code may read, write, request or send is under a condition" do
    m = map()
    nodes = for kind <- ~w(initial call return final), do: %{"kind" => kind}
    edges = for i <- 0..2, do: %{"from" => i, "to" => i + 1}
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    place = put_in(m.place.attributes["control_flow"], flow).place

    run = "if intercepting or called code lets it run"
    orders = contract("dataset", "sql", "app", "orders")

    for {type, contract, attributes, said} <- [
          {"writes", orders, %{}, run},
          # The change runs, but the end of the transaction may not write it.
          {"writes", orders, %{"deferred" => "transaction"}, "if it is stored"},
          {"requests", contract("operation", "http", "pay", "POST /pay"), %{}, run},
          {"publishes", contract("channel", "kafka", "app", "orders"), %{}, run},
          # What the framework sends once the method is over is at no call of it.
          {"publishes", contract("channel", "kafka", "app", "orders-dlt"),
           %{"phase" => "after_throwing"}, "if it fails"},
          {"publishes", contract("channel", "spring_event", "app", "Placed"),
           %{"phase" => "after_returning"}, run}
        ] do
      attributes = Map.put(attributes, "runs", "possible")
      attributes = if attributes["phase"], do: attributes, else: Map.put(attributes, "nodes", [1])
      link = Link.new(type, place.id, contract.id, attributes)
      elements = [contract, place | List.delete(m.elements, m.place)]
      m = %{m | elements: elements, links: [link | m.links]}

      {:ok, _, page} = both(m, &Query.chain(&1, &2, place.key, abstract: fn _ -> nil end))

      assert [%{condition: condition}] =
               Enum.filter(page.items, &(&1.link.type == type and &1.element.id == contract.id))

      assert condition == [said]
    end
  end

  test "with abstractions, one of several texts has the condition of the call that makes it" do
    m = map()
    table = contract("dataset", "sql", "app", "orders")
    call = %{"kind" => "call"}

    flow = %{
      "nodes" =>
        [%{"kind" => "initial"}, %{"kind" => "decision", "condition" => "on"}] ++
          [call, call, call, %{"kind" => "final"}],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2, "guard" => "true"},
        %{"from" => 1, "to" => 3, "guard" => "false"},
        %{"from" => 2, "to" => 4},
        %{"from" => 3, "to" => 4},
        %{"from" => 4, "to" => 5}
      ],
      "regions" => [],
      "truncated" => false
    }

    place = put_in(m.place.attributes["control_flow"], flow).place

    for {made_at, expected} <- [
          {[2], "if on"},
          {[3], "if not (on)"},
          {[2, 3], "with some of its texts"},
          {[4], "with some of its texts"},
          {nil, "with some of its texts"}
        ] do
      choice = %{"node" => 4, "choice" => "c", "texts" => [0], "of" => 2}
      choice = if made_at, do: Map.put(choice, "made_at", made_at), else: choice
      attributes = %{"runs" => "possible", "nodes" => [4], "choices" => [choice]}
      link = Link.new("writes", place.id, table.id, attributes)
      elements = [table, place | List.delete(m.elements, m.place)]
      m = %{m | elements: elements, links: [link | m.links]}
      {:ok, _, page} = both(m, &Query.chain(&1, &2, place.key, abstract: fn _ -> nil end))

      assert [%{condition: [^expected]}] =
               Enum.filter(page.items, &(&1.element.id == table.id and &1.link.type == "writes"))
    end
  end

  test "with abstractions, what code does before and after it goes on is round the place" do
    m = map()

    [first, orders, last] =
      for n <- ~w(first orders last), do: contract("dataset", "sql", "app", n)

    call = fn key, line -> %{"kind" => "call", "method" => key, "line" => line} end

    flow = fn calls ->
      nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "return"}, %{"kind" => "final"}]
      edges = for i <- 0..(length(nodes) - 2), do: %{"from" => i, "to" => i + 1}
      %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    end

    advice = %{
      "control_flow" => flow.([call.("jdbc", 1), call.("proceed", 2), call.("jdbc", 3)]),
      "steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [2]}]
    }

    wrap = %{method(m.service, "wrap") | attributes: advice}
    handle = m.handle
    handle = put_in(handle.attributes["control_flow"], flow.([call.(m.place.key, 7)]))
    elements = [handle, wrap, first, orders, last | List.delete(m.elements, m.handle)]
    owner = fn _ -> nil end

    ask = fn opts ->
      links = [
        Link.new("writes", wrap.id, first.id, %{"lines" => [1]}),
        Link.new("writes", wrap.id, last.id, %{"lines" => [3]}),
        Link.new("writes", m.place.id, orders.id),
        Aspect.intercepts(
          wrap.id,
          m.place.id,
          [phase: "around", mechanism: "proxy", order: 0] ++ opts
        )
        | m.links
      ]

      m = %{m | elements: elements, links: links}
      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", abstract: owner))
      for %{link: %{type: "writes"}} = s <- page.items, do: {s.element.name, s.condition}
    end

    assert ask.([]) == [
             {"first", :always},
             {"orders", :always},
             {"audit_log", :always},
             {"last", :always}
           ]

    assert ask.(proceeds: "possible") == [
             {"first", :always},
             {"orders", ["if intercepting or called code lets it run"]},
             {"audit_log", nil},
             {"last", :always}
           ]

    assert ask.(proceeds: "never") == [{"first", :always}, {"last", :always}]
  end

  test "chain says once that steps may not run, however many are on the way" do
    m = map()

    run = fn method, to ->
      call = %{"kind" => "call", "method" => to, "line" => 1}
      nodes = [%{"kind" => "initial"}, call, %{"kind" => "final"}]
      edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}]
      put_in(method.attributes["control_flow"], %{"nodes" => nodes, "edges" => edges})
    end

    [each, one] = for n <- ~w(each one), do: method(m.service, n)
    [handle, each] = [run.(m.handle, each.key), run.(each, one.key)]
    lines = contract("dataset", "sql", "app", "order_line")
    elements = [handle, each, one, lines | List.delete(m.elements, m.handle)]

    ask = fn runs ->
      runs = Map.put(runs, "lines", [1])

      links = [
        Link.new("calls", handle.id, each.id, runs),
        Link.new("calls", each.id, one.id, runs),
        Link.new("writes", one.id, lines.id)
        | m.links
      ]

      m = %{m | elements: elements, links: links}
      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", abstract: fn _ -> nil end))
      for %{element: %{name: "order_line"}} = s <- page.items, do: s.condition
    end

    assert ask.(%{}) == [:always]
    assert ask.(%{"runs" => "possible"}) == [["if intercepting or called code lets it run"]]
    assert ask.(%{"persists" => "possible"}) == [["if it is stored"]]
    # An exception may undo it, but where the code goes on, it is stored.
    assert ask.(%{"persists" => "unless_error"}) == [:always]
  end

  ## Round Service.place runs `outer`, which writes o1, has `helper` write
  ## h1, go on and write h2, then writes o2; inside it `inner`, which
  ## writes i1, goes on if a condition holds, then writes i2.
  defp round_map(proceeds) do
    m = map()
    [outer, helper, inner] = for n <- ~w(outer helper inner), do: method(m.service, n)
    tables = for n <- ~w(o1 o2 h1 h2 i1 i2 orders), into: %{}, do: {n, sql(n)}
    call = fn key, line -> %{"kind" => "call", "method" => key, "line" => line} end
    edge = fn {a, b} -> %{"from" => a, "to" => b} end

    flow = fn nodes, edges ->
      %{
        "nodes" => [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}],
        "edges" => edges,
        "regions" => [],
        "truncated" => false
      }
    end

    code = fn method, nodes, edges, at ->
      attributes = %{
        "control_flow" => flow.(nodes, edges),
        "steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [at]}]
      }

      %{method | attributes: attributes}
    end

    row = Enum.map([{0, 1}, {1, 2}, {2, 3}, {3, 4}], edge)
    outer = code.(outer, [call.("w", 1), call.(helper.key, 2), call.("w", 3)], row, 2)
    helper = code.(helper, [call.("w", 1), call.("go", 2), call.("w", 3)], row, 2)

    checked = [call.("w", 1), %{"kind" => "decision", "condition" => "open", "line" => 2}]

    ways =
      [edge.({0, 1}), edge.({1, 2}), edge.({3, 4}), edge.({4, 5})] ++
        [
          %{"from" => 2, "to" => 3, "guard" => "true"},
          %{"from" => 2, "to" => 5, "guard" => "false"}
        ]

    inner = code.(inner, checked ++ [call.("go", 3), call.("w", 4)], ways, 3)
    calls = flow.([call.(m.place.key, 7)], Enum.take(row, 2))
    handle = %{m.handle | attributes: %{"access" => ["public"], "control_flow" => calls}}

    writes = fn from, to, line ->
      Link.new("writes", from.id, tables[to].id, %{"lines" => [line]})
    end

    around = &Aspect.intercepts(&1.id, m.place.id, [phase: "around", mechanism: "proxy"] ++ &2)

    links = [
      writes.(outer, "o1", 1),
      writes.(outer, "o2", 3),
      writes.(helper, "h1", 1),
      writes.(helper, "h2", 3),
      writes.(inner, "i1", 1),
      writes.(inner, "i2", 4),
      Link.new("calls", outer.id, helper.id),
      Link.new("writes", m.place.id, tables["orders"].id),
      around.(outer, order: 1),
      around.(inner, [order: 2] ++ proceeds)
    ]

    elements = [handle, outer, helper, inner] ++ Map.values(tables)
    %{m | elements: elements ++ List.delete(m.elements, m.handle), links: links ++ m.links}
  end

  defp sql(name), do: contract("dataset", "sql", "app", name)

  test "the queries go on from code round a place to it, and behind it to the rest" do
    m = round_map([])

    for start <- ["POST /orders", m.handle.key, m.place.key] do
      {:ok, r} = both(m, &Query.impact(&1, &2, start, []))
      # `audit` runs behind all the code round the place.
      assert Enum.map(r.downstream, & &1.element.name) == ~w(o1 h1 i1 orders i2 h2 o2 audit_log)
    end

    {:ok, p} = both(m, &Query.path(&1, &2, "POST /orders", "sql app o2", []))
    assert [%{items: items}] = p.paths

    assert [%{element: %{name: "o1"}}, %{element: %{name: "h1"}}, %{element: %{name: "i1"}} | _] =
             items

    assert %{kind: :target, element: %{name: "o2"}} = List.last(items)

    # The table of the place needs the condition of the code round it.
    {:ok, p} = both(m, &Query.path(&1, &2, "POST /orders", "sql app orders", []))
    assert [%{items: [_o1, _h1, %{element: %{name: "i1"}}, must]}] = p.paths
    assert %{kind: :must, condition: "open", guards: ["true"], paths: [%{items: [target]}]} = must
    assert %{kind: :target, item: %{possible: false}} = target

    {:ok, p} = both(m, &Query.path(&1, &2, "POST /orders", "sql app i1", []))
    assert [%{items: [%{kind: :effect}, %{kind: :effect}, %{kind: :target}]}] = p.paths

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

    assert for(s <- page.items, do: {s.depth, s.element.name, s.resumed}) == [
             {1, "guard()", false},
             {1, "handle()", false},
             {2, "outer()", false},
             {3, "o1", false},
             {3, "helper()", false},
             {4, "h1", false},
             {2, "Transaction", false},
             {2, "inner()", false},
             {3, "i1", false},
             {2, "place()", false},
             {3, "check()", false},
             {3, "hidden()", false},
             {3, "orders", false},
             {2, "inner()", true},
             {3, "i2", false},
             {2, "outer()", true},
             {3, "helper()", true},
             {4, "h2", false},
             {3, "o2", false},
             {2, "audit()", false},
             {3, "audit_log", false}
           ]
  end

  test "code round a place that may not go on makes only the place possible" do
    ask = fn proceeds ->
      m = round_map(proceeds: proceeds)
      {:ok, r} = both(m, &Query.impact(&1, &2, "POST /orders", []))
      {:ok, p} = both(m, &Query.path(&1, &2, "POST /orders", "sql app o2", []))
      items = for %{kind: :effect} = e <- hd(p.paths).items, do: {e.element.name, e.possible}
      {for(e <- r.downstream, do: {e.element.name, e.possible}), items}
    end

    {effects, way} = ask.("possible")
    assert {"orders", true} in effects and {"i2", false} in effects and {"o1", false} in effects
    assert {"i1", false} in way

    {effects, _way} = ask.("never")
    assert Enum.map(effects, &elem(&1, 0)) == ~w(o1 h1 i1 i2 h2 o2)
  end

  test "the effects of a method include those of the code that intercepts it" do
    m = map()

    for start <- ["o.Service#place()V", "o.Controller#handle()V"] do
      {:ok, r} = both(m, &Query.impact(&1, &2, start, []))
      assert [%{element: %{name: "audit_log"}, via: [%{name: "audit()"}]}] = r.downstream
    end

    # Called within Service, check passes no proxy; called from outside,
    # the audit runs round it.
    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Service#check()V", []))
    assert [%{element: %{name: "audit_log"}}] = r.downstream
  end

  ## Store.save writes orders through the life of an Order; Store.bulk
  ## writes it with SQL. Order.stamp runs before an Order is stored,
  ## Listener.logged after, and logged writes order_log.
  # POST /orders → handle() of the interface Port, which runs One or Two;
  # `advised`: which of their methods, by name, an advice runs before.
  defp dispatched_map(advised) do
    class = &el("unit", "o." <> &1, name: &1)
    [port, one, two] = units = Enum.map(~w(Port One Two), class)
    declared = method(port, "run")
    m = map()
    [post, audit_log] = named(m, ["POST /orders", "audit_log"])

    targets =
      for unit <- [one, two],
          table = sql("by_" <> unit.name),
          do: {method(unit, "run"), table}

    runs = Enum.map(targets, &elem(&1, 0))

    links =
      for({run, table} <- targets, do: Link.new("writes", run.id, table.id)) ++
        for(run <- runs, do: Link.new("implements", run.id, declared.id)) ++
        for unit <- [one, two],
            unit.name in advised,
            do: Aspect.intercepts(m.audit.id, unit.id, phase: "before", mechanism: "proxy")

    links = [
      Link.new("exposes", m.handle.id, post.id),
      Link.new("calls", m.handle.id, declared.id, %{"dispatch" => true}),
      Link.new("writes", m.audit.id, audit_log.id) | links
    ]

    tables = Enum.map(targets, &elem(&1, 1))
    elements = [m.handle, post, m.audit, audit_log, declared] ++ units ++ runs ++ tables
    %{elements: elements, links: links}
  end

  defp named(m, names),
    do: for(name <- names, do: Enum.find(m.elements, &(&1.name == name)))

  defp effects(m, start) do
    {:ok, r} = both(m, &Query.impact(&1, &2, start, []))
    for e <- r.downstream, into: %{}, do: {e.element.name, e.possible}
  end

  test "what intercepts one of several possible targets is possible, what intercepts all is sure" do
    assert %{"audit_log" => true, "by_One" => true, "by_Two" => true} =
             effects(dispatched_map(["One"]), "POST /orders")

    assert %{"audit_log" => false, "by_One" => true, "by_Two" => true} =
             effects(dispatched_map(["One", "Two"]), "POST /orders")

    refute is_map_key(effects(dispatched_map([]), "POST /orders"), "audit_log")
  end

  test "an effect is as sure from the method as from what calls it" do
    ask = fn opts ->
      m = map()
      table = sql("orders")

      links =
        for l <- m.links, l.type != "intercepts" or l.from not in [m.audit.id, m.tx.id], do: l

      advice = Aspect.intercepts(m.audit.id, m.place.id, [mechanism: "proxy"] ++ opts)
      links = [Link.new("writes", m.place.id, table.id), advice | links]
      m = %{m | elements: [table | m.elements], links: links}
      {effects(m, "POST /orders"), effects(m, "o.Service#place()V")}
    end

    sure = %{"audit_log" => false, "orders" => false}
    assert ask.(phase: "before") == {sure, sure}

    possible = %{sure | "audit_log" => true}
    assert ask.(phase: "before", heuristic: true) == {possible, possible}
    assert ask.(phase: "after_throwing") == {possible, possible}

    behind = %{sure | "orders" => true}
    assert ask.(phase: "around", proceeds: "possible") == {behind, behind}
    # A call within the class still runs it.
    assert ask.(phase: "around", proceeds: "never") == {%{"audit_log" => false}, behind}
  end

  test "a listener that may not receive is possible, and still named on the way" do
    m = map()
    [post, audit_log] = named(m, ["POST /orders", "audit_log"])
    event = contract("channel", "spring_event", "app", "o.Placed")
    listen = &Link.new("listens", &1.id, event.id, Map.merge(%{"synchronous" => true}, &2))

    links = [
      Link.new("exposes", m.handle.id, post.id),
      Link.new("publishes", m.handle.id, event.id),
      Link.new("writes", m.audit.id, audit_log.id),
      Link.new("calls", m.check.id, m.audit.id),
      listen.(m.audit, %{"heuristic" => true}),
      listen.(m.check, %{})
    ]

    m = %{m | elements: [event | m.elements], links: List.delete_at(links, 3)}
    assert effects(m, "POST /orders") == %{"o.Placed" => false, "audit_log" => true}

    m = %{m | links: links}
    assert effects(m, "POST /orders") == %{"o.Placed" => false, "audit_log" => false}

    {:ok, r} = both(m, &Query.impact(&1, &2, "audit_log", []))
    via = for t <- r.upstream.items, t.entry.id == event.id, do: Enum.map(t.via, & &1.name)
    assert via in [[], [["audit()", "check()"]], [["check()", "audit()"]]]
  end

  defp callbacks_map do
    package = el("namespace", "o", name: "o")
    class = &el("unit", "o." <> &1, name: &1, parent: package.id)
    [store, order, listener] = Enum.map(~w(Store Order Listener), class)

    save = method(store, "save")
    bulk = method(store, "bulk")
    stamp = method(order, "stamp")
    logged = method(listener, "logged")
    orders = contract("dataset", "sql", "app", "orders")
    order_log = contract("dataset", "sql", "app", "order_log")
    lifecycle = %{"lifecycle" => [%{"entity" => "o.Order", "events" => ["persist"]}]}

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("writes", save.id, orders.id, lifecycle),
      Link.new("writes", bulk.id, orders.id),
      Link.new("writes", logged.id, order_log.id),
      Aspect.intercepts(stamp.id, order.id,
        phase: "before",
        mechanism: "callback",
        event: ~w(persist update),
        order: 1
      ),
      Aspect.intercepts(logged.id, order.id,
        phase: "after_returning",
        mechanism: "callback",
        event: "persist",
        order: 0
      )
    ]

    %{
      elements: [package, store, order, listener, save, bulk, stamp, logged, orders, order_log],
      links: links
    }
  end

  test "a chain runs the callbacks of the entities a write goes through" do
    m = callbacks_map()

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "o.Store#save()V", []))

    assert labels(page.items) == [
             {1, "intercepts", "stamp()"},
             {1, "writes", "orders"},
             {1, "intercepts", "logged()"},
             {2, "writes", "order_log"}
           ]

    # The order of the map does not change it.
    shuffled = %{m | elements: Enum.reverse(m.elements), links: Enum.reverse(m.links)}
    assert {:ok, _, ^page} = both(shuffled, &Query.chain(&1, &2, "o.Store#save()V", []))

    # A write past the life of objects runs none.
    {:ok, _, page} = both(m, &Query.chain(&1, &2, "o.Store#bulk()V", []))
    assert labels(page.items) == [{1, "writes", "orders"}]
  end

  test "the effects of a write include those of its callbacks" do
    m = callbacks_map()

    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Store#save()V", []))
    assert Enum.map(r.downstream, & &1.element.name) == ["orders", "order_log"]

    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Store#bulk()V", []))
    assert Enum.map(r.downstream, & &1.element.name) == ["orders"]

    {:ok, r} = both(m, &Query.path(&1, &2, "o.Store#save()V", "order_log", []))
    assert r.paths != []
  end

  test "the callbacks of a write that is only possible are possible" do
    m = callbacks_map()

    links =
      for l <- m.links do
        if l.attributes["lifecycle"], do: put_in(l.attributes["runs"], "possible"), else: l
      end

    {:ok, r} = both(%{m | links: links}, &Query.impact(&1, &2, "o.Store#save()V", []))

    assert Enum.map(r.downstream, &{&1.element.name, &1.possible}) ==
             [{"orders", true}, {"order_log", true}]
  end

  test "a write at the end of the transaction is the effect only if there is no other" do
    m = callbacks_map()

    [store, bulk, orders] = named(m, ["Store", "bulk()", "orders"])

    close = method(store, "close")
    later = Link.new("writes", close.id, orders.id, %{"deferred" => "transaction"})

    deferred = fn links ->
      m = %{elements: [close | m.elements], links: links ++ m.links}
      {:ok, r} = both(m, &Query.impact(&1, &2, "o.Store#close()V", []))
      for e <- r.downstream, do: {e.element.name, SdmapReach.deferred(e.link)}
    end

    assert deferred.([later]) == [{"orders", "at the end of the transaction"}]
    assert deferred.([later, Link.new("calls", close.id, bulk.id)]) == [{"orders", nil}]
  end

  # Envers audits Order and Customer: after a write of an Order it writes
  # the audit table of orders and REVINFO, not that of customers.
  defp envers_map do
    m = callbacks_map()
    [package | _] = m.elements
    customer = el("unit", "o.Customer", name: "Customer", parent: package.id)
    envers = el("component", "aspect hibernate_envers audit", name: "Hibernate Envers")
    order = Enum.find(m.elements, &(&1.key == "o.Order"))

    [orders_aud, customer_aud, revinfo] =
      for t <- ~w(orders_aud customer_aud revinfo), do: contract("dataset", "sql", "app", t)

    audits =
      for entity <- [order, customer] do
        Aspect.intercepts(envers.id, entity.id,
          phase: "after_returning",
          mechanism: "callback",
          event: ~w(persist remove update)
        )
      end

    links =
      audits ++
        [
          Link.new("writes", envers.id, orders_aud.id, %{"entities" => ["o.Order"]}),
          Link.new("writes", envers.id, customer_aud.id, %{"entities" => ["o.Customer"]}),
          Link.new("writes", envers.id, revinfo.id)
        ]

    %{
      elements: m.elements ++ [customer, envers, orders_aud, customer_aud, revinfo],
      links: m.links ++ links
    }
  end

  test "a callback accesses the data of the entities it runs for alone" do
    m = envers_map()

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "o.Store#save()V", []))

    assert labels(page.items) == [
             {1, "intercepts", "stamp()"},
             {1, "writes", "orders"},
             {1, "intercepts", "logged()"},
             {2, "writes", "order_log"},
             {1, "intercepts", "Hibernate Envers"},
             {2, "writes", "revinfo"},
             {1, "writes", "orders_aud"}
           ]

    shuffled = %{m | elements: Enum.reverse(m.elements), links: Enum.reverse(m.links)}
    assert {:ok, _, ^page} = both(shuffled, &Query.chain(&1, &2, "o.Store#save()V", []))

    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Store#save()V", []))
    names = Enum.map(r.downstream, & &1.element.name)
    assert "orders_aud" in names and "revinfo" in names
    refute "customer_aud" in names

    # A bulk write runs no callbacks, so no audit.
    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Store#bulk()V", []))
    assert Enum.map(r.downstream, & &1.element.name) == ["orders"]
  end

  test "the code that intercepts is set off by the entries of its places" do
    m = map()
    {:ok, r} = both(m, &Query.impact(&1, &2, "o.AuditAspect#audit()V", []))
    assert [%{entry: %{name: "POST /orders"}}] = r.upstream.items
  end

  test "a path leads through the code that intercepts" do
    m = map()
    {:ok, r} = both(m, &Query.path(&1, &2, "POST /orders", "audit_log", []))
    assert r.paths != []
  end

  test "code whose order nothing tells says so in a chain, the aspects and a path" do
    m = map()
    trace = method(m.service, "trace")
    guards = for i <- [trace, m.guard], do: i.id
    log = contract("dataset", "sql", "app", "trace_log")

    links =
      for(id <- guards, do: Aspect.intercepts(id, m.place.id, phase: "before", order: 7)) ++
        [Link.new("writes", trace.id, log.id) | m.links]

    m = %{m | elements: [trace, log | m.elements], links: links}
    unknown = %{"unordered" => 2}
    said = fn items -> for i <- items, a = Aspects.among(i.link), do: {i.link.from, a} end
    expected = guards |> Enum.sort() |> Enum.map(&{&1, unknown})

    {:ok, _, chain} = both(m, &Query.chain(&1, &2, m.handle.key, []))
    assert chain.items |> said.() |> Enum.sort() == expected

    {:ok, r} = both(m, &Query.aspects(&1, &2, m.place.key, []))
    assert r.interceptors.items |> said.() |> Enum.sort() == expected

    {:ok, r} = both(m, &Query.path(&1, &2, m.handle.key, log.key, []))
    assert [%{items: items}] = r.paths
    assert %{kind: :target, item: %{among: ^unknown}} = List.last(items)
  end

  test "aspects names what intercepts a place and where code intercepts" do
    m = map()

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.Service#place()V", []))

    assert Enum.map(r.interceptors.items, &{&1.place.name, &1.code.name}) == [
             {"place()", "Transaction"},
             {"place()", "audit()"}
           ]

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.AuditAspect#audit()V", []))
    assert r.interceptors.total == 0
    assert Enum.map(r.places.items, & &1.name) == ["check()", "place()"]

    # A class: each of its methods; the private one has none.
    {:ok, r} = both(m, &Query.aspects(&1, &2, "unit:o.Service", limit: 2))
    assert r.interceptors.total == 3
    assert length(r.interceptors.items) == 2

    {:ok, r} = both(m, &Query.aspects(&1, &2, "POST /orders", []))
    assert Enum.map(r.interceptors.items, & &1.code.name) == ["guard()"]

    # A callback stands for the objects of a class, not for its methods.
    {:ok, r} = both(m, &Query.aspects(&1, &2, "unit:o.Order", []))

    assert Enum.map(r.interceptors.items, &{&1.place.name, &1.code.name}) == [
             {"Order", "stamp()"}
           ]

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.Order#stamp()V", []))
    assert r.interceptors.total == 0
    assert Enum.map(r.places.items, & &1.name) == ["Order"]
  end

  test "the order of the elements and links does not change the answers" do
    m = map()

    refs = [
      "POST /orders",
      "o.Service#place()V",
      "o.AuditAspect#audit()V",
      "unit:o.Service",
      "unit:o.Order"
    ]

    answers = fn elements, links ->
      for ref <- refs,
          do: {Query.chain(elements, links, ref, []), Query.aspects(elements, links, ref, [])}
    end

    expected = answers.(m.elements, m.links)

    for seed <- 1..5 do
      :rand.seed(:exsss, {seed, seed, seed})
      assert answers.(Enum.shuffle(m.elements), Enum.shuffle(m.links)) == expected
    end
  end

  test "an index in files answers as one in memory" do
    m = map()
    dir = Path.join(System.tmp_dir!(), "sdmap-aspects-#{System.unique_integer([:positive])}")

    try do
      File.mkdir_p!(dir)
      {:ok, _} = Index.write(dir, m.elements, m.links)
      sizes = Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size})
      {:ok, files} = Index.open(dir, sizes)
      memory = Index.new(m.elements, m.links)

      for ref <- ["o.Service#place()V", "o.AuditAspect#audit()V", "POST /orders"] do
        assert Query.aspects(files, [], ref, []) == Query.aspects(memory, [], ref, [])
        assert Query.impact(files, [], ref, []) == Query.impact(memory, [], ref, [])
      end

      Index.delete(memory)
      Index.delete(files)
    after
      File.rm_rf!(dir)
    end
  end

  describe "code that intercepts steps within a method" do
    # place reads a field, calls check and then a method outside the map.
    defp stepped do
      m = map()

      nodes = [
        %{"kind" => "initial"},
        %{"kind" => "read", "class" => "o.Service", "field" => "total"},
        %{"kind" => "call", "method" => m.check.key},
        %{"kind" => "call", "method" => "x.Library#run()V"},
        %{"kind" => "final"}
      ]

      edges = for i <- 0..3, do: %{"from" => i, "to" => i + 1}
      flow = %{"nodes" => nodes, "edges" => edges}
      place = %{m.place | attributes: Map.put(m.place.attributes, "control_flow", flow)}

      at = fn code, phase, node ->
        Aspect.intercepts(code.id, place.id,
          phase: phase,
          mechanism: "weaving",
          scope: %{"nodes" => [node]}
        )
      end

      calls = Enum.reject(m.links, &(&1.type == "intercepts" or &1.to == m.hidden.id))

      links = [
        at.(m.guard, "before", 1),
        at.(m.audit, "after", 2),
        at.(m.guard, "before", 3) | calls
      ]

      %{m | links: links, elements: [place | List.delete(m.elements, m.place)]}
    end

    test "runs in a chain at the step, also where that leads nowhere" do
      m = stepped()
      {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

      assert labels(page.items) == [
               {1, "exposes", "handle()"},
               {2, "calls", "place()"},
               {3, "intercepts", "guard()"},
               {3, "calls", "check()"},
               {3, "intercepts", "audit()"},
               {4, "writes", "audit_log"},
               {3, "intercepts", "guard()"}
             ]
    end

    test "counts for the effects, and the aspects of the method name it" do
      m = stepped()
      {:ok, impact} = both(m, &Query.impact(&1, &2, "POST /orders", []))
      assert Enum.map(impact.downstream, & &1.element.name) == ["audit_log"]

      {:ok, aspects} = both(m, &Query.aspects(&1, &2, m.place.key, []))

      assert for(i <- aspects.interceptors.items, do: {i.code.name, i.link.attributes["scope"]}) ==
               [
                 {"guard()", %{"nodes" => [1]}},
                 {"audit()", %{"nodes" => [2]}},
                 {"guard()", %{"nodes" => [3]}}
               ]
    end
  end

  describe "an interceptor that a framework provides" do
    # GET /x → place(order), where the framework validates an Order: check()
    # runs there, and where the Address in it is validated, street(); in turn
    # that has the Order again. All write; place() writes orders.
    defp validated(more \\ []) do
      app = el("artifact", "app", name: "app")
      [service, checks] = Enum.map(~w(Service Checks), &el("unit", "o." <> &1, name: &1))
      place = method(service, "place")
      [check, street] = for n <- ~w(check street), do: method(checks, n)
      get = contract("operation", "http", nil, "GET /x")
      tables = for t <- ~w(orders checked streets), do: sql(t)

      [_ | provided] =
        Aspect.framework_interceptors(
          app,
          for(
            o <- ~w(Order Address),
            do: %{
              framework: "spring",
              concern: "validation",
              of: o,
              name: "Validation of " <> o,
              mechanism: nil
            }
          ),
          %{}
        )
        |> Enum.sort_by(&(&1.key != "aspects"))

      [address, order] = Enum.sort_by(provided, & &1.name)

      links =
        for(
          {m, t} <- Enum.zip([place, check, street], tables),
          do: Link.new("writes", m.id, t.id)
        ) ++
          [
            Link.new("exposes", place.id, get.id),
            Aspect.intercepts(
              order.id,
              place.id,
              [phase: "before", mechanism: "pipeline"] ++ more
            ),
            Aspect.intercepts(check.id, order.id, phase: "before"),
            Aspect.intercepts(address.id, order.id, phase: "before"),
            Aspect.intercepts(street.id, address.id, phase: "before"),
            Aspect.intercepts(order.id, address.id, phase: "before")
          ]

      elements = [app, service, checks, place, check, street, get, address, order | tables]
      %{elements: elements, links: links}
    end

    test "brings the effects of what intercepts it, however deep" do
      assert effects(validated(), "GET /x") ==
               %{"checked" => false, "streets" => false, "orders" => false}

      assert effects(validated(proceeds: "possible"), "GET /x") ==
               %{"checked" => false, "streets" => false, "orders" => true}
    end

    test "is passed on the way from code in it to what sets that off" do
      for name <- ~w(checked streets) do
        {:ok, r} = both(validated(), &Query.impact(&1, &2, name, []))
        assert "GET /x" in Enum.map(r.upstream.items, & &1.entry.name)
        {:ok, r} = both(validated(), &Query.path(&1, &2, "GET /x", name, []))
        assert [_] = r.paths
      end
    end

    test "is one of what intercepts the method, followed by what intercepts it, each once" do
      {:ok, r} = both(validated(), &Query.aspects(&1, &2, "place()", []))

      assert for(i <- r.interceptors.items, do: {i.place.name, i.code.name}) |> Enum.sort() == [
               {"Validation of Address", "Validation of Order"},
               {"Validation of Address", "street()"},
               {"Validation of Order", "Validation of Address"},
               {"Validation of Order", "check()"},
               {"place()", "Validation of Order"}
             ]

      {:ok, r} = both(validated(), &Query.aspects(&1, &2, "Validation of Order", []))
      assert Enum.map(r.places.items, & &1.name) == ["Validation of Address", "place()"]
    end

    test "is in the chain with its code, also with abstractions" do
      {:ok, _, page} = both(validated(), &Query.chain(&1, &2, "GET /x", []))

      assert for(s <- page.items, do: {s.depth, s.element.name}) == [
               {1, "Validation of Order"},
               {2, "Validation of Address"},
               {3, "Validation of Order"},
               {3, "street()"},
               {4, "streets"},
               {2, "check()"},
               {3, "checked"},
               {1, "place()"},
               {2, "orders"}
             ]

      {:ok, _, page} =
        both(validated(), &Query.chain(&1, &2, "GET /x", abstract: fn _ -> nil end))

      assert for(s <- page.items, do: {s.depth, s.element.name}) == [
               {1, "Validation of Order"},
               {2, "streets"},
               {2, "checked"},
               {1, "place()"},
               {2, "orders"}
             ]
    end
  end

  describe "code that intercepts and is intercepted itself" do
    # GET /x → place(), which writes orders. on() writes errors where place
    # runs (`phase`); before() and after() run round on(), and write.
    defp advised(phase, more \\ []) do
      [service, handlers, audit] =
        Enum.map(~w(Service Handlers Audit), &el("unit", "o." <> &1, name: &1))

      [place, on] = [method(service, "place"), method(handlers, "on")]
      [first, last] = for n <- ~w(before after), do: method(audit, n)
      get = contract("operation", "http", nil, "GET /x")
      tables = for t <- ~w(orders errors first last), do: sql(t)

      links =
        for(
          {m, t} <- Enum.zip([place, on, first, last], tables),
          do: Link.new("writes", m.id, t.id)
        ) ++
          [
            Link.new("exposes", place.id, get.id),
            Aspect.intercepts(on.id, place.id, phase: phase, mechanism: "pipeline"),
            Aspect.intercepts(first.id, on.id, [phase: "before", mechanism: "proxy"] ++ more),
            Aspect.intercepts(last.id, on.id, phase: "after", mechanism: "proxy")
          ]

      %{elements: [service, handlers, audit, place, on, first, last, get | tables], links: links}
    end

    test "has the effects of what runs round it, in their order" do
      order = fn phase ->
        {:ok, r} = phase |> advised() |> both(&Query.impact(&1, &2, "GET /x", []))
        for e <- r.downstream, do: {e.element.name, e.possible}
      end

      assert order.("before") == for(t <- ~w(first errors last orders), do: {t, false})
      assert order.("after") == for(t <- ~w(orders first errors last), do: {t, false})

      assert order.("after_throwing") == [
               {"orders", false},
               {"first", true},
               {"errors", true},
               {"last", true}
             ]
    end

    test "may keep it from running, and with it the place" do
      m = advised("before", proceeds: "never")
      assert effects(m, "GET /x") == %{"first" => false, "last" => true, "orders" => true}
    end

    test "is found from what sets it off, and on the way" do
      m = advised("after_throwing")
      {:ok, r} = both(m, &Query.impact(&1, &2, "first", []))
      assert "GET /x" in Enum.map(r.upstream.items, & &1.entry.name)
    end

    test "stands round it in the chain" do
      for {phase, names} <- [
            {"before", ~w[before() on() after() place()]},
            {"after", ~w[place() before() on() after()]}
          ] do
        m = advised(phase)
        {:ok, _, page} = both(m, &Query.chain(&1, &2, "GET /x", []))
        assert for(s <- page.items, s.depth == 1, do: s.element.name) == names

        {:ok, _, page} = both(m, &Query.chain(&1, &2, "GET /x", abstract: fn _ -> nil end))
        assert for(s <- page.items, s.depth == 1, do: s.element.name) == names
      end
    end
  end
end
