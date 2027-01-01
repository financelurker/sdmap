# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Diagram.AbstractTest do
  use ExUnit.Case, async: true

  alias SdmapCli.Diagram.Abstract
  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapSdk.{Aspect, Element, Link}

  defp contract(type, concept, technology, namespace, address, source) do
    Element.new(type, source, SdmapSpec.Contract.key(technology, namespace, address),
      name: address,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute(concept, technology, namespace, address)
      }
    )
  end

  defp edge(from, to, guard \\ nil),
    do:
      if(guard,
        do: %{"from" => from, "to" => to, "guard" => guard},
        else: %{"from" => from, "to" => to}
      )

  defp call(method, line), do: %{"kind" => "call", "method" => method, "line" => line}

  defp straight(calls) do
    nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}]
    %{"nodes" => nodes, "edges" => for(i <- 0..(length(nodes) - 2), do: edge(i, i + 1))}
  end

  defp method(source, key, name, flow, parent \\ nil),
    do:
      Element.new("function", source, key,
        name: name,
        parent: parent,
        attributes: %{"control_flow" => flow}
      )

  # The shop's controller validates, asks the inventory for stock, then
  # publishes the order if it is in stock and answers with a conflict if
  # not; the inventory's listener writes the order and requests shipping
  # under a condition it cannot name. The inventory reads its table to
  # answer.
  defp shop do
    controller = Element.new("unit", "shop", "shop.OrderController", name: "OrderController")
    bean = Element.new("component", "shop", "shop.OrderController", name: "OrderController")

    place_flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("shop.OrderController#validate()V", 10),
        call("shop.Stock#get()I", 11),
        %{"kind" => "decision", "condition" => "inStock()", "line" => 12},
        call("kafka.Template#send()V", 13),
        call("shop.OrderController#conflict()V", 15),
        %{"kind" => "merge"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3),
        edge(3, 4, "true"),
        edge(3, 5, "false"),
        edge(4, 6),
        edge(5, 6),
        edge(6, 7)
      ]
    }

    place = method("shop", "shop.OrderController#place()V", "place()", place_flow, controller.id)

    validate =
      method(
        "shop",
        "shop.OrderController#validate()V",
        "validate()",
        straight([]),
        controller.id
      )

    conflict =
      method(
        "shop",
        "shop.OrderController#conflict()V",
        "conflict()",
        straight([]),
        controller.id
      )

    stock = method("shop", "shop.Stock#get()I", "get()", straight([call("http.Rest#get()V", 30)]))

    orders = contract("operation", "call", "http", "shop", "POST /orders", "shop")
    get_stock = contract("operation", "call", "http", "inventory", "GET /stock", "shop")
    topic = contract("channel", "message", "kafka", nil, "orders", "shop")

    inventory =
      Element.new("component", "inventory", "inv.StockController", name: "StockController")

    serve = method("inventory", "inv.StockController#get()I", "get()", straight([]))
    served = contract("operation", "call", "http", "inventory", "GET /stock", "inventory")
    table = contract("dataset", "data", "sql", nil, "stock", "inventory")

    listener_bean =
      Element.new("component", "inventory", "inv.OrderListener", name: "OrderListener")

    on_flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("inv.Repo#save()V", 20),
        %{"kind" => "decision", "computed" => true, "line" => 21},
        call("http.Rest#post()V", 22),
        %{"kind" => "merge"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3, "true"),
        edge(2, 4, "false"),
        edge(3, 4),
        edge(4, 5)
      ]
    }

    on = method("inventory", "inv.OrderListener#on()V", "on()", on_flow)
    save = method("inventory", "inv.Repo#save()V", "save()", straight([]))
    heard = contract("channel", "message", "kafka", nil, "orders", "inventory")
    shipping = contract("operation", "call", "http", "shipping", "POST /shipments", "inventory")

    links = [
      Link.new("represents", bean.id, controller.id),
      Link.new("exposes", place.id, orders.id),
      Link.new("calls", place.id, validate.id, %{"order" => 0}),
      Link.new("calls", place.id, stock.id, %{"order" => 1}),
      Link.new("calls", place.id, conflict.id, %{"order" => 2}),
      Link.new("publishes", place.id, topic.id, %{"lines" => [13]}),
      Link.new("requests", stock.id, get_stock.id, %{"lines" => [30]}),
      Link.new("exposes", serve.id, served.id),
      Link.new("reads", serve.id, table.id),
      Link.new("listens", on.id, heard.id),
      Link.new("calls", on.id, save.id, %{"order" => 0}),
      Link.new("writes", save.id, table.id),
      Link.new("requests", on.id, shipping.id, %{"lines" => [22]})
    ]

    elements = [
      controller,
      bean,
      place,
      validate,
      conflict,
      stock,
      orders,
      get_stock,
      topic,
      inventory,
      serve,
      served,
      table,
      listener_bean,
      on,
      save,
      heard,
      shipping
    ]

    shown = %{
      controller.id => bean,
      place.id => bean,
      validate.id => bean,
      conflict.id => bean,
      serve.id => inventory,
      on.id => listener_bean
    }

    {elements, links, &Map.get(shown, &1)}
  end

  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})

  defp diagram(elements, links, owner) do
    {:ok, start, page} = Query.chain(elements, links, "http shop POST /orders", abstract: owner)
    Abstract.mermaid(start, owner.(start.id) || start, page.items, [])
  end

  test "draws the chain from contract to contract, with conditions and notes" do
    {elements, links, owner} = shop()

    assert diagram(elements, links, owner) == """
           sequenceDiagram
             actor p0 as Caller
             participant p1 as OrderController
             participant p2 as StockController
             participant p3 as stock #40;sql#41;
             participant p4 as orders #40;kafka#41;
             participant p5 as OrderListener
             participant p6 as shipping #40;outside the map#41;
             p0->>p1: POST /orders
             Note over p1: OrderController.validate#40;#41;
             p1->>p2: GET /stock
             p2->>p3: read
             p2-->>p1: \s
             opt if inStock()
               p1-)p4: publish
               p4-)p5: message
               p5->>p3: write
               opt if the condition on line 21 holds
                 p5->>p6: POST /shipments
               end
             end
             Note over p1: OrderController.conflict#40;#41;
           """
  end

  test "says where the depth ends a chain that goes on" do
    {elements, links, owner} = shop()

    drawn = fn depth ->
      {:ok, start, page} =
        Query.chain(elements, links, "http shop POST /orders", abstract: owner, depth: depth)

      Abstract.mermaid(start, owner.(start.id), page.items, [])
    end

    assert drawn.(:all) == diagram(elements, links, owner)
    refute drawn.(:all) =~ "not shown"
    assert drawn.(1) =~ "p0->>p1: POST /orders\n  Note right of p1: goes on, not shown\n"
    # At the contracts, and at the listener; the bean behind the request reads.
    assert drawn.(2) =~ "p1-)p3: publish\n    Note right of p3: goes on, not shown\n"
    assert drawn.(3) =~ ": message\n    Note right of p4: goes on, not shown\n"
    assert drawn.(3) =~ ": GET /stock\n  Note right of p2: goes on, not shown\n"
  end

  test "draws what a diagram holds of a long chain, and says that there is more" do
    start = method("shop", "a.S#go()V", "go()", straight([]))
    event = &contract("channel", "message", "kafka", nil, "topic #{&1}", "shop")

    drawn = fn n, name ->
      events = for i <- 1..n, do: event.("#{name}#{i}")
      links = for e <- events, do: Link.new("publishes", start.id, e.id)
      opts = [abstract: fn _ -> nil end, depth: :all, limit: :all]
      {:ok, _, page} = Query.chain([start | events], links, start.id, opts)
      Abstract.mermaid(start, start, page.items, [])
    end

    sent = &(&1 |> String.split(": publish\n") |> length() |> Kernel.-(1))
    assert sent.(drawn.(300, "")) == 300
    refute drawn.(300, "") =~ "more steps not shown"

    # Mermaid draws no longer text.
    for {n, name, least} <- [{600, "", 350}, {300, String.duplicate("x", 200), 100}] do
      long = drawn.(n, name)
      assert byte_size(long) <= SdmapUml.Mermaid.max_text()
      assert sent.(long) in least..500
      assert long =~ "Note over p0: more steps not shown"
    end
  end

  test "tells classes of the same name apart by their package" do
    {elements, links, owner} = shop()

    renamed = fn
      %{type: "component"} = e -> %{e | name: "Orders"}
      e -> e
    end

    owner = fn id -> with %{} = e <- owner.(id), do: renamed.(e) end
    text = diagram(Enum.map(elements, renamed), links, owner)

    assert Regex.scan(~r/as (\S*Orders|\S*\.\S+)$/m, text, capture: :all_but_first) ==
             [["shop.OrderController"], ["inv.StockController"], ["inv.OrderListener"]]
  end

  test "a synchronous listener gets synchronous messages" do
    {elements, links, owner} = shop()

    links =
      for l <- links do
        if l.type == "listens", do: %{l | attributes: %{"synchronous" => true}}, else: l
      end

    text = diagram(elements, links, owner)
    assert text =~ "    p1->>p4: publish\n"
    assert text =~ "    p4->>p5: message\n"
  end

  test "a listener that waits for the transaction stands where that ends" do
    {elements, links, owner} = shop()
    [place] = for %{key: "shop.OrderController#place()V"} = m <- elements, do: m
    tables = for t <- ~w(before log), do: contract("dataset", "data", "sql", nil, t, "shop")

    # The sender writes `log` behind the event, whatever it asked.
    place =
      put_in(
        place.attributes["control_flow"]["nodes"],
        List.replace_at(
          place.attributes["control_flow"]["nodes"],
          6,
          call("jdbc", 17)
        )
      )

    audit = method("inventory", "inv.Audit#on()V", "on()", straight([call("jdbc", 40)]))
    [heard] = for %{type: "listens"} = l <- links, do: l
    [before, log] = tables
    late = %{"synchronous" => true, "phase" => "after_commit"}

    links =
      for(l <- links, do: if(l == heard, do: %{l | attributes: late}, else: l)) ++
        [
          Link.new("writes", place.id, log.id, %{"lines" => [17]}),
          Link.new("writes", audit.id, before.id, %{"lines" => [40]}),
          Link.new("listens", audit.id, heard.to, %{late | "phase" => "before_commit"})
        ]

    elements =
      [audit | tables] ++ for(e <- elements, do: if(e.id == place.id, do: place, else: e))

    round = Aspect.intercepts(audit.id, place.id, phase: "around", mechanism: "proxy")
    round = %{round | attributes: Map.put(round.attributes, "transaction", %{})}

    shown = fn links, elements ->
      text = diagram(elements, links, owner)
      said = ["publish", "message before commit", "message after commit", "log: write"]
      said = ["no transaction, so it does not run", "message" | said]
      names = Regex.scan(~r/participant (\w+) as (\S+)/, text, capture: :all_but_first)

      text =
        for [id, name] <- names,
            reduce: text,
            do: (t -> String.replace(t, ">>#{id}:", ">>#{name}:"))

      text = String.replace(text, ~r/#4[01];/, "")

      for line <- String.split(text, "\n"),
          s <- ["opt if orders was sent", "loop for each orders sent" | said],
          line =~ if(s == "message", do: ~r/message$/, else: s),
          do: s
    end

    assert shown.(links, elements) == [
             "publish",
             "message before commit",
             "message after commit",
             "log: write"
           ]

    # The request comes without a transaction: the map may say what a listener does then.
    for {fallback, heard} <- [
          {false, ["publish", "message before commit", "no transaction, so it does not run"]},
          {true, ["publish", "message", "message before commit"]}
        ] do
      links =
        for l <- links,
            do: if(l.attributes == late, do: put_in(l.attributes["fallback"], fallback), else: l)

      assert Enum.sort(shown.(links, elements)) == Enum.sort(heard ++ ["log: write"])
    end

    # The sender only sends the event under a condition.
    sent = "opt if orders was sent"

    ends = fn sent ->
      ["publish", "log: write", sent, "message before commit", sent, "message after commit"]
    end

    assert shown.([round | links], elements) == ends.(sent)

    # It asks again behind each event.
    again =
      update_in(place.attributes["control_flow"]["edges"], fn edges ->
        for e <- edges, do: if(e == edge(4, 6), do: edge(4, 2), else: e)
      end)

    elements = for e <- elements, do: if(e.id == place.id, do: again, else: e)
    assert shown.([round | links], elements) == ends.("loop for each orders sent")
  end

  test "what one of several classes does that a call may run is a block with a condition" do
    controller = Element.new("unit", "shop", "shop.Ports", name: "Ports")
    port = Element.new("function", "shop", "shop.Port#run()V", name: "run()")

    run =
      method("shop", "shop.Ports#run()V", "run()", straight([call(port.key, 5)]), controller.id)

    {elements, links} =
      for name <- ["Customer", "Order"], reduce: {[controller, port, run], []} do
        {elements, links} ->
          class = "shop.#{name}Port"
          unit = Element.new("unit", "shop", class, name: "#{name}Port")
          to = method("shop", class <> "#run()V", "run()", straight([]), unit.id)
          table = contract("dataset", "sql", "postgresql", "", name, "shop")
          more = [Link.new("implements", to.id, port.id), Link.new("writes", to.id, table.id)]
          {[unit, to, table | elements], more ++ links}
      end

    calls = Link.new("calls", run.id, port.id, %{"dispatch" => true, "order" => 0})
    {:ok, start, page} = Query.chain(elements, [calls | links], run.id, abstract: fn _ -> nil end)
    text = Abstract.mermaid(start, start, page.items, [])

    assert text =~ "opt if the call goes to CustomerPort\n"
    assert text =~ "opt if the call goes to OrderPort\n"
  end

  test "what intercepts the code of a step stands before that code with its uses" do
    {elements, links, owner} = shop()

    [place] =
      for %{type: "exposes"} = l <- links,
          l.to != nil,
          k = by_id(elements)[l.from],
          k.key =~ "place",
          do: k

    filters = Element.new("unit", "shop", "shop.Filters", name: "Filters")

    code =
      for n <- ~w(on guard),
          do: method("shop", "shop.Filters##{n}()V", n <> "()", nil, filters.id)

    [on, guard] = code
    tables = for t <- ~w(errors seen), do: contract("dataset", "data", "sql", "shop", t, "shop")

    links =
      for({c, t} <- Enum.zip(code, tables), do: Link.new("writes", c.id, t.id)) ++
        [
          Aspect.intercepts(on.id, place.id, phase: "after", mechanism: "pipeline"),
          Aspect.intercepts(guard.id, on.id, phase: "before", mechanism: "proxy") | links
        ]

    owner = fn id -> if id in [on.id, guard.id], do: filters, else: owner.(id) end
    text = diagram([filters | code] ++ tables ++ elements, links, owner)
    [_, errors, seen] = Regex.run(~r/ (p\d+) as errors .* (p\d+) as seen /s, text)

    assert text =~
             "  Note over p0: Filters.guard\n  p0->>#{seen}: write\n" <>
               "  Note over p0: Filters.on\n  p0->>#{errors}: write\n"
  end

  test "the message to a listener that may not receive it says so" do
    {elements, links, owner} = shop()

    links =
      for l <- links do
        if l.type == "listens", do: %{l | attributes: %{"heuristic" => true}}, else: l
      end

    assert diagram(elements, links, owner) =~ "    p4-)p5: message #40;possible#41;\n"
  end

  test "the request to code that only a pattern joins with it says so, in every view" do
    {elements, links, owner} = shop()
    served = Enum.find(elements, &(&1.type == "operation" and &1.source == "inventory"))
    pattern = contract("operation", "call", "http", "inventory", "GET /{name}", "inventory")

    links =
      for l <- links do
        if l.type == "exposes" and l.to == served.id, do: %{l | to: pattern.id}, else: l
      end

    elements = [pattern | elements]
    links = [Link.new("matches", served.id, pattern.id) | links]
    assert diagram(elements, links, owner) =~ "  p1->>p2: GET /stock #40;possible#41;\n"

    # The methods themselves, as the index of a server has them.
    index = Index.new(elements, links)
    loaded = %{index: index, diagnostics: [], views: [%{view: %{abstractions: []}, index: index}]}
    source = SdmapCli.Diagram.served(%{map: loaded, stale: false})

    {0, text, _} = SdmapCli.Diagram.execute("sequence", "POST /orders", [depth: 5], source)
    assert IO.iodata_to_binary(text) =~ "get#40;#41; #40;possible#41;\n"
    Index.delete(index)
  end

  test "a use in parallel stands beside the others, up to where the method waits" do
    {elements, links, owner} = shop()

    start = %{
      "kind" => "call",
      "method" => "pool",
      "from" => [%{"node" => 1}],
      "parallel" => true
    }

    # The stock is asked for in parallel; the order is published behind the
    # wait, or meanwhile.
    nodes = fn last ->
      [Map.put(call("shop.Stock#get()I", 11), "lambda", true), start] ++ last
    end

    send = call("kafka.Template#send()V", 13)
    wait = Map.put(call("get", 12), "waits_for", [2])

    text = fn last ->
      elements =
        for e <- elements do
          if e.name == "place()",
            do: %{e | attributes: %{"control_flow" => straight(nodes.(last))}},
            else: e
        end

      diagram(elements, links, owner)
    end

    assert text.([wait, send]) =~ "\n  p1-)p2: GET /stock\n"
    assert text.([wait, send]) =~ "  Note over p1: waits for GET /stock\n"
    refute text.([wait, send]) =~ "  par "

    meanwhile = text.([send, wait])
    assert meanwhile =~ "  par in parallel\n    p1-)p2: GET /stock\n"
    assert meanwhile =~ "  and meanwhile\n    p1-)p4: publish\n"
    assert meanwhile =~ "  end\n  Note over p1: waits for GET /stock\n"
  end

  test "loops, exceptions and early ends are blocks, also those of a method further in" do
    {elements, links, owner} = shop()
    stock = "shop.Stock#get()I"
    decision = &%{"kind" => "decision", "condition" => &1}

    # while (more()) { try { get(); send(); } catch (IOException e) { return; } }
    # get();
    place = %{
      "nodes" => [
        %{"kind" => "initial"},
        decision.("more()"),
        call(stock, 11),
        call("kafka.Template#send()V", 13),
        %{"kind" => "return"},
        %{"kind" => "merge"},
        call(stock, 17),
        %{"kind" => "return"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(1, 6, "false"),
        edge(2, 3),
        edge(3, 5),
        edge(4, 8),
        edge(5, 1),
        edge(6, 7),
        edge(7, 8)
      ],
      "regions" => [%{"exception" => "IOException", "handler" => 4, "nodes" => [2, 3]}]
    }

    # do { get(); } while (busy());
    get = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("http.Rest#get()V", 30),
        decision.("busy()"),
        %{"kind" => "final"}
      ],
      "edges" => [edge(0, 1), edge(1, 2), edge(2, 1, "true"), edge(2, 3, "false")]
    }

    flows = %{"shop.OrderController#place()V" => place, stock => get}

    elements =
      for e <- elements do
        flow = flows[e.key]
        if flow, do: put_in(e.attributes["control_flow"], flow), else: e
      end

    text = diagram(elements, links, owner)

    assert text =~ """
             loop while more()
               critical until an exception
                 loop at least once, while busy()
                   p1->>p2: GET /stock
           """

    assert text =~ """
               option if IOException is thrown
                 Note over p1: place#40;#41; ends here
               end
             end
             loop at least once, while busy()
               p1->>p2: GET /stock
           """
  end

  test "the diagram does not depend on the order of elements and links" do
    {elements, links, owner} = shop()
    expected = diagram(elements, links, owner)

    for seed <- 1..20 do
      :rand.seed(:exsss, {seed, 7, 11})
      assert diagram(Enum.shuffle(elements), Enum.shuffle(links), owner) == expected
    end
  end
end
