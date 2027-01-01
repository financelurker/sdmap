# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.BrowserFixturesTest do
  @moduledoc """
  Writes the web maps that the browser tests (`test/browser/`) open:

    * `sample-app`: the sample app of the JAR plugin, as the JAR and Spring
      analyzers see it
    * `hostile`: random maps with names full of characters that mean
      something to HTML, SVG and JavaScript
    * `large`: 20,000 classes in 400 packages, to check that the page loads
      only what it shows
    * `behaviours`: Spring beans with many behaviours (a grid of them) and
      a long flow, with calls of other beans, of the bean's own
      behaviours and helpers, and of getters and setters
    * `long-names`: a bean and a repository with long names, whose method
      has long parameter types, to check that no name is cut
    * `similar`: data classes that a `maps` link and estimates of the
      `similarity` inferencer join, with a family, for the panel's "same
      data" sections
    * `pipelines`: the pipeline app of the JAR plugin, with a Java stream,
      a Reactor Mono and Flux and callbacks, as the JAR and Spring
      analyzers see it
    * `contracts`: a shop whose event hub listens on 24 Kafka topics in
      one method, with tables, topics it publishes to and configuration,
      for the contracts beside a bean, a bus of many triggers and the cards
      of a component's interfaces
    * `graph`: nodes and relationships of a graph database, with the classes
      that map to them, for their data model
    * `otp-release`: the sample release of the BEAM plugin, an Elixir and
      an Erlang application whose code is inside their libraries
    * `plain-java`: the sample app as the JAR analyzer alone sees it, with
      no beans: the activities of its methods open from their classes. Its
      artifact is a module of a Maven project

    * `creations`: a bean that creates an object with a builder from getters,
      another bean's call, a helper whose result feeds two attributes and
      a ternary, as the data flow of the JAR analyzer names it

    * `aspects`: the sample app with cross-cutting behaviour: a security
      check and an audit filter on the owner pages, transactions on the
      owner service, a cache on the repository's lookup and a gRPC call
      of the owner page through a channel with a client interceptor, and
      an aspect with calls of its own round two methods of the repository

    * `across-shop`, `across-stock-a`, `across-stock-b`, `across-ship`:
      maps of one system whose flows go on into each other. The shop's
      checkout asks the stock over HTTP, which both stock maps serve, and
      tells that an order is paid by a message, which the shipping map
      and the second stock map hear. Beside the shop's web map lies the
      file that `sdmap` writes for it, built here from the contracts of
      the four maps

  Run with `SDMAP_BROWSER_FIXTURES=<dir> mix test --only browser_fixtures`.
  """

  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link}

  @moduletag :browser_fixtures

  @goldens [
    Path.expand("../../jar/test/golden/sample-app.jsonl", __DIR__),
    Path.expand("../../spring/test/golden/sample-app.jsonl", __DIR__)
  ]

  @pipeline_goldens [
    Path.expand("../../jar/test/golden/pipeline-app.jsonl", __DIR__),
    Path.expand("../../spring/test/golden/pipeline-app.jsonl", __DIR__),
    Path.expand("../../reactor/test/golden/pipeline-app.jsonl", __DIR__)
  ]

  @release_goldens [Path.expand("../../beam/test/golden/sample-release.jsonl", __DIR__)]

  @shop_goldens for(
                  p <- ~w(jar jpa flyway spring),
                  do: Path.expand("../../#{p}/test/golden/shop-app.jsonl", __DIR__)
                )

  @sources [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}]

  setup do
    case System.get_env("SDMAP_BROWSER_FIXTURES") do
      nil -> flunk("set SDMAP_BROWSER_FIXTURES to the directory to write to")
      dir -> [dir: dir]
    end
  end

  test "writes the sample app", %{dir: dir} do
    {elements, links} = sample_app()
    write(Path.join(dir, "sample-app"), "Sample app", elements, links)
  end

  test "writes the OTP release", %{dir: dir} do
    {elements, links} = sample_app(@release_goldens)
    write(Path.join(dir, "otp-release"), "OTP release", elements, links)
  end

  test "writes the sample app without beans", %{dir: dir} do
    {elements, links} = sample_app(Enum.take(@goldens, 1))

    maven = %{
      "pom" => "app/pom.xml",
      "packaging" => "jar",
      "built" => true,
      "profiles" => [
        %{
          "id" => "<b>dev</b>",
          "declared_in" => "pom.xml",
          "activation" => %{"default" => true},
          "changes" => ["build"],
          "applied" => true
        },
        %{
          "id" => "prod",
          "declared_in" => "pom.xml",
          "activation" => %{},
          "changes" => [],
          "applied" => false
        }
      ]
    }

    elements =
      Enum.map(elements, fn
        %{type: "artifact"} = e -> %{e | attributes: Map.put(e.attributes, "maven", maven)}
        e -> e
      end)

    sources =
      for {id, type} <- [{"shop", "maven"}, {"shop/app", "jar"}, {"shop/core", "maven"}],
          do: %{id: id, type: type, mode: :refreshed, snapshot: String.duplicate("0", 64)}

    write(Path.join(dir, "plain-java"), "Plain Java", elements, links, [], sources)
  end

  test "writes the pipeline app", %{dir: dir} do
    {elements, links} = sample_app(@pipeline_goldens)
    write(Path.join(dir, "pipelines"), "Pipelines", elements, links)
  end

  test "writes the sample app with cross-cutting behaviour", %{dir: dir} do
    {elements, links} = aspects_map()
    write(Path.join(dir, "aspects"), "Aspects", elements, links)
  end

  test "writes a map with hostile names", %{dir: dir} do
    {elements, links} = hostile_map()
    write(Path.join(dir, "hostile"), "<script>alert(1)</script> & \"co\"", elements, links)
  end

  test "writes a map of beans with many behaviours", %{dir: dir} do
    {elements, links} = behaviours_map()
    write(Path.join(dir, "behaviours"), "Behaviours", elements, links)
  end

  test "writes a map of a bean that prepares and sends a gRPC message", %{dir: dir} do
    {elements, links} = messages_map()
    write(Path.join(dir, "messages"), "Messages", elements, links)
  end

  test "writes a map of a bean that creates an object with a builder", %{dir: dir} do
    {elements, links} = creations_map()
    write(Path.join(dir, "creations"), "Creations", elements, links)
  end

  test "writes a map of a bean that runs code in parallel", %{dir: dir} do
    {elements, links} = parallel_map()
    write(Path.join(dir, "parallel"), "Parallel", elements, links)
  end

  test "writes a map of a bean whose code branches", %{dir: dir} do
    {elements, links} = branches_map()
    write(Path.join(dir, "branches"), "Branches", elements, links)
  end

  test "writes a map of calls of each kind that an aspect intercepts", %{dir: dir} do
    {elements, links} = frames_map()
    write(Path.join(dir, "frames"), "Frames", elements, links)
  end

  test "writes the shop app, with entities, tables and projections", %{dir: dir} do
    {elements, links} = sample_app(@shop_goldens)
    write(Path.join(dir, "shop"), "Shop", elements, links)
  end

  test "writes a map of a graph database", %{dir: dir} do
    {elements, links} = graph_map()
    write(Path.join(dir, "graph"), "Graph", elements, links)
  end

  test "writes a map of a bean with many triggers and of tables", %{dir: dir} do
    {elements, links} = contracts_map()
    write(Path.join(dir, "contracts"), "Contracts", elements, links)
  end

  test "writes a map with long names", %{dir: dir} do
    {elements, links} = long_names_map()
    write(Path.join(dir, "long-names"), "Long names", elements, links)
  end

  test "writes a map of classes of the same name", %{dir: dir} do
    {elements, links} = namesakes_map()
    write(Path.join(dir, "namesakes"), "Namesakes", elements, links)
  end

  test "writes a map of a bean that calls others through classes", %{dir: dir} do
    {elements, links} = through_map()
    write(Path.join(dir, "through"), "Through classes", elements, links)
  end

  test "writes a map of a method with many effects", %{dir: dir} do
    {elements, links} = 30 |> effects_map(15, %{}) |> heard()
    write(Path.join(dir, "effects"), "Effects", elements, links)
  end

  test "writes a map of a method of which something is not known", %{dir: dir} do
    gap = %{
      "code" => "unresolved_file_path",
      "analyzer" => "java_io",
      "line" => 7,
      "detail" => "the path is not known"
    }

    {elements, links} = effects_map(1, 1, %{"diagnostics" => [gap]})
    write(Path.join(dir, "gaps"), "Gaps", elements, links)
  end

  test "writes a map of a method whose result reaches many classes", %{dir: dir} do
    {elements, links} = many_classes_map()
    write(Path.join(dir, "many-classes"), "Many classes", elements, links)
  end

  test "writes a map of structures with the same data", %{dir: dir} do
    {elements, links, inferences} = similar_map()
    write(Path.join(dir, "similar"), "Similar", elements, links, inferences)
  end

  @tag timeout: :infinity
  test "writes maps whose flows go on into each other", %{dir: dir} do
    maps = across_maps()

    for {name, {elements, links}} <- maps,
        do: write(Path.join(dir, name), name, elements, links)

    # What `sdmap` writes beside a web map: where the other maps lie and,
    # for each contract the shop leaves by, the code that offers it there.
    offers =
      for {name, _} <- maps, into: %{} do
        {name, dir |> Path.join(name <> "/uml/across.json") |> File.read!() |> JSON.decode!()}
      end

    to =
      for {id, [n, []]} <- offers["across-shop"], into: %{} do
        {"across-shop:#{n}",
         for(
           {other, contracts} <- Enum.sort(offers),
           other != "across-shop",
           [_, list] <- [contracts[id]],
           [code, file, key, label, possible] <- list,
           do: [other, code, file, key, label, possible]
         )}
      end

    others =
      for {name, _} <- maps, name != "across-shop", into: %{}, do: {name, "../#{name}/uml/"}

    across = SdmapSpec.CanonicalJson.encode!(%{"from" => %{}, "maps" => others, "to" => to})
    File.write!(Path.join(dir, "across-shop.across.js"), "SDMAP_ACROSS(#{across});\n")

    # And beside each other map: for each contract it offers, the
    # contract of the shop that it is met from.
    {shop, _} = maps["across-shop"]
    names = Map.new(shop, &{&1.id, &1.name})

    for {other, contracts} <- offers, other != "across-shop" do
      from =
        for {id, [n, []]} <- offers["across-shop"],
            [there, [_ | _]] <- [contracts[id]],
            into: %{},
            do: {"#{other}:#{there}", [["across-shop", n, names[id], false]]}

      back =
        SdmapSpec.CanonicalJson.encode!(%{
          "from" => from,
          "maps" => %{"across-shop" => "../across-shop/uml/"},
          "to" => %{}
        })

      File.write!(Path.join(dir, other <> ".across.js"), "SDMAP_ACROSS(#{back});\n")
    end
  end

  test "writes a large map", %{dir: dir} do
    # Shared, as SDMap gives its outputs the map (`shared` in `SdmapSdk.Output.Input`).
    :persistent_term.put({__MODULE__, :large}, large(400, 50))
    on_exit(fn -> :persistent_term.erase({__MODULE__, :large}) end)
    {elements, links} = :persistent_term.get({__MODULE__, :large})
    write(Path.join(dir, "large"), "Large map", elements, links, [], @sources, true)
  end

  # The views are the defaults a core derives: augmented (all
  # abstractions), if there are any, then code.
  defp write(dir, name, elements, links, inferences \\ [], sources \\ @sources, shared \\ false) do
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    from = for %{type: "represents", from: f} <- links, into: MapSet.new(), do: f

    abstractions =
      elements
      |> Enum.filter(&MapSet.member?(from, &1.id))
      |> Enum.flat_map(& &1.layers)
      |> Enum.uniq()
      |> Enum.sort()

    input = %SdmapSdk.Output.Input{
      name: name,
      shared: shared,
      sources: sources,
      elements: Enum.sort_by(elements, & &1.id),
      links: Enum.sort_by(links, &Link.sort_key/1),
      inferences: Enum.sort_by(inferences, & &1.id),
      inferencers: if(inferences == [], do: nil, else: [%{type: "similarity", status: :ran}]),
      views:
        if(abstractions == [],
          do: [],
          else: [%{name: "augmented", layers: layers, abstractions: abstractions}]
        ) ++ [%{name: "code", layers: layers, abstractions: []}]
    }

    {:ok, files} = SdmapWebmap.render(input, %{})
    File.rm_rf!(dir)

    for {path, content} <- files do
      file = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, content)
    end

    # What `sdmap` writes beside a web map whose flows go on in no other.
    File.write!(dir <> ".across.js", ~s|SDMAP_ACROSS({"from":{},"maps":{},"to":{}});\n|)
  end

  # The golden files of the plugins, with their enrichments applied
  # as the core does.
  defp sample_app(goldens \\ @goldens), do: SdmapWebmap.Goldens.map(goldens)

  @nasty [
    "<script>alert(1)</script>",
    "\"><img src=x onerror=alert(1)>",
    "</text><foreignObject>",
    "a\nb\tc",
    "&amp;&lt;",
    "${x}`y`",
    "javascript:alert(1)",
    "表表表表表表表表表表表表表表表表表表表表表表表表表表表表表表",
    "😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀",
    String.duplicate("VeryLongName", 20)
  ]

  # The hostile elements, and a method with a hostile name in each class:
  # each calls the next, the last calls the first, and the first serves the
  # first endpoint, so that its sequence shows every name. The last method
  # serves the other endpoints, so that all are in the API.
  defp hostile_map do
    elements = hostile_elements()
    classes = for e <- elements, e.type == "unit", do: e
    endpoint = Enum.find(elements, &(&1.type == "operation" and &1.key == "http - GET /0"))

    methods =
      for {c, i} <- Enum.with_index(classes) do
        Element.new("function", "app", "p.C#{i}#m()", name: Enum.at(@nasty, i), parent: c.id)
      end

    calls =
      for {m, i} <- Enum.with_index(methods) do
        Link.new("calls", m.id, Enum.at(methods, rem(i + 1, length(methods))).id, %{"order" => 0})
      end

    others =
      for e <- elements,
          e.type == "operation",
          e.id != endpoint.id,
          do: Link.new("exposes", List.last(methods).id, e.id)

    {elements ++ methods, [Link.new("exposes", hd(methods).id, endpoint.id) | calls ++ others]}
  end

  defp hostile_elements do
    artifact = Element.new("artifact", "app", "artifact", name: Enum.at(@nasty, 0))
    package = Element.new("namespace", "app", "p", name: Enum.at(@nasty, 1), parent: artifact.id)

    classes =
      for {text, i} <- Enum.with_index(@nasty) do
        Element.new("unit", "app", "p.C#{i}",
          name: text,
          parent: package.id,
          layers: [text],
          attributes: %{
            "kind" => "class",
            "access" => ["public"],
            "fields" => [%{"name" => text, "type" => text, "access" => ["private"]}],
            "x" => %{"stereotypes" => [text]}
          }
        )
      end

    others =
      for {text, i} <- Enum.with_index(@nasty) do
        [
          Element.new("operation", "app", "http - GET /#{i}",
            name: text,
            parent: artifact.id,
            attributes: http("/#{i}")
          ),
          Element.new("config_property", "app", "#{i}.#{text}", parent: artifact.id),
          Element.new("resource_file", "app", "static/#{i}/#{text}", parent: artifact.id)
        ]
      end

    [artifact, package | classes] ++ List.flatten(others)
  end

  # A clinic service bean with 23 public operations, one of which,
  # importOwners(), makes 70 calls: of repositories (beans), of its own
  # operations, of a private helper, and of getters and setters of a
  # settings bean and of a class that is no bean. A controller bean serves
  # an endpoint by calling importOwners().
  defp behaviours_map do
    artifact = Element.new("artifact", "app", "artifact", name: "clinic 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])
    clinic = fixture_class(package, "ClinicService", [])
    owners = fixture_class(package, "OwnerRepository", [])
    pets = fixture_class(package, "PetRepository", [])
    settings = fixture_class(package, "ClinicSettings", ["pageSize", "defaultCity"])
    owner = fixture_class(package, "Owner", ["name", "city"])
    controller = fixture_class(package, "ImportController", [])

    beans_of =
      for {c, stereotype} <- [
            {clinic, "service"},
            {owners, "repository"},
            {pets, "repository"},
            {settings, "configuration_properties"},
            {controller, "controller"}
          ],
          do: {fixture_bean(artifact, c, stereotype), c}

    # Audit is no bean: operation02() calls its log(), which sends to the
    # Kafka topic audit through send(). The effect is further in.
    audit_class = fixture_class(package, "Audit", [])

    audit_log =
      fixture_method(audit_class, "log()", "public", %{
        "control_flow" => flow([call_node("com.clinic.Audit#send()", 51)])
      })

    audit_send = fixture_method(audit_class, "send()", "public")

    topic =
      Element.new("channel", "app", "kafka - audit",
        name: "audit",
        parent: artifact.id,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("message", "kafka", nil, "audit")
        }
      )

    ops =
      for i <- 1..22 do
        name = "operation#{String.pad_leading("#{i}", 2, "0")}()"

        fixture_method(clinic, name, "public", operation_extra(i, owners))
      end

    import =
      fixture_method(clinic, "importOwners()", "public", %{
        "parameters" => ["java.util.List", "boolean"],
        "returns" => "int",
        "control_flow" => import_flow()
      })

    helper = fixture_method(clinic, "check()", "private", %{"control_flow" => check_flow()})

    lambda =
      fixture_method(clinic, "lambda$check$0()", "private", %{
        "access" => ["private", "synthetic"],
        "control_flow" => lambda_flow()
      })

    owner_methods =
      for i <- 1..30 do
        extra = if i == 1, do: %{"control_flow" => query_flow()}, else: %{}
        fixture_method(owners, "query#{i}()", "public", extra)
      end

    pet_methods = for i <- 1..5, do: fixture_method(pets, "save#{i}()", "public")
    accessors = fixture_accessors(settings, ["pageSize", "defaultCity"])
    owner_accessors = fixture_accessors(owner, ["name", "city"])

    handler =
      fixture_method(controller, "importAll()", "public", %{"control_flow" => handler_flow()})

    # importAll() notifies through the interface Notifier, which the beans
    # MailNotifier and LogNotifier implement, and audits through Auditor,
    # which nothing in the map implements: dispatched calls.
    notifier = fixture_interface(package, "Notifier")
    auditor = fixture_interface(package, "Auditor")
    # Listener extends a library interface, which declares the accept()
    # that importAll() calls: the map does not hold that method.
    listener = fixture_interface(package, "Listener")
    mail = fixture_class(package, "MailNotifier", [])
    log = fixture_class(package, "LogNotifier", [])
    notifier_beans = for c <- [mail, log], do: {fixture_bean(artifact, c, "component"), c}
    notify = fixture_abstract_method(notifier, "notify()")
    audit = fixture_abstract_method(auditor, "audit()")
    mail_notify = fixture_method(mail, "notify()", "public")
    log_notify = fixture_method(log, "notify()", "public")
    # importAll() first checks its input in validate(), a helper of the
    # controller, and hands it to Listener.accept(), which the map does not
    # hold: one internal step that opens, though one of its calls ends the
    # map.
    validate =
      fixture_method(controller, "validate()", "private", %{
        "control_flow" => flow([call_node("java.util.List#clear()V", 62)])
      })

    # A lambda in ImportController implements Notifier.notify() too.
    notify_lambda =
      fixture_method(controller, "lambda$importAll$0()", "private", %{
        "access" => ["private", "static", "synthetic"],
        "control_flow" => flow([call_node("java.util.List#clear()V", 60)])
      })

    endpoint =
      Element.new("operation", "app", "http - POST /import",
        name: "POST /import",
        parent: artifact.id,
        attributes: http("/import")
      )

    # query2() reads the table owners: the application leaves itself there.
    table =
      Element.new("dataset", "app", "sql - owners",
        name: "owners",
        parent: artifact.id,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("data", "sql", nil, "owners"),
          "shape" => "table"
        }
      )

    # It also joins the owners' visits, which counts as a join of the
    # owners rather than an effect of its own.
    visits =
      Element.new("dataset", "app", "sql - visits",
        name: "visits",
        parent: artifact.id,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("data", "sql", nil, "visits"),
          "shape" => "table"
        }
      )

    targets = import_targets(helper, ops, accessors ++ owner_accessors, owner_methods)

    links =
      fixture_calls(import, targets) ++
        fixture_calls(helper, [hd(pet_methods), hd(owner_accessors)]) ++
        Enum.flat_map(ops, &fixture_calls(&1, [hd(owner_methods), Enum.at(pet_methods, 1)])) ++
        fixture_calls(handler, [import]) ++
        fixture_calls(Enum.at(ops, 1), [audit_log]) ++
        fixture_calls(audit_log, [audit_send]) ++
        [
          Link.new("calls", handler.id, notify.id, %{"order" => 1, "dispatch" => true}),
          Link.new("calls", handler.id, audit.id, %{"order" => 2, "dispatch" => true}),
          Link.new("calls", handler.id, validate.id, %{"order" => 3}),
          Link.new("implements", mail_notify.id, notify.id),
          Link.new("implements", log_notify.id, notify.id),
          Link.new("implements", notify_lambda.id, notify.id, %{"lambda" => true})
        ] ++
        [
          Link.new("publishes", audit_send.id, topic.id),
          Link.new("exposes", handler.id, endpoint.id),
          Link.new("reads", Enum.at(owner_methods, 1).id, table.id),
          Link.new("reads", Enum.at(owner_methods, 1).id, visits.id, %{
            "via" => [%{"entity" => owner.key, "path" => "visits"}]
          }),
          Link.new("maps", owner.id, table.id)
        ] ++
        for({b, c} <- beans_of ++ notifier_beans, do: Link.new("represents", b.id, c.id))

    elements =
      [artifact, package, endpoint, table, visits, topic, import, helper, lambda, handler] ++
        [clinic, owners, pets, settings, owner, controller, audit_class, audit_log, audit_send] ++
        Enum.map(beans_of, &elem(&1, 0)) ++
        [notifier, auditor, listener, mail, log, notify, audit, mail_notify, log_notify] ++
        [notify_lambda, validate] ++
        Enum.map(notifier_beans, &elem(&1, 0)) ++
        ops ++ owner_methods ++ pet_methods ++ accessors ++ owner_accessors

    {elements, Enum.uniq_by(links, &Link.sort_key/1)}
  end

  # SaleService.sell() asks a dispatched call for the rate (Fixed, Daily or a
  # lambda), rounds it in a class that no bean represents, does the same in
  # another that nothing intercepts, and saves in a repository without
  # code. Audit.log(), which calls Clock.now(), intercepts them, but not
  # Fixed.rate() and Plain.trim(). refund() reads a field and calls
  # Plain.trim(): Audit.log() intercepts these steps.
  defp frames_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.shop", parent: artifact.id, layers: ["java"])

    [sale, rate, fixed, daily, math, plain, store, audit, clock] =
      classes =
      for n <- ~w(SaleService Rate Fixed Daily Rounding Plain Sales Audit Clock),
          do: fixture_class(package, n, [])

    beans =
      for {c, s} <- [
            {sale, "service"},
            {fixed, "component"},
            {daily, "component"},
            {store, "repository"},
            {audit, "component"},
            {clock, "component"}
          ],
          do: {fixture_bean(artifact, c, s), c}

    ask = fixture_method(rate, "rate()", "abstract")
    save = fixture_method(store, "save()", "abstract")
    [in_fixed, in_daily] = for c <- [fixed, daily], do: fixture_method(c, "rate()", "public")
    lambda = fixture_method(sale, "lambda$0()", "synthetic")
    round = fixture_method(math, "round()", "public")
    trim = fixture_method(plain, "trim()", "public")
    log = fixture_method(audit, "log()", "public")
    now = fixture_method(clock, "now()", "public")

    dispatch = &Map.put(call_node(&1.key, &2), "dispatch", true)

    sell =
      fixture_method(sale, "sell()", "public", %{
        "control_flow" =>
          flow([
            dispatch.(ask, 12),
            call_node(round.key, 13),
            call_node(trim.key, 14),
            dispatch.(save, 15)
          ])
      })

    read = %{"kind" => "read", "class" => sale.key, "field" => "total", "line" => 20}

    refund =
      fixture_method(sale, "refund()", "public", %{
        "control_flow" => flow([read, call_node(trim.key, 21)])
      })

    woven = &SdmapSdk.Aspect.intercepts(log.id, &1.id, [mechanism: "weaving"] ++ &2)

    intercepts =
      for(m <- [in_daily, lambda, round, save], do: woven.(m, phase: "before")) ++
        [
          woven.(refund, phase: "before", scope: %{"nodes" => [1]}),
          woven.(refund, phase: "around", proceeds: "possible", scope: %{"nodes" => [2]})
        ]

    links =
      fixture_calls(sell, [round, trim]) ++
        fixture_calls(refund, [trim]) ++
        fixture_calls(log, [now]) ++
        for(
          {m, i} <- [{ask, 0}, {save, 3}],
          do: Link.new("calls", sell.id, m.id, %{"order" => i, "dispatch" => true})
        ) ++
        for(m <- [in_fixed, in_daily, lambda], do: Link.new("implements", m.id, ask.id)) ++
        for({b, c} <- beans, do: Link.new("represents", b.id, c.id)) ++ intercepts

    {[
       artifact,
       package,
       sell,
       refund,
       ask,
       save,
       in_fixed,
       in_daily,
       lambda,
       round,
       trim,
       log,
       now
     ] ++
       classes ++ Enum.map(beans, &elem(&1, 0)), links}
  end

  # BillingService.charge() prepares an Invoice with its builder, then
  # the bean BillingClient's send() requests the gRPC method
  # Billing/Charge, which carries the Invoice out and a Receipt back.
  # BillingServer.handle() serves Billing/Charge: the Invoice comes in, the
  # Receipt goes out.
  # OfferService.offer() looks up price and stock in parallel, counts the
  # offer meanwhile, waits for both and stores the offer. refresh() has a
  # loop whose first step takes in four fields, and close() a condition that
  # ends where the handler of its exceptions begins.
  defp parallel_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.shop", parent: artifact.id, layers: ["java"])
    offers = fixture_class(package, "OfferService", ~w(a b c d))

    [prices, stock, store, rounds_class, guards_class, conditions_class] =
      for n <- ~w(Prices Stock Offers Rounds Guards Conditions), do: fixture_class(package, n, [])

    classes = [offers, prices, stock, store, rounds_class, guards_class, conditions_class]

    beans =
      for {c, s} <-
            Enum.zip(
              classes,
              ~w(service repository repository repository service service service)
            ),
          do: fixture_bean(artifact, c, s)

    called = [
      fixture_method(prices, "price()", "public"),
      fixture_method(stock, "count()", "public"),
      fixture_method(store, "next()", "public"),
      fixture_method(store, "save()", "public")
    ]

    [price, count, next, save] = Enum.map(called, & &1.key)
    start = "java.util.concurrent.ExecutorService#submit()"
    submit = &Map.merge(call_node(start, &1), %{"parallel" => true, "from" => [%{"node" => &2}]})
    wait = Map.put(call_node("java.util.concurrent.Future#get()", 15), "waits_for", [2, 4])

    offer =
      fixture_method(offers, "offer()", "public", %{
        "control_flow" =>
          flow([
            Map.put(call_node(price, 12), "lambda", true),
            submit.(12, 1),
            Map.put(call_node(count, 13), "lambda", true),
            submit.(13, 3),
            call_node(next, 14),
            wait,
            call_node(save, 16)
          ])
      })

    reads = for f <- ~w(a b c d), do: %{"kind" => "read", "class" => offers.key, "field" => f}
    edge = &%{"from" => &1, "to" => &2}
    each = %{"kind" => "decision", "for_each" => %{"variable" => "id"}, "line" => 20}

    refresh =
      fixture_method(offers, "refresh()", "public", %{
        "control_flow" => %{
          flow([each | reads] ++ [call_node(price, 21)])
          | "edges" => [edge.(6, 1), edge.(1, 7) | for(i <- 0..5, do: edge.(i, i + 1))]
        }
      })

    region = %{"nodes" => [1, 2], "handler" => 3, "exception" => "java.io.IOException"}
    open = %{"kind" => "decision", "condition" => "open", "line" => 30}

    close =
      fixture_method(offers, "close()", "public", %{
        "control_flow" => %{
          flow([open, call_node(next, 31), %{"kind" => "merge"}])
          | "regions" => [region]
        }
      })

    links =
      for(
        {m, i} <- Enum.with_index(called),
        do: Link.new("calls", offer.id, m.id, %{"order" => i})
      ) ++
        for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    rounds =
      rounds(rounds_class, stock) ++
        guards(guards_class, stock) ++ conditions(conditions_class, stock)

    {[artifact, package, offer, refresh, close] ++ called ++ classes ++ beans ++ rounds, links}
  end

  # OrderService.place() checks and saves a new order, or verifies, which only
  # checks, and updates it; sends mails in a loop; ends early where an order
  # failed; logs what sending an invoice throws, and closes the order.
  defp branches_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.shop", parent: artifact.id, layers: ["java"])

    [orders, stock, store, mails] =
      classes = for n <- ~w(OrderService Stock Orders Mails), do: fixture_class(package, n, [])

    beans = for c <- classes, do: fixture_bean(artifact, c, "service")

    [count, save, update, undo, close, send, invoice, log] =
      called =
      for {c, n} <- [
            {stock, "count()"},
            {store, "save()"},
            {store, "update()"},
            {store, "undo()"},
            {store, "close()"},
            {mails, "send()"},
            {mails, "invoice()"},
            {mails, "log()"}
          ],
          do: fixture_method(c, n, "public")

    helper = fn name, called ->
      attributes = %{"control_flow" => flow([call_node(called.key, 40)])}
      fixture_method(orders, name, "private", attributes)
    end

    check = helper.("check()", count)
    verify = helper.("verify()", check)

    # A decision's "true" way first.
    steps = [
      {"order.isNew()", [2, 5]},
      {check, [3]},
      {verify, [4]},
      {save, [7]},
      {verify, [6]},
      {update, [7]},
      {"mails.hasNext()", [8, 9]},
      {send, [7]},
      {"order.failed()", [10, 11]},
      {undo, [14]},
      {invoice, [13]},
      {log, [13]},
      {close, [14]}
    ]

    nodes =
      for {{step, _}, line} <- Enum.with_index(steps, 10) do
        if is_binary(step),
          do: %{"kind" => "decision", "condition" => step, "line" => line},
          else: call_node(step.key, line)
      end

    edges =
      for {{_, to}, i} <- Enum.with_index([{nil, [1]} | steps]), e <- round_edges(i, to), do: e

    region = %{"nodes" => [11], "handler" => 12, "exception" => "com.shop.MailException"}

    place =
      fixture_method(orders, "place()", "public", %{
        "control_flow" => Map.merge(flow(nodes), %{"edges" => edges, "regions" => [region]})
      })

    links =
      fixture_calls(place, [check, verify, save, update, send, undo, invoice, log, close]) ++
        fixture_calls(check, [count]) ++
        fixture_calls(verify, [check]) ++
        for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    {[artifact, package, place, check, verify] ++ called ++ classes ++ beans, links}
  end

  # Methods whose edges have steps in their way: each with its edges, a
  # decision's "true" way first, and its nodes but the first and the last:
  # a call of a method by its name, a loop, a decision, a merge or a throw.
  defp rounds(class, target) do
    flows = %{
      "back()" =>
        {[:decision, "a", :merge, :decision, "b", "c", :decision, "d", :merge],
         [[1], [2, 3], [10], [4], [5, 6], [3], [7], [8, 9], [9], [10]]},
      "branches()" =>
        {[:loop, "a", :decision, "b", :decision, "reserve", "release", :merge, "c"],
         [[1], [2, 10], [3], [4, 5], [1], [6, 8], [7], [8], [9], [1]]},
      "ends()" =>
        {[:decision, :decision, :decision, :throw, :decision, :decision, :throw, :merge],
         [[1], [2, 8], [3, 5], [4, 8], [], [6, 8], [7, 8], [], [9]]},
      "nested()" => {[:loop, :loop, "a", :decision, "b"], [[1], [2, 6], [3, 1], [4], [1, 5], [2]]}
    }

    for {name, flow} <- Enum.sort(flows), do: round_method(class, name, flow, target)
  end

  # Methods whose guards something may cover: what stands beside a condition,
  # the guard of another way to the same place, or the next of many ways.
  defp guards(class, target) do
    reads = for f <- ~w(a b c d), do: {:read, class.key, f}
    cases = for i <- 1..5, do: "case #{String.duplicate("LONG_NAME", rem(i, 2))}#{i}"

    flows = %{
      "beside()" =>
        {reads ++ [:decision, "a", "b", :merge], [[1], [2], [3], [4], [5], [6, 7], [8], [8], [9]]},
      "both()" => {[:decision, "a"], [[1], [2, 2], [3]]},
      "cases()" =>
        {[:decision, "a", "b", :merge],
         [[1], [{2, "case 1"}, {2, "case 2"}, {3, "case 3"}, {3, "default"}], [4], [4], [5]]},
      "many()" =>
        {[:decision, :throw, :throw, :throw, :throw, :throw],
         [[1], Enum.zip(2..6, cases), [], [], [], [], []]}
    }

    for {name, flow} <- Enum.sort(flows), do: round_method(class, name, flow, target)
  end

  # Methods with conditions too long for one line, among steps, guards and
  # other conditions that they must not cover.
  defp conditions(class, target) do
    blank = {:decision, "StringUtils.isBlank(order.getCustomer().getBilling().getLastName())"}
    first = {:decision, "arg1.getOwners().iterator().next().getName() != null"}
    read = {:read, class.key, "a"}

    flows = %{
      "loop()" =>
        {[:loop, first, "a", read, blank, "b"], [[1], [2, 7], [3, 4], [4], [5], [1, 6], [1]]},
      "ways()" =>
        {[blank, first, blank, "a", "b", :merge], [[1], [2, 3], [4, 5], [5, 6], [6], [6], [7]]}
    }

    for {name, flow} <- Enum.sort(flows), do: round_method(class, name, flow, target)
  end

  defp round_method(class, name, {nodes, ways}, target) do
    nodes = for {n, i} <- Enum.with_index(nodes, 40), do: round_node(n, i, target)

    fixture_method(class, name, "public", %{
      "control_flow" => %{
        flow(nodes)
        | "edges" => for({to, i} <- Enum.with_index(ways), e <- round_edges(i, to), do: e)
      }
    })
  end

  defp round_node(:loop, i, _), do: Map.put(round_node(:decision, i, nil), "for_each", %{})

  defp round_node(:decision, i, target), do: round_node({:decision, "open"}, i, target)

  defp round_node({:decision, condition}, i, _),
    do: %{"kind" => "decision", "condition" => condition, "line" => i}

  defp round_node(:merge, _, _), do: %{"kind" => "merge"}
  defp round_node(:throw, i, _), do: %{"kind" => "throw", "line" => i}

  defp round_node({:read, class, f}, _, _),
    do: %{"kind" => "read", "class" => class, "field" => f}

  defp round_node(step, i, target), do: call_node("#{target.key}##{step}()", i)

  defp round_edges(i, [to]), do: [%{"from" => i, "to" => to}]

  defp round_edges(i, [{_, _} | _] = ways),
    do: for({to, guard} <- ways, do: %{"from" => i, "to" => to, "guard" => guard})

  defp round_edges(i, ways) do
    for {to, guard} <- Enum.zip(ways, ["true", "false"]),
        do: %{"from" => i, "to" => to, "guard" => guard}
  end

  defp messages_map do
    artifact = Element.new("artifact", "app", "artifact", name: "billing 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])
    billing = fixture_class(package, "BillingService", [])
    client = fixture_class(package, "BillingClient", [])
    server = fixture_class(package, "BillingServer", [])
    classes = [billing, client, server]

    beans =
      for {c, s} <- Enum.zip(classes, ~w(service component service)),
          do: fixture_bean(artifact, c, s)

    handle =
      fixture_method(server, "handle()", "public", %{
        "control_flow" => flow([call_node("java.util.Objects#requireNonNull()", 70)])
      })

    charge =
      fixture_method(billing, "charge()", "public", %{
        "control_flow" =>
          flow([
            call_node("com.clinic.Invoice#newBuilder()", 60),
            call_node("com.clinic.Invoice$Builder#setAmount()", 61),
            call_node("com.clinic.Invoice$Builder#build()", 62),
            call_node("com.clinic.BillingClient#send()", 63)
          ])
      })

    send = fixture_method(client, "send()", "public")

    op =
      Element.new("operation", "app", "grpc - billing.v1.Billing/Charge",
        name: "billing.v1.Billing/Charge",
        parent: artifact.id,
        attributes:
          Map.put(
            SdmapSdk.Grpc.names("billing.v1.Billing/Charge"),
            "contract",
            SdmapSpec.Contract.attribute("call", "grpc", nil, "billing.v1.Billing/Charge")
          )
      )

    [invoice, receipt | structures] =
      for {name, grpc} <- billing_messages() do
        Element.new("data_type", "app", "grpc billing.v1." <> name,
          name: name,
          parent: artifact.id,
          layers: ["grpc"],
          attributes: %{
            "java" => %{
              "class" => "com.clinic." <> name,
              "builder" => "com.clinic." <> name <> "$Builder"
            },
            "grpc" => Map.put(grpc, "name", "billing.v1." <> name),
            "shown_in" => "gRPC messages"
          }
        )
      end

    links =
      [
        Link.new("calls", charge.id, send.id, %{"order" => 0}),
        Link.new("requests", send.id, op.id),
        Link.new("carries", op.id, invoice.id, %{"role" => "request"}),
        Link.new("carries", op.id, receipt.id, %{"role" => "response"}),
        Link.new("exposes", handle.id, op.id)
      ] ++ for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    {[artifact, package, charge, send, handle, op, invoice, receipt] ++
       structures ++ classes ++ beans, links}
  end

  # All three of Bell, Ledger and Mail hear of what onCounter() counted, one of them in a
  # thread of its own.
  defp across_counts(shop, package, contract, sells) do
    counted = SdmapSpec.Contract.attribute("message", "spring_event", "shop", "Counted")
    count = contract.(shop, "channel", "spring_event shop Counted", "Counted", counted)

    [{_, _, counter} | hearing] =
      counts =
      for {class, more} <- [
            {"Counter", %{"control_flow" => sells}},
            {"Bell", %{}},
            {"Ledger", %{}},
            {"Mail", %{}}
          ] do
        unit = fixture_class(package, class, [])
        code = fixture_method(unit, "on#{class}()", "public", more)
        {unit, fixture_bean(shop, unit, "service"), code}
      end

    listens =
      for {{_, _, code}, waits?} <- Enum.zip(hearing, [true, true, false]),
          do: Link.new("listens", code.id, count.id, %{"synchronous" => waits?})

    represents = for {unit, bean, _} <- counts, do: Link.new("represents", bean.id, unit.id)
    sends = Link.new("publishes", counter.id, count.id, %{"lines" => [10]})
    {[count | Enum.flat_map(counts, &Tuple.to_list/1)], [sends | listens ++ represents]}
  end

  # The maps of the `across-*` fixture, by name.
  defp across_maps do
    items = SdmapSpec.Contract.attribute("call", "http", nil, "GET /items/{}")
    paid = SdmapSpec.Contract.attribute("message", "kafka", nil, "orders.paid")

    contract = fn artifact, type, key, name, attribute ->
      Element.new(type, "app", key,
        name: name,
        parent: artifact.id,
        attributes: %{"contract" => attribute}
      )
    end

    # A bean with one public method of the given steps.
    app = fn name, class, method, steps ->
      artifact = Element.new("artifact", "app", "artifact", name: name <> " 1.0")

      package =
        Element.new("namespace", "app", "com.#{name}", parent: artifact.id, layers: ["java"])

      unit = fixture_class(package, class, [])
      bean = fixture_bean(artifact, unit, "service")
      nodes = for {step, i} <- Enum.with_index(steps, 10), do: call_node(step, i)
      code = fixture_method(unit, method, "public", %{"control_flow" => flow(nodes)})

      {artifact, [artifact, package, unit, bean, code], code,
       [Link.new("represents", bean.id, unit.id)]}
    end

    {shop, shop_elements, checkout, shop_links} =
      app.("shop", "Checkout", "checkout()", [
        "com.clinic.Stock#item()",
        "com.clinic.Events#paid()"
      ])

    shop_package = Enum.find(shop_elements, &(&1.type == "namespace"))
    stock = fixture_class(shop_package, "Stock", [])
    events = fixture_class(shop_package, "Events", [])
    item = fixture_method(stock, "item()", "public")
    told = fixture_method(events, "paid()", "public")
    ask = contract.(shop, "operation", "http - GET /items/{}", "GET /items/{id}", items)
    topic = contract.(shop, "channel", "kafka - orders.paid", "orders.paid", paid)

    # Two listeners of the shop itself take what onJournal() publishes.
    logged = SdmapSpec.Contract.attribute("message", "kafka", nil, "orders.log")
    log_topic = contract.(shop, "channel", "kafka - orders.log", "orders.log", logged)

    send = flow([call_node("org.springframework.kafka.core.KafkaTemplate#send()", 10)])

    # onArchive() writes to a table itself; if it fails, the framework sends what it got on.
    write = flow([call_node("org.springframework.jdbc.core.JdbcTemplate#update()", 20)])
    table = Element.new("dataset", "app", "sql archive", name: "archive", parent: shop.id)

    [log | takers] =
      for {class, flow} <- [{"Journal", send}, {"Archive", write}, {"Statistics", nil}] do
        unit = fixture_class(shop_package, class, [])
        flow = if(flow, do: %{"control_flow" => flow}, else: %{})
        code = fixture_method(unit, "on#{class}()", "public", flow)
        {unit, fixture_bean(shop, unit, "service"), code}
      end

    # onTill() writes in a transaction after it told of a sale, whose listener waits for the commit.
    sold = SdmapSpec.Contract.attribute("message", "spring_event", "shop", "Sold")
    sale = contract.(shop, "channel", "spring_event shop Sold", "Sold", sold)
    sells = flow([call_node("Events#publish()", 10), call_node("JdbcTemplate#update()", 11)])

    # onRefunds() tells of a sale again and again.
    refunds = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "more()", "line" => 9},
        call_node("Events#publish()", 10),
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2, "guard" => "true"},
        %{"from" => 1, "to" => 3, "guard" => "false"},
        %{"from" => 2, "to" => 1}
      ]
    }

    # onDesk() begins the transaction that onTill() tells of the sale in.
    desk =
      flow([call_node("com.clinic.Till#onTill()", 9), call_node("JdbcTemplate#update()", 12)])

    [{_, _, till}, {_, _, receipt}, {_, _, refund}, {_, _, desk}] =
      sales =
      for {class, flow} <- [
            {"Till", sells},
            {"Receipts", write},
            {"Refunds", refunds},
            {"Desk", desk}
          ] do
        unit = fixture_class(shop_package, class, [])
        code = fixture_method(unit, "on#{class}()", "public", %{"control_flow" => flow})
        {unit, fixture_bean(shop, unit, "service"), code}
      end

    {count_elements, count_links} = across_counts(shop, shop_package, contract, sells)

    transactions =
      Element.new("function", "shop", "Transactions#around()",
        name: "Transactions",
        attributes: %{"aspect" => %{"concerns" => ["transaction"], "provided_by" => "spring"}}
      )

    late = %{"phase" => "after_commit", "synchronous" => true}
    around = %{"phase" => "around", "mechanism" => "proxy", "stage" => "invocation"}

    archive = elem(hd(takers), 2)
    fails = %{"phase" => "after_throwing", "runs" => "possible"}

    shop_map =
      {[table, transactions, sale | shop_elements] ++
         count_elements ++
         [stock, events, item, told, ask, topic, log_topic] ++
         Enum.flat_map([log | takers] ++ sales, &Tuple.to_list/1),
       shop_links ++
         for(
           {unit, bean, _} <- [log | takers] ++ sales,
           do: Link.new("represents", bean.id, unit.id)
         ) ++
         for({_, _, code} <- takers, do: Link.new("listens", code.id, log_topic.id)) ++
         count_links ++
         [
           Link.new("intercepts", transactions.id, till.id, around),
           Link.new("intercepts", transactions.id, refund.id, around),
           Link.new("intercepts", transactions.id, desk.id, around),
           Link.new("writes", desk.id, table.id, %{"lines" => [12]}),
           Link.new("publishes", refund.id, sale.id, %{"lines" => [10]}),
           Link.new("publishes", till.id, sale.id, %{"lines" => [10]}),
           Link.new("writes", till.id, table.id, %{"lines" => [11]}),
           Link.new("listens", receipt.id, sale.id, late),
           Link.new("publishes", elem(log, 2).id, log_topic.id, %{"lines" => [10]}),
           Link.new("writes", archive.id, table.id, %{"lines" => [20]}),
           Link.new("publishes", archive.id, topic.id, fails)
         ] ++
         fixture_calls(checkout, [item, told]) ++
         fixture_calls(desk, [till]) ++
         [Link.new("requests", item.id, ask.id), Link.new("publishes", told.id, topic.id)]}

    offered = %{
      "exposes" => {"operation", "http - GET /items/{}", "GET /items/{id}", items},
      "listens" => {"channel", "kafka - orders.paid", "orders.paid", paid}
    }

    # A map whose method handle() offers the shop's contracts by the given
    # links ("exposes", "listens") and calls check() of its class, which
    # loads from a repository.
    offering = fn name, class, offers ->
      {artifact, elements, code, links} =
        app.(name, class, "handle()", ["com.clinic.#{class}#check()"])

      # check() loads from a repository bean of the map.
      package = Enum.at(elements, 1)
      store = fixture_class(package, class <> "Store", ["id", "count"])
      store_bean = fixture_bean(artifact, store, "repository")
      load = fixture_method(store, "load()", "public")
      flow = flow([call_node(load.key, 30)])
      check = fixture_method(Enum.at(elements, 2), "check()", "public", %{"control_flow" => flow})
      elements = elements ++ [check, store, store_bean, load]

      links =
        links ++
          fixture_calls(code, [check]) ++
          fixture_calls(check, [load]) ++ [Link.new("represents", store_bean.id, store.id)]

      contracts =
        for type <- offers,
            {kind, key, name, attribute} = offered[type],
            do: contract.(artifact, kind, key, name, attribute)

      {elements ++ contracts,
       links ++
         for({type, c} <- Enum.zip(offers, contracts), do: Link.new(type, code.id, c.id))}
    end

    %{
      "across-shop" => shop_map,
      "across-stock-a" => offering.("stocka", "StockApi", ["exposes"]),
      "across-stock-b" => offering.("stockb", "StoreApi", ["exposes", "listens"]),
      "across-ship" => offering.("ship", "Dispatch", ["listens"])
    }
  end

  # SummaryService.summarize(Order) creates a Summary with its builder:
  # id from Order.getId(), name from CustomerClient.name() of the
  # customer id, amount and discount from the helper total(), status
  # "…" or "…" as Order.isPaid() says. Order's getters and total() have
  # code of their own, so that they open.
  defp creations_map do
    artifact = Element.new("artifact", "app", "artifact", name: "creations 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])

    [service, client, order, summary, builder] =
      for n <- ~w(SummaryService CustomerClient Order Summary Summary$Builder),
          do: fixture_class(package, n, [])

    beans = [
      fixture_bean(artifact, service, "service"),
      fixture_bean(artifact, client, "component")
    ]

    code = fn nodes -> %{"control_flow" => flow(nodes)} end
    returns = code.([%{"kind" => "return", "line" => 90}])

    fun = fn class, sig, name, attributes ->
      Element.new("function", "app", class.key <> "#" <> sig,
        name: name,
        parent: class.id,
        layers: ["java"],
        attributes: Map.merge(%{"access" => ["public"], "annotations" => []}, attributes)
      )
    end

    get_id = fun.(order, "getId()J", "getId()", returns)
    get_customer = fun.(order, "getCustomerId()Ljava/lang/String;", "getCustomerId()", returns)
    paid = fun.(order, "isPaid()Z", "isPaid()", returns)
    name = fun.(client, "name(Ljava/lang/String;)Ljava/lang/String;", "name(String)", returns)
    total = fun.(service, "total(Lcom/clinic/Order;)J", "total(Order)", returns)

    setters =
      for {f, t} <-
            [{"id", "J"}, {"name", "Ljava/lang/String;"}, {"amount", "J"}] ++
              [{"discount", "J"}, {"status", "Ljava/lang/String;"}],
          into: %{},
          do: {f, fun.(builder, "#{f}(#{t})Lcom/clinic/Summary$Builder;", "#{f}()", %{})}

    start = fun.(summary, "builder()Lcom/clinic/Summary$Builder;", "builder()", %{})
    build = fun.(builder, "build()Lcom/clinic/Summary;", "build()", %{})
    order_value = %{"parameter" => 0}
    at = fn i -> %{"node" => i} end

    c = fn target, line, more ->
      Map.merge(%{"kind" => "call", "method" => target.key, "line" => line}, more)
    end

    nodes = [
      %{"kind" => "initial"},
      c.(start, 20, %{}),
      c.(get_id, 21, %{"on" => order_value}),
      c.(setters["id"], 21, %{"on" => at.(1), "from" => [at.(2)]}),
      c.(get_customer, 22, %{"on" => order_value}),
      c.(name, 22, %{
        "on" => %{"field" => "customers", "of" => %{"this" => true}},
        "from" => [at.(4)]
      }),
      c.(setters["name"], 22, %{"on" => at.(3), "from" => [at.(5)]}),
      c.(total, 23, %{"on" => %{"this" => true}, "from" => [order_value]}),
      c.(setters["amount"], 24, %{"on" => at.(6), "from" => [at.(7)]}),
      c.(setters["discount"], 25, %{"on" => at.(8), "from" => [%{"computed" => [at.(7)]}]}),
      c.(paid, 26, %{"on" => order_value}),
      %{"kind" => "decision", "condition" => "isPaid()", "line" => 26},
      %{"kind" => "merge"},
      c.(setters["status"], 26, %{"on" => at.(9), "from" => [%{"constant" => "…"}]}),
      c.(build, 27, %{"on" => at.(13)}),
      %{"kind" => "return", "line" => 27},
      %{"kind" => "final"}
    ]

    edges =
      for i <- 0..15, i != 11, do: %{"from" => i, "to" => i + 1}

    edges =
      edges ++
        [
          %{"from" => 11, "to" => 12, "guard" => "true"},
          %{"from" => 11, "to" => 12, "guard" => "false"}
        ]

    flow = %{
      "nodes" => nodes,
      "edges" => Enum.sort_by(edges, &{&1["from"], &1["to"]}),
      "regions" => [],
      "truncated" => false
    }

    set = fn node, name, more ->
      Map.merge(%{"node" => node, "name" => name, "argument" => 0}, more)
    end

    creation = %{
      "layer" => "java",
      "kind" => "creation",
      "nodes" => Enum.to_list(1..14),
      "type" => summary.key,
      "result" => summary.key,
      "parts" => [
        set.(3, "id", %{"calls" => [2]}),
        set.(6, "name", %{"calls" => [4, 5]}),
        %{"call" => 7},
        set.(8, "amount", %{}),
        set.(9, "discount", %{}),
        set.(13, "status", %{"calls" => [10], "chosen_by" => 11})
      ]
    }

    summarize =
      fun.(service, "summarize(Lcom/clinic/Order;)Lcom/clinic/Summary;", "summarize(Order)", %{
        "control_flow" => flow,
        "steps" => [creation],
        "parameters" => ["com.clinic.Order"],
        "parameter_names" => ["order"],
        "returns" => "com.clinic.Summary"
      })

    functions = [
      summarize,
      get_id,
      get_customer,
      paid,
      name,
      total,
      start,
      build | Map.values(setters)
    ]

    callees = Enum.reject(functions, &(&1 == summarize))

    links =
      fixture_calls(summarize, callees) ++
        for {b, cl} <- Enum.zip(beans, [service, client]), do: Link.new("represents", b.id, cl.id)

    {[artifact, package, service, client, order, summary, builder] ++ beans ++ functions, links}
  end

  # The messages of billing.v1 with their fields, three levels deep: the
  # Invoice holds a Customer, which holds an Address. A Receipt refers to
  # the previous one, a cycle.
  defp billing_messages do
    field = fn name, type, number, label ->
      field = %{"name" => name, "type" => type, "number" => number, "label" => label}

      cond do
        type == "billing.v1.Invoice.Status" ->
          Map.merge(field, %{"ref" => type, "always_set" => true})

        String.contains?(type, ".") ->
          Map.put(field, "ref", type)

        true ->
          field
      end
    end

    message = fn fields ->
      %{"kind" => "message", "file" => "billing.proto", "fields" => fields}
    end

    [
      {"Invoice",
       message.([
         field.("id", "string", 1, "optional"),
         field.("customer", "billing.v1.Customer", 2, "optional"),
         field.("lines", "billing.v1.Line", 3, "repeated"),
         field.("total", "billing.v1.Money", 4, "optional"),
         field.("status", "billing.v1.Invoice.Status", 5, "optional"),
         field.("issued_at", "google.protobuf.Timestamp", 6, "optional")
       ])},
      {"Receipt",
       message.([
         field.("invoice_id", "string", 1, "optional"),
         field.("paid", "billing.v1.Money", 2, "optional"),
         field.("previous", "billing.v1.Receipt", 3, "optional")
       ])},
      {"Customer",
       message.([
         field.("id", "string", 1, "optional"),
         field.("name", "string", 2, "optional"),
         field.("address", "billing.v1.Address", 3, "optional")
       ])},
      {"Address",
       message.([
         field.("street", "string", 1, "optional"),
         field.("city", "string", 2, "optional"),
         field.("country", "string", 3, "optional")
       ])},
      {"Line",
       message.([
         field.("sku", "string", 1, "optional"),
         field.("quantity", "int32", 2, "optional"),
         field.("unit_price", "billing.v1.Money", 3, "optional")
       ])},
      {"Money",
       message.([
         field.("currency_code", "string", 1, "optional"),
         field.("units", "int64", 2, "optional"),
         field.("nanos", "int32", 3, "optional")
       ])},
      {"Invoice.Status",
       %{
         "kind" => "enum",
         "file" => "billing.proto",
         "values" =>
           for(
             {v, n} <- Enum.with_index(~w(DRAFT ISSUED PAID VOID)),
             do: %{"name" => v, "number" => n}
           )
       }}
    ]
  end

  # Persons act in movies, and the classes that Spring Data Neo4j stores so.
  defp graph_map do
    artifact = Element.new("artifact", "app", "artifact", name: "movies 1.0")
    package = Element.new("namespace", "app", "com.movies", parent: artifact.id, layers: ["java"])
    text = "java.lang.String"
    movie = graph_class(package, "Movie", %{"description" => text, "roles" => "com.movies.Role"})
    role = graph_class(package, "Role", %{"part" => text, "person" => "com.movies.Person"})
    person = graph_class(package, "Person", %{"name" => text})
    movies = graph_data(artifact, "node", "(:Movie)", ~w(released tagline title), [])
    persons = graph_data(artifact, "node", "(:Person)", ["name"], [])
    ends = [%{"from" => "Person", "to" => "Movie"}]
    acted_in = graph_data(artifact, "relationship", "[:ACTED_IN]", ["part"], ends)

    links =
      for {class, data, field, column} <- [
            {movie, movies, "description", "tagline"},
            {role, acted_in, "part", "part"},
            {person, persons, "name", "name"}
          ] do
        fields = [%{"field" => field, "column" => column}]
        Link.new("maps", class.id, data.id, %{"fields" => fields})
      end

    {[artifact, package, movie, role, person, movies, persons, acted_in], links}
  end

  defp graph_class(package, name, fields) do
    kind = if name == "Role", do: "RelationshipProperties", else: "Node"
    annotation = "org.springframework.data.neo4j.core.schema." <> kind
    stored = if name == "Role", do: %{}, else: %{"stored_as" => "entity"}

    Element.new("unit", "app", "com.movies." <> name,
      name: name,
      parent: package.id,
      layers: ["java"],
      attributes:
        Map.merge(stored, %{
          "kind" => "class",
          "access" => ["public"],
          "annotations" => [%{"type" => annotation, "values" => %{}}],
          "fields" =>
            for(
              {n, t} <- Enum.sort(fields),
              do: %{"name" => n, "type" => t, "access" => ["private"]}
            )
        })
    )
  end

  defp graph_data(artifact, kind, address, properties, ends) do
    graph = %{
      "kind" => kind,
      "properties" => for(p <- properties, do: %{"name" => p, "type" => "java.lang.String"})
    }

    Element.new("dataset", "app", "neo4j - " <> address,
      name: address,
      parent: artifact.id,
      layers: ["database"],
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute("data", "neo4j", nil, address),
        "graph" => if(ends == [], do: graph, else: Map.put(graph, "ends", ends))
      }
    )
  end

  # A shop. EventHub.onEvent() listens on 24 Kafka topics and cancels
  # orders; replay() listens on the first of them and places one. The
  # controller serves three HTTP operations; OrderService places an order,
  # writing the table order_lines through itself and orders through
  # OrderRepository, and publishes order-placed, or cancels one and
  # publishes order-cancelled. The tables have columns, and three keys of
  # configuration make the interface Configuration.
  defp contracts_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.shop", parent: artifact.id, layers: ["java"])

    classes =
      for n <- ~w(OrderController OrderService EventHub OrderRepository),
          do: shop_class(package, n)

    [controller, service, hub, repository] = classes

    beans =
      for {c, s} <- Enum.zip(classes, ~w(controller service component repository)),
          do: fixture_bean(artifact, c, s)

    orders =
      shop_table(artifact, "orders", [
        {"id", "BIGINT"},
        {"customer_id", "BIGINT"},
        {"status", "VARCHAR(16)"},
        {"total", "DECIMAL(12,2)"}
      ])

    lines =
      shop_table(artifact, "order_lines", [
        {"id", "BIGINT"},
        {"order_id", "BIGINT"},
        {"sku", "VARCHAR(40)"},
        {"qty", "INT"}
      ])

    placed = shop_topic(artifact, "order-placed")
    cancelled = shop_topic(artifact, "order-cancelled")

    inbound =
      for i <- 1..24,
          do:
            shop_topic(artifact, "inbound.events.v1.topic-#{String.pad_leading("#{i}", 2, "0")}")

    http = shop_http(artifact)
    configs = shop_configs(artifact)

    [place, cancel, list] =
      for n <- ["place()", "cancel()", "list()"], do: fixture_method(controller, n, "public")

    [s_place, s_cancel] =
      for n <- ["place()", "cancel()"], do: fixture_method(service, n, "public")

    on_event = fixture_method(hub, "onEvent()", "public")
    replay = fixture_method(hub, "replay()", "public")
    [save, find] = for n <- ["save()", "findAll()"], do: fixture_method(repository, n, "public")

    links =
      Enum.map(Enum.zip([place, cancel, list], http), fn {m, o} ->
        Link.new("exposes", m.id, o.id)
      end) ++
        fixture_calls(place, [s_place]) ++
        fixture_calls(cancel, [s_cancel]) ++
        fixture_calls(list, [find]) ++
        fixture_calls(s_place, [save]) ++
        fixture_calls(on_event, [s_cancel]) ++
        fixture_calls(replay, [s_place]) ++
        [
          Link.new("writes", s_place.id, lines.id),
          Link.new("writes", save.id, orders.id),
          Link.new("reads", find.id, orders.id),
          Link.new("publishes", s_place.id, placed.id),
          Link.new("publishes", s_cancel.id, cancelled.id),
          Link.new("writes", s_cancel.id, orders.id),
          Link.new("listens", replay.id, hd(inbound).id)
        ] ++
        Enum.map(inbound, &Link.new("listens", on_event.id, &1.id)) ++
        for({b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id))

    elements =
      [artifact, package, orders, lines, placed, cancelled] ++
        [place, cancel, list, s_place, s_cancel, on_event, replay, save, find] ++
        inbound ++ http ++ configs ++ classes ++ beans

    {elements, links}
  end

  defp shop_http(artifact) do
    for {m, path} <- [{"POST", "/orders"}, {"DELETE", "/orders/{id}"}, {"GET", "/orders"}],
        do:
          Element.new("operation", "app", "http - #{m} #{path}",
            name: "#{m} #{path}",
            parent: artifact.id,
            attributes: http(path)
          )
  end

  defp http(path) do
    %{
      "contract" => %{"technology" => "http"},
      "http" => %{"path" => path},
      "shown_in" => "HTTP API"
    }
  end

  defp shop_configs(artifact) do
    for k <- ~w(shop.page-size shop.currency shop.kafka.bootstrap),
        do:
          Element.new("config_property", "app", k,
            name: k,
            parent: artifact.id,
            layers: ["config"],
            attributes: %{"profiles" => ["default"]}
          )
  end

  defp shop_class(package, name) do
    Element.new("unit", "app", "com.shop." <> name,
      name: name,
      parent: package.id,
      layers: ["java"],
      attributes: %{"kind" => "class", "access" => ["public"], "fields" => []}
    )
  end

  defp shop_table(artifact, name, columns) do
    Element.new("dataset", "app", "sql - " <> name,
      name: name,
      parent: artifact.id,
      layers: ["database"],
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute("data", "sql", nil, name),
        "shape" => "table",
        "sql" => %{
          "columns" => for({n, t} <- columns, do: %{"name" => n, "type" => t}),
          "primary_key" => ["id"]
        }
      }
    )
  end

  defp shop_topic(artifact, name) do
    Element.new("channel", "app", "kafka - " <> name,
      name: name,
      parent: artifact.id,
      attributes: %{"contract" => SdmapSpec.Contract.attribute("message", "kafka", nil, name)}
    )
  end

  # OwnerRegistrationAndAppointmentSchedulingService#registerOwnerWithPets()
  # calls a repository method whose bean name is longer than any line.
  defp long_names_map do
    artifact = Element.new("artifact", "app", "artifact", name: "clinic 1.0")

    package =
      Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])

    service = fixture_class(package, "OwnerRegistrationAndAppointmentSchedulingService", [])
    repository = fixture_class(package, "OwnerWithPetsAndVisitsJpaRepository", [])
    classes = [service, repository]

    beans =
      for {c, s} <- Enum.zip(classes, ~w(service repository)),
          do: fixture_bean(artifact, c, s)

    find = "findOwnersWithPetsAndVisitsByLastNameAndCity()"

    register =
      fixture_method(service, "registerOwnerWithPets()", "public", %{
        "parameters" => ["com.clinic.registration.OwnerRegistrationRequestWithPets"],
        "control_flow" =>
          flow([call_node("com.clinic.OwnerWithPetsAndVisitsJpaRepository#" <> find, 40)])
      })

    found = fixture_method(repository, find, "public")

    links =
      [Link.new("calls", register.id, found.id, %{"order" => 0})] ++
        for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    {[artifact, package, register, found] ++ classes ++ beans, links}
  end

  # Orders.move() calls the two classes `Stock`, takes one of each, and both are beans.
  defp namesakes_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])
    orders = fixture_class(package, "Orders", [])

    stocks =
      for p <- ~w(store web),
          do: %{fixture_class(package, p <> ".Stock", ["count"]) | name: "Stock"}

    classes = [orders | stocks]
    beans = for c <- classes, do: fixture_bean(artifact, c, "service")

    move =
      fixture_method(orders, "move()", "public", %{
        "parameters" => ["com.clinic.store.Stock", "com.clinic.web.Stock"],
        "control_flow" =>
          flow(for {c, i} <- Enum.with_index(stocks, 1), do: call_node(c.key <> "#take()", i))
      })

    takes = for c <- stocks, do: fixture_method(c, "take()", "public")
    represents = for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    {[artifact, package, move] ++ takes ++ classes ++ beans,
     fixture_calls(move, takes) ++ represents}
  end

  # The bean Orders' place() trims a text twice in Words, which is no bean and
  # calls nothing, and asks Checker, which is none either: the method that
  # its check() calls calls the bean Stock, and its count() does so 60 times.
  defp through_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])

    [orders, words, checker, stock] =
      classes = for n <- ~w(Orders Words Checker Stock), do: fixture_class(package, n, [])

    beans = for c <- [orders, stock], do: {fixture_bean(artifact, c, "service"), c}

    [trim, strip] = for n <- ["trim()", "strip()"], do: fixture_method(words, n, "public")
    look = fixture_method(checker, "look()", "public")
    check = fixture_method(checker, "check()", "public")
    count = fixture_method(checker, "count()", "public")
    take = fixture_method(stock, "take()", "public")
    parts = for i <- 1..60, do: fixture_method(stock, "part#{i}()", "public")
    called = [trim, check, strip, count]

    place =
      fixture_method(orders, "place()", "public", %{
        "control_flow" => flow(for {m, i} <- Enum.with_index(called, 1), do: call_node(m.key, i))
      })

    links =
      fixture_calls(place, called) ++
        fixture_calls(check, [look]) ++
        fixture_calls(look, [take]) ++
        fixture_calls(count, parts) ++
        for {b, c} <- beans, do: Link.new("represents", b.id, c.id)

    {[artifact, package, place, trim, strip, look, check, count, take] ++
       parts ++
       classes ++ Enum.map(beans, &elem(&1, 0)), links}
  end

  # Reports.build() calls Archive.load(), which reads tables and publishes to
  # channels.
  defp effects_map(tables, channels, load) do
    artifact = Element.new("artifact", "app", "artifact", name: "reports 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])
    classes = [reports, archive] = for n <- ~w(Reports Archive), do: fixture_class(package, n, [])
    beans = for c <- classes, do: {fixture_bean(artifact, c, "service"), c}

    load =
      fixture_method(archive, "load()", "public", Map.put(load, "control_flow", flow([])))

    build =
      fixture_method(reports, "build()", "public", %{
        "control_flow" => flow([call_node(load.key, 1)])
      })

    tables = many_contracts(artifact, "dataset", {"data", "sql"}, "table", tables)
    channels = many_contracts(artifact, "channel", {"message", "kafka"}, "topic", channels)

    links =
      fixture_calls(build, [load]) ++
        for({b, c} <- beans, do: Link.new("represents", b.id, c.id)) ++
        for(t <- tables, do: Link.new("reads", load.id, t.id)) ++
        for t <- channels, do: Link.new("publishes", load.id, t.id)

    {[artifact, package, build, load] ++
       classes ++ Enum.map(beans, &elem(&1, 0)) ++ tables ++ channels, links}
  end

  # Audits.heard() hears topic15 later, writes a table and tells it on, and publishes
  # to a topic that nobody hears. Audits.told() hears topic13 at once, but writes another
  # table in a thread of its own.
  defp heard({elements, links}) do
    [artifact, package, table, last, other, first, table2] =
      for name <- ["reports 1.0", nil, "table1", "topic15", "topic14", "topic13", "table2"],
          do: Enum.find(elements, &(&1.name == name or (name == nil and &1.type == "namespace")))

    audits = fixture_class(package, "Audits", [])
    bean = fixture_bean(artifact, audits, "service")
    heard = fixture_method(audits, "heard()", "public", %{"control_flow" => flow([])})
    publishes = for t <- [last, other], do: Link.new("publishes", heard.id, t.id)
    store = fixture_method(audits, "store()", "public", %{"control_flow" => flow([])})
    starts = Map.merge(call_node("Pool", 3), %{"parallel" => true, "handed" => [store.key]})
    told = fixture_method(audits, "told()", "public", %{"control_flow" => flow([starts])})

    {[audits, bean, heard, told, store | elements],
     [
       Link.new("listens", told.id, first.id, %{"synchronous" => true}),
       Link.new("calls", told.id, store.id),
       Link.new("writes", store.id, table2.id),
       Link.new("represents", bean.id, audits.id),
       Link.new("listens", heard.id, last.id),
       Link.new("writes", heard.id, table.id) | publishes
     ] ++ links}
  end

  defp many_contracts(artifact, type, {concept, technology}, name, count) do
    for i <- 1..count do
      contract = SdmapSpec.Contract.attribute(concept, technology, nil, "#{name}#{i}")

      Element.new(type, "app", "#{technology} - #{name}#{i}",
        name: "#{name}#{i}",
        parent: artifact.id,
        attributes: %{"contract" => contract, "shape" => "table"}
      )
    end
  end

  # Clinic.open() calls Clinics.find(), whose result reaches 100 classes, each
  # with the two after it, and reads the first of 70 tables, joined likewise.
  defp many_classes_map do
    artifact = Element.new("artifact", "app", "artifact", name: "clinic 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])

    parts =
      for i <- 0..99 do
        refs = for n <- [2 * i + 1, 2 * i + 2], n < 100, do: n

        %{
          fixture_class(package, "Part#{i}", [])
          | attributes: %{
              "kind" => "class",
              "fields" =>
                for(n <- refs, do: %{"name" => "part#{n}", "type" => "com.clinic.Part#{n}"})
            }
        }
      end

    service = fixture_class(package, "Clinic", [])
    repository = fixture_class(package, "Clinics", [])
    classes = [service, repository]

    beans =
      for {c, s} <- Enum.zip(classes, ~w(service repository)), do: fixture_bean(artifact, c, s)

    open =
      fixture_method(service, "open()", "public", %{
        "control_flow" => flow([call_node("com.clinic.Clinics#find()", 5)])
      })

    find = fixture_method(repository, "find()", "public", %{"returns" => "com.clinic.Part0"})

    tables =
      for i <- 0..69 do
        table = shop_table(artifact, "table#{i}", [{"id", "bigint"}])
        refs = for n <- [2 * i + 1, 2 * i + 2], n < 70, do: "table#{n}"
        put_in(table.attributes["sql"]["references"], refs)
      end

    links =
      [
        Link.new("calls", open.id, find.id, %{"order" => 0}),
        Link.new("reads", find.id, hd(tables).id, %{"order" => 0})
      ] ++
        for {b, c} <- Enum.zip(beans, classes), do: Link.new("represents", b.id, c.id)

    {[artifact, package, open, find] ++ classes ++ parts ++ beans ++ tables, links}
  end

  # Customer, mapped to the table customers (proven), and estimated
  # similar to CustomerDto and, less, to CustomerAudit.
  defp similar_map do
    artifact = Element.new("artifact", "app", "artifact", name: "shop 1.0")
    package = Element.new("namespace", "app", "com.clinic", parent: artifact.id, layers: ["java"])
    customer = fixture_class(package, "Customer", ~w(id name email))
    dto = fixture_class(package, "CustomerDto", ~w(customerId fullName email))
    audit = fixture_class(package, "CustomerAudit", ~w(id note))

    table =
      Element.new("dataset", "app", "sql shop customers",
        name: "customers",
        parent: artifact.id,
        layers: ["database"],
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("data", "sql", "shop", "customers"),
          "shape" => "table",
          "sql" => %{"columns" => [%{"name" => "id"}, %{"name" => "name"}]}
        }
      )

    estimate = fn a, b, value, pairs ->
      [first, _] = Enum.sort([a.id, b.id])
      pairs = if first == a.id, do: pairs, else: Enum.map(pairs, &swap/1)

      SdmapSdk.Inference.new("similar", [a.id, b.id], value, "schema_matching", "rules 1", %{
        "fields" => for({f, s} <- pairs, do: %{"first" => f, "second" => s, "value" => 90})
      })
    end

    inferences = [
      estimate.(customer, dto, 83, [
        {"id", "customerId"},
        {"name", "fullName"},
        {"email", "email"}
      ]),
      estimate.(customer, audit, 52, [{"id", "id"}]),
      SdmapSdk.Inference.new(
        "family",
        [customer.id, dto.id, table.id],
        83,
        "schema_matching",
        "rules 1",
        %{
          "meanings" => [
            meaning("id", [{customer, "id"}, {dto, "customerId"}, {table, "id"}]),
            meaning("name", [{customer, "name"}, {dto, "fullName"}, {table, "name"}]),
            meaning("email", [{customer, "email"}, {dto, "email"}])
          ]
        }
      )
    ]

    links = [Link.new("maps", customer.id, table.id)]
    {[artifact, package, customer, dto, audit, table], links, inferences}
  end

  defp swap({x, y}), do: {y, x}

  defp meaning(name, fields) do
    %{
      "name" => name,
      "fields" =>
        fields
        |> Enum.map(fn {e, f} -> %{"element" => e.id, "field" => f} end)
        |> Enum.sort_by(&{&1["element"], &1["field"]})
    }
  end

  # operation01() has a long control flow, operation02() calls Audit#log().
  defp operation_extra(1, owners), do: %{"control_flow" => long_flow(owners)}

  defp operation_extra(2, _owners),
    do: %{"control_flow" => flow([call_node("com.clinic.Audit#log()", 50)])}

  defp operation_extra(_i, _owners), do: %{}

  # The control flow of importOwners(): a helper, a getter, a loop over
  # calls of another bean, an own behaviour, the JDK and a setter in a
  # protected region, then a branch that creates an owner and saves it, or
  # throws.
  defp import_flow do
    call = fn m, line -> %{"kind" => "call", "method" => "com.clinic." <> m, "line" => line} end

    nodes = [
      %{"kind" => "initial"},
      call.("ClinicService#check()", 10),
      call.("ClinicSettings#getPagesize()", 11),
      %{"kind" => "merge"},
      %{"kind" => "decision", "condition" => "hasNext()", "line" => 12},
      call.("OwnerRepository#query1()", 13),
      call.("ClinicService#operation05()", 14),
      %{"kind" => "call", "method" => "java.util.List#add(Ljava/lang/Object;)Z", "line" => 15},
      call.("ClinicSettings#setDefaultcity()", 16),
      %{"kind" => "decision", "computed" => true, "line" => 18},
      %{"kind" => "create", "class" => "com.clinic.Owner", "line" => 19},
      %{"kind" => "write", "class" => "com.clinic.Owner", "field" => "name", "line" => 19},
      call.("PetRepository#save2()", 20),
      %{"kind" => "throw", "line" => 22},
      %{"kind" => "return", "line" => 23},
      %{"kind" => "final"}
    ]

    edges =
      [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5, "true"}, {4, 9, "false"}, {5, 6}, {6, 7}, {7, 8}] ++
        [{8, 3}, {9, 10, "true"}, {9, 13, "false"}, {10, 11}, {11, 12}, {12, 14}, {14, 15}]

    %{
      "nodes" => nodes,
      "edges" =>
        Enum.map(edges, fn
          {f, t} -> %{"from" => f, "to" => t}
          {f, t, g} -> %{"from" => f, "to" => t, "guard" => g}
        end),
      "regions" => [
        %{
          "nodes" => [5, 6, 7, 8],
          "handler" => 13,
          "exception" => "java.lang.IllegalStateException"
        }
      ],
      "truncated" => false
    }
  end

  # The flow of the helper check(): a branch that queries the owners or
  # calls a lambda, then check() again.
  # The flow of importAll(): its helper validate() and a method that the
  # map does not hold (declared in a library type), where the map ends,
  # in one internal step; the service, then the notifiers and the auditor
  # through their interfaces, then that method again, alone.
  defp handler_flow do
    flow([
      %{"kind" => "call", "method" => "com.clinic.ImportController#validate()", "line" => 49},
      %{
        "kind" => "call",
        "method" => "com.clinic.Listener#accept(Ljava/lang/Object;)V",
        "line" => 49
      },
      %{"kind" => "call", "method" => "com.clinic.ClinicService#importOwners()", "line" => 50},
      %{
        "kind" => "call",
        "method" => "com.clinic.Notifier#notify()",
        "dispatch" => true,
        "line" => 51
      },
      %{
        "kind" => "call",
        "method" => "com.clinic.Auditor#audit()",
        "dispatch" => true,
        "line" => 52
      },
      %{
        "kind" => "call",
        "method" => "com.clinic.Listener#accept(Ljava/lang/Object;)V",
        "line" => 53
      }
    ])
  end

  defp check_flow do
    flow([
      %{"kind" => "decision", "condition" => "valid()", "line" => 30},
      %{"kind" => "call", "method" => "com.clinic.OwnerRepository#query2()", "line" => 31},
      %{
        "kind" => "call",
        "method" => "com.clinic.ClinicService#lambda$check$0()",
        "lambda" => true,
        "line" => 32
      },
      %{"kind" => "call", "method" => "com.clinic.ClinicService#check()", "line" => 33}
    ])
  end

  defp lambda_flow do
    flow([
      %{"kind" => "call", "method" => "java.util.List#add(Ljava/lang/Object;)Z", "line" => 34},
      %{"kind" => "call", "method" => "java.util.Map#clear()V", "line" => 35}
    ])
  end

  # The flow of query1(): the JDK, then a branch.
  defp query_flow do
    flow([
      %{
        "kind" => "call",
        "method" => "java.util.Map#get(Ljava/lang/Object;)Ljava/lang/Object;",
        "line" => 40
      },
      %{"kind" => "decision", "condition" => "found()", "line" => 41}
    ])
  end

  defp call_node(method, line), do: %{"kind" => "call", "method" => method, "line" => line}

  # A flow from an initial node through `nodes` to a final node; a
  # decision's "false" path leads past the node after it.
  defp flow(nodes) do
    all = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    last = length(all) - 1

    edges =
      for {n, i} <- Enum.with_index(all), i < last, reduce: [] do
        acc ->
          if n["kind"] == "decision",
            do: acc ++ [{i, i + 1, "true"}, {i, min(i + 2, last), "false"}],
            else: acc ++ [{i, i + 1}]
      end

    %{
      "nodes" => all,
      "edges" =>
        Enum.map(edges, fn
          {f, t} -> %{"from" => f, "to" => t}
          {f, t, g} -> %{"from" => f, "to" => t, "guard" => g}
        end),
      "regions" => [],
      "truncated" => false
    }
  end

  # A long control flow: 40 steps, every fifth a branch whose two paths
  # join again, and a loop back over the whole.
  defp long_flow(owners) do
    steps =
      for i <- 1..40 do
        if rem(i, 5) == 0,
          do: %{"kind" => "decision", "condition" => "step#{i}()", "line" => i},
          else: %{
            "kind" => "call",
            "method" => owners.key <> "#query#{rem(i, 30) + 1}()",
            "line" => i
          }
      end

    nodes = [%{"kind" => "initial"}, %{"kind" => "merge"}] ++ steps ++ [%{"kind" => "final"}]
    last = length(nodes) - 1

    edges =
      for i <- 1..40, reduce: [{0, 1}, {1, 2}] do
        acc ->
          n = i + 1
          next = if i == 40, do: last, else: n + 1

          if rem(i, 5) == 0 and i < 40,
            do: acc ++ [{n, next, "true"}, {n, min(next + 1, last - 1), "false"}],
            else: acc ++ [{n, next}]
      end

    edges = edges ++ [{last - 1, 1, "again"}]

    %{
      "nodes" => nodes,
      "edges" =>
        edges
        |> Enum.uniq()
        |> Enum.map(fn
          {f, t} -> %{"from" => f, "to" => t}
          {f, t, g} -> %{"from" => f, "to" => t, "guard" => g}
        end),
      "regions" => [],
      "truncated" => false
    }
  end

  # 70 calls of importOwners(), the same ones every run.
  defp import_targets(helper, ops, accessors, owner_methods) do
    for i <- 0..69, uniq: true do
      cond do
        i == 10 -> helper
        rem(i, 9) == 4 -> Enum.at(ops, rem(i, 22))
        rem(i, 7) == 3 -> Enum.at(accessors, rem(i, 8))
        true -> Enum.at(owner_methods, rem(i, 30))
      end
    end
  end

  defp fixture_class(package, name, fields) do
    Element.new("unit", "app", "com.clinic." <> name,
      name: name,
      parent: package.id,
      layers: ["java"],
      attributes: %{
        "kind" => "class",
        "access" => ["public"],
        "fields" =>
          for(
            f <- fields,
            do: %{"name" => f, "type" => "java.lang.String", "access" => ["private"]}
          )
      }
    )
  end

  defp fixture_method(class, name, access, extra \\ %{}) do
    Element.new("function", "app", class.key <> "#" <> name,
      name: name,
      parent: class.id,
      layers: ["java"],
      attributes:
        Map.merge(
          %{"access" => [access], "parameters" => [], "returns" => "void", "annotations" => []},
          extra
        )
    )
  end

  # A getter and a setter for each field.
  defp fixture_accessors(class, fields) do
    for f <- fields, {prefix, kind} <- [{"get", "read"}, {"set", "write"}] do
      fixture_method(class, prefix <> String.capitalize(f) <> "()", "public", %{
        "property" => %{"name" => f, "access" => kind}
      })
    end
  end

  defp fixture_interface(package, name) do
    %{
      fixture_class(package, name, [])
      | attributes: %{"kind" => "interface", "access" => ["public", "abstract"]}
    }
  end

  defp fixture_abstract_method(interface, name) do
    method = fixture_method(interface, name, "public")
    %{method | attributes: %{method.attributes | "access" => ["public", "abstract"]}}
  end

  defp fixture_bean(artifact, class, stereotype) do
    Element.new("component", "app", class.key,
      name: class.name,
      parent: artifact.id,
      layers: ["spring"],
      attributes: %{"framework" => "spring", "stereotypes" => [stereotype]}
    )
  end

  defp fixture_calls(from, tos) do
    for {to, i} <- Enum.with_index(tos), do: Link.new("calls", from.id, to.id, %{"order" => i})
  end

  # Packages of classes with fields and methods. Class c of package p uses
  # classes c/2 and c/3 of its package and class c of package p/2, so uses
  # go up a few levels, as in real code.
  @doc false
  def large(packages, classes_per_package) do
    artifact = Element.new("artifact", "app", "artifact", name: "large-app 1.0")

    {elements, links} =
      for p <- 1..packages, reduce: {[artifact], []} do
        {elements, links} ->
          {package_elements, package_links} = large_package(p, classes_per_package, artifact)
          {package_elements ++ elements, package_links ++ links}
      end

    {elements, Enum.uniq_by(links, &Link.sort_key/1)}
  end

  defp large_package(p, classes_per_package, artifact) do
    package =
      Element.new("namespace", "app", "com.example.p#{p}", parent: artifact.id, layers: ["java"])

    parts = for c <- 1..classes_per_package, do: large_class(p, c, package)

    {[package | Enum.flat_map(parts, &elem(&1, 0))], Enum.flat_map(parts, &elem(&1, 1))}
  end

  defp large_class(p, c, package) do
    key = "com.example.p#{p}.Class#{c}"

    fields =
      for f <- 1..3,
          do: %{"name" => "field#{f}", "type" => "java.lang.String", "access" => ["private"]}

    class =
      Element.new("unit", "app", key,
        name: "Class#{c}",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "access" => ["public"], "fields" => fields}
      )

    methods =
      for m <- 1..5 do
        Element.new("function", "app", "#{key}#method#{m}()V",
          name: "method#{m}()",
          parent: class.id,
          layers: ["java"],
          attributes: %{"access" => ["public"], "parameters" => [], "returns" => "void"}
        )
      end

    targets = [
      "com.example.p#{p}.Class#{max(div(c, 2), 1)}",
      "com.example.p#{p}.Class#{max(div(c, 3), 1)}",
      "com.example.p#{max(div(p, 2), 1)}.Class#{c}"
    ]

    links =
      for t <- targets, t != key do
        Link.new("references", class.id, Element.new("unit", "app", t).id)
      end

    {[class | methods], links}
  end

  # The sample app with interceptors that a framework provides
  # (security, transactions, a cache) and one of its own code (an audit
  # filter), attached as the analyzers of SDMap will attach them.
  defp aspects_map do
    {elements, links} = sample_app()
    by_key = Map.new(elements, &{&1.key, &1})
    artifact = Enum.find(elements, &(&1.type == "artifact"))
    show = by_key["io.sdmap.sample.owner.OwnerController#show(J)Ljava/lang/String;"]
    service = by_key["io.sdmap.sample.owner.OwnerService"]
    find = by_key["io.sdmap.sample.owner.OwnerRepository#findById(J)Ljava/util/Optional;"]
    page = Enum.find_value(links, &(&1.type == "exposes" and &1.from == show.id and &1.to))

    framework =
      SdmapSdk.Aspect.framework_interceptors(
        artifact,
        [
          %{framework: "spring", concern: "security", name: "Security", mechanism: "pipeline"},
          %{
            framework: "spring",
            concern: "transaction",
            name: "Transactions",
            mechanism: "proxy"
          },
          %{framework: "spring", concern: "caching", name: "Caching", mechanism: "proxy"}
        ],
        %{}
      )

    package = by_key["io.sdmap.sample"] || Enum.find(elements, &(&1.type == "namespace"))

    filter_class =
      Element.new("unit", artifact.source, "io.sdmap.sample.web.AuditFilter",
        name: "AuditFilter",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class"}
      )

    do_filter =
      Element.new(
        "function",
        artifact.source,
        "io.sdmap.sample.web.AuditFilter#doFilter(Ljakarta/servlet/ServletRequest;Ljakarta/servlet/ServletResponse;Ljakarta/servlet/FilterChain;)V",
        name: "doFilter(ServletRequest, ServletResponse, FilterChain)",
        parent: filter_class.id,
        layers: ["java"]
      )

    # The filter notes each request in a topic, and some in a table.
    [accesses] = many_contracts(artifact, "channel", {"message", "kafka"}, "accesses", 1)
    [denials] = many_contracts(artifact, "dataset", {"data", "sql"}, "denials", 1)

    noted = [
      Link.new("publishes", do_filter.id, accesses.id),
      Link.new("writes", do_filter.id, denials.id, %{"runs" => "possible"})
    ]

    id = &SdmapSdk.Aspect.id(artifact, "spring", &1)

    intercepts = [
      SdmapSdk.Aspect.intercepts(id.("security"), page,
        side: "in",
        phase: "before",
        mechanism: "pipeline",
        binding: "pattern",
        pattern: "/owners/**",
        settings: %{"security" => %{"rule" => "hasRole('OWNER')"}}
      ),
      SdmapSdk.Aspect.intercepts(do_filter.id, page,
        side: "in",
        phase: "around",
        mechanism: "pipeline",
        binding: "global",
        order: 10
      ),
      SdmapSdk.Aspect.intercepts(id.("transaction"), service.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        settings: %{"transaction" => %{"propagation" => "requires_new"}}
      ),
      SdmapSdk.Aspect.intercepts(id.("caching"), find.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        settings: %{"caching" => %{"cache" => "owners"}}
      )
    ]

    # show also records the visit over gRPC, through the channel "audit",
    # whose client interceptor TracingInterceptor.interceptCall runs round
    # the call.
    channel =
      Element.new("component", artifact.source, "grpc_spring channel audit",
        name: "audit",
        parent: artifact.id,
        layers: ["setup"]
      )

    record =
      Element.new("operation", artifact.source, "grpc - audit.v1.Audit/Record",
        name: "audit.v1.Audit/Record",
        parent: artifact.id,
        attributes:
          Map.put(
            SdmapSdk.Grpc.names("audit.v1.Audit/Record"),
            "contract",
            SdmapSpec.Contract.attribute("call", "grpc", nil, "audit.v1.Audit/Record")
          )
      )

    tracing_class =
      Element.new("unit", artifact.source, "io.sdmap.sample.web.TracingInterceptor",
        name: "TracingInterceptor",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class"}
      )

    intercept_call =
      Element.new(
        "function",
        artifact.source,
        "io.sdmap.sample.web.TracingInterceptor#interceptCall(Lio/grpc/MethodDescriptor;Lio/grpc/CallOptions;Lio/grpc/Channel;)Lio/grpc/ClientCall;",
        name: "interceptCall(MethodDescriptor, CallOptions, Channel)",
        parent: tracing_class.id,
        layers: ["java"]
      )

    client = [
      Link.new("requests", show.id, record.id, %{"clients" => [channel.id]}),
      SdmapSdk.Aspect.intercepts(intercept_call.id, channel.id,
        phase: "around",
        mechanism: "pipeline",
        binding: "registration",
        stage: "invocation"
      )
    ]

    {timing, timed} = timing_aspect(by_key, artifact, package)

    {elements ++
       framework ++
       [filter_class, do_filter, accesses, denials, channel, record, tracing_class] ++
       [intercept_call | timing], links ++ intercepts ++ noted ++ client ++ timed}
  end

  # An aspect with advice round OwnerRepository.findAll and findById, which
  # archives owners before and after it goes on, and with advice that runs
  # after findAll and archives them too.
  defp timing_aspect(by_key, artifact, package) do
    repository = "io.sdmap.sample.owner.OwnerRepository"

    [all, find, archive] =
      for m <- [
            "findAll()Ljava/util/List;",
            "findById(J)Ljava/util/Optional;",
            "archiveInactive()I"
          ],
          do: by_key[repository <> "#" <> m]

    class =
      Element.new("unit", artifact.source, "io.sdmap.sample.web.TimingAspect",
        name: "TimingAspect",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class"}
      )

    bean =
      Element.new("component", artifact.source, class.key,
        name: "TimingAspect",
        parent: artifact.id,
        layers: ["spring"],
        attributes: by_key[repository].attributes
      )

    call = &%{"kind" => "call", "method" => &1}

    nodes = [
      %{"kind" => "initial"},
      call.(archive.key),
      call.("x.Point#proceed()V"),
      call.(archive.key)
    ]

    nodes = nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 0..4, do: %{"from" => i, "to" => i + 1}

    [time, done] =
      for {name, attributes} <- [
            {"time",
             %{
               "access" => ["public"],
               "steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [2]}]
             }},
            {"done", %{}}
          ] do
        Element.new("function", artifact.source, "#{class.key}##{name}()V",
          name: "#{name}()",
          parent: class.id,
          layers: ["java"],
          attributes:
            Map.put(attributes, "control_flow", %{
              "nodes" => nodes,
              "edges" => edges,
              "regions" => [],
              "truncated" => false
            })
        )
      end

    intercepts = fn code, to, phase, order ->
      SdmapSdk.Aspect.intercepts(code.id, to.id, phase: phase, mechanism: "proxy", order: order)
    end

    {[class, bean, time, done],
     [
       Link.new("represents", bean.id, class.id),
       Link.new("calls", time.id, archive.id),
       Link.new("calls", done.id, archive.id),
       Link.new("writes", archive.id, by_key["sql io.sdmap:sample-app owners"].id),
       intercepts.(time, all, "around", 1),
       intercepts.(done, all, "after", 2),
       intercepts.(time, find, "around", 1)
     ]}
  end
end
