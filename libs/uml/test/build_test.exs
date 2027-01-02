# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.BuildTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.{Build, Edge, Node}

  doctest SdmapUml.Build

  defp find(nodes, name) when is_list(nodes),
    do: Enum.find(nodes, &(&1.name == name)) || flunk("no node #{name}")

  defp find(%Node{children: children}, name), do: find(children, name)

  defp names(nodes), do: Enum.map(nodes, & &1.name)

  defp all_nodes(nodes), do: Enum.flat_map(nodes, &[&1 | all_nodes(&1.children)])

  defp edges(nodes), do: nodes |> all_nodes() |> Enum.flat_map(& &1.edges)

  # The name an analyzer gives a channel: its event class without the
  # package, else its address.
  defp channel_name(%{"class" => class}, _address),
    do: class |> String.split(".") |> List.last() |> String.replace("$", ".")

  defp channel_name(_member, address), do: address

  defp class(package, name, opts \\ []) do
    {attrs, opts} = Keyword.pop(opts, :attributes, %{})
    {parent, opts} = Keyword.pop(opts, :parent, package)

    key =
      if parent.type == "unit", do: parent.key <> "$" <> name, else: package.key <> "." <> name

    element(
      "unit",
      key,
      Keyword.merge(
        [parent: parent.id, name: name, attributes: Map.merge(%{"kind" => "class"}, attrs)],
        opts
      )
    )
  end

  defp method(class, name, opts \\ []) do
    element("function", class.key <> "#" <> name <> "()",
      parent: class.id,
      name: name <> "()",
      attributes:
        Map.merge(
          %{"access" => ["public"], "parameters" => [], "returns" => "void"},
          Keyword.get(opts, :attributes, %{})
        )
    )
  end

  describe "the sample app" do
    setup do
      {elements, links} = sample_app()
      [roots: Build.build(elements, links)]
    end

    test "folders nest by their path, and files and their classes have short names" do
      artifact = element("artifact", "artifact", name: "shop")
      top = element("namespace", "src", parent: artifact.id)
      folder = element("namespace", "src/app/my.owners", parent: artifact.id)
      main = element("unit", "src/main.ts", parent: top.id, attributes: %{"kind" => "module"})
      file = element("unit", "src/app/my.owners/a.ts", parent: folder.id)

      owner =
        element("unit", "src/app/my.owners/a.ts::Owner",
          name: "Owner",
          parent: file.id,
          attributes: %{
            "kind" => "class",
            "fields" => [%{"name" => "x", "type" => "b.ts::Pet[]"}]
          }
        )

      [root] = Build.build([artifact, top, folder, main, file, owner], [])
      src = root |> find("Code") |> find("src")
      assert names(src.children) == ["app/my.owners", "main.ts"]
      owners = find(src, "app/my.owners")
      assert names(owners.children) == ["Owner", "a.ts"]
      assert [%{type: "Pet[]"}] = find(owners, "Owner").attributes
    end

    test "is one component with a group per kind of content", %{roots: roots} do
      assert [%Node{kind: :component, name: "sample-app 0.1.0"} = app] = roots

      assert names(app.children) ==
               [
                 "HTTP API",
                 "Code",
                 "Database",
                 "Configuration",
                 "Jobs",
                 "Resources",
                 "Libraries"
               ]

      assert %Node{kind: :interface, stereotypes: ["interface"], operations: ops} =
               find(app, "HTTP API")

      assert "GET /owners/{id}" in Enum.map(ops, & &1.name)
      # The public Java API of the classes is not drawn as operations.
      assert Enum.all?(ops, &(&1.name =~ ~r"^[A-Z]+ /"))
    end

    test "has a class diagram per package with stereotypes, members and nested classes", %{
      roots: [app]
    } do
      code = find(app, "Code")

      # Packages nest by name; `org` and `io.sdmap` hold nothing else and
      # merge into `io.sdmap.sample`.
      assert names(code.children) == ["io.sdmap.sample"]
      sample = find(code, "io.sdmap.sample")
      assert ["jobs", "owner" | classes] = names(sample.children)
      assert classes != []

      owner = find(sample, "owner")

      assert names(owner.children) ==
               [
                 "Owner",
                 "Owner.Status",
                 "OwnerApi",
                 "OwnerController",
                 "OwnerRepository",
                 "OwnerService"
               ]

      service = find(owner, "OwnerService")
      assert "service" in service.stereotypes

      assert [
               %{name: "OwnerService", stereotypes: ["create"], parameters: ["OwnerRepository"]}
               | _
             ] = service.operations

      assert %{name: "repository", visibility: "-", type: "OwnerRepository"} =
               hd(service.attributes)

      status = find(owner, "Owner.Status")
      record = find(owner, "Owner")

      assert %Edge{kind: :nesting} =
               Enum.find(
                 owner.edges,
                 &(&1.from == status.id and &1.to == record.id and &1.kind == :nesting)
               )

      api = find(owner, "OwnerApi")

      assert %Edge{labels: ["call", "inject", "use"], heuristic: false} =
               Enum.find(owner.edges, &(&1.from == api.id and &1.to == service.id))

      handler = Enum.find(api.operations, &(&1.name == "ping"))
      assert handler.stereotypes == ["handler"]
    end

    test "draws links between groups in the component diagram", %{roots: [app]} do
      code = find(app, "Code").id
      api = find(app, "HTTP API").id

      assert %Edge{kind: :realization} = Enum.find(app.edges, &(&1.from == code and &1.to == api))
    end

    test "shows templates in place of their files where the view selects them" do
      {elements, links} = sample_app_with(["templates"])
      [app] = Build.build(elements, links)
      code = find(app, "Code").id
      templates = find(app, "Templates").id

      assert %Edge{labels: ["render"], heuristic: false} =
               Enum.find(app.edges, &(&1.from == code and &1.to == templates))

      assert names(find(find(app, "Templates"), "owners").children) == ["details.html"]
      refute "templates/owners" in names(find(app, "Resources").children)
    end

    test "shows tables, configuration keys, jobs and folders", %{roots: [app]} do
      assert [%Node{kind: :table, name: "owners", attributes: [id | _]}] =
               find(app, "Database").children

      assert %{name: "id", type: "INTEGER", properties: ["PK"]} = id

      assert ["sample.greeting", "sample.page-size", "spring.datasource.password"] ==
               Enum.map(find(app, "Configuration").attributes, & &1.name)

      assert [%{properties: ["cron = 0 0 3 * * *"]}] = find(app, "Jobs").operations

      # Without the abstraction `templates`, a template is the file it is.
      assert names(find(app, "Resources").children) == [
               "static/css",
               "templates/owners",
               "application.properties",
               "schema.sql"
             ]

      refute "Templates" in names(app.children)
    end

    test "gives grouping nodes the layers of their contents", %{roots: [app]} do
      assert "spring" in find(app, "Code").layers
      assert find(app, "Database").layers == ["database"]
    end
  end

  test "relates classes by generalization, realization and interface inheritance" do
    artifact = element("artifact", "a.jar")
    package = element("namespace", "p", parent: artifact.id)
    base = class(package, "Base")
    named = class(package, "Named", attributes: %{"kind" => "interface"})

    titled =
      class(package, "Titled", attributes: %{"kind" => "interface", "interfaces" => ["p.Named"]})

    child =
      class(package, "Child",
        attributes: %{"super" => "p.Base", "interfaces" => ["p.Titled", "java.io.Serializable"]}
      )

    [root] = Build.build([artifact, package, base, named, titled, child], [])
    edges = edges([root]) |> Enum.map(&{&1.from, &1.to, &1.kind}) |> Enum.sort()

    assert edges ==
             Enum.sort([
               {child.id, base.id, :generalization},
               {child.id, titled.id, :realization},
               {titled.id, named.id, :generalization}
             ])

    # An overrides link between methods adds no edge of its own.
    on_child = method(child, "title")
    on_titled = method(titled, "title")

    [root] =
      Build.build(
        [artifact, package, base, named, titled, child, on_child, on_titled],
        [Link.new("overrides", on_child.id, on_titled.id)]
      )

    assert edges([root]) |> Enum.map(&{&1.from, &1.to, &1.kind}) |> Enum.sort() == edges
  end

  test "tells components of the same name in one diagram apart by their package" do
    artifact = element("artifact", "a.jar")

    beans =
      for {key, name} <- [{"p.Tax", "Tax"}, {"q.Tax", "Tax"}, {"q.Fee", "Fee"}] do
        element("component", key,
          name: name,
          parent: artifact.id,
          attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
        )
      end

    nodes = [artifact | beans] |> Build.build([]) |> all_nodes()
    shown = for n <- nodes, n.element in Enum.map(beans, & &1.id), do: n.name
    assert Enum.sort(shown) == ["Fee", "p.Tax", "q.Tax"]
  end

  test "marks a behaviour and its callbacks, optional ones with a property" do
    artifact = element("artifact", "a.jar")
    package = element("namespace", "p", parent: artifact.id)
    plugin = class(package, "Plugin", attributes: %{"kind" => "behaviour"})
    run = method(plugin, "run", attributes: %{"kind" => "callback"})
    stop = method(plugin, "stop", attributes: %{"kind" => "callback", "optional" => true})
    helper = method(plugin, "helper")

    [root] = Build.build([artifact, package, plugin, run, stop, helper], [])
    node = find(all_nodes([root]), "Plugin")

    assert node.stereotypes == ["behaviour"]

    assert Enum.map(node.operations, &{&1.name, &1.stereotypes, &1.properties}) == [
             {"helper", [], []},
             {"run", ["callback"], []},
             {"stop", ["callback"], ["optional"]}
           ]
  end

  test "a function with an arity has its parameters in its place, if they are known" do
    artifact = element("artifact", "a")
    package = element("namespace", "Shop", parent: artifact.id)
    unit = class(package, "Order")

    functions =
      for {arity, more} <- [
            {1, %{}},
            {2,
             %{
               "parameter_names" => ["order", "opts"],
               "parameters" => ["Shop.Order.t()", "keyword()"],
               "returns" => "Shop.Order.t()"
             }}
          ] do
        element("function", "Shop.Order#place/#{arity}",
          parent: unit.id,
          name: "place/#{arity}",
          attributes:
            Map.merge(%{"access" => ["public"], "name" => "place", "arity" => arity}, more)
        )
      end

    [root] = Build.build([artifact, package, unit | functions], [])
    node = find(all_nodes([root]), "Order")

    assert Enum.map(node.operations, &{&1.name, &1.parameters, &1.type}) == [
             {"place", ["order: Order.t()", "opts: keyword()"], "Order.t()"},
             {"place/1", [], nil}
           ]
  end

  test "does not draw links inside one node or between roots" do
    a = element("artifact", "a.jar")
    b = element("artifact", "b.jar")
    pa = element("namespace", "p", parent: a.id)
    pb = element("namespace", "q", parent: b.id)
    ca = class(pa, "A")
    cb = class(pb, "B")
    m1 = method(ca, "one")
    m2 = method(ca, "two")
    m3 = method(cb, "three")

    roots =
      Build.build([a, b, pa, pb, ca, cb, m1, m2, m3], [
        Link.new("calls", m1.id, m2.id),
        Link.new("calls", m1.id, m3.id)
      ])

    assert edges(roots) == []
  end

  test "merges links of one kind into one edge, heuristic only if all are" do
    a = element("artifact", "a.jar")
    p = element("namespace", "p", parent: a.id)
    x = class(p, "X")
    y = class(p, "Y")
    mx = method(x, "m")
    my = method(y, "n")

    links = [
      Link.new("calls", mx.id, my.id),
      Link.new("references", x.id, y.id, %{"heuristic" => true}),
      Link.new("calls", x.id, y.id, %{"heuristic" => true})
    ]

    assert [
             %Edge{
               from: from,
               to: to,
               kind: :dependency,
               labels: ["call", "use"],
               heuristic: false
             }
           ] =
             edges(Build.build([a, p, x, y, mx, my], links))

    assert {from, to} == {x.id, y.id}
  end

  test "splits tables by schema file when there are several" do
    a = element("artifact", "a.jar")

    t1 =
      element("dataset", "sql - t",
        name: "t",
        parent: a.id,
        attributes: %{
          "contract" => %{"technology" => "sql"},
          "shape" => "table",
          "sql" => %{"schema_file" => "one.sql"}
        }
      )

    t2 =
      element("dataset", "sql - u",
        name: "u",
        parent: a.id,
        attributes: %{
          "contract" => %{"technology" => "sql"},
          "shape" => "table",
          "sql" => %{"schema_file" => "two.sql"}
        }
      )

    [root] = Build.build([t2, a, t1], [])
    database = find(root, "Database")
    assert names(database.children) == ["one.sql", "two.sql"]
    assert names(find(database, "two.sql").children) == ["u"]
  end

  test "nodes and relationships of a graph database stand beside the tables of a schema file" do
    a = element("artifact", "a.jar")

    table =
      element("dataset", "sql - t",
        name: "t",
        parent: a.id,
        attributes: %{
          "contract" => %{"technology" => "sql"},
          "shape" => "table",
          "sql" => %{"schema_file" => "one.sql"}
        }
      )

    movie =
      element("dataset", "neo4j - (:Movie)",
        name: "(:Movie)",
        parent: a.id,
        attributes: %{
          "contract" => %{"technology" => "neo4j"},
          "graph" => %{
            "kind" => "node",
            "properties" => [
              %{"name" => "tags", "type" => "java.util.List<java.lang.String>"},
              %{"name" => "title"}
            ],
            "identifier" => ["title"]
          }
        }
      )

    [root] = Build.build([table, a, movie], [])
    database = find(root, "Database")
    assert names(database.children) == ["neo4j", "one.sql"]
    assert [%{name: "Movie", stereotypes: ["node"]} = node] = find(database, "neo4j").children

    assert for(m <- node.attributes, do: {m.name, m.type, m.properties}) == [
             {"tags", "List<String>", []},
             {"title", nil, ["ID"]}
           ]
  end

  test "the environment is the required interface of the artifact's config sources" do
    a = element("artifact", "a.jar")

    env =
      element("config_source", "env shop DB_PASSWORD",
        name: "DB_PASSWORD",
        parent: a.id,
        attributes: %{"secret" => true, "contract" => %{"technology" => "env"}}
      )

    tree =
      element("config_source", "file shop /etc/secrets/",
        name: "/etc/secrets/",
        parent: a.id,
        attributes: %{
          "file" => %{"path" => "/etc/secrets/", "config_tree" => true},
          "contract" => %{"technology" => "file"}
        }
      )

    key =
      element("config_property", "DB_PASSWORD",
        parent: a.id,
        attributes: %{"required" => ["default"], "secret" => true}
      )

    [root] = Build.build([tree, a, env, key], [])

    assert %Node{kind: :interface, port: :required, wide: true, attributes: members} =
             find(root, "Environment")

    assert Enum.map(members, &{&1.name, &1.properties}) == [
             {"DB_PASSWORD", ["secret"]},
             {"/etc/secrets/", ["config tree"]}
           ]

    assert %Node{wide: true, attributes: [%{properties: ["required in default", "secret"]}]} =
             find(root, "Configuration")
  end

  test "the environment lists what it provides, without how a value reaches the process" do
    a = element("artifact", "a.jar")

    source = fn technology, address, extra ->
      element("config_source", technology <> " shop " <> address,
        name: address,
        parent: a.id,
        attributes:
          Map.merge(
            %{"contract" => %{"concept" => "configuration", "technology" => technology}},
            extra
          )
      )
    end

    sources = [
      source.("argument", "server.port", %{"argument" => %{"name" => "server.port"}}),
      source.("jvm_property", "server.port", %{"jvm_property" => %{"name" => "server.port"}}),
      source.("env", "SERVER_PORT", %{"env" => %{"name" => "SERVER_PORT"}}),
      source.("jvm_property", "user.home", %{
        "jvm_property" => %{"name" => "user.home"},
        "stereotypes" => ["system property"]
      }),
      source.("file", "/etc/app/", %{"file" => %{"path" => "/etc/app/"}}),
      source.("env", "DB_URL", %{"env" => %{"name" => "DB_URL"}})
    ]

    [root] = Build.build([a | Enum.reverse(sources)], [])

    assert Enum.map(find(root, "Environment").attributes, &{&1.stereotypes, &1.name}) == [
             {[], "DB_URL"},
             {[], "SERVER_PORT"},
             {["file"], "/etc/app/"},
             {["system property"], "user.home"}
           ]
  end

  test "sources of one name and different kinds stay apart, told apart by their stereotype" do
    a = element("artifact", "a.jar")

    sources =
      for {technology, extra} <- [
            {"jvm_property", %{"stereotypes" => ["system property"]}},
            {"file", %{}},
            {"env", %{}}
          ] do
        element("config_source", technology <> " shop app.home",
          name: "app.home",
          parent: a.id,
          attributes:
            Map.put(extra, "contract", %{
              "concept" => "configuration",
              "technology" => technology
            })
        )
      end

    [root] = Build.build([a | sources], [])

    assert Enum.map(find(root, "Environment").attributes, &{&1.stereotypes, &1.name}) == [
             {[], "app.home"},
             {["file"], "app.home"},
             {["system property"], "app.home"}
           ]
  end

  test "configuration keys list their profiles in one property" do
    a = element("artifact", "a.jar")

    key =
      element("config_property", "shop.size",
        parent: a.id,
        attributes: %{"profiles" => ["default", "prod"], "required" => ["prod"]}
      )

    [root] = Build.build([a, key], [])

    assert [%{properties: ["profiles default, prod", "required in prod"]}] =
             find(root, "Configuration").attributes
  end

  describe "events" do
    setup do
      a =
        element("artifact", "a.jar",
          name: "shop 1.0.0",
          attributes: %{"group" => "io.sdmap", "artifact" => "shop"}
        )

      pkg = element("namespace", "io.sdmap.shop", parent: a.id, name: "io.sdmap.shop")
      cls = class(pkg, "Orders")
      m = method(cls, "place")
      audit_cls = class(pkg, "Audit")
      on_placed = method(audit_cls, "onPlaced")

      placed_cls =
        class(pkg, "OrderPlaced",
          attributes: %{"fields" => [%{"name" => "orderId", "type" => "long"}]}
        )

      channel = fn technology, namespace, address, member ->
        element("channel", technology <> " " <> namespace <> " " <> address,
          name: channel_name(member, address),
          parent: a.id,
          layers: ["messaging"],
          attributes: %{
            "contract" => %{
              "concept" => "message",
              "technology" => technology,
              "namespace" => namespace,
              "address" => address
            },
            technology => member
          }
        )
      end

      placed =
        channel.("spring_event", "io.sdmap:shop", "io.sdmap.shop.OrderPlaced", %{
          "class" => "io.sdmap.shop.OrderPlaced"
        })

      nested =
        channel.("spring_event", "io.sdmap:shop", "io.sdmap.shop.Order$Shipped", %{
          "class" => "io.sdmap.shop.Order$Shipped"
        })

      local = channel.("kafka", "localhost:9092", "orders", %{"topic" => "orders"})
      prod = channel.("kafka", "kafka.prod:9092", "orders", %{"topic" => "orders"})
      audit = channel.("kafka", "localhost:9092", "audit", %{"topic" => "audit"})
      mail = channel.("jms", "broker", "mail", %{"queue" => "mail"})

      links = [
        Link.new("publishes", m.id, placed.id),
        Link.new("publishes", m.id, local.id),
        Link.new("listens", m.id, prod.id),
        Link.new("publishes", m.id, audit.id),
        Link.new("listens", on_placed.id, placed.id)
      ]

      elements =
        [a, pkg, cls, m, audit_cls, on_placed, placed_cls] ++
          [placed, nested, local, prod, audit, mail]

      [root] = Build.build(Enum.reverse(elements), links)
      [root: root, ids: %{local: local.id, prod: prod.id, placed: placed.id}]
    end

    test "inside the artifact that nothing uses are artifacts in the package Events", %{
      root: root
    } do
      events = find(root, "Events")

      # OrderPlaced is published and listened to: it is an edge between
      # them, not a box of its own.
      assert Enum.map(events.children, &{&1.kind, &1.stereotypes, &1.name}) == [
               {:artifact, ["spring event"], "Order.Shipped"}
             ]

      refute Enum.any?(root.children, &(&1.name == "Other"))
    end

    test "inside an artifact without Maven coordinates are those of its source" do
      a = element("artifact", "a.jar")
      pkg = element("namespace", "p", parent: a.id, name: "p")
      cls = class(pkg, "Orders")
      m = method(cls, "place")

      # The namespace of a channel inside the artifact is then the
      # artifact's source.
      placed =
        element("channel", "spring_event test p.Placed",
          name: "Placed",
          parent: a.id,
          attributes: %{
            "contract" => %{"technology" => "spring_event", "namespace" => "test"},
            "spring_event" => %{"class" => "p.Placed"}
          }
        )

      [root] = Build.build([a, pkg, cls, m, placed], [Link.new("publishes", m.id, placed.id)])

      # Published, it shows as a contract of its publisher, not as a box
      # in Events nor as an entry of Emitted events.
      refute Enum.any?(root.children, &(&1.name in ["Events", "Emitted events"]))
    end

    test "are named as the map names them, and two of the same name stay two" do
      a = element("artifact", "a.jar")

      event = fn class, name ->
        element("channel", "spring_event test " <> class,
          name: name,
          parent: a.id,
          attributes: %{
            "contract" => %{
              "technology" => "spring_event",
              "namespace" => "test",
              "address" => class
            },
            "spring_event" => %{"class" => class}
          }
        )
      end

      # The class with its type argument, and the same class name in two packages.
      generic = event.("org.x.AfterSaveEvent<p.Order>", "AfterSaveEvent<Order>")

      [root] =
        Build.build([a, generic, event.("p.Placed", "Placed"), event.("q.Placed", "Placed")], [])

      assert Enum.map(find(root, "Events").children, & &1.name) ==
               ["AfterSaveEvent<Order>", "Placed", "Placed"]
    end

    test "to other systems are the required Emitted events and the provided Consumed events",
         %{root: root} do
      api = find(root, "Emitted events")
      listened = find(root, "Consumed events")
      assert %Node{kind: :interface, port: :required} = api
      assert %Node{kind: :interface, port: :provided} = listened

      sections = fn node ->
        Enum.map(node.sections, fn {title, ms} ->
          {title, Enum.map(ms, &{&1.stereotypes, &1.name})}
        end)
      end

      assert sections.(api) == [
               {"publish", [{["kafka"], "audit"}, {["kafka"], "orders"}]},
               {"unused", [{["jms"], "mail"}]}
             ]

      assert sections.(listened) == [{"listen", [{["kafka"], "orders"}]}]
      assert length(Node.section_members(api)) == 3
    end

    test "edges to every namespace of a channel end at its interface, a listener's at Consumed events",
         %{root: root} do
      api = find(root, "Emitted events")
      listened = find(root, "Consumed events")
      events = find(root, "Events")
      code = find(root, "Code")
      ends = for e <- root.edges, e.from == code.id, do: {e.to, e.labels}

      assert {api.id, ["publishes"]} in ends
      assert {listened.id, ["listens"]} in ends
      refute Enum.any?(ends, fn {to, _} -> to == events.id end)
      assert length(api.owns) == 4
      assert length(listened.owns) == 2
    end

    test "each interface knows who uses its entries, by how they use them", %{root: root} do
      api = find(root, "Emitted events")
      listened = find(root, "Consumed events")
      m = find(find(find(root, "Code"), "io.sdmap.shop"), "Orders").operations |> hd()
      [shown_orders] = for x <- Node.section_members(listened), do: x.element

      # Emitted events are used by what publishes to them, Consumed events
      # by what listens on them, also on another namespace of the same channel.
      assert api.users |> Map.values() |> Enum.uniq() == [[m.element]]
      assert map_size(api.users) == 2
      assert listened.users == %{shown_orders => [m.element]}
      refute Map.has_key?(api.users, find(root, "Events").id)
    end

    test "an event inside the artifact is an edge from its publisher to its listener",
         %{root: root} do
      pkg = find(find(root, "Code"), "io.sdmap.shop")
      orders = find(pkg, "Orders")
      audit = find(pkg, "Audit")

      assert %Edge{kind: :event, labels: ["OrderPlaced"], types: types} =
               Enum.find(pkg.edges, &(&1.from == orders.id and &1.to == audit.id))

      # It names the event's class, its data structure.
      assert %{"OrderPlaced" => %Node{kind: :class, name: "OrderPlaced", attributes: [field]}} =
               types

      assert field.name == "orderId"
    end
  end

  describe "files" do
    setup do
      a = element("artifact", "a.jar", name: "billing 1.0.0")
      pkg = element("namespace", "io.sdmap.billing", parent: a.id, name: "io.sdmap.billing")
      cls = class(pkg, "Invoices")
      write = method(cls, "write")
      read = method(cls, "read")
      index = method(cls, "index")
      process = method(cls, "process")

      file = fn type, concept, path, patterns ->
        element(type, "file - " <> path,
          name: path,
          parent: a.id,
          attributes: %{
            "contract" => %{
              "concept" => concept,
              "technology" => "file",
              "namespace" => nil,
              "address" => path
            },
            "file" =>
              Map.merge(%{"path" => path}, if(patterns, do: %{"patterns" => patterns}, else: %{}))
          }
        )
      end

      out = file.("dataset", "data", "/exchange/invoices/", ["{}.xml"])
      rates = file.("dataset", "data", "/etc/rates.csv", nil)
      db = file.("dataset", "data", "/var/lib/index.db", nil)
      inbox = file.("dataset", "data", "/in/orders/", ["*.csv", "{}.csv"])
      spare = file.("dataset", "data", "/tmp/spare", nil)
      arrive = file.("trigger", "trigger", "/exchange/invoices/", ["*.xml"])

      table =
        element("dataset", "sql - orders",
          name: "orders",
          parent: a.id,
          attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
        )

      job =
        element("trigger", "schedule - cron",
          name: "Invoices.nightly",
          parent: a.id,
          attributes: %{"contract" => %{"technology" => "schedule"}}
        )

      links = [
        Link.new("writes", write.id, out.id),
        Link.new("reads", read.id, rates.id),
        Link.new("reads", read.id, inbox.id),
        Link.new("reads", index.id, db.id),
        Link.new("writes", index.id, db.id),
        Link.new("handles", process.id, arrive.id)
      ]

      elements = [
        a,
        pkg,
        cls,
        write,
        read,
        index,
        process,
        out,
        rates,
        db,
        inbox,
        spare,
        arrive,
        table,
        job
      ]

      [root] = Build.build(Enum.reverse(elements), links)

      [
        root: root,
        ids: %{
          write: write.id,
          read: read.id,
          process: process.id,
          out: out.id,
          arrive: arrive.id
        }
      ]
    end

    test "what the artifact reads or writes is the required interface Files", %{root: root} do
      files = find(root, "Files")
      assert %Node{kind: :interface, port: :required} = files

      assert Enum.map(files.sections, fn {title, ms} ->
               {title, Enum.map(ms, &{&1.stereotypes, &1.name})}
             end) == [
               {"read",
                [{["file"], "/etc/rates.csv"}, {["folder"], "/in/orders/ *.csv, {}.csv"}]},
               {"write", [{["folder"], "/exchange/invoices/ {}.xml"}]},
               {"read/write", [{["file"], "/var/lib/index.db"}]},
               {"unused", [{["file"], "/tmp/spare"}]}
             ]
    end

    test "folders whose arriving files start the artifact are the provided File triggers",
         %{root: root, ids: ids} do
      triggers = find(root, "File triggers")
      assert %Node{kind: :interface, port: :provided} = triggers

      assert Enum.map(triggers.attributes, &{&1.element, &1.stereotypes, &1.name}) == [
               {ids.arrive, ["folder"], "/exchange/invoices/ *.xml"}
             ]

      assert triggers.users == %{ids.arrive => [ids.process]}
    end

    test "the Database keeps the other datasets, the Jobs the other triggers", %{root: root} do
      assert names(find(root, "Database").children) == ["orders"]
      assert Enum.map(find(root, "Jobs").operations, & &1.name) == ["Invoices.nightly"]
    end

    test "Files is used by what reads or writes it", %{root: root, ids: ids} do
      files = find(root, "Files")
      assert files.users[ids.out] == [ids.write]
      refute Map.has_key?(files.users, ids.arrive)
    end
  end

  describe "packages and folders" do
    setup do
      artifact = element("artifact", "a.jar")
      [artifact: artifact]
    end

    defp code_of(elements) do
      [root] = Build.build(elements, [])
      find(root, "Code")
    end

    test "nest by name and merge paths that hold nothing else", %{artifact: a} do
      ab = element("namespace", "com.example.a", parent: a.id)
      b = element("namespace", "com.example.b.impl", parent: a.id)
      top = element("namespace", "org", parent: a.id)
      deep = element("namespace", "org.x.y", parent: a.id)
      default = element("namespace", "(default package)", parent: a.id)
      classes = for p <- [ab, b, top, deep, default], do: class(p, "C")

      code = code_of([a, ab, b, top, deep, default] ++ classes)
      assert names(code.children) == ["(default package)", "com.example", "org"]

      # `com` and `com.example` hold no classes: one box without an element.
      example = find(code, "com.example")
      assert example.id == a.id <> "/code/com.example"
      assert example.element == nil
      assert names(example.children) == ["a", "b.impl"]
      assert find(example, "a").element == ab.id
      assert find(example, "b.impl").element == b.id

      # `org` has classes of its own: it stays, with `x.y` inside next to them.
      org = find(code, "org")
      assert org.element == top.id
      assert names(org.children) == ["x.y", "C"]
      assert find(org, "x.y").element == deep.id
      assert names(find(org, "x.y").children) == ["C"]
    end

    test "do not merge a package of the map that has no classes", %{artifact: a} do
      empty = element("namespace", "p", parent: a.id)
      inner = element("namespace", "p.q", parent: a.id)
      code = code_of([a, empty, inner, class(inner, "C")])
      assert [%Node{name: "p", element: id} = p] = code.children
      assert id == empty.id
      assert names(p.children) == ["q"]
    end

    property "nest the same whatever the order of the elements", %{artifact: a} do
      packages =
        for key <- ~w(a.b.c a.b.d a.e f f.g.h), do: element("namespace", key, parent: a.id)

      elements = [a | packages] ++ Enum.map(packages, &class(&1, "K"))
      expected = code_of(elements)

      check all(seed <- StreamData.integer(), max_runs: 20) do
        :rand.seed(:exsss, seed)
        assert code_of(Enum.shuffle(elements)) == expected
      end
    end

    test "merge folders that hold nothing else", %{artifact: a} do
      files =
        for key <-
              ~w(src/main/resources/static/app.css src/main/resources/static/img/logo.png top.txt) do
          element("resource_file", key, parent: a.id)
        end

      [root] = Build.build([a | files], [])
      folders = find(root, "Resources")
      assert names(folders.children) == ["src/main/resources/static", "top.txt"]
      static = find(folders, "src/main/resources/static")
      assert static.id == folders.id <> "/src/main/resources/static"
      assert names(static.children) == ["img", "app.css"]
    end
  end

  describe "libraries" do
    setup do
      release = element("artifact", "rel", attributes: %{"layout" => "otp-release"})

      app =
        element("library", "path:lib/app-1.0.0", name: "app 1.0.0", parent: release.id)

      stdlib =
        element("library", "path:lib/stdlib-8.0",
          name: "stdlib 8.0",
          parent: release.id,
          attributes: %{"otp" => true, "shown_in" => "Erlang/OTP and Elixir"}
        )

      top = element("namespace", "app/App", name: "App", parent: app.id)
      deep = element("namespace", "app/App.Web.Live", name: "App.Web.Live", parent: app.id)
      units = [class(top, "Repo"), class(deep, "Page")]

      elements = [release, app, stdlib, top, deep | units]
      links = [Link.new("depends_on", app.id, stdlib.id)]
      [elements: elements, links: links, ids: %{app: app.id, stdlib: stdlib.id, deep: deep.id}]
    end

    test "hold their code, nested by namespace name, and the platform's are a group",
         %{elements: elements, links: links, ids: ids} do
      [root] = Build.build(elements, links)
      libraries = find(root, "Libraries")
      assert names(libraries.children) == ["app 1.0.0", "Erlang/OTP and Elixir"]

      app = find(libraries, "app 1.0.0")
      assert %Node{kind: :library, element: id, stereotypes: ["library"]} = app
      assert id == ids.app
      assert [%Node{name: "App", children: [web, %Node{name: "Repo"}]}] = app.children
      assert %Node{name: "Web.Live", element: deep} = web
      assert deep == ids.deep
      assert names(web.children) == ["Page"]

      platform = find(libraries, "Erlang/OTP and Elixir")
      assert [%Node{element: stdlib, children: []}] = platform.children
      assert stdlib == ids.stdlib

      assert [%Edge{kind: :dependency, labels: ["depends on"]}] = edges([root])
    end

    test "that are not bundled are a group of their own", %{elements: elements} do
      needed =
        element("library", "pkg:maven/g/a@1",
          name: "a 1",
          parent: hd(elements).id,
          attributes: %{"bundled" => false}
        )

      [root] = Build.build([needed | elements], [])
      assert %{children: [%Node{name: "a 1"}]} = root |> find("Libraries") |> find("Not bundled")
    end

    test "draw only the dependencies that no path of others implies", %{elements: elements} do
      [release | _] = elements
      lib = fn name -> element("library", "path:lib/#{name}", name: name, parent: release.id) end
      [a, b, c] = Enum.map(~w(a b c), lib)

      links =
        for {from, to} <- [{a, b}, {b, c}, {a, c}], do: Link.new("depends_on", from.id, to.id)

      [root] = Build.build(elements ++ [a, b, c], links)
      pairs = for %Edge{from: from, to: to} <- edges([root]), do: {from, to}
      assert Enum.sort(pairs) == Enum.sort([{a.id, b.id}, {b.id, c.id}])
    end

    property "are the same whatever the order of the elements",
             %{elements: elements, links: links} do
      expected = Build.build(elements, links)

      check all(seed <- StreamData.integer(), max_runs: 20) do
        :rand.seed(:exsss, seed)
        assert Build.build(Enum.shuffle(elements), links) == expected
      end
    end
  end

  test "puts elements of unknown types under Other, and other roots in a package" do
    a = element("artifact", "a.jar")
    weird = element("gizmo", "g", parent: a.id)
    loose = element("folder", "docs")
    page = element("page", "docs/index", name: "index", parent: loose.id)

    assert [%Node{name: "a.jar"} = artifact, %Node{kind: :package, name: "docs"} = docs] =
             Build.build([page, weird, loose, a], [])

    assert [%Node{name: "Other", children: [%Node{kind: :artifact, name: "g"}]}] =
             artifact.children

    assert names(docs.children) == ["index"]
  end

  describe "components that represent code" do
    # A controller bean that represents class Owners: list() exposes an
    # endpoint, find() is public, check() is private; Owners$Row is nested.
    # A gRPC service represents the bean.
    setup do
      a = element("artifact", "a.jar")
      p = element("namespace", "p", parent: a.id, layers: ["java"])
      owners = class(p, "Owners", layers: ["java", "spring"])
      row = class(p, "Row", parent: owners, layers: ["java"])
      list = method(owners, "list")
      find_m = method(owners, "find")
      check = method(owners, "check", attributes: %{"access" => ["private"]})
      init = method(owners, "<init>", attributes: %{"kind" => "constructor"})

      endpoint =
        element("operation", "http - GET /owners",
          parent: a.id,
          name: "GET /owners",
          attributes: %{
            "contract" => %{"technology" => "http"},
            "http" => %{"path" => "/owners"},
            "shown_in" => "HTTP API"
          }
        )

      bean =
        element("component", "owners",
          parent: a.id,
          name: "owners",
          layers: ["spring"],
          attributes: %{"stereotypes" => ["controller"]}
        )

      service = element("component", "OwnerService", parent: a.id, layers: ["grpc"])

      elements = [a, p, owners, row, list, find_m, check, init, endpoint, bean, service]

      links = [
        Link.new("represents", bean.id, owners.id),
        Link.new("represents", service.id, bean.id),
        Link.new("exposes", list.id, endpoint.id)
      ]

      [
        elements: elements,
        links: links,
        ids: %{bean: bean, owners: owners, row: row, endpoint: endpoint, service: service}
      ]
    end

    defp bean_node(elements, links, full) do
      [root] = Build.build(elements, links, full)
      find(root, "Web") |> find("owners")
    end

    test "show contracts and public operations", ctx do
      %{bean: bean, endpoint: endpoint} = ctx.ids
      elements = ctx.elements -- [ctx.ids.service]
      node = bean_node(elements, ctx.links, {elements, ctx.links})

      assert node.element == bean.id
      assert node.stereotypes == ["controller"]
      assert [%{element: id, name: "GET /owners"}] = node.contracts
      assert id == endpoint.id
      assert names(node.operations) == ["find"]
      assert node.representer
    end

    test "keep a method that only uses a table or a service as a public operation", ctx do
      %{owners: owners} = ctx.ids
      find_m = Enum.find(ctx.elements, &(&1.type == "function" and &1.name == "find()"))
      table = element("dataset", "sql - owners", parent: owners.parent, name: "owners")
      api = element("operation", "http - GET /pets", parent: owners.parent, name: "GET /pets")
      elements = (ctx.elements -- [ctx.ids.service]) ++ [table, api]

      links =
        ctx.links ++
          [Link.new("writes", find_m.id, table.id), Link.new("requests", find_m.id, api.id)]

      node = bean_node(elements, links, {elements, links})

      # Only what the bean offers is an entry; find() keeps its place.
      assert names(node.contracts) == ["GET /owners"]
      assert names(node.operations) == ["find"]
    end

    test "list their behaviours with the contracts each uses, also deeper in", ctx do
      %{owners: owners, endpoint: endpoint} = ctx.ids
      package = Enum.find(ctx.elements, &(&1.type == "namespace"))
      mailer = class(package, "Mailer", layers: ["java"])
      send = method(mailer, "send")

      [list, find_m, check] =
        for n <- ["list()", "find()", "check()"], do: Enum.find(ctx.elements, &(&1.name == n))

      table =
        element("dataset", "sql - owners",
          parent: owners.parent,
          name: "owners",
          attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
        )

      topic =
        element("channel", "kafka - events",
          parent: owners.parent,
          name: "events",
          attributes: %{"contract" => %{"technology" => "kafka"}}
        )

      audit =
        element("channel", "kafka - audit",
          parent: owners.parent,
          name: "audit",
          attributes: %{"contract" => %{"technology" => "kafka"}}
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [table, topic, audit, mailer, send]

      links =
        ctx.links ++
          [
            Link.new("reads", list.id, table.id),
            Link.new("calls", list.id, check.id),
            Link.new("publishes", check.id, topic.id),
            Link.new("calls", check.id, send.id),
            Link.new("publishes", send.id, audit.id),
            Link.new("writes", find_m.id, table.id)
          ]

      node = bean_node(elements, links, {elements, links})

      # The method that serves an entry and the public operation, by name.
      assert names(node.behaviours) == ["find", "list"]
      [find_b, list_b] = node.behaviours

      assert [
               %SdmapUml.Use{
                 element: t,
                 side: :out,
                 shape: "table",
                 category: "data",
                 deep: false
               }
             ] =
               find_b.uses

      assert t == table.id

      assert [
               %SdmapUml.Use{
                 name: "GET /owners",
                 side: :in,
                 start: true,
                 category: "control",
                 deep: false
               },
               # The private check() of the same class is the bean's own
               # use, the Mailer that check() calls is another class.
               %SdmapUml.Use{name: "audit", side: :out, shape: "channel", deep: true},
               %SdmapUml.Use{name: "events", side: :out, shape: "channel", deep: false},
               %SdmapUml.Use{name: "owners", side: :out, start: false, deep: false}
             ] = list_b.uses

      assert hd(list_b.uses).element == endpoint.id
      refute Enum.any?(find_b.uses ++ list_b.uses, &(&1.happens != :always or &1.ahead))

      # A filter in front of find() writes to audit, and surely only to that.
      links = [
        SdmapSdk.Aspect.intercepts(send.id, find_m.id, mechanism: "pipeline", phase: "before"),
        Link.new("writes", send.id, table.id, %{"runs" => "possible"}) | links
      ]

      %{behaviours: [find_b, _]} = bean_node(elements, links, {elements, links})

      assert for(u <- find_b.uses, do: {u.name, u.ahead, u.happens}) == [
               {"audit", true, :always},
               {"owners", false, :always}
             ]

      links = [Link.new("reads", send.id, topic.id, %{"runs" => "possible"}) | links]
      %{behaviours: [find_b, _]} = bean_node(elements, links, {elements, links})
      assert Enum.find(find_b.uses, &(&1.name == "events")).happens == :possible
    end

    test "list of a dispatched call and of an entry only what they reach", ctx do
      %{owners: owners, endpoint: endpoint} = ctx.ids
      package = Enum.find(ctx.elements, &(&1.type == "namespace"))
      [list, find_m] = for n <- ["list()", "find()"], do: Enum.find(ctx.elements, &(&1.name == n))
      [port, a, b] = classes = for n <- ~w(Port A B), do: class(package, n, layers: ["java"])
      [run, run_a, run_b] = methods = for c <- classes, do: method(c, "run")

      files =
        [file_a, file_b] =
        for n <- ~w(a b) do
          element("dataset", "file #{n}",
            parent: owners.parent,
            name: n,
            attributes: %{"contract" => %{"technology" => "file"}}
          )
        end

      links =
        Enum.reject(ctx.links, &(&1.type == "exposes")) ++
          [
            Link.new("implements", a.id, port.id),
            Link.new("implements", b.id, port.id),
            Link.new("implements", run_a.id, run.id),
            Link.new("implements", run_b.id, run.id),
            Link.new("writes", run_a.id, file_a.id),
            Link.new("writes", run_b.id, file_b.id),
            Link.new("calls", list.id, run.id, %{"dispatch" => true}),
            Link.new("calls", find_m.id, run.id)
          ]

      uses = fn calls ->
        links = [Link.new("exposes", list.id, endpoint.id, calls) | links]
        elements = ctx.elements ++ classes ++ methods ++ files
        node = bean_node(elements, links, {elements, links})
        for b <- node.behaviours, do: {b.name, for(%{side: :out} = u <- b.uses, do: u.name)}
      end

      assert uses.(%{}) == [{"find", []}, {"list", ["a", "b"]}]

      assert uses.(%{"calls" => %{list.id => [run.id, run_b.id]}}) ==
               [{"find", []}, {"list", ["b"]}]
    end

    test "name the class of an event they publish as its structure", ctx do
      %{owners: owners} = ctx.ids
      list = Enum.find(ctx.elements, &(&1.name == "list()"))
      package = Enum.find(ctx.elements, &(&1.type == "namespace"))

      placed =
        class(package, "Placed",
          attributes: %{
            "fields" => [
              %{"name" => "id", "type" => "java.util.UUID"},
              %{"name" => "LOG", "type" => "Logger", "access" => ["static"]}
            ]
          }
        )

      event =
        element("channel", "spring_event p.Placed",
          parent: owners.parent,
          name: "Placed",
          attributes: %{
            "contract" => %{"technology" => "spring_event"},
            "spring_event" => %{"class" => placed.key}
          }
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [placed, event]
      links = ctx.links ++ [Link.new("publishes", list.id, event.id)]
      node = bean_node(elements, links, {elements, links})
      list_b = Enum.find(node.behaviours, &(&1.name == "list"))

      assert [%SdmapUml.Use{shape: "channel", structure: structure}] =
               Enum.filter(list_b.uses, &(&1.element == event.id))

      assert structure == placed.key
    end

    test "show a gRPC operation they serve by the messages it carries", ctx do
      %{owners: owners} = ctx.ids
      [list, find_m] = for n <- ["list()", "find()"], do: Enum.find(ctx.elements, &(&1.name == n))

      operation = fn name ->
        element("operation", "grpc - p.Owners/" <> name,
          parent: owners.parent,
          name: "p.Owners/" <> name,
          attributes: %{
            "contract" => %{"technology" => "grpc"},
            "short_name" => "Owners/#{name}",
            "shown_in" => "gRPC API"
          }
        )
      end

      message = fn name, fields ->
        element("data_type", "grpc p." <> name,
          parent: owners.parent,
          name: name,
          layers: ["grpc"],
          attributes: %{
            "shown_in" => "gRPC messages",
            "grpc" => %{"kind" => "message", "fields" => fields}
          }
        )
      end

      get = operation.("Get")
      bare = operation.("Bare")
      request = message.("GetRequest", [%{"name" => "id", "type" => "string"}])

      reply =
        message.("GetReply", [
          %{"name" => "names", "label" => "repeated", "type" => "p.Name"},
          %{"name" => "owner", "type" => "p.Owner"}
        ])

      elements = (ctx.elements -- [ctx.ids.service]) ++ [get, bare, request, reply]

      links =
        ctx.links ++
          [
            Link.new("exposes", list.id, get.id),
            Link.new("carries", get.id, request.id, %{"role" => "request"}),
            Link.new("carries", get.id, reply.id, %{"role" => "response"}),
            Link.new("exposes", find_m.id, bare.id)
          ]

      node = bean_node(elements, links, {elements, links})
      [find_b, list_b] = node.behaviours

      # Without messages in the map, the operation itself.
      assert [%SdmapUml.Use{name: "Owners/Bare", shape: "call", side: :in, start: true}] =
               find_b.uses

      assert [
               _endpoint,
               %SdmapUml.Use{
                 name: "GetReply",
                 shape: "message",
                 side: :in,
                 start: false,
                 back: true,
                 structure: "grpc p.GetReply"
               } = r,
               %SdmapUml.Use{
                 name: "GetRequest",
                 shape: "message",
                 side: :in,
                 start: true,
                 back: false,
                 structure: "grpc p.GetRequest"
               } = q
             ] = list_b.uses

      assert {q.element, r.element} == {request.id, reply.id}
      assert q.operation == get.id and r.operation == get.id
    end

    test "name the contracts they use short, a channel on several brokers once, two events of one name twice",
         ctx do
      %{owners: owners} = ctx.ids
      [list, find_m] = for n <- ["list()", "find()"], do: Enum.find(ctx.elements, &(&1.name == n))

      channel = fn technology, namespace, address, member ->
        element("channel", "#{technology} #{namespace} #{address}",
          parent: owners.parent,
          name: channel_name(member, address),
          attributes: %{
            "contract" => %{
              "technology" => technology,
              "namespace" => namespace,
              "address" => address
            },
            technology => member
          }
        )
      end

      local = channel.("kafka", "local:9092", "orders", %{"topic" => "orders"})
      prod = channel.("kafka", "prod:9092", "orders", %{"topic" => "orders"})

      event =
        channel.("spring_event", "g:a", "p.Owners$Archived", %{"class" => "p.Owners$Archived"})

      # Another event whose class has the same name, in another package.
      other =
        channel.("spring_event", "g:a", "q.Owners$Archived", %{"class" => "q.Owners$Archived"})

      env =
        element("config_source", "env - HOME",
          parent: owners.parent,
          name: "HOME",
          attributes: %{"contract" => %{"technology" => "env"}}
        )

      grpc =
        element("operation", "grpc - g.v1.Greeter/SayHello",
          parent: owners.parent,
          name: "g.v1.Greeter/SayHello",
          attributes: %{
            "contract" => %{"technology" => "grpc"},
            "short_name" => "Greeter/SayHello",
            "shown_in" => "gRPC API"
          }
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [local, prod, event, other, env, grpc]

      links =
        ctx.links ++
          [
            Link.new("publishes", list.id, local.id),
            Link.new("publishes", list.id, prod.id),
            Link.new("publishes", list.id, event.id),
            Link.new("publishes", list.id, other.id),
            Link.new("requires", list.id, env.id),
            Link.new("requests", find_m.id, grpc.id),
            Link.new("listens", find_m.id, prod.id)
          ]

      node = bean_node(elements, links, {elements, links})
      [find_b, list_b] = node.behaviours
      first = Enum.min([local.id, prod.id])

      assert Enum.map(list_b.uses, &{&1.side, &1.name}) == [
               {:in, "GET /owners"},
               {:out, "HOME"},
               {:out, "Owners.Archived"},
               {:out, "Owners.Archived"},
               {:out, "orders"}
             ]

      assert Enum.map(find_b.uses, &{&1.side, &1.name, &1.element}) == [
               {:in, "orders", first},
               {:out, "Greeter/SayHello", grpc.id}
             ]

      assert Enum.find(list_b.uses, &(&1.name == "orders")).element == first
      assert ["GET /owners", "«kafka» orders"] = Enum.map(node.contracts, & &1.name)
    end

    test "show the event of each application where two have an event of one class", ctx do
      [list, find_m] = for n <- ["list()", "find()"], do: Enum.find(ctx.elements, &(&1.name == n))
      a = Enum.find(ctx.elements, &(&1.type == "artifact"))
      b = element("artifact", "b.jar", attributes: %{"group" => "g", "artifact" => "b"})

      # An event inside the process of an application: its namespace is the
      # artifact it is in.
      event = fn artifact, namespace ->
        element("channel", "spring_event #{namespace} p.Placed",
          parent: artifact.id,
          name: "Placed",
          attributes: %{
            "contract" => %{
              "technology" => "spring_event",
              "namespace" => namespace,
              "address" => "p.Placed"
            },
            "spring_event" => %{"class" => "p.Placed"}
          }
        )
      end

      [here, there] = [event.(a, a.source), event.(b, "g:b")]
      elements = (ctx.elements -- [ctx.ids.service]) ++ [b, here, there]

      # Code that both applications contain publishes the event of each;
      # one application listens on its own.
      links =
        ctx.links ++
          [
            Link.new("publishes", list.id, here.id),
            Link.new("publishes", list.id, there.id),
            Link.new("listens", find_m.id, here.id)
          ]

      node =
        elements
        |> Build.build(links, {elements, links})
        |> Enum.find(&(&1.element == a.id))
        |> find("Web")
        |> find("owners")

      [find_b, list_b] = node.behaviours
      placed = for %{name: "Placed"} = use <- list_b.uses, do: use.element

      assert Enum.map(find_b.uses, &{&1.side, &1.name, &1.element}) == [{:in, "Placed", here.id}]
      assert Enum.sort(placed) == Enum.sort([here.id, there.id])
    end

    test "reach the event of the own application through code that two applications contain",
         ctx do
      list = Enum.find(ctx.elements, &(&1.name == "list()"))
      a = Enum.find(ctx.elements, &(&1.type == "artifact"))

      # Another application, and a library that both contain: it is in the
      # map once and publishes the event of each.
      b = Element.new("artifact", "other", "b.jar")
      s = Element.new("artifact", "shared", "s.jar")
      q = Element.new("namespace", "shared", "q", parent: s.id, layers: ["java"])

      outbox =
        Element.new("unit", "shared", "q.Outbox",
          parent: q.id,
          name: "Outbox",
          layers: ["java"],
          attributes: %{"kind" => "class"}
        )

      emit =
        Element.new("function", "shared", "q.Outbox#emit()",
          parent: outbox.id,
          name: "emit()",
          attributes: %{"access" => ["public"], "parameters" => [], "returns" => "void"}
        )

      event = fn artifact, namespace ->
        Element.new("channel", artifact.source, "spring_event #{namespace} q.Placed",
          parent: artifact.id,
          name: "Placed",
          attributes: %{
            "contract" => %{
              "technology" => "spring_event",
              "namespace" => namespace,
              "address" => "q.Placed"
            },
            "spring_event" => %{"class" => "q.Placed"}
          }
        )
      end

      # An event inside the process of an application: its namespace is the
      # artifact it is in.
      [here, there] = [event.(a, a.source), event.(b, b.source)]
      elements = (ctx.elements -- [ctx.ids.service]) ++ [b, s, q, outbox, emit, here, there]

      links =
        ctx.links ++
          [
            Link.new("calls", list.id, emit.id),
            Link.new("publishes", emit.id, here.id),
            Link.new("publishes", emit.id, there.id)
          ]

      node =
        elements
        |> Build.build(links, {elements, links})
        |> Enum.find(&(&1.element == a.id))
        |> find("Web")
        |> find("owners")

      [_find_b, list_b] = node.behaviours

      assert for(%{name: "Placed"} = use <- list_b.uses, do: {use.element, use.deep}) ==
               [{here.id, true}]
    end

    test "show a gRPC method in several namespaces once, other operations of one name apart",
         ctx do
      %{owners: owners} = ctx.ids
      find_m = Enum.find(ctx.elements, &(&1.name == "find()"))

      operation = fn technology, namespace, address, more ->
        contract = %{"technology" => technology, "namespace" => namespace, "address" => address}

        element("operation", "#{technology} #{namespace} #{address}",
          parent: owners.parent,
          name: more["short_name"] || address,
          attributes: Map.put(more, "contract", contract)
        )
      end

      # As analyzers name them: without the package of the service.
      short = %{"short_name" => "Pricing/GetQuote"}
      shop = operation.("grpc", "shop", "g.v1.Pricing/GetQuote", short)
      staging = operation.("grpc", "shop-staging", "g.v1.Pricing/GetQuote", short)
      other = operation.("grpc", "shop", "h.v1.Pricing/GetQuote", short)
      health_a = operation.("http", "a", "GET /health", %{})
      health_b = operation.("http", "b", "GET /health", %{})
      ops = [shop, staging, other, health_a, health_b]
      elements = (ctx.elements -- [ctx.ids.service]) ++ ops
      links = ctx.links ++ for(op <- ops, do: Link.new("requests", find_m.id, op.id))

      node = bean_node(elements, links, {elements, links})
      [find_b, _list_b] = node.behaviours

      assert Enum.map(find_b.uses, &{&1.name, &1.element}) ==
               Enum.sort([
                 {"GET /health", health_a.id},
                 {"GET /health", health_b.id},
                 {"Pricing/GetQuote", Enum.min([shop.id, staging.id])},
                 {"Pricing/GetQuote", other.id}
               ])
    end

    test "leave out of Other what a behaviour already uses", ctx do
      find_m = Enum.find(ctx.elements, &(&1.name == "find()"))

      op =
        element("operation", "grpc - shop.v1.Orders/Place",
          parent: ctx.ids.bean.parent,
          name: "shop.v1.Orders/Place",
          attributes: %{
            "contract" => %{"technology" => "grpc"},
            "short_name" => "Orders/Place",
            "shown_in" => "gRPC API"
          }
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [op]
      links = [Link.new("requests", find_m.id, op.id) | ctx.links]

      [root] = Build.build(elements, links, {elements, links})

      refute Enum.any?(root.children, &(&1.name == "Other"))

      assert [%{name: "Orders/Place"}] =
               bean_node(elements, links, {elements, links}).behaviours
               |> Enum.find(&(&1.name == "find"))
               |> Map.get(:uses)
    end

    test "leave a method that another element represents to that one", ctx do
      find_m = Enum.find(ctx.elements, &(&1.name == "find()"))

      channel =
        element("component", "spring channel find",
          parent: ctx.ids.owners.parent,
          name: "find",
          layers: ["setup"],
          attributes: %{"setup" => %{"kind" => "channel"}}
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [channel]
      links = ctx.links ++ [Link.new("represents", channel.id, find_m.id)]

      node = bean_node(elements, links, {elements, links})

      assert names(node.behaviours) == ["list"]
      assert names(node.operations) == []
    end

    test "offer a gRPC method in several namespaces once", ctx do
      list = Enum.find(ctx.elements, &(&1.name == "list()"))

      ops =
        for namespace <- ["shop", "shop-eu", "shop-us"] do
          element("operation", "grpc #{namespace} g.v1.Pricing/GetQuote",
            parent: ctx.ids.owners.parent,
            name: "g.v1.Pricing/GetQuote",
            attributes: %{
              "contract" => %{"technology" => "grpc", "namespace" => namespace},
              "short_name" => "Pricing/GetQuote",
              "shown_in" => "gRPC API"
            }
          )
        end

      elements = (ctx.elements -- [ctx.ids.service]) ++ ops
      links = ctx.links ++ for(op <- ops, do: Link.new("exposes", list.id, op.id))

      node = bean_node(elements, links, {elements, links})

      assert [_, %{name: "Pricing/GetQuote", element: first}] = node.contracts
      assert first == ops |> Enum.map(& &1.id) |> Enum.min()
    end

    test "name a file trigger they handle by its folder and patterns, and draw a folder as one",
         ctx do
      [find_m] = for n <- ["find()"], do: Enum.find(ctx.elements, &(&1.name == n))

      arrive =
        element("trigger", "file - /in/",
          parent: ctx.ids.owners.parent,
          name: "/in/",
          attributes: %{
            "contract" => %{"concept" => "trigger", "technology" => "file", "address" => "/in/"},
            "file" => %{"path" => "/in/", "patterns" => ["*.csv"]}
          }
        )

      out =
        element("dataset", "file - /out/",
          parent: ctx.ids.owners.parent,
          name: "/out/",
          attributes: %{
            "contract" => %{"concept" => "data", "technology" => "file", "address" => "/out/"},
            "file" => %{"path" => "/out/"}
          }
        )

      elements = (ctx.elements -- [ctx.ids.service]) ++ [arrive, out]

      links =
        ctx.links ++
          [Link.new("handles", find_m.id, arrive.id), Link.new("writes", find_m.id, out.id)]

      node = bean_node(elements, links, {elements, links})

      assert "«file» /in/ *.csv" in Enum.map(node.contracts, & &1.name)
      uses = Enum.flat_map(node.behaviours, & &1.uses)
      assert %{shape: "folder"} = Enum.find(uses, &(&1.element == out.id))
    end

    test "a gRPC service that represents a bean is in the frame gRPC, with the bean's contracts",
         ctx do
      %{endpoint: endpoint} = ctx.ids
      bean = ctx.ids.bean

      service =
        element("component", "grpc p.Owners",
          parent: bean.parent,
          name: "Owners",
          layers: ["grpc"],
          attributes: %{"stereotypes" => ["grpc_service"], "shown_in" => "gRPC"}
        )

      elements = ctx.elements ++ [service]
      links = [Link.new("represents", service.id, bean.id) | ctx.links]

      [root] = Build.build(elements, links, {elements, links})
      node = find(root, "gRPC") |> find("Owners")

      assert node.element == service.id
      assert Enum.any?(node.contracts, &(&1.element == endpoint.id))

      assert Enum.count(all_nodes_of(root), &(&1.element == service.id)) == 1
    end

    test "served operations get an interface per technology", ctx do
      artifact = ctx.ids.bean.parent

      grpc_op =
        element("operation", "grpc - g.Greeter/SayHello",
          parent: artifact,
          name: "g.Greeter/SayHello",
          attributes: %{
            "contract" => %{"technology" => "grpc", "address" => "g.Greeter/SayHello"},
            "short_name" => "Greeter/SayHello",
            "shown_in" => "gRPC API"
          }
        )

      list = Enum.find(ctx.elements, &(&1.key == ctx.ids.owners.key <> "#list()"))
      elements = ctx.elements ++ [grpc_op]
      links = [Link.new("exposes", list.id, grpc_op.id) | ctx.links]

      [root] = Build.build(elements, links)
      names = for c <- root.children, c.kind == :interface, c.port == :provided, do: c.name
      assert names == ["HTTP API", "gRPC API"]

      grpc_api = Enum.find(root.children, &(&1.name == "gRPC API"))
      assert [%{name: "Greeter/SayHello"}] = grpc_api.operations
      refute Enum.any?(find(root, "HTTP API").operations, &(&1.element == grpc_op.id))
    end

    test "two served gRPC methods of one name show the packages of their services", ctx do
      list = Enum.find(ctx.elements, &(&1.key == ctx.ids.owners.key <> "#list()"))

      ops =
        for address <- ["g.v1.Greeter/SayHello", "g.v2.Greeter/SayHello", "g.v2.Greeter/Wave"] do
          element("operation", "grpc - " <> address,
            parent: ctx.ids.bean.parent,
            name: address |> String.split(".") |> List.last(),
            attributes: %{
              "contract" => %{"technology" => "grpc", "address" => address},
              "short_name" => address |> String.split(".") |> List.last(),
              "shown_in" => "gRPC API"
            }
          )
        end

      links = for(op <- ops, do: Link.new("exposes", list.id, op.id)) ++ ctx.links
      [root] = Build.build(ctx.elements ++ ops, links)

      assert Enum.map(find(root, "gRPC API").operations, & &1.name) ==
               ["g.v1.Greeter/SayHello", "g.v2.Greeter/SayHello", "Greeter/Wave"]
    end

    test "the commands of a command line are the interface CLI, by their words", ctx do
      artifact = ctx.ids.bean.parent
      list = Enum.find(ctx.elements, &(&1.key == ctx.ids.owners.key <> "#list()"))

      commands =
        for words <- [["query", "entries"], ["build"]] do
          address = Enum.join(["app" | words], " ")

          element("operation", "cli app " <> address,
            parent: artifact,
            name: address,
            attributes: %{
              "contract" => %{"technology" => "cli", "address" => address},
              "cli" => %{"program" => "app", "command" => words, "options" => []},
              "shown_in" => "CLI"
            }
          )
        end

      elements = ctx.elements ++ commands
      links = ctx.links ++ for(c <- commands, do: Link.new("exposes", list.id, c.id))

      [root] = Build.build(elements, links)
      names = for c <- root.children, c.kind == :interface, c.port == :provided, do: c.name
      assert names == ["HTTP API", "CLI"]

      cli = Enum.find(root.children, &(&1.name == "CLI"))
      assert Enum.map(cli.operations, & &1.name) == ["build", "query entries"]
    end

    test "a gRPC method in several namespaces is one entry of the interface, with one port",
         ctx do
      artifact = ctx.ids.bean.parent
      list = Enum.find(ctx.elements, &(&1.key == ctx.ids.owners.key <> "#list()"))

      ops =
        for namespace <- ["shop", "shop-eu"] do
          element("operation", "grpc #{namespace} g.Greeter/SayHello",
            parent: artifact,
            name: "g.Greeter/SayHello",
            attributes: %{
              "contract" => %{"technology" => "grpc", "namespace" => namespace},
              "short_name" => "Greeter/SayHello",
              "shown_in" => "gRPC API"
            }
          )
        end

      reply =
        element("data_type", "grpc g.Reply",
          parent: artifact,
          name: "Reply",
          layers: ["grpc"],
          attributes: %{
            "shown_in" => "gRPC messages",
            "grpc" => %{"kind" => "message", "name" => "g.Reply"}
          }
        )

      elements = ctx.elements ++ ops ++ [reply]

      links =
        ctx.links ++
          for op <- ops,
              l <- [
                Link.new("exposes", list.id, op.id),
                Link.new("carries", op.id, reply.id, %{"role" => "response"})
              ],
              do: l

      [root] = Build.build(elements, links, {elements, links})
      apis = for c <- root.children, c.name == "gRPC API", do: c

      assert [%{operations: [%{name: "Greeter/SayHello", element: first}]}] = apis
      assert first == ops |> Enum.map(& &1.id) |> Enum.min()
    end

    test "generated code lists the classes it stands for, without behaviours", ctx do
      %{bean: bean, row: row} = ctx.ids

      root_setup =
        element("component", "setup", parent: bean.parent, name: "Setup", layers: ["setup"])

      grpc =
        element("component", "setup grpc", parent: root_setup.id, name: "gRPC", layers: ["setup"])

      generated =
        element("component", "x descriptors",
          parent: grpc.id,
          name: "gRPC generated code",
          layers: ["setup"],
          attributes: %{"setup" => %{"kind" => "descriptors"}}
        )

      elements = ctx.elements ++ [root_setup, grpc, generated]
      links = [Link.new("represents", generated.id, row.id) | ctx.links]

      [root] = Build.build(elements, links, {elements, links})
      [node] = (find(root, "Setup") |> find("gRPC")).children

      assert node.element == generated.id
      assert node.stereotypes == ["descriptors"]
      assert names(node.attributes) == ["Row"]
      assert node.behaviours == []
    end

    test "the setup of each technology is a frame in Setup with what it builds", ctx do
      artifact = ctx.ids.bean.parent
      list = Enum.find(ctx.elements, &(&1.key == ctx.ids.owners.key <> "#list()"))

      root_setup =
        element("component", "setup", parent: artifact, name: "Setup", layers: ["setup"])

      grpc =
        element("component", "setup grpc", parent: root_setup.id, name: "gRPC", layers: ["setup"])

      channel =
        element("component", "x channel orders",
          parent: grpc.id,
          name: "orders",
          layers: ["setup"],
          attributes: %{
            "setup" => %{"kind" => "channel", "name" => "orders", "target" => "dns:///orders:443"}
          }
        )

      elements = ctx.elements ++ [root_setup, grpc, channel]
      links = [Link.new("represents", channel.id, list.id) | ctx.links]

      [root] = Build.build(elements, links, {elements, links})
      frame = find(root, "Setup") |> find("gRPC")

      assert frame.element == grpc.id
      assert [node] = frame.children
      assert node.element == channel.id
      assert node.stereotypes == ["channel"]

      assert Enum.map(node.attributes, & &1.name) |> Enum.take(2) == [
               "name orders",
               "target dns:///orders:443"
             ]

      refute Enum.any?(all_nodes_of(root), &(&1.element == root_setup.id))
    end

    test "an interceptor in the setup draws an intercept edge to what it intercepts", ctx do
      artifact = ctx.ids.bean.parent
      service = Enum.find(ctx.elements, &(&1.key == "OwnerService"))

      root_setup =
        element("component", "setup", parent: artifact, name: "Setup", layers: ["setup"])

      grpc =
        element("component", "setup grpc", parent: root_setup.id, name: "gRPC", layers: ["setup"])

      interceptor =
        element("component", "x interceptor p.Audit",
          parent: grpc.id,
          name: "Audit",
          layers: ["setup"],
          attributes: %{"setup" => %{"kind" => "interceptor", "side" => "server"}}
        )

      elements = ctx.elements ++ [root_setup, grpc, interceptor]

      links = [
        Link.new("intercepts", interceptor.id, service.id, %{"global" => true, "order" => 1})
        | ctx.links
      ]

      [root] = Build.build(elements, links, {elements, links})
      node = find(root, "Setup") |> find("gRPC") |> find("Audit")
      assert node.stereotypes == ["interceptor"]
      assert Enum.map(node.attributes, & &1.name) == ["side server"]

      assert [%Edge{labels: ["intercept"], kind: :dependency}] =
               for(e <- edges([root]), e.labels == ["intercept"], do: e)
    end

    test "show only their name without the full map", ctx do
      node = bean_node(ctx.elements, ctx.links, nil)
      assert node.contracts == [] and node.operations == [] and not node.representer
    end
  end

  defp all_nodes_of(node), do: all_nodes([node])

  test "data types are classes in a package per technology, with fields or values" do
    a = element("artifact", "a.jar")

    request =
      element("data_type", "grpc p.Request",
        parent: a.id,
        name: "Request",
        layers: ["grpc"],
        attributes: %{
          "shown_in" => "gRPC messages",
          "grpc" => %{
            "kind" => "message",
            "name" => "p.Request",
            "fields" => [
              %{"name" => "id", "number" => 1, "type" => "string", "label" => "optional"},
              %{"name" => "tags", "number" => 2, "type" => "string", "label" => "repeated"},
              %{
                "name" => "counts",
                "number" => 3,
                "type" => "int32",
                "label" => "map",
                "key_type" => "string"
              },
              %{"name" => "status", "number" => 4, "type" => "p.Status"},
              %{
                "name" => "by",
                "number" => 5,
                "type" => "p.Status",
                "label" => "map",
                "key_type" => "string"
              },
              %{"name" => "at", "number" => 6, "type" => "google.protobuf.Timestamp"}
            ]
          }
        }
      )

    status =
      element("data_type", "grpc p.Status",
        parent: a.id,
        name: "Status",
        layers: ["grpc"],
        attributes: %{
          "shown_in" => "gRPC messages",
          "grpc" => %{"kind" => "enum", "values" => [%{"name" => "OPEN", "number" => 0}]}
        }
      )

    [root] = Build.build([a, request, status], [])
    messages = find(root, "gRPC messages")
    assert names(messages.children) == ["Request", "Status"]
    assert messages.packed

    [req, st] = messages.children
    assert req.stereotypes == ["message"] and st.stereotypes == ["enum"]

    assert for(m <- req.attributes, do: {m.name, m.type, m.properties}) == [
             {"id", "string", ["= 1"]},
             {"tags", "repeated string", ["= 2"]},
             {"counts", "map<string, int32>", ["= 3"]},
             {"status", "Status", ["= 4"]},
             {"by", "map<string, Status>", ["= 5"]},
             {"at", "google.protobuf.Timestamp", ["= 6"]}
           ]

    assert [%{name: "OPEN", properties: ["= 0"]}] = st.attributes
  end

  test "an operation the artifact only requests is in Other by its short name" do
    a = element("artifact", "a.jar")

    op =
      element("operation", "grpc - shop.v1.Orders/Place",
        parent: a.id,
        name: "shop.v1.Orders/Place",
        attributes: %{
          "contract" => %{"technology" => "grpc"},
          "short_name" => "Orders/Place",
          "shown_in" => "gRPC API"
        }
      )

    [root] = Build.build([a, op], [])
    assert names(find(root, "Other").children) == ["Orders/Place"]
  end

  test "a field type keeps its full name if two types share its short name" do
    a = element("artifact", "a.jar")

    type = fn full, fields ->
      element("data_type", "grpc " <> full,
        parent: a.id,
        name: full |> String.split(".") |> List.last(),
        layers: ["grpc"],
        attributes: %{
          "shown_in" => "gRPC messages",
          "grpc" => %{"kind" => "message", "fields" => fields}
        }
      )
    end

    holder =
      type.("p.Holder", [
        %{"name" => "a", "type" => "a.v1.Status"},
        %{"name" => "b", "type" => "b.v1.Status"},
        %{"name" => "c", "type" => "p.Line"}
      ])

    elements = [
      a,
      holder,
      type.("a.v1.Status", []),
      type.("b.v1.Status", []),
      type.("p.Line", [])
    ]

    [root] = Build.build(elements, [])
    held = root |> find("gRPC messages") |> find("Holder")

    assert Enum.map(held.attributes, & &1.type) == ["a.v1.Status", "b.v1.Status", "Line"]
  end

  test "the data types of JSON schemas are a package of their own" do
    a = element("artifact", "a.jar")

    order =
      element("data_type", "json_schema https://example.com/o.json",
        parent: a.id,
        name: "Order",
        layers: ["json_schema"],
        attributes: %{
          "json_schema" => %{
            "kind" => "object",
            "fields" => [
              %{"name" => "lines", "type" => "line", "label" => "repeated", "ref" => "x"}
            ]
          },
          "shown_in" => "JSON schemas"
        }
      )

    lib = element("library", "path:lib/shop-1.0", parent: a.id, name: "shop 1.0")
    shipped = %{order | id: "shipped", parent: lib.id}

    [root] = Build.build([a, order, lib, shipped], [])
    [box] = find(root, "JSON schemas").children
    assert box.stereotypes == ["object"]
    assert [%{name: "lines", type: "repeated line"}] = box.attributes

    library = root |> find("Libraries") |> find("shop 1.0")
    assert [%{element: "shipped"}] = find(library, "JSON schemas").children
  end

  test "a library shows its resource files below the folder that all of them share" do
    a = element("artifact", "release")
    lib = element("library", "path:lib/web-1.0", parent: a.id, name: "web 1.0")

    files =
      for path <- ["priv/app/index.html", "priv/app/js/map.js", "priv/banner.txt"] do
        element("resource_file", "web/" <> path, parent: lib.id, name: path)
      end

    [root] = Build.build([a, lib | files], [])
    resources = root |> find("Libraries") |> find("web 1.0") |> find("Resources")
    assert names(resources.children) == ["app", "banner.txt"]
    app = find(resources, "app")
    assert names(app.children) == ["js", "index.html"]
    assert [%{stereotypes: ["file"], element: element}] = find(app, "js").children
    assert element == Enum.at(files, 1).id

    # Without a folder that all share, the names are the paths.
    one = element("resource_file", "web/x.txt", parent: lib.id, name: "x.txt")
    [root] = Build.build([a, lib, one | files], [])
    resources = root |> find("Libraries") |> find("web 1.0") |> find("Resources")
    assert names(resources.children) == ["priv", "x.txt"]
  end

  test "a library shows what no group of it shows, such as a screen, in Other" do
    a = element("artifact", "release")
    lib = element("library", "path:lib/web-1.0", parent: a.id, name: "web 1.0")
    screen = element("screen", "web/priv/app/index.html", parent: lib.id, name: "Map")

    [root] = Build.build([a, lib, screen], [])
    other = root |> find("Libraries") |> find("web 1.0") |> find("Other")
    assert [%Node{element: id, name: "Map"}] = other.children
    assert id == screen.id

    # A library with nothing else has no Other.
    [root] = Build.build([a, lib], [])
    assert (root |> find("Libraries") |> find("web 1.0")).children == []
  end

  test "data types are packed by the file that defines them, then by name" do
    a = element("artifact", "a.jar")

    types =
      for {name, file} <- [
            {"Zone", "a.proto"},
            {"Order.Line", "b.proto"},
            {"Order", "b.proto"},
            {"Audit", "c.proto"},
            {"Loose", nil}
          ] do
        grpc = if file, do: %{"kind" => "message", "file" => file}, else: %{"kind" => "message"}

        element("data_type", "grpc p." <> name,
          parent: a.id,
          name: name,
          layers: ["grpc"],
          attributes: %{"shown_in" => "gRPC messages", "grpc" => grpc}
        )
      end

    [root] = Build.build([a | types], [])
    messages = find(root, "gRPC messages")
    assert messages.packed
    assert names(messages.children) == ["Loose", "Zone", "Order", "Order.Line", "Audit"]
  end

  test "names types simply" do
    assert Build.simple_type("int[][]") == "int[][]"
    assert Build.simple_type("Plain") == "Plain"
    assert Build.simple_type(nil) == nil

    assert Build.simple_type("com.x.Outer<T>$Inner<java.util.List<?>>") ==
             "Outer<T>.Inner<List<?>>"

    assert Build.simple_type("java.util.Map$Entry<K, V>[]") == "Map.Entry<K, V>[]"
    assert Build.simple_type("com.x.Order$") == "Order$"
  end

  test "shows the generic types of fields, parameters and results" do
    artifact = element("artifact", "a.jar")
    package = element("namespace", "p", parent: artifact.id)

    shelf =
      class(package, "Shelf",
        attributes: %{
          "fields" => [
            %{
              "name" => "pets",
              "type" => "java.util.List",
              "generic_type" => "java.util.List<p.Pet>"
            },
            %{"name" => "size", "type" => "int"}
          ]
        }
      )

    find =
      method(shelf, "find",
        attributes: %{
          "parameters" => ["java.util.Set", "long"],
          "generic_parameters" => ["java.util.Set<K>", "long"],
          "returns" => "java.util.Optional",
          "generic_returns" => "java.util.Optional<p.Pet>"
        }
      )

    # Generic parameters that do not line up with the erased ones are
    # left out.
    odd =
      method(shelf, "odd",
        attributes: %{"parameters" => ["java.lang.String", "int"], "generic_parameters" => ["T"]}
      )

    roots = Build.build([artifact, package, shelf, find, odd], [])
    node = Enum.find(all_nodes(roots), &(&1.name == "Shelf"))

    assert Enum.map(node.attributes, &{&1.name, &1.type}) == [
             {"pets", "List<Pet>"},
             {"size", "int"}
           ]

    assert Enum.map(node.operations, &{&1.name, &1.parameters, &1.type}) == [
             {"find", ["Set<K>", "long"], "Optional<Pet>"},
             {"odd", ["String", "int"], nil}
           ]
  end

  property "does not depend on the order of elements and links" do
    {elements, links} = sample_app()
    expected = Build.build(elements, links)

    check all(
            shuffled_elements <- shuffled(elements),
            shuffled_links <- shuffled(links),
            max_runs: 25
          ) do
      assert Build.build(shuffled_elements, shuffled_links) == expected
    end
  end

  defp shuffled(list) do
    list
    |> Enum.map(fn _ -> StreamData.integer() end)
    |> StreamData.fixed_list()
    |> StreamData.map(&sort_by_keys(list, &1))
  end

  defp sort_by_keys(list, keys),
    do: list |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
end
