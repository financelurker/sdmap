# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliImpactTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCli.Query.Impact
  alias SdmapCore.Query.Dispatched
  alias SdmapSdk.{Element, Link}

  # An order flow: POST /orders and the Kafka topic cart.checked-out start
  # OrderService.place, which reads customers, may reject the order,
  # reserves each item in a loop, requests a payment, throws if it fails,
  # writes the order and announces express orders, which a listener ships.
  @fixture Path.expand("../../plugins/jar/test/fixtures/order-app/order-app.jar", __DIR__)
  @golden Path.expand("golden/order-app.queries.txt", __DIR__)
  @service "function:io.sdmap.orders.order.OrderService#place(Ljava/lang/String;)Z"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-impact-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    config = %{
      "config_version" => "0.1.0",
      "name" => "Orders",
      "snapshot" => "sdmap/snapshot",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "app.jar"}
        }
      ],
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])
    on_exit(fn -> File.rm_rf!(dir) end)
    %{config: path}
  end

  defp run(args) do
    parent = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(parent, {:code, SdmapCli.run(args)}) end)
        send(parent, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    {code, stdout, stderr}
  end

  test "a build gives the same map and the same cache on one core and on several", context do
    dir = Path.dirname(context.config)
    online = System.schedulers_online()
    on_exit(fn -> :erlang.system_flag(:schedulers_online, online) end)

    [one, several] =
      for cores <- [1, max(online, 2)] do
        :erlang.system_flag(:schedulers_online, min(cores, System.schedulers()))
        File.rm_rf!(Path.join(dir, "sdmap/cache"))
        {0, _, _} = run(["build", "--config", context.config])
        [cache] = Path.wildcard(Path.join(dir, "sdmap/cache/map-*"))
        json = Path.wildcard(Path.join(dir, "sdmap/json/**/*.json"))
        assert json != []
        for file <- [cache | json], do: {file, File.read!(file)}
      end

    assert one == several
    assert Enum.any?(several, fn {_, content} -> content =~ ~s("usage":) end)
  end

  test "every output says the same of where a flow ends", context do
    dir = Path.join(Path.dirname(context.config), "ends")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))
    config = context.config |> File.read!() |> JSON.decode!()

    outputs = [
      %{"type" => "webmap", "path" => "webmap"},
      %{"type" => "mermaid", "path" => "mermaid", "options" => %{"sequence_depth" => 5}}
    ]

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(%{config | "outputs" => outputs}))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])

    method = String.replace_prefix(@service, "function:", "")

    for args <- [
          ["query", "impact", @service],
          ["query", "chain", @service],
          ["query", "chain", @service, "--view", "code"],
          ["diagram", "sequence", method, "--depth", "5"],
          ["diagram", "sequence", method, "--view", "code", "--depth", "5"]
        ] do
      {0, text, _} = run(args ++ ["--config", path])
      assert text =~ "no listener in the map"
      # In the abstract diagram, the name of the participant says it.
      assert text =~ "no provider in the map" or text =~ "outside the map"
    end

    for folder <- ["webmap", "mermaid"] do
      files = Path.wildcard(Path.join(dir, folder <> "/**/*.{js,md}"))

      text =
        files |> Enum.reject(&(Path.basename(&1) == "uml.js")) |> Enum.map_join(&File.read!/1)

      assert text =~ "no listener in the map"
      assert text =~ "no provider in the map"
    end

    {0, json, _} =
      run(["query", "chain", @service, "--view", "code", "--format", "json", "--config", path])

    ends =
      for %{"end" => "no_provider"} = s <- JSON.decode!(json)["results"], do: s["element"]["name"]

    assert ends == ["orders.rejected", "POST /payments"]
  end

  test "every output says of a table that only SQL names it, and its schema if need be",
       context do
    dir = Path.join(Path.dirname(context.config), "known-from")
    File.mkdir_p!(dir)
    jar = "../../plugins/jar/test/fixtures/jdbc-app/jdbc-app.jar"
    File.cp!(Path.expand(jar, __DIR__), Path.join(dir, "app.jar"))
    config = context.config |> File.read!() |> JSON.decode!()
    config = %{config | "outputs" => [%{"type" => "webmap", "path" => "map"}]}
    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])

    find = "function:io.sdmap.purchases.Invoices#find()Ljava/util/List;"
    note = "account (known only from SQL)"

    for query <- ["impact", "chain"] do
      {0, stdout, _} = run(["query", query, find, "--config", path])
      assert stdout =~ note
      # A schema file creates this one.
      assert stdout =~ "customer"
      refute stdout =~ "customer (known"
    end

    {0, stdout, _} = run(["query", "find", "account", "--config", path])
    assert stdout =~ note

    entry = String.replace_prefix(find, "function:", "")
    {0, stdout, _} = run(["diagram", "sequence", entry, "--config", path])
    assert stdout =~ "account #40;known only from SQL#41;"

    # Two schemas have a table `invoice`.
    other = "archive.invoice (known only from SQL)"
    archive = "io.sdmap.purchases.Invoices#archive()V"
    {0, stdout, _} = run(["query", "impact", "function:" <> archive, "--config", path])
    assert stdout =~ other
    {0, stdout, _} = run(["diagram", "sequence", archive, "--config", path])
    assert stdout =~ "archive.invoice #40;known only from SQL#41;"

    # The elements with their links, and the diagrams.
    for folder <- ["e", "d"], text <- [note, other] do
      files = Path.wildcard(Path.join(dir, "map/uml/#{folder}/*.js"))
      assert Enum.any?(files, &(File.read!(&1) =~ text)), folder
    end
  end

  test "a call does what the constants decide that it gives, in every output", context do
    dir = Path.join(Path.dirname(context.config), "given")
    File.mkdir_p!(dir)
    jar = "../../plugins/jar/test/fixtures/jdbc-app/jdbc-app.jar"
    File.cp!(Path.expand(jar, __DIR__), Path.join(dir, "app.jar"))
    config = context.config |> File.read!() |> JSON.decode!()
    config = %{config | "outputs" => [%{"type" => "webmap", "path" => "map"}]}
    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])

    only_sql = " (known only from SQL)"
    [invoice, archive, account] = for t <- ~w(invoice archive.invoice account), do: t <> only_sql

    for {method, effects} <- [
          {"keep(J)V", ["write " <> invoice]},
          {"drop(J)V", ["write " <> archive]},
          # The caller of `ask` decides.
          {"ask(JZ)V", ["write #{archive} (conditional)", "write #{invoice} (conditional)"]},
          {"month()V",
           ["read " <> invoice, "write " <> archive, "read purchase", "write " <> invoice]},
          {"post(J)V", ["write " <> invoice, "write " <> account]}
        ] do
      entry = "io.sdmap.purchases.Closing#" <> method
      {0, stdout, _} = run(["query", "impact", "function:" <> entry, "--config", path])
      [_, found] = String.split(stdout, "## effects\n")
      found = found |> String.replace("«sql» ", "") |> String.split("\n", trim: true)
      assert found == Enum.map(effects, &("- " <> &1)), method

      {0, sequence, _} = run(["diagram", "sequence", entry, "--config", path])
      branches? = method == "ask(JZ)V"
      assert sequence =~ "alt" == branches?, sequence

      {0, chain, _} = run(["query", "chain", "function:" <> entry, "--config", path])
      assert chain =~ "archive.invoice" == Enum.any?(effects, &(&1 =~ archive)), chain
    end
  end

  test "a call with one of two texts does what one of them says", context do
    dir = Path.join(Path.dirname(context.config), "choices")
    File.mkdir_p!(dir)
    jar = "../../plugins/jar/test/fixtures/messaging-app/messaging-app.jar"
    File.cp!(Path.expand(jar, __DIR__), Path.join(dir, "app.jar"))
    config = context.config |> File.read!() |> JSON.decode!()
    path = Path.join(dir, "sdmap.json")

    views = [
      %{"name" => "contracts", "abstractions" => ["call", "message", "data"]},
      %{"name" => "code"}
    ]

    File.write!(path, JSON.encode!(Map.put(config, "views", views)))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])
    paid = "io.sdmap.messaging.Notifier#paid(Z)V"

    for view <- ["contracts", "code"] do
      options = ["--config", path, "--view", view]
      {0, stdout, _} = run(["diagram", "sequence", paid] ++ options)
      assert [_, first, second] = String.split(stdout, ["  alt one of 2 texts\n", "  else\n"])
      assert length(String.split(first, "publish")) == 2
      assert length(String.split(second, "publish")) == 2

      {0, stdout, _} = run(["query", "impact", "function:" <> paid] ++ options)
      assert stdout =~ "receipts (possible"
      assert stdout =~ "reminders (possible"
    end

    {0, stdout, _} = run(["query", "chain", "function:" <> paid, "--config", path])
    assert stdout =~ "with some of its texts", stdout
  end

  # The panel "Data flow" of the web map and `query impact` answer from which
  # entries data is read and written, also where a chain goes on from an
  # event to the code that sends it.
  for {name, app, least} <- [
        {"tables", "../../plugins/jar/test/fixtures/jdbc-app/jdbc-app.jar", 11},
        {"events", "../../plugins/jar/test/fixtures/order-app/order-app.jar", 1}
      ] do
    test "the web map and the query name the same entries for each dataset: #{name}", context do
      dir = Path.join(Path.dirname(context.config), unquote(name))
      File.mkdir_p!(dir)
      File.cp!(Path.expand(unquote(app), __DIR__), Path.join(dir, "app.jar"))
      config = context.config |> File.read!() |> JSON.decode!()
      config = %{config | "outputs" => [%{"type" => "webmap", "path" => "map"}]}
      path = Path.join(dir, "sdmap.json")
      File.write!(path, JSON.encode!(config))
      {0, _, _} = run(["acquire", "--config", path])
      {0, _, _} = run(["build", "--config", path])
      {:ok, _, built} = SdmapCore.build_map(path, SdmapCli.plugins(), cache: :only)
      links = Dispatched.mark(built.links, built.call_targets)

      shown =
        for file <- Path.wildcard(Path.join(dir, "map/uml/e/*.js")),
            [_, json] = Regex.run(~r/^[^(]*\(\d+,(.*)\);?\s*$/s, File.read!(file)),
            %{"element" => %{"type" => "dataset", "key" => key}} = flow <- [JSON.decode!(json)] do
          entries =
            for [_, entry | _] <- flow["produced"] ++ flow["consumed"], entry != nil do
              flow["names"] |> Enum.at(entry) |> List.last()
            end

          {:ok, impact} = SdmapCore.Query.impact(built.elements, links, "dataset:" <> key, [])

          assert Enum.sort(Enum.uniq(entries)) ==
                   Enum.sort(for t <- impact.upstream.items, do: t.entry.name)

          entries
        end

      assert shown |> List.flatten() |> length() >= unquote(least)
    end
  end

  test "a line of many entries names the first ones, and all with --details" do
    entries = for n <- 1..7, do: Element.new("operation", "app", "GET /#{n}", name: "GET /#{n}")
    paid = %{"static" => "x.Status#PAID"}
    changes = for e <- entries, do: %{"entry" => e.id, "from" => %{"any" => true}, "to" => paid}
    usage = %{"fields" => [%{"field" => "status", "changes" => changes}]}

    orders =
      Element.new("dataset", "app", "orders", name: "orders", attributes: %{"usage" => usage})

    {:ok, result} = SdmapCore.Query.impact([orders | entries], [], "orders", [])
    text = &Enum.drop_while(Impact.impact_text(&1, fn e -> e.name end, 5), fn l -> l != &2 end)
    names = for n <- 1..7, do: "  - «operation» GET /#{n}"

    assert text.(result, "- any → PAID") ==
             ["- any → PAID" | Enum.take(names, 3)] ++
               ["  - … and 4 more, list them with --details"]

    assert text.(Map.put(result, :details, true), "- any → PAID") == ["- any → PAID" | names]

    of_status = fn limit ->
      json = Impact.impact_json(result, limit)
      %{"items" => [item]} = List.last(json["lifecycle"])
      {item["text"], item["entry"], length(item["items"]), json["truncated"]}
    end

    assert of_status.(5) == {"any → PAID", nil, 5, true}
    assert of_status.(7) == {"any → PAID", nil, 7, false}
  end

  test "impact says what entries do to a table, and what an entry runs after" do
    [new, paid] = for name <- ["NEW", "PAID"], do: %{"static" => "x.Status##{name}"}
    http = %{"contract" => %{"technology" => "http"}}
    entry = &Element.new("operation", "app", &1, name: &1, attributes: http)
    [post, pay] = [entry.("POST /orders"), entry.("POST /pay")]
    code = Element.new("function", "app", "x.App#run()", name: "run()")
    does = &%{"entry" => &1.id, "operations" => [&2]}

    changes = [
      %{"entry" => post.id, "from" => %{"absent" => true}, "to" => new},
      %{"entry" => pay.id, "from" => new, "to" => paid}
    ]

    usage = %{
      "accesses" => [does.(post, "create"), does.(pay, "read"), does.(pay, "update")],
      "fields" => [%{"field" => "status", "changes" => changes}]
    }

    orders =
      Element.new("dataset", "app", "orders", name: "orders", attributes: %{"usage" => usage})

    needs = [%{"dataset" => orders.id, "field" => "status", "in" => [new]}]
    links = [Link.new("exposes", code.id, pay.id, %{"runs_after" => needs})]

    text = fn ref, limit ->
      {:ok, result} = SdmapCore.Query.impact([post, pay, code, orders], links, ref, [])
      Impact.impact_text(result, & &1.name, limit)
    end

    assert Enum.drop(text.("orders", 2), 4) == [
             "",
             "## accesses",
             "",
             "- create: «http» POST /orders",
             "- update: «http» POST /pay",
             "- … 1 more; raise --limit for more",
             "",
             "## values of status",
             "",
             "- (new) → NEW: «http» POST /orders",
             "- NEW → PAID: «http» POST /pay"
           ]

    assert ["## runs after", "", need, "# the data that has to be there first" <> _] =
             Enum.take(text.("POST /pay", 50), -4)

    assert need == "- orders.status = NEW: «http» POST /orders"
  end

  test "impact says once what the listeners of several events do alike, in text and in JSON" do
    [send, save, a, b] =
      for n <- ~w(send save a b),
          do: Element.new("function", "app", "x.A##{n}()", name: n <> "()")

    contract = fn type, name, technology ->
      attributes = %{"contract" => %{"technology" => technology}}
      Element.new(type, "app", name, name: name, attributes: attributes)
    end

    events =
      [e1, e2] = for n <- ["Placed", "Shipped"], do: contract.("channel", n, "spring_event")

    tables = [orders, stock] = for n <- ["orders", "stock"], do: contract.("dataset", n, "sql")

    writes = for code <- [send, save], t <- tables, do: Link.new("writes", code.id, t.id)
    publishes = for e <- events, do: Link.new("publishes", send.id, e.id)
    calls = for code <- [a, b], do: Link.new("calls", code.id, save.id, %{"order" => 0})
    listens = [Link.new("listens", a.id, e1.id), Link.new("listens", b.id, e2.id)]
    links = writes ++ publishes ++ calls ++ listens

    {:ok, result} =
      SdmapCore.Query.impact([send, save, a, b] ++ events ++ tables, links, send.key, [])

    assert result |> Impact.impact_text(& &1.name, 50) |> Enum.drop(5) == [
             "## effects",
             "",
             "- publish «spring_event» Placed",
             "  - write «sql» orders (asynchronous, repeated)",
             "  - write «sql» stock (asynchronous, repeated)",
             "- publish «spring_event» Shipped",
             "  - as behind «spring_event» Placed above",
             "- write «sql» orders",
             "- write «sql» stock"
           ]

    json = Impact.impact_json(result, 50)
    assert [%{"through" => %{"name" => "Shipped"}, "as" => %{"name" => "Placed"}}] = json["same"]
    assert for(r <- json["repeated"], do: r["element"]["name"]) == [orders.name, stock.name]
  end

  test "the notes of the analysis are only counted; --verbose lists each" do
    note = fn line, detail, more ->
      Map.merge(%{"code" => "x", "analyzer" => "x", "line" => line, "detail" => detail}, more)
    end

    calls = for i <- 1..22, do: note.(i + 9, "calls #{i}", %{"library" => "com.example.l#{i}"})
    notes = calls ++ [note.(40, "the SQL is not known", %{})]

    text = fn notes, verbose? ->
      code = Element.new("function", "app", "x.App#pay()", name: "pay()")
      code = %{code | attributes: %{"diagnostics" => notes}}
      {:ok, result} = SdmapCore.Query.impact([code], [], code.key, [])
      lines = Impact.impact_text(Map.put(result, :verbose, verbose?), & &1.name, 50)
      Enum.drop_while(lines, &(&1 != "## notes of the analysis"))
    end

    heading = ["## notes of the analysis", ""]

    assert text.(notes, false) ==
             heading ++ ["- 23 notes of the analysis, list them with --verbose"]

    assert text.(tl(calls) -- tl(tl(calls)), false) ==
             heading ++ ["- 1 note of the analysis, show it with --verbose"]

    assert text.([], false) == []

    each = text.(notes, true)
    assert length(each) == 25

    assert "- pay(): line 10: calls 1" in each and
             "- pay(): line 40: the SQL is not known" in each

    assert {:ok, %{verbose: true}} = SdmapCli.Query.check([verbose: true], ["chain", "x"])

    assert {:error, "query show has no option --verbose"} =
             SdmapCli.Query.check([verbose: true], ["show", "x"])
  end

  test "path says which exceptions skip the effects behind the call that may throw them" do
    # try { check(); audit.save(); orders.save(); } catch (IOException e) { }
    call = &%{"kind" => "call", "method" => "x.App##{&1}()", "line" => &2}
    nodes = [%{"kind" => "initial"}, call.("check", 2), call.("audit", 3), call.("save", 4)]
    edges = for {from, to} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}], do: {from, to}

    flow = %{
      "nodes" => nodes ++ [%{"kind" => "merge"}, %{"kind" => "final"}],
      "edges" => for({from, to} <- edges, do: %{"from" => from, "to" => to}),
      "regions" => [%{"nodes" => [1, 2, 3], "handler" => 4, "exception" => "java.io.IOException"}]
    }

    code =
      Element.new("function", "app", "x.App#pay()",
        name: "pay()",
        attributes: %{"control_flow" => flow}
      )

    [audit, orders] = for t <- ~w(audit orders), do: Element.new("dataset", "app", t, name: t)
    write = &Link.new("writes", code.id, &1.id, %{"nodes" => [&2], "lines" => [&2 + 1]})
    links = [write.(audit, 2), write.(orders, 3)]

    {:ok, result} =
      SdmapCore.Query.path([code, audit, orders], links, "x.App#pay()", "orders", [])

    assert ["path\t" <> _, "  unless java.io.IOException is thrown", way, target, summary] =
             Impact.path_text(result, & &1.name, 50)

    assert way =~ "writes audit"
    assert target =~ "← target"
    assert summary == "# 0 decisions must hold, 0 loops, 1 effect on the way"

    assert [%{"items" => [%{"kind" => "unless"} = unless]}] =
             Impact.path_json_result(result, 50)["paths"]

    assert unless["exceptions"] == ["java.io.IOException"]
    assert length(unless["items"]) == 2
  end

  defp query(args, config), do: run(["query" | args] ++ ["--config", config])

  # The snapshot id depends on the time of acquire. Escapes of colors are
  # shown as ␛, so that the golden file reads in any editor.
  defp mask(out) do
    ~r/"snapshot":"[0-9a-f]{64}"/
    |> Regex.replace(out, ~s|"snapshot":"(masked)"|)
    |> String.replace("\e", "␛")
  end

  @queries [
    ["impact", @service],
    ["impact", "POST /orders"],
    ["impact", "orders.placed", "--view", "code"],
    ["impact", "shipments", "--format", "json"],
    ["impact", @service, "--limit", "2"],
    ["impact", "POST /orders", "--color", "always"],
    ["impact", @service, "--details"],
    ["path", "POST /orders", "orders.placed", "--color", "always"],
    ["path", "POST /orders", "orders.placed", "--depth", "2"],
    ["path", "POST /orders", "orders.placed"],
    ["path", "cart.checked-out", "shipments", "--format", "json"],
    ["path", "orders.placed", "POST /orders"],
    ["path", "POST /orders", "POST /orders"],
    ["impact", "component:io.sdmap.orders.inventory.Stock"],
    [
      "path",
      "component:io.sdmap.orders.checkout.CheckoutListener",
      "unit:io.sdmap.orders.inventory.Stock",
      "--view",
      "code"
    ]
  ]

  test "impact and path answer as the golden file says, twice alike", %{config: config} do
    actual =
      Enum.map_join(@queries, "\n", fn args ->
        assert {0, out, err} = query(args, config)
        assert {0, ^out, ^err} = query(args, config)
        stderr = if err == "", do: "", else: "[stderr] " <> err
        "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask(out) <> stderr
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "the ids and keys that --details prints name the same elements", %{config: config} do
    {0, out, ""} = query(["impact", @service, "--details"], config)
    pairs = Regex.scan(~r/id "([0-9a-f]{8})", key "((?:[^"\\]|\\.)*)"/, out)
    assert length(pairs) == 10

    for [_, id, key] <- pairs do
      {0, by_id, ""} = query(["show", id, "--format", "json"], config)
      {0, by_key, ""} = query(["show", key, "--format", "json"], config)
      [%{"element" => element}] = JSON.decode!(by_id)["results"]
      assert String.starts_with?(element["id"], id)
      assert JSON.decode!(by_key)["results"] == JSON.decode!(by_id)["results"]
    end
  end

  test "only impact takes --details", %{config: config} do
    assert {2, "", err} = query(["path", "POST /orders", "shipments", "--details"], config)
    assert err =~ "query path has no option --details"
  end

  test "both views give the same answers; only the names of methods may differ", %{config: config} do
    for args <- [["impact", @service], ["path", "POST /orders", "shipments"]] do
      {0, augmented, ""} = query(args ++ ["--format", "json"], config)
      {0, code, ""} = query(args ++ ["--format", "json", "--view", "code"], config)

      drop_view =
        &(&1 |> JSON.decode!() |> Map.update!("query", fn q -> Map.delete(q, "view") end))

      assert drop_view.(augmented) == drop_view.(code)
    end
  end

  test "the answers of impact hold together", %{config: config} do
    {0, out, ""} = query(["impact", @service, "--format", "json"], config)
    [result] = JSON.decode!(out)["results"]

    # Every effect can be reached by a path, every trigger reaches the
    # element by one: impact lists what path explains.
    for e <- result["downstream"] do
      assert {0, path, ""} = query(["path", @service, e["element"]["key"]], config)
      assert path =~ "← target"
    end

    for t <- result["upstream"] do
      assert {0, path, ""} = query(["path", t["entry"]["key"], @service], config)
      assert path =~ "← target"
    end

    assert Enum.map(result["upstream"], & &1["entry"]["name"]) == [
             "cart.checked-out",
             "POST /orders"
           ]

    refute result["cut"]
    refute out =~ "\e["
  end

  test "impact and path name their errors", %{config: config} do
    assert {2, "", err} = query(["impact", "namespace:io.sdmap.orders.order"], config)
    assert err =~ "cannot start from io.sdmap.orders.order, a namespace"
    assert err =~ "[unsupported_start]"
    assert {2, "", err} = query(["path", "POST /orders"], config)
    assert err =~ "query path needs exactly two elements: FROM TO"
    assert {2, "", err} = query(["path", "POST /orders", "shipments", "--depth", "21"], config)
    assert err =~ "--depth must be from 1 to 20"
    assert {2, "", err} = query(["impact", "POST /orders", "--depth", "2"], config)
    assert err =~ "query impact has no option --depth"
    assert {2, "", err} = query(["impact", "POST /orders", "--color", "yes"], config)
    assert err =~ "--color"
    assert {2, "", err} = query(["chain", "POST /orders", "--color", "always"], config)
    assert err =~ "query chain has no option --color"
    assert {2, "", err} = query(["impact", "POST /orders", "--direction", "in"], config)
    assert err =~ "query impact has no option --direction"
    assert {2, "", err} = query(["path", "nope", "POST /orders"], config)
    assert err =~ "[unknown_element]"
  end

  @words [
    "impact",
    "path",
    "POST /orders",
    "orders.placed",
    "shipments",
    @service,
    "nope",
    "-",
    "--",
    "",
    "--depth",
    "0",
    "1",
    "20",
    "21",
    "-3",
    "x",
    "--limit",
    "--format",
    "json",
    "xml",
    "--view",
    "code",
    "augmented",
    "--type",
    "--direction",
    "--technology",
    "--exported",
    "--bogus",
    "--depth=2",
    "--color",
    "always",
    "never"
  ]

  # A fuzz test without a property library: argument lists drawn with a
  # fixed seed from words that the parser and the queries treat specially.
  test "impact and path never crash: they answer, or name the problem", %{config: config} do
    :rand.seed(:exsss, {20, 26, 12})

    for _ <- 1..80 do
      command = Enum.random(["impact", "path"])
      words = for _ <- 1..:rand.uniform(7)//1, do: Enum.random(@words)
      words = Enum.drop(words, 1)
      {code, out, err} = query([command | words], config)
      assert code in [0, 2], inspect([command | words])

      if code == 2 do
        assert out == ""
        assert err =~ ~r/^error: /, inspect({[command | words], err})
      else
        assert out != "" or err =~ "[no_path]", inspect([command | words])
      end
    end
  end
end
