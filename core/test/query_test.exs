# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.{Aspects, Index}
  alias SdmapSdk.{Element, Link}

  defp el(type, key, opts \\ []), do: Element.new(type, "app", key, opts)

  defp map do
    app = el("artifact", "app")
    pkg = el("namespace", "com.x", parent: app.id)
    foo = el("unit", "com.x.Foo", name: "Foo", parent: pkg.id)
    bean = el("component", "com.x.Foo", name: "Foo")
    run = el("function", "com.x.Foo#run()V", name: "run()", parent: foo.id)
    helper = el("function", "com.x.Foo#helper()V", name: "helper()", parent: foo.id)
    deep = el("function", "com.x.Bar#deep()V", name: "deep()", parent: pkg.id)

    ep =
      el("operation", "http - GET /foo",
        name: "GET /foo",
        attributes: %{"http" => %{"path" => "/foo"}}
      )

    job = el("trigger", "schedule - fixed_rate 5", name: "fixed_rate 5")

    links = [
      Link.new("exposes", run.id, ep.id),
      Link.new("handles", helper.id, job.id),
      Link.new("calls", run.id, helper.id),
      Link.new("calls", helper.id, deep.id),
      Link.new("represents", bean.id, foo.id)
    ]

    {[app, pkg, foo, bean, run, helper, deep, ep, job], links}
  end

  defp keys(page), do: Enum.map(page.items, & &1.key)

  test "find ranks exact matches, then prefixes, then the rest" do
    {elements, _} = map()
    page = Query.find(elements, "foo", [], 50)

    # Within a rank by key, sorted by the bytes of the key.
    assert keys(page) == [
             "com.x.Foo",
             "com.x.Foo",
             "com.x.Foo#helper()V",
             "com.x.Foo#run()V",
             "http - GET /foo"
           ]

    assert %{total: 5, items: [_, _]} = Query.find(elements, "FOO", [], 2)
    assert keys(Query.find(elements, "foo", ["operation"], 50)) == ["http - GET /foo"]
  end

  test "references: id, id prefix, TYPE:KEY, TYPE:NAME, key, name; ambiguous and unknown" do
    {elements, _} = map()
    [_, _, foo, bean | _] = elements

    assert Query.resolve(elements, foo.id) == {:ok, foo}
    assert Query.resolve(elements, binary_part(foo.id, 0, 10)) == {:ok, foo}
    assert Query.resolve(elements, "component:com.x.Foo") == {:ok, bean}
    # A class and its bean share their name; the type tells them apart.
    assert {:error, {:ambiguous, "Foo", [_, _]}} = Query.resolve(elements, "Foo")
    assert Query.resolve(elements, "component:Foo") == {:ok, bean}
    assert Query.resolve(elements, "unit:Foo") == {:ok, foo}
    assert {:error, {:not_found, "function:Foo"}} = Query.resolve(elements, "function:Foo")
    assert {:ok, %{key: "http - GET /foo"}} = Query.resolve(elements, "GET /foo")
    assert {:ok, %{key: "com.x.Foo#run()V"}} = Query.resolve(elements, "run()")
    assert {:error, {:ambiguous, "com.x.Foo", [_, _]}} = Query.resolve(elements, "com.x.Foo")
    assert {:error, {:not_found, "nope"}} = Query.resolve(elements, "nope")
    assert {:error, {:not_found, "38f4"}} = Query.resolve(elements, "38f4")
  end

  test "show gives the parents and the links by type" do
    {elements, links} = map()
    {:ok, d} = Query.show(elements, links, "com.x.Foo#run()V")
    assert Enum.map(d.ancestors, & &1.key) == ["app", "com.x", "com.x.Foo"]
    assert d.links_out == %{"calls" => 1, "exposes" => 1}
    assert d.links_in == %{}
  end

  test "links walks breadth first, once per element, and cuts to the limit" do
    {elements, links} = map()

    {:ok, _, page} = Query.links(elements, links, "GET /foo", direction: :in, depth: 3)
    assert Enum.map(page.items, & &1.element.key) == ["com.x.Foo#run()V"]

    {:ok, _, page} = Query.links(elements, links, "run()", direction: :out, depth: 3)

    assert Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.key}) ==
             [
               {1, "calls", "com.x.Foo#helper()V"},
               {1, "exposes", "http - GET /foo"},
               {2, "calls", "com.x.Bar#deep()V"},
               {2, "handles", "schedule - fixed_rate 5"}
             ]

    {:ok, _, page} =
      Query.links(elements, links, "helper()", direction: :both, types: ["calls"], limit: 1)

    assert page.total == 2
    assert [%{direction: :in, element: %{key: "com.x.Foo#run()V"}}] = page.items
  end

  defp contract(type, concept, technology, address, opts \\ []) do
    {source, opts} = Keyword.pop(opts, :source, "app")

    Element.new(type, source, SdmapSpec.Contract.key(technology, "ns", address),
      name: address,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute(concept, technology, "ns", address)
      }
    )
    |> Map.merge(Map.new(opts))
  end

  # Two services: the shop requests the inventory's stock over HTTP and
  # publishes an event the inventory listens to; the inventory writes a
  # table and reads a variable of its environment.
  defp services do
    order = el("function", "shop.Orders#place()V", name: "place()")
    client = el("function", "shop.Client#stock()I", name: "stock()")
    requested = contract("operation", "call", "http", "GET /stock")
    published = contract("channel", "message", "kafka", "orders")

    stock = Element.new("function", "inv", "inv.Stock#get()I", name: "get()")
    served = contract("operation", "call", "http", "GET /stock", source: "inv")
    listener = Element.new("function", "inv", "inv.Events#on()V", name: "on()")
    heard = contract("channel", "message", "kafka", "orders", source: "inv")
    table = contract("dataset", "data", "sql", "stock", source: "inv")
    env = contract("config_source", "configuration", "env", "DB_URL", source: "inv")

    links = [
      Link.new("calls", order.id, client.id, %{"order" => 0}),
      Link.new("publishes", order.id, published.id),
      Link.new("requests", client.id, requested.id),
      Link.new("exposes", stock.id, served.id),
      Link.new("writes", stock.id, table.id),
      Link.new("requires", stock.id, env.id),
      Link.new("calls", stock.id, client.id),
      Link.new("listens", listener.id, heard.id)
    ]

    {[order, client, requested, published, stock, served, listener, heard, table, env], links}
  end

  defp steps(page),
    do: Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.key, &1.seen, &1.ends})

  test "chain follows calls and crosses contracts from out to in by contract id" do
    {elements, links} = services()
    {:ok, start, page} = Query.chain(elements, links, "place()", [])
    assert start.key == "shop.Orders#place()V"

    assert steps(page) == [
             {1, "calls", "shop.Client#stock()I", false, false},
             {2, "requests", "http ns GET /stock", false, false},
             {3, "exposes", "inv.Stock#get()I", false, false},
             {4, "calls", "shop.Client#stock()I", true, false},
             {4, "requires", "env ns DB_URL", false, true},
             {4, "writes", "sql ns stock", false, true},
             {1, "publishes", "kafka ns orders", false, false},
             {2, "listens", "inv.Events#on()V", false, false}
           ]
  end

  # A file contract (namespace unknown) with the file name patterns of its
  # folder.
  defp file_contract(type, concept, folder, patterns, source) do
    Element.new(type, source, SdmapSpec.Contract.key("file", nil, folder),
      name: folder,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute(concept, "file", nil, folder),
        "file" => %{"path" => folder, "patterns" => patterns}
      }
    )
  end

  # The exporter writes CSV files into a folder; the importer is started by
  # files arriving in a folder of the same name, mounted elsewhere, and
  # stores them. It also requests the archive, whose server takes any path
  # below /files. A log folder that nobody watches ends the chain.
  defp file_services do
    export = el("function", "exp.Export#run()V", name: "run()")
    written = file_contract("dataset", "data", "/out/orders/", ["{}.csv"], "app")
    log = file_contract("dataset", "data", "/var/log/exp/", [], "app")
    arrived = file_contract("trigger", "trigger", "/in/orders/", ["{}.csv"], "imp")
    import = Element.new("function", "imp", "imp.Import#on()V", name: "on()")
    table = contract("dataset", "data", "sql", "orders", source: "imp")
    requested = contract("operation", "call", "http", "GET /files/{}/{}", source: "imp")
    served = contract("operation", "call", "http", "GET /files/**", source: "arc")
    archive = Element.new("function", "arc", "arc.Files#get()V", name: "get()")

    elements = [export, written, log, arrived, import, table, requested, served, archive]

    links =
      [
        Link.new("writes", export.id, written.id),
        Link.new("writes", export.id, log.id),
        Link.new("handles", import.id, arrived.id),
        Link.new("writes", import.id, table.id),
        Link.new("requests", import.id, requested.id),
        Link.new("exposes", archive.id, served.id)
      ] ++ SdmapCore.Matches.links(elements)

    {elements, links}
  end

  test "matches join contracts whose patterns overlap, by pattern or by suffix" do
    {elements, links} = file_services()
    key = Map.new(elements, &{&1.id, &1.key})

    matches =
      for l <- links, l.type == "matches", do: {key[l.from], key[l.to], l.attributes}

    assert Enum.sort(matches) ==
             Enum.sort([
               ordered(elements, "file - /out/orders/", "file - /in/orders/", %{
                 "heuristic" => true,
                 "basis" => "suffix"
               }),
               ordered(elements, "http ns GET /files/{}/{}", "http ns GET /files/**", %{
                 "heuristic" => true,
                 "basis" => "pattern"
               })
             ])

    for l <- links, l.type == "matches", do: assert(l.from < l.to)
  end

  test "a constant path segment that does not fit a typed path variable meets nothing" do
    op = fn address, source, http ->
      Element.new("operation", source, SdmapSpec.Contract.key("http", nil, address),
        name: address,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("call", "http", nil, address),
          "http" => http
        }
      )
    end

    typed =
      op.("GET /owners/{}", "server", %{"variables" => [%{"name" => "id", "type" => "integer"}]})

    elements = [typed, op.("GET /owners/new", "client", %{}), op.("GET /owners/7", "client", %{})]
    key = Map.new(elements, &{&1.id, &1.key})

    assert for(l <- SdmapCore.Matches.links(elements), do: Enum.sort([key[l.from], key[l.to]])) ==
             [["http - GET /owners/7", "http - GET /owners/{}"]]
  end

  test "a gRPC method of unknown namespace meets those of the same address in any namespace" do
    op = fn tech, ns, address, source ->
      Element.new("operation", source, SdmapSpec.Contract.key(tech, ns, address),
        name: address,
        attributes: %{"contract" => SdmapSpec.Contract.attribute("call", tech, ns, address)}
      )
    end

    elements = [
      op.("grpc", nil, "shop.v1.Pricing/GetQuote", "client"),
      op.("grpc", "shop", "shop.v1.Pricing/GetQuote", "server"),
      op.("grpc", "staging", "shop.v1.Pricing/GetQuote", "copy"),
      op.("grpc", "shop", "shop.v1.Pricing/Other", "server"),
      op.("http", nil, "GET /orders", "client"),
      op.("http", "orders", "GET /orders", "server")
    ]

    key = Map.new(elements, &{&1.id, &1.key})
    links = SdmapCore.Matches.links(elements)

    # Only gRPC, only the same address, and from the smaller id.
    assert Enum.sort(for l <- links, do: {key[l.from], key[l.to], l.attributes}) ==
             Enum.sort([
               ordered(
                 elements,
                 "grpc - shop.v1.Pricing/GetQuote",
                 "grpc shop shop.v1.Pricing/GetQuote",
                 %{
                   "heuristic" => true,
                   "basis" => "namespace"
                 }
               ),
               ordered(
                 elements,
                 "grpc - shop.v1.Pricing/GetQuote",
                 "grpc staging shop.v1.Pricing/GetQuote",
                 %{
                   "heuristic" => true,
                   "basis" => "namespace"
                 }
               )
             ])

    assert SdmapCore.Matches.links(Enum.reverse(elements)) == links
  end

  defp ordered(elements, a, b, attributes) do
    [x, y] = Enum.map([a, b], fn k -> Enum.find(elements, &(&1.key == k)) end)
    if x.id < y.id, do: {x.key, y.key, attributes}, else: {y.key, x.key, attributes}
  end

  test "complete gives the names and keys that start with a word, ignoring case" do
    {elements, _} = map()

    assert Query.complete(elements, "f", 50) == %{
             items: ["Foo", "fixed_rate 5"],
             total: 2,
             common: ""
           }

    assert Query.complete(elements, "com.x.foo", 50) == %{
             items: ["com.x.Foo", "com.x.Foo#helper()V", "com.x.Foo#run()V"],
             total: 3,
             common: "com.x.Foo"
           }

    # The common prefix is that of all, even those cut off.
    assert Query.complete(elements, "C", 2) == %{
             items: ["com.x", "com.x.Bar#deep()V"],
             total: 5,
             common: "com.x"
           }

    assert Query.complete(elements, "", 50) == %{items: [], total: 0, common: ""}
    assert Query.complete(elements, "zzz", 50) == %{items: [], total: 0, common: ""}
  end

  test "complete leaves out references that a shell cannot complete" do
    elements = [el("unit", "a.B", name: "Bad\nname"), el("unit", "a.C", name: "Ä Ö")]
    assert Query.complete(elements, "b", 50).items == []
    assert Query.complete(elements, "ä", 50) == %{items: ["Ä Ö"], total: 1, common: "Ä Ö"}

    # A common prefix ends at a whole character.
    elements = [el("unit", "x1", name: "aé"), el("unit", "x2", name: "aè")]
    assert Query.complete(elements, "a", 50).common == "a"
  end

  property "matches do not depend on the order of the elements" do
    {elements, _} = file_services()
    expected = SdmapCore.Matches.links(elements)

    check all(e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1)) do
      assert SdmapCore.Matches.links(e) == expected
    end
  end

  property "matches are those of each pair of contracts" do
    segment = StreamData.member_of(["{}", "a", "7", "**"])
    path = StreamData.list_of(segment, min_length: 1, max_length: 3)
    variables = StreamData.member_of([[], [%{"name" => "id", "type" => "integer"}]])

    check all(
            contracts <- StreamData.list_of(StreamData.tuple({path, variables}), max_length: 40)
          ) do
      elements =
        for {{path, variables}, i} <- Enum.with_index(contracts) do
          address = "GET /" <> Enum.join(path, "/")

          Element.new("operation", "s#{i}", SdmapSpec.Contract.key("http", nil, address),
            name: address,
            attributes: %{
              "contract" => SdmapSpec.Contract.attribute("call", "http", nil, address),
              "http" => %{"variables" => variables}
            }
          )
        end

      sorted = Enum.sort_by(elements, & &1.id)

      pairs =
        for {a, i} <- Enum.with_index(sorted),
            b <- Enum.drop(sorted, i + 1),
            link <- SdmapCore.Matches.links([a, b]),
            do: link

      assert SdmapCore.Matches.links(elements) == Enum.sort_by(pairs, &Link.sort_key/1)
    end
  end

  test "matches are found where the search for pairs gives up" do
    addresses =
      Enum.flat_map(1..150, &["GET /a#{&1}/{}/p/{}/d#{&1}", "GET /{}/b#{&1}/q/e#{&1}/{}"]) ++
        ["GET /a7/x/p/y/d7"]

    assert SdmapSpec.PatternPairs.find("http", Enum.map(addresses, &{&1, [&1]})) == :too_many

    elements =
      for address <- addresses do
        Element.new("operation", "app", SdmapSpec.Contract.key("http", nil, address),
          name: address,
          attributes: %{"contract" => SdmapSpec.Contract.attribute("call", "http", nil, address)}
        )
      end

    name = Map.new(elements, &{&1.id, &1.name})

    assert [link] = SdmapCore.Matches.links(elements)

    assert Enum.sort([name[link.from], name[link.to]]) == [
             "GET /a7/x/p/y/d7",
             "GET /a7/{}/p/{}/d7"
           ]

    assert link.attributes == %{"heuristic" => true, "basis" => "pattern"}
  end

  test "contracts of several sources with the same address meet others, not each other" do
    op = fn source, address ->
      Element.new("operation", source, SdmapSpec.Contract.key("http", nil, address),
        name: address,
        attributes: %{"contract" => SdmapSpec.Contract.attribute("call", "http", nil, address)}
      )
    end

    [a, b, c] = [op.("one", "GET /a/{}"), op.("two", "GET /a/{}"), op.("one", "GET /a/x")]
    links = SdmapCore.Matches.links([a, b, c])

    assert Enum.sort(Enum.map(links, &Enum.sort([&1.from, &1.to]))) ==
             Enum.sort([Enum.sort([a.id, c.id]), Enum.sort([b.id, c.id])])
  end

  test "chain goes from written data to the code that a matching trigger starts" do
    {elements, links} = file_services()
    {:ok, _, page} = Query.chain(elements, links, "exp.Export#run()V", [])

    assert steps(page) == [
             {1, "writes", "file - /out/orders/", false, false},
             {2, "handles", "imp.Import#on()V", false, false},
             {3, "requests", "http ns GET /files/{}/{}", false, false},
             {4, "exposes", "arc.Files#get()V", false, false},
             {3, "writes", "sql ns orders", false, true},
             {1, "writes", "file - /var/log/exp/", false, true}
           ]

    index = Index.new(elements, links)
    {:ok, _, from_index} = Query.chain(index, [], "exp.Export#run()V", [])
    assert from_index == page
  end

  test "the chain with abstractions also goes on from written data to its trigger" do
    {elements, links} = file_services()
    owner = fn _ -> nil end
    {:ok, _, page} = Query.chain(elements, links, "exp.Export#run()V", abstract: owner)

    assert Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.key, &1.end}) == [
             {1, "writes", "file - /out/orders/", nil},
             {2, "handles", "imp.Import#on()V", nil},
             {3, "requests", "http ns GET /files/{}/{}", nil},
             {4, "exposes", "arc.Files#get()V", nil},
             {3, "writes", "sql ns orders", "data"},
             {1, "writes", "file - /var/log/exp/", "data"}
           ]

    index = Index.new(elements, links)
    assert {:ok, _, ^page} = Query.chain(index, [], "exp.Export#run()V", abstract: owner)
  end

  # A call marked dispatch to an abstract method, implemented twice, and
  # overridden once more further down.
  defp dispatching do
    api = el("function", "a.Api#run()V", name: "run()", attributes: %{"access" => ["abstract"]})
    impl = el("function", "a.Impl#run()V", name: "run()")
    sub = el("function", "a.Sub#run()V", name: "run()")
    other = el("function", "a.Other#run()V", name: "run()")
    caller = el("function", "a.Caller#go()V", name: "go()")
    direct = el("function", "a.Caller#direct()V", name: "direct()")
    work = el("function", "a.Impl#work()V", name: "work()")

    links = [
      Link.new("calls", caller.id, api.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", caller.id, direct.id, %{"order" => 1}),
      Link.new("calls", direct.id, impl.id, %{"order" => 0}),
      Link.new("implements", impl.id, api.id),
      Link.new("implements", other.id, api.id),
      Link.new("overrides", sub.id, impl.id),
      Link.new("calls", impl.id, work.id, %{"order" => 0})
    ]

    {[api, impl, sub, other, caller, direct, work], links}
  end

  test "chain follows a call marked dispatch to the methods that override the called one" do
    {elements, links} = dispatching()
    {:ok, _, page} = Query.chain(elements, links, "go()", [])

    assert Enum.map(page.items, &{&1.depth, &1.element.key, &1.dispatch, &1.seen}) == [
             {1, "a.Api#run()V", false, false},
             {1, "a.Impl#run()V", true, false},
             {2, "a.Impl#work()V", false, false},
             {1, "a.Other#run()V", true, false},
             {1, "a.Sub#run()V", true, false},
             {1, "a.Caller#direct()V", false, false},
             # Without dispatch, a call reaches only the method it leads to.
             {2, "a.Impl#run()V", false, true}
           ]

    assert Enum.all?(page.items, &(&1.link.type == "calls"))
  end

  test "chain from a contract, cut by depth and limit" do
    {elements, links} = services()
    contract = Enum.find(elements, &(&1.key == "kafka ns orders" and &1.source == "app"))
    {:ok, _, page} = Query.chain(elements, links, contract.id, [])
    assert steps(page) == [{1, "listens", "inv.Events#on()V", false, false}]

    {:ok, _, page} = Query.chain(elements, links, "place()", depth: 1)
    assert Enum.map(page.items, & &1.element.key) == ["shop.Client#stock()I", "kafka ns orders"]

    {:ok, _, page} = Query.chain(elements, links, "place()", limit: 2)
    assert page.total == 8
    assert length(page.items) == 2
  end

  test "a chain that depth cuts says where, and only there" do
    {elements, links} = services()
    owner = fn _ -> nil end
    cut = fn page -> for s <- page.items, s.cut, do: s.element.key end
    index = Index.new(elements, links)

    for opts <- [[], [abstract: owner]] do
      {:ok, _, whole} =
        Query.chain(elements, links, "place()", [depth: :all, limit: :all] ++ opts)

      assert cut.(whole) == []
      last = whole.items |> Enum.map(& &1.depth) |> Enum.max()

      for depth <- 1..last do
        {:ok, _, page} = Query.chain(index, [], "place()", [depth: depth] ++ opts)
        assert {:ok, _, ^page} = Query.chain(elements, links, "place()", [depth: depth] ++ opts)
        assert cut.(page) == [] == (depth == last)
        assert Enum.all?(page.items, &(not &1.cut or &1.depth == depth))
      end
    end
  end

  test "what a cut leaves out is shown where a shorter way leads to it" do
    [start, far, near, last] = for n <- ~w(start far near last), do: el("function", "p.A##{n}()V")
    calls = fn from, to, at -> Link.new("calls", from.id, to.id, %{"order" => at}) end

    links = [
      calls.(start, far, 0),
      calls.(start, near, 1),
      calls.(far, near, 0),
      calls.(near, last, 0)
    ]

    {:ok, _, page} = Query.chain([start, far, near, last], links, start.key, depth: 2)

    assert Enum.map(page.items, &{&1.depth, &1.element.key, &1.cut, &1.seen}) == [
             {1, "p.A#far()V", false, false},
             {2, "p.A#near()V", true, false},
             {1, "p.A#near()V", false, false},
             {2, "p.A#last()V", false, false}
           ]
  end

  property "chain does not depend on the order of elements and links" do
    {elements, links} = services()
    {:ok, _, expected} = Query.chain(elements, links, "place()", [])

    check all(
            e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            l <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert {:ok, _, ^expected} = Query.chain(e, l, "place()", [])
    end
  end

  # A bean whose handler validates, then requests shipping or publishes,
  # and always saves; the shipping service handles the request.
  defp beans do
    node = fn kind, extra -> Map.merge(%{"kind" => kind}, extra) end
    call = fn m, line -> node.("call", %{"method" => m, "line" => line}) end

    edge = fn f, t, g ->
      if g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t}
    end

    place_flow = %{
      "nodes" => [
        node.("initial", %{}),
        call.("shop.Orders#validate()V", 10),
        call.("shop.Orders#express()Z", 11),
        node.("decision", %{"condition" => "express()", "line" => 11}),
        call.("shop.Client#ship()V", 12),
        call.("kafka.Template#send()V", 14),
        node.("merge", %{}),
        call.("shop.Repo#save()V", 16),
        node.("final", %{})
      ],
      "edges" => [
        edge.(0, 1, nil),
        edge.(1, 2, nil),
        edge.(2, 3, nil),
        edge.(3, 4, "true"),
        edge.(3, 5, "false"),
        edge.(4, 6, nil),
        edge.(5, 6, nil),
        edge.(6, 7, nil),
        edge.(7, 8, nil)
      ]
    }

    straight = fn calls ->
      nodes =
        [node.("initial", %{})] ++
          Enum.map(calls, fn {m, l} -> call.(m, l) end) ++ [node.("final", %{})]

      n = length(nodes)
      %{"nodes" => nodes, "edges" => for(i <- 0..(n - 2), do: edge.(i, i + 1, nil))}
    end

    orders = el("unit", "shop.Orders", name: "Orders")
    bean = el("component", "shop.Orders", name: "Orders")

    place =
      el("function", "shop.Orders#place()V",
        name: "place()",
        parent: orders.id,
        attributes: %{"control_flow" => place_flow}
      )

    validate =
      el("function", "shop.Orders#validate()V",
        name: "validate()",
        parent: orders.id,
        attributes: %{"control_flow" => straight.([])}
      )

    express =
      el("function", "shop.Orders#express()Z",
        name: "express()",
        parent: orders.id,
        attributes: %{"control_flow" => straight.([])}
      )

    ship =
      el("function", "shop.Client#ship()V",
        name: "ship()",
        attributes: %{"control_flow" => straight.([{"http.Rest#post()V", 30}])}
      )

    save =
      el("function", "shop.Repo#save()V",
        name: "save()",
        attributes: %{"control_flow" => straight.([])}
      )

    endpoint = contract("operation", "call", "http", "POST /orders")
    requested = contract("operation", "call", "http", "POST /ship")
    published = contract("channel", "message", "kafka", "orders")
    table = contract("dataset", "data", "sql", "orders")
    parcels = contract("dataset", "data", "sql", "parcels", source: "ship")

    handle =
      Element.new("function", "ship", "ship.Api#handle()V",
        name: "handle()",
        attributes: %{"control_flow" => straight.([])}
      )

    served = contract("operation", "call", "http", "POST /ship", source: "ship")

    links = [
      Link.new("represents", bean.id, orders.id),
      Link.new("exposes", place.id, endpoint.id),
      Link.new("calls", place.id, validate.id, %{"order" => 0}),
      Link.new("calls", place.id, express.id, %{"order" => 1}),
      Link.new("calls", place.id, ship.id, %{"order" => 2}),
      Link.new("calls", place.id, save.id, %{"order" => 3}),
      Link.new("publishes", place.id, published.id, %{"lines" => [14]}),
      Link.new("requests", ship.id, requested.id, %{"lines" => [30]}),
      Link.new("writes", save.id, table.id),
      Link.new("exposes", handle.id, served.id),
      Link.new("reads", handle.id, parcels.id)
    ]

    elements = [
      orders,
      bean,
      place,
      validate,
      express,
      ship,
      save,
      endpoint,
      requested,
      published,
      table,
      handle,
      served,
      parcels
    ]

    owner = fn id -> if id in [orders.id, place.id, validate.id, express.id], do: bean end
    {elements, links, owner}
  end

  test "chain in a view with abstractions goes from contract to contract, with conditions" do
    {elements, links, owner} = beans()
    {:ok, _, page} = Query.chain(elements, links, "http ns POST /orders", abstract: owner)

    assert Enum.map(
             page.items,
             &{&1.depth, &1.link.type, &1.shown.key, &1.condition, &1.after, &1.end}
           ) == [
             {1, "exposes", "shop.Orders", nil, [], nil},
             {2, "requests", "http ns POST /ship", ["if express()"],
              ["Orders.validate()", "Orders.express()"], nil},
             {3, "exposes", "ship.Api#handle()V", nil, [], nil},
             {4, "reads", "sql ns parcels", :always, [], "data"},
             {2, "publishes", "kafka ns orders", ["if not (express())"],
              ["Orders.validate()", "Orders.express()"], "no_provider"},
             {2, "writes", "sql ns orders", :always, ["Orders.validate()", "Orders.express()"],
              "data"}
           ]

    # Who receives a message may be in what was not read.
    half = Element.new("artifact", "s", "artifact", attributes: %{"unread" => "incomplete"})
    unread = fn page -> for s <- page.items, s.unread, do: {s.element.key, s.end} end
    assert unread.(page) == []

    for index? <- [false, true] do
      all = [half | elements]
      map = if index?, do: Index.new(all, links), else: all
      {:ok, _, page} = Query.chain(map, links, "http ns POST /orders", abstract: owner)
      assert unread.(page) == [{"kafka ns orders", "no_provider"}]
      assert {:ok, %{unread: true}} = Query.impact(map, links, "http ns POST /orders", [])
    end

    assert Enum.map(page.items, &(&1.then && &1.then.key)) == [nil, nil, nil, nil, nil, nil]
    index = Index.new(elements, links)
    endpoint = Enum.find(elements, &(&1.key == "http ns POST /orders"))
    assert Query.chain(index, [], endpoint.id, abstract: owner) == {:ok, endpoint, page}
  end

  test "methods that serve an entry in a branch go on only through the calls of the branch" do
    {elements, links, owner} = beans()
    [place, ship, save] = for k <- ~w(Orders#place Client#ship Repo#save), do: by_key(elements, k)
    endpoint = Enum.find(elements, &(&1.key == "http ns POST /orders"))
    id = endpoint.id

    chain = fn calls ->
      links =
        Enum.map([Link.new("calls", ship.id, save.id, %{"order" => 0}) | links], fn
          %{type: "exposes", to: ^id} = l -> Link.new("exposes", l.from, id, %{"calls" => calls})
          l -> l
        end)

      {:ok, _, page} = Query.chain(elements, links, "http ns POST /orders", abstract: owner)
      index = Index.new(elements, links)
      assert Query.chain(index, [], id, abstract: owner) == {:ok, endpoint, page}
      Enum.map(page.items, &{&1.depth, &1.link.type, &1.shown.key, &1.after})
    end

    assert chain.(%{place.id => [save.id]}) == [
             {1, "exposes", "shop.Orders", []},
             {2, "publishes", "kafka ns orders", []},
             {2, "writes", "sql ns orders", []}
           ]

    uses = &for({2, type, key, _} <- chain.(&1), do: {type, key})

    assert uses.(%{place.id => [ship.id]}) == [
             {"writes", "sql ns orders"},
             {"requests", "http ns POST /ship"},
             {"publishes", "kafka ns orders"}
           ]

    assert uses.(%{place.id => [ship.id], ship.id => []}) == [
             {"requests", "http ns POST /ship"},
             {"publishes", "kafka ns orders"}
           ]
  end

  test "a method that names what it uses for an entry uses nothing else for it" do
    {elements, links, owner} = beans()

    orders = Enum.find(elements, &(&1.key == "kafka ns orders"))

    entry = Enum.find(elements, &(&1.key == "http ns POST /orders"))
    publisher = Enum.find(links, &(&1.type == "publishes" and &1.to == orders.id)).from

    effects = fn attributes ->
      links =
        for l <- links,
            do:
              if(l.type == "exposes" and l.to == entry.id,
                do: %{l | attributes: attributes},
                else: l
              )

      index = Index.new(elements, links)
      {:ok, impact} = Query.impact(index, [], entry.id, abstract: owner)
      {:ok, _, page} = Query.chain(index, [], entry.id, abstract: owner)

      {Enum.any?(impact.downstream, &(&1.element.id == orders.id)),
       Enum.any?(page.items, &(&1.shown.id == orders.id))}
    end

    assert effects.(%{}) == {true, true}
    assert effects.(%{"uses" => %{publisher => []}}) == {false, false}
    assert effects.(%{"uses" => %{publisher => [orders.id]}}) == {true, true}
  end

  defp by_key(elements, prefix),
    do: Enum.find(elements, &String.starts_with?(&1.key, "shop." <> prefix))

  test "label names the methods in the abstract chain, from the map and from the index" do
    {elements, links, owner} = beans()
    label = &String.upcase(&1.name)
    opts = [abstract: owner, label: label]
    {:ok, _, page} = Query.chain(elements, links, "http ns POST /orders", opts)
    assert Enum.at(page.items, 1).after == ["Orders.VALIDATE()", "Orders.EXPRESS()"]

    index = Index.new(elements, links)
    endpoint = Enum.find(elements, &(&1.key == "http ns POST /orders"))
    assert Query.chain(index, [], endpoint.id, opts) == {:ok, endpoint, page}
  end

  test "a use that comes only after another names it, and the chain can start at a method" do
    {elements, links, owner} = beans()
    place = Enum.find(elements, &(&1.key == "shop.Orders#place()V"))
    ship = Enum.find(elements, &(&1.key == "shop.Client#ship()V"))
    save = Enum.find(elements, &(&1.key == "shop.Repo#save()V"))

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "call", "method" => ship.key, "line" => 40},
        %{"kind" => "call", "method" => save.key, "line" => 41},
        %{"kind" => "final"}
      ],
      "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}, %{"from" => 2, "to" => 3}]
    }

    cancel =
      el("function", "shop.Orders#cancel()V",
        name: "cancel()",
        parent: place.parent,
        attributes: %{"control_flow" => flow}
      )

    links =
      links ++
        [
          Link.new("calls", cancel.id, ship.id, %{"order" => 0}),
          Link.new("calls", cancel.id, save.id, %{"order" => 1})
        ]

    {:ok, start, page} =
      Query.chain([cancel | elements], links, "cancel()", abstract: owner, depth: 1)

    assert start.id == cancel.id

    assert Enum.map(page.items, &{&1.element.key, &1.condition, &1.then && &1.then.key}) == [
             {"http ns POST /ship", :always, nil},
             {"sql ns orders", :always, "http ns POST /ship"}
           ]
  end

  test "a gRPC stub call is the request, and a declarative client always requests" do
    {elements, links, owner} = beans()
    place = Enum.find(elements, &(&1.key == "shop.Orders#place()V"))
    validate = Enum.find(elements, &(&1.key == "shop.Orders#validate()V"))
    quote_op = contract("operation", "call", "grpc", "shop.Pricing/GetQuote")
    stock = contract("operation", "call", "http", "GET /stock")
    stub_key = "shop.PricingStub#getQuote()V"

    stub =
      el("function", stub_key,
        name: "getQuote()",
        attributes: %{"grpc" => %{"role" => "stub", "address" => "shop.Pricing/GetQuote"}}
      )

    # A Feign method: abstract, its request has no lines.
    api =
      el("function", "shop.StockApi#stock()V",
        name: "stock()",
        attributes: %{"access" => ["abstract"]}
      )

    # A plain getter does nothing that a use could come after.
    getter =
      el("function", "shop.Orders#getItem()Ljava/lang/String;",
        name: "getItem()",
        parent: place.parent,
        attributes: %{"property" => %{"name" => "item", "access" => "read"}}
      )

    nodes =
      [%{"kind" => "initial"}] ++
        for(
          {m, l} <- [{validate.key, 40}, {getter.key, 41}, {stub_key, 41}, {api.key, 42}],
          do: %{"kind" => "call", "method" => m, "line" => l}
        ) ++
        [%{"kind" => "final"}]

    flow = %{"nodes" => nodes, "edges" => for(i <- 0..4, do: %{"from" => i, "to" => i + 1})}

    buy =
      el("function", "shop.Orders#buy()V",
        name: "buy()",
        parent: place.parent,
        attributes: %{"control_flow" => flow}
      )

    links =
      links ++
        [
          Link.new("calls", buy.id, validate.id, %{"order" => 0}),
          Link.new("calls", buy.id, getter.id, %{"order" => 1}),
          Link.new("calls", buy.id, stub.id, %{"order" => 2}),
          Link.new("calls", buy.id, api.id, %{"order" => 3}),
          Link.new("requests", buy.id, quote_op.id, %{"lines" => [41]}),
          Link.new("requests", api.id, stock.id)
        ]

    elements = [buy, getter, stub, api, quote_op, stock | elements]
    {:ok, _, page} = Query.chain(elements, links, "buy()", abstract: owner, depth: 1)

    assert Enum.map(page.items, &{&1.element.key, &1.condition, &1.after}) == [
             {"grpc ns shop.Pricing/GetQuote", :always, ["Orders.validate()"]},
             {"http ns GET /stock", :always, ["Orders.validate()"]}
           ]
  end

  property "the chain with abstractions does not depend on the order of elements and links" do
    {elements, links, owner} = beans()
    {:ok, _, expected} = Query.chain(elements, links, "http ns POST /orders", abstract: owner)

    check all(
            e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            l <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert {:ok, _, ^expected} = Query.chain(e, l, "http ns POST /orders", abstract: owner)
    end
  end

  test "entries lists the contracts with the methods that realize them" do
    {elements, links} = map()
    page = Query.entries(elements, links, [], 50)

    assert Enum.map(page.items, &{&1.element.key, Enum.map(&1.methods, fn m -> m.key end)}) == [
             {"http - GET /foo", ["com.x.Foo#run()V"]},
             {"schedule - fixed_rate 5", ["com.x.Foo#helper()V"]}
           ]

    assert keys(%{
             items: Enum.map(Query.entries(elements, links, ["trigger"], 50).items, & &1.element)
           }) ==
             ["schedule - fixed_rate 5"]
  end

  # A map with an HTTP endpoint and the public Java API of its methods, or
  # (`app?` false) only the API, as a library has.
  defp with_api(app?) do
    art = el("artifact", "lib")
    run = el("function", "com.x.Foo#run()V", name: "run()", parent: art.id)
    help = el("function", "com.y.Help#help()V", name: "help()", parent: art.id)

    java = fn key, exported ->
      el("operation", "java g:a " <> key,
        name: key,
        attributes: %{
          "contract" => %{"technology" => "java"},
          "java" => %{"exported" => exported}
        }
      )
    end

    run_api = java.("com.x.Foo#run()V", true)
    help_api = java.("com.y.Help#help()V", false)

    ep =
      el("operation", "http - GET /foo",
        name: "GET /foo",
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    links = [
      Link.new("exposes", run.id, run_api.id),
      Link.new("exposes", help.id, help_api.id)
    ]

    if app?,
      do: {[art, run, help, run_api, help_api, ep], [Link.new("exposes", run.id, ep.id) | links]},
      else: {[art, run, help, run_api, help_api], links}
  end

  defp entry_keys(page), do: Enum.map(page.items, & &1.element.key)

  test "entries leave out the Java API unless the map exposes nothing else" do
    {elements, links} = with_api(true)
    page = Query.entries(elements, links, [], 50)
    assert entry_keys(page) == ["http - GET /foo"]
    refute page.fallback

    {elements, links} = with_api(false)
    page = Query.entries(elements, links, [], 50)
    assert entry_keys(page) == ["java g:a com.x.Foo#run()V", "java g:a com.y.Help#help()V"]
    assert page.fallback
    assert Enum.map(hd(page.items).methods, & &1.key) == ["com.x.Foo#run()V"]

    # The fallback looks at the whole map, not at the types asked for.
    {elements, links} = with_api(true)
    page = Query.entries(elements, links, ["trigger"], 50)
    assert page.items == [] and not page.fallback
  end

  test "all entries include the Java API, without a fallback" do
    {elements, links} = with_api(true)
    page = Query.entries(elements, links, [], 50, all: true)

    assert entry_keys(page) ==
             ["http - GET /foo", "java g:a com.x.Foo#run()V", "java g:a com.y.Help#help()V"]

    refute page.fallback

    {elements, links} = with_api(false)
    refute Query.entries(elements, links, [], 50, all: true).fallback
  end

  test "entries of named technologies, and only exported Java API" do
    {elements, links} = with_api(true)

    assert entry_keys(Query.entries(elements, links, [], 50, technologies: ["java"])) ==
             ["java g:a com.x.Foo#run()V", "java g:a com.y.Help#help()V"]

    assert entry_keys(Query.entries(elements, links, [], 50, technologies: ["java", "http"])) ==
             ["http - GET /foo", "java g:a com.x.Foo#run()V", "java g:a com.y.Help#help()V"]

    page = Query.entries(elements, links, [], 50, technologies: ["java"], exported: true)
    assert entry_keys(page) == ["java g:a com.x.Foo#run()V"]
    refute page.fallback

    # Other technologies stay.
    assert entry_keys(Query.entries(elements, links, [], 50, exported: true)) ==
             ["http - GET /foo"]

    {elements, links} = with_api(false)

    assert entry_keys(Query.entries(elements, links, [], 50, exported: true)) ==
             ["java g:a com.x.Foo#run()V"]
  end

  test "entries of a BEAM library fall back to its API, a command line comes first" do
    art = el("artifact", "release")
    new = el("function", "SdmapSdk.Element#new/3", name: "new/3", parent: art.id)
    main = el("function", "SdmapCli#main/1", name: "main/1", parent: art.id)

    api =
      el("operation", "beam sdmap_sdk SdmapSdk.Element#new/3",
        name: "SdmapSdk.Element.new/3",
        attributes: %{"contract" => %{"technology" => "beam"}}
      )

    cli =
      el("operation", "cli sdmap sdmap build",
        name: "sdmap build",
        attributes: %{"contract" => %{"technology" => "cli"}}
      )

    library = Query.entries([art, new, api], [Link.new("exposes", new.id, api.id)], [], 50)
    assert entry_keys(library) == ["beam sdmap_sdk SdmapSdk.Element#new/3"]
    assert library.fallback

    links = [Link.new("exposes", new.id, api.id), Link.new("exposes", main.id, cli.id)]
    program = Query.entries([art, new, main, api, cli], links, [], 50)
    assert entry_keys(program) == ["cli sdmap sdmap build"]
    refute program.fallback

    assert entry_keys(
             Query.entries([art, new, main, api, cli], links, [], 50, technologies: ["beam"])
           ) == ["beam sdmap_sdk SdmapSdk.Element#new/3"]
  end

  property "results do not depend on the order of elements and links" do
    {elements, links} = map()

    check all(
            elements2 <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            links2 <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert Query.find(elements2, "o", [], 50) == Query.find(elements, "o", [], 50)
      assert Query.entries(elements2, links2, [], 50) == Query.entries(elements, links, [], 50)

      for ref <- ["run()", "helper()", "com.x"], dir <- [:in, :out, :both] do
        opts = [direction: dir, depth: 3]

        assert Query.links(elements2, links2, ref, opts) ==
                 Query.links(elements, links, ref, opts)
      end

      assert Query.show(elements2, links2, "helper()") == Query.show(elements, links, "helper()")
    end
  end

  # Desk.create() and Desk.change() save an order by Orders.save(), which has no
  # code; each saves in one way, Desk.any() in either. Order.creating() runs when
  # one is created and Order.changing() when it is updated; each writes a table.
  defp saving do
    [desk, orders, order] = for n <- ~w(Desk Orders Order), do: el("unit", "s." <> n, name: n)

    own_orders =
      el("unit", "s.OwnOrders", name: "OwnOrders", attributes: %{"super" => "s.Orders"})

    [create, change, any, save, creating, changing, guard, own] =
      for {class, name} <- [
            {desk, "create()"},
            {desk, "change()"},
            {desk, "any()"},
            {orders, "save()"},
            {order, "creating()"},
            {order, "changing()"},
            {desk, "guard()"},
            {own_orders, "save()"}
          ],
          do: el("function", class.key <> "#" <> name, name: name, parent: class.id)

    [table, created, changed, log] =
      for n <- ~w(orders created changed log), do: el("dataset", "sql app " <> n, name: n)

    either = for o <- ~w(create update), do: %{"operation" => o, "object" => %{"parameter" => 0}}

    callback = fn from, event ->
      SdmapSdk.Aspect.intercepts(from.id, order.id,
        phase: "before",
        mechanism: "callback",
        binding: "registration",
        event: event
      )
    end

    links = [
      Link.new("calls", create.id, save.id, %{
        "order" => 0,
        "dispatch" => true,
        "saves" => "create"
      }),
      Link.new("calls", change.id, save.id, %{
        "order" => 0,
        "dispatch" => true,
        "saves" => "update"
      }),
      Link.new("calls", any.id, save.id, %{"order" => 0, "dispatch" => true}),
      Link.new("maps", order.id, table.id),
      Link.new("writes", save.id, table.id, %{
        "operations" => either,
        "lifecycle" => [%{"entity" => "s.Order", "events" => ["persist", "update"]}]
      }),
      Link.new("writes", creating.id, created.id),
      Link.new("writes", changing.id, changed.id),
      # The save of a repository runs in a transaction, and a class of its own may do it.
      Link.new("overrides", own.id, save.id),
      Link.new("writes", own.id, log.id),
      SdmapSdk.Aspect.intercepts(guard.id, orders.id,
        phase: "before",
        mechanism: "proxy",
        binding: "annotation"
      ),
      callback.(creating, "persist"),
      callback.(changing, "update")
    ]

    {[desk, orders, own_orders, order, create, change, any, save, creating, changing] ++
       [guard, own, table, created, changed, log], links}
  end

  test "a call that only creates or only updates runs the callbacks of that" do
    {elements, links} = saving()
    index = Index.new(elements, links)
    names = &Enum.sort(for(%{type: "dataset", name: n} <- &1, do: n))

    chain = fn from ->
      {:ok, _, page} = Query.chain(index, [], from, [])
      assert "guard()" in Enum.map(page.items, & &1.element.name)
      names.(Enum.map(page.items, & &1.element))
    end

    assert chain.("create()") == ["created", "log", "orders"]
    assert chain.("change()") == ["changed", "log", "orders"]
    assert chain.("any()") == ["changed", "created", "log", "orders"]

    impact = fn from ->
      {:ok, found} = Query.impact(index, [], from, [])
      Enum.sort(for e <- found.downstream, do: {e.element.name, e.possible})
    end

    kept = [{"log", true}, {"orders", false}]
    assert impact.("create()") == [{"created", false} | kept]
    assert impact.("change()") == [{"changed", false} | kept]
    assert impact.("any()") == [{"changed", true}, {"created", true} | kept]

    paths = fn from, to ->
      {:ok, found} = Query.path(index, [], from, to, [])
      length(found.paths)
    end

    assert {paths.("create()", "creating()"), paths.("create()", "changing()")} == {1, 0}
    assert {paths.("change()", "creating()"), paths.("change()", "changing()")} == {0, 1}
    # What the map could not tell of the class concerns each of its functions.
    warned = [%{"severity" => "warning", "code" => "x", "message" => "x"}]

    put =
      &if(&1.key == "s.Orders", do: %{&1 | attributes: %{"diagnostics" => warned}}, else: &1)

    assert {:ok, %{gaps: [%{key: "s.Orders"}]}} =
             Query.impact(Enum.map(elements, put), links, "create()", [])

    # The called function itself is one, and what calls it leads to it.
    assert for(from <- ~w[create() change() any()], do: paths.(from, "s.Orders#save()")) == [
             1,
             1,
             1
           ]

    assert %{total: 2} = Query.find(index, "save()", [], 10)

    assert {:ok, %{places: %{items: [%{name: "save()"}]}}} =
             Query.aspects(index, [], "guard()", [])

    Index.delete(index)
  end

  @tag :tmp_dir
  property "an index answers every command like the lists, in any order", %{tmp_dir: tmp} do
    for {elements, links} <- [
          map(),
          services(),
          dispatching(),
          saving(),
          with_api(true),
          with_api(false)
        ] do
      refs =
        Enum.map(elements, & &1.id) ++
          ["run()", "go()", "com.x.Foo", "unit:Foo", "nope", "GET /stock"]

      types = [[], ["operation"], ["function", "unit"]]

      check all(
              e <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
              l <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
              limit <- StreamData.integer(1..12),
              max_runs: 20
            ) do
        # In memory, and in files: written from shuffled input, the files
        # are the same.
        dir = Path.join(tmp, "index")
        File.rm_rf!(dir)
        File.mkdir_p!(dir)
        {:ok, _} = Index.write(dir, e, l)
        files = Map.new(File.ls!(dir), &{&1, File.read!(Path.join(dir, &1))})
        assert files == written_once(tmp, elements, links)
        sizes = Map.new(files, fn {name, data} -> {name, byte_size(data)} end)
        {:ok, on_disk} = Index.open(dir, sizes)

        for index <- [Index.new(e, l), on_disk] do
          answers_like_the_lists(index, elements, links, refs, types, limit)
          Index.delete(index)
        end
      end
    end
  end

  @tag :tmp_dir
  test "an index in files finds every row through its hash table, and no other", %{tmp_dir: tmp} do
    # Enough rows that many share a slot and are found by probing on.
    elements = for i <- 1..1500, do: el("unit", "p.C#{i}", name: "C#{i}")

    links =
      for i <- 2..1500,
          do: Link.new("calls", Enum.at(elements, i - 2).id, Enum.at(elements, i - 1).id)

    {:ok, _} = Index.write(tmp, elements, links)
    sizes = Map.new(File.ls!(tmp), &{&1, File.stat!(Path.join(tmp, &1)).size})
    {:ok, files} = Index.open(tmp, sizes)
    memory = Index.new(elements, links)

    for e <- elements, kind <- [:out, :in] do
      assert Index.element(files, e.id) == e
      assert Index.links(files, kind, e.id) == Index.links(memory, kind, e.id)
    end

    for i <- 1501..3000 do
      assert Index.element(files, el("unit", "p.C#{i}").id) == nil
      assert Index.links(files, :out, el("unit", "p.C#{i}").id) == []
    end

    Index.delete(files)
    Index.delete(memory)
  end

  @tag :tmp_dir
  test "the index of a view reads the rows it shares from that of the whole map", %{tmp_dir: tmp} do
    elements = for i <- 1..300, do: el("function", "p.C#{i}#m()V", name: "m#{i}()")
    ids = List.to_tuple(Enum.map(elements, & &1.id))

    links =
      for i <- 0..299, step <- [1, 7, 20], i + step < 300 do
        Link.new("calls", elem(ids, i), elem(ids, i + step), %{"order" => 20 - step})
      end

    # The view leaves out some elements and changes one.
    [changed | rest] = Enum.drop(elements, 30)
    in_view = [%{changed | name: "other"} | rest]

    [whole, view] = for name <- ["whole", "view"], do: Path.join(tmp, name)
    Enum.each([whole, view], &File.mkdir_p!/1)
    sizes = fn dir -> Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size}) end

    {:ok, written} = Index.write(whole, elements, links)
    {:ok, _} = Index.write(view, in_view, links, [], {elements, fn -> written end})
    assert sizes.(view)["values.bin"] * 3 < sizes.(whole)["values.bin"]

    {:ok, whole} = Index.open(whole, sizes.(whole))
    {:ok, files} = Index.open(view, sizes.(view), whole: whole)
    memory = Index.new(in_view, links)

    for e <- elements do
      assert Index.element(files, e.id) == Index.element(memory, e.id)
      assert Index.steps(files, e.id) == Index.steps(memory, e.id)

      for kind <- [:out, :in, :calls],
          do: assert(Index.links(files, kind, e.id) == Index.links(memory, kind, e.id))
    end

    Enum.each([files, whole, memory], &Index.delete/1)
  end

  @tag :tmp_dir
  test "the index of a view has an element itself that that of the whole map has otherwise",
       %{tmp_dir: tmp} do
    [whole, view] = for name <- ["whole", "view"], do: Path.join(tmp, name)
    Enum.each([whole, view], &File.mkdir_p!/1)

    elements = for i <- 1..50, do: el("function", "p.C#{i}#m()V", name: "m#{i}()")
    by_id = Map.new(elements, &{&1.id, &1})
    [apart | rest] = elements

    write = fn dir, elements, whole ->
      rows = for e <- elements, do: {{:e, e.id}, e}
      {:ok, written} = Index.Files.write(dir, rows, {}, {"", {}, {}}, by_id, whole)
      written
    end

    written = write.(whole, [%{apart | name: "apart"} | rest], nil)
    write.(view, elements, fn -> written end)

    sizes = fn dir -> Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size}) end
    {:ok, whole} = Index.open(whole, sizes.(whole))
    {:ok, view} = Index.open(view, sizes.(view), whole: whole)
    assert Index.element(whole, apart.id).name == "apart"
    for e <- elements, do: assert(Index.element(view, e.id) == e)
    Enum.each([view, whole], &Index.delete/1)
  end

  defp written_once(tmp, elements, links) do
    dir = Path.join(tmp, "first")

    unless File.exists?(dir) and
             File.read!(Path.join(dir, ".of")) == :erlang.term_to_binary(elements) do
      File.rm_rf!(dir)
      File.mkdir_p!(dir)
      {:ok, _} = Index.write(dir, elements, links)
      File.write!(Path.join(dir, ".of"), :erlang.term_to_binary(elements))
    end

    dir
    |> File.ls!()
    |> Enum.reject(&(&1 == ".of"))
    |> Map.new(&{&1, File.read!(Path.join(dir, &1))})
  end

  defp answers_like_the_lists(index, elements, links, refs, types, limit) do
    for term <- ["o", "fo", "foo", "x.", "GET /", ""], t <- types do
      assert Query.find(index, term, t, limit) == Query.find(elements, term, t, limit)
    end

    for word <- ["c", "co", "com.x.f", "F", "get /", "run", "", "nope"] do
      assert Query.complete(index, word, limit) == Query.complete(elements, word, limit)
    end

    for t <- types, opts <- [[], [technologies: ["java"]], [exported: true]] do
      assert Query.entries(index, [], t, limit, opts) ==
               Query.entries(elements, links, t, limit, opts)
    end

    for ref <- refs do
      assert Query.resolve(index, ref) == Query.resolve(elements, ref)
      assert Query.show(index, [], ref) == Query.show(elements, links, ref)

      for depth <- [1, 3, 8] do
        opts = [depth: depth, limit: limit]
        assert Query.chain(index, [], ref, opts) == Query.chain(elements, links, ref, opts)
      end

      for depth <- [1, 3, 8], dir <- [:in, :out, :both], t <- [[], ["calls"]] do
        opts = [direction: dir, depth: depth, types: t, limit: limit]
        assert Query.links(index, [], ref, opts) == Query.links(elements, links, ref, opts)
      end
    end
  end

  # A form offers the interaction "Save owner", which carries the form
  # object and the owner's address; the details screen presents the owner.
  defp information do
    form = el("screen", "ui:edit", name: "Edit owner")
    saved = contract("interaction", "interaction", "html", "POST /owners/{}/edit")
    owner = el("unit", "app.Owner", name: "Owner")
    address = el("data_type", "app.Address", name: "Address")
    requested = contract("operation", "call", "http", "POST /owners/{}/edit")

    links = [
      Link.new("offers", form.id, saved.id),
      Link.new("requests", form.id, requested.id),
      Link.new("carries", saved.id, owner.id, %{"input" => ["firstName"]}),
      Link.new("carries", saved.id, address.id)
    ]

    {[form, saved, owner, address, requested], links}
  end

  test "chain goes from an interaction to what offers it, then to the information it carries" do
    {elements, links} = information()

    {:ok, start, page} =
      Query.chain(elements, links, "interaction:html ns POST /owners/{}/edit", [])

    assert start.type == "interaction"

    assert steps(page) == [
             {1, "offers", "ui:edit", false, false},
             {2, "requests", "http ns POST /owners/{}/edit", false, false},
             {1, "carries", "app.Address", false, false},
             {1, "carries", "app.Owner", false, false}
           ]

    index = Index.new(elements, links)

    try do
      {:ok, _, from_index} =
        Query.chain(index, [], "interaction:html ns POST /owners/{}/edit", [])

      assert from_index == page
    after
      Index.delete(index)
    end
  end

  test "what only a pattern joins with a contract offers it only possibly" do
    asking = contract("operation", "call", "http", "GET /shops/all", source: "shop")
    served = contract("operation", "call", "http", "GET /shops/all")
    pattern = contract("operation", "call", "http", "GET /shops/{name}")
    [ask, all, one] = for name <- ~w(ask all one), do: el("function", "shop.S##{name}()V")

    links = [
      Link.new("requests", ask.id, asking.id),
      Link.new("exposes", all.id, served.id),
      Link.new("exposes", one.id, pattern.id),
      Link.new("matches", served.id, pattern.id)
    ]

    elements = [asking, served, pattern, ask, all, one]
    index = Index.new(elements, links)

    try do
      for opts <- [[], [abstract: fn _id -> nil end]] do
        {:ok, _, page} = Query.chain(elements, links, ask.key, opts)
        offers = for %{link: %{type: "exposes"}} = s <- page.items, do: s
        runs = &Aspects.runs(&1.link)

        assert for(s <- offers, do: {s.element.id, runs.(s)}) == [
                 {all.id, :always},
                 {one.id, :possible}
               ]

        assert {:ok, _, ^page} = Query.chain(index, [], ask.key, opts)
      end
    after
      Index.delete(index)
    end
  end
end
