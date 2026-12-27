# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliDataFlowTest do
  # Three answers to one question: which entries write which data. The
  # effects of the entries (`query impact` forwards), what triggers the data
  # (backwards) and the panel "Data flow" of the web map have to agree, also
  # on data that code writes which intercepts places.
  use ExUnit.Case, async: true

  alias SdmapCore.Query
  alias SdmapSdk.{Aspect, Element, Link}

  defp el(type, key, parent, attributes),
    do: Element.new(type, "app", key, name: key, parent: parent, attributes: attributes)

  defp class(key), do: el("unit", key, nil, %{})

  # Without places in the code: the classes of caller and method decide.
  defp method(key, class) do
    flow = %{"nodes" => [%{"kind" => "initial"}, %{"kind" => "activity_final"}], "edges" => []}
    el("function", key, class.id, %{"control_flow" => flow})
  end

  defp contract(type, technology, address) do
    concept = SdmapSpec.Contract.concept(type)
    attribute = SdmapSpec.Contract.attribute(concept, technology, nil, address)
    el(type, address, nil, %{"contract" => attribute})
  end

  # The pairs of entry and dataset by each of the three.
  defp answers(elements, links) do
    names = Map.new(elements, &{&1.id, &1.name})
    data = for %{type: "dataset"} = e <- elements, do: e.id
    index = Query.Index.new(elements, links)
    entries = for e <- elements, Query.Index.exposed(index, e.id) != nil, do: e.id
    impact = fn id -> index |> Query.impact([], id, []) |> elem(1) end

    effects =
      for e <- entries, x <- impact.(e).downstream, x.element.id in data, do: {e, x.element.id}

    triggers = for d <- data, t <- impact.(d).upstream.items, do: {t.entry.id, d}
    Query.Index.delete(index)

    targets = SdmapReach.CallTargets.find(elements, links)

    shown =
      for {id, flow} <- SdmapWebmap.Lineage.flows(elements, links, targets),
          id in data,
          %{entry: entry} when entry != nil <- flow.produced,
          do: {entry, id}

    for pairs <- [effects, triggers, shown] do
      for({e, d} <- pairs, uniq: true, do: {names[e], names[d]}) |> Enum.sort()
    end
  end

  # GET /new calls place(), GET /import calls it through importAll() of the same
  # class, past the proxy. place() saves an order, pay() asks the bank.
  test "code round a method, an endpoint, a client and stored data" do
    [web, service, order, advices] = classes = Enum.map(~w(Web Service Order Advices), &class/1)
    [new, import, pay] = web_methods = for n <- ~w(new import pay), do: method("Web##{n}", web)

    [place, every, paid] =
      services = for n <- ~w(place importAll pay), do: method("Service##{n}", service)

    [audit, filter, stored, called] =
      codes = for n <- ~w(audit filter stored called), do: method("Advices##{n}", advices)

    ops = for n <- ~w(/new /import /pay), do: contract("operation", "http", "GET " <> n)
    payments = contract("operation", "http", "GET bank/payments")
    orders = contract("dataset", "sql", "orders")
    logs = for n <- ~w(audit filter stored called), do: contract("dataset", "file", n <> ".log")
    bank = el("component", "bank", nil, %{})

    links =
      for({m, op} <- Enum.zip(web_methods, ops), do: Link.new("exposes", m.id, op.id)) ++
        for({c, log} <- Enum.zip(codes, logs), do: Link.new("writes", c.id, log.id)) ++
        for op <- ops do
          Aspect.intercepts(filter.id, op.id, phase: "around", mechanism: "pipeline", side: "in")
        end ++
        [
          Link.new("calls", new.id, place.id),
          Link.new("calls", import.id, every.id),
          Link.new("calls", every.id, place.id),
          Link.new("calls", pay.id, paid.id),
          Link.new("maps", order.id, orders.id),
          Link.new("writes", place.id, orders.id, %{
            "lifecycle" => [%{"entity" => order.key, "events" => ["persist"]}]
          }),
          Link.new("requests", paid.id, payments.id, %{"clients" => [bank.id]}),
          Aspect.intercepts(audit.id, place.id, phase: "before", mechanism: "proxy"),
          Aspect.intercepts(called.id, bank.id, phase: "around", mechanism: "pipeline"),
          Aspect.intercepts(stored.id, order.id,
            phase: "after_returning",
            mechanism: "callback",
            event: "persist"
          )
        ]

    elements =
      classes ++ web_methods ++ services ++ codes ++ ops ++ logs ++ [payments, orders, bank]

    expected = [
      {"GET /import", "filter.log"},
      {"GET /import", "orders"},
      {"GET /import", "stored.log"},
      {"GET /new", "audit.log"},
      {"GET /new", "filter.log"},
      {"GET /new", "orders"},
      {"GET /new", "stored.log"},
      {"GET /pay", "called.log"},
      {"GET /pay", "filter.log"}
    ]

    assert answers(elements, links) == [expected, expected, expected]
  end

  # Without a property library: small maps drawn with fixed seeds.
  test "the three agree on random maps" do
    for seed <- 1..300 do
      :rand.seed(:exsss, {seed, 0, 0})
      {elements, links} = random(rem(seed, 2) == 0)
      [effects, triggers, shown] = answers(elements, links)
      assert triggers == effects, "seed #{seed}"
      assert shown == effects, "seed #{seed}"
    end
  end

  # Nine methods in four classes and four that intercept places, each writing
  # data of its own. `named`: some entries name the calls that serve them;
  # then no code that intercepts calls back into the methods, where the query
  # forwards knows these names no more.
  defp random(named) do
    classes = for i <- 1..4, do: class("C#{i}")
    methods = for i <- 1..9, do: method("m#{i}", Enum.random(classes))
    codes = for i <- 1..4, do: method("a#{i}", class("A"))
    ops = for i <- 1..3, do: contract("operation", "http", "op#{i}")
    outs = for i <- 1..2, do: contract("operation", "http", "out#{i}")
    logs = for i <- 1..4, do: contract("dataset", "file", "d#{i}")
    stored = contract("dataset", "sql", "stored")
    clients = for i <- 1..2, do: el("component", "client#{i}", nil, %{})

    of = %{
      classes: classes,
      methods: methods,
      codes: codes,
      ops: ops,
      outs: outs,
      logs: logs,
      stored: stored,
      clients: clients
    }

    links = calls(of, named) ++ exposes(of, named) ++ uses(of) ++ intercepts(of)
    elements = classes ++ methods ++ codes ++ ops ++ outs ++ logs ++ clients ++ [stored]
    {elements, Enum.uniq_by(links, &{&1.type, &1.from, &1.to})}
  end

  defp id(list), do: Enum.random(list).id

  defp calls(of, named) do
    overrides =
      for _ <- 1..3,
          [a, b] = Enum.take_random(of.methods, 2),
          a.key > b.key,
          do: Link.new("overrides", a.id, b.id)

    calls =
      for _ <- 1..12 do
        dispatch = Enum.random([%{}, %{"dispatch" => true}])
        Link.new("calls", id(of.methods), id(of.methods), dispatch)
      end

    back =
      if named, do: [], else: for(_ <- 1..2, do: Link.new("calls", id(of.codes), id(of.methods)))

    overrides ++ calls ++ back
  end

  defp exposes(of, named) do
    for op <- of.ops, m = id(of.methods) do
      calls = %{m => [id(of.methods), id(of.methods)], id(of.methods) => [id(of.methods)]}

      Link.new(
        "exposes",
        m,
        op.id,
        if(named, do: Enum.random([%{}, %{"calls" => calls}]), else: %{})
      )
    end
  end

  defp uses(of) do
    for({c, log} <- Enum.zip(of.codes, of.logs), do: Link.new("writes", c.id, log.id)) ++
      for(
        o <- of.outs,
        do: Link.new("requests", id(of.methods), o.id, %{"clients" => [id(of.clients)]})
      ) ++
      [
        Link.new("maps", hd(of.classes).id, of.stored.id),
        Link.new("writes", id(of.methods), of.stored.id, %{
          "lifecycle" => [%{"entity" => hd(of.classes).key, "events" => ["persist"]}]
        })
      ]
  end

  defp intercepts(of) do
    for code <- of.codes, _ <- 1..2 do
      {to, opts} =
        Enum.random([
          {id(of.methods), mechanism: "proxy"},
          {id(of.classes), mechanism: "proxy"},
          {id(of.methods), mechanism: "weaving"},
          {id(of.ops), mechanism: "pipeline", side: "in"},
          {id(of.outs), mechanism: "pipeline", side: "out"},
          {id(of.clients), mechanism: "pipeline"},
          {hd(of.classes).id, mechanism: "callback", event: Enum.random(["persist", "remove"])}
        ])

      phase = Enum.random(~w(before after around after_returning))
      Aspect.intercepts(code.id, to, [phase: phase] ++ opts)
    end
  end
end
