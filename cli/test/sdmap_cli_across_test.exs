# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliAcrossTest do
  # Changes the environment of the VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @spring "org.springframework"
  @variables ~w(HOME XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR)
  @golden Path.expand("golden/across", __DIR__)

  setup do
    saved = Map.new(@variables, &{&1, System.get_env(&1)})

    on_exit(fn ->
      for {name, value} <- saved,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)
  end

  # Three applications of one system: orders pays at payments over HTTP
  # and tells shipping by a message; payments asks the stock, which two
  # applications serve; shipping asks orders back.
  @apps %{
    "orders" => %{
      client: {"payments", ~s|PostExchange("/payments/{id}")|, "void", "pay"},
      publishes: "orders.paid",
      listens: nil,
      endpoint: {"/orders", ~s|PostMapping("/{id}/pay")|, "pay"},
      services: nil
    },
    "payments" => %{
      client: {"stock", ~s|GetExchange("/items/{id}")|, "Object", "item"},
      publishes: nil,
      listens: nil,
      endpoint: {"/payments", ~s|PostMapping("/{id}")|, "pay"},
      services: %{"http" => ["payments"]}
    },
    "shipping" => %{
      client: {"orders", ~s|GetExchange("/orders/{id}/state")|, "Object", "state"},
      publishes: nil,
      listens: "orders.paid",
      endpoint: {"/items", ~s|GetMapping("/{id}")|, "item"},
      services: nil
    },
    "warehouse" => %{
      client: nil,
      publishes: nil,
      listens: nil,
      endpoint: {"/items", ~s|GetMapping("/{id}")|, "item"},
      services: nil
    }
  }

  # Two applications whose flow leaves one and comes back: orders pays at
  # payments, which tells orders by a message that it is done.
  @round %{
    "orders" => %{
      client: {"payments", ~s|PostExchange("/payments/{id}")|, "void", "pay"},
      publishes: nil,
      listens: "payments.done",
      endpoint: {"/orders", ~s|PostMapping("/{id}/pay")|, "pay"},
      services: nil
    },
    "payments" => %{
      client: nil,
      publishes: "payments.done",
      listens: nil,
      endpoint: {"/payments", ~s|PostMapping("/{id}")|, "pay"},
      services: %{"http" => ["payments"]}
    }
  }

  # Two applications that hand data over by contracts: orders pays at
  # payments with an order as the body, and tells payments by a message.
  @data %{
    "orders" => %{
      client: {"payments", ~s|PostExchange("/payments/{id}")|, "void", "pay"},
      publishes: "orders.paid",
      listens: nil,
      endpoint: {"/orders", ~s|PostMapping("/{id}/pay")|, "pay"},
      services: nil,
      body: {"Order", "Long id; String total; String note;"}
    },
    "payments" => %{
      client: nil,
      publishes: nil,
      listens: "orders.paid",
      endpoint: {"/payments", ~s|PostMapping("/{id}")|, "pay"},
      services: %{"http" => ["payments"]},
      body: {"Payment", "Long id; String total; String currency;"}
    }
  }

  defp frameworks(app) do
    annotation = fn class, members ->
      name = class |> String.split(".") |> List.last()

      {class,
       "import java.lang.annotation.*; @Retention(RetentionPolicy.RUNTIME) " <>
         "public @interface #{name} { #{members} }"}
    end

    if(Map.has_key?(app, :body),
      do: [annotation.("#{@spring}.web.bind.annotation.RequestBody", "")],
      else: []
    ) ++
      [
        annotation.("#{@spring}.stereotype.Service", ""),
        annotation.("#{@spring}.web.bind.annotation.RestController", ""),
        annotation.(
          "#{@spring}.web.service.annotation.HttpExchange",
          ~s|String value() default ""; String url() default "";|
        ),
        annotation.(
          "#{@spring}.kafka.annotation.KafkaListener",
          ~s|String[] topics() default {};|
        ),
        {"#{@spring}.kafka.core.KafkaTemplate",
         "public class KafkaTemplate<K, V> { public Object send(String t, V v) { return null; } }"}
      ] ++
      for(
        name <- ~w(RequestMapping GetMapping PostMapping PathVariable),
        do:
          annotation.("#{@spring}.web.bind.annotation.#{name}", ~s|String[] value() default {};|)
      ) ++
      for(
        name <- ~w(GetExchange PostExchange),
        do:
          annotation.("#{@spring}.web.service.annotation.#{name}", ~s|String value() default "";|)
      )
  end

  defp sources(map, app) do
    p = "com.#{map}"
    path = "@#{@spring}.web.bind.annotation.PathVariable(\"id\") Long id"

    # An application with a body sends and takes it, and sends and listens
    # to it as the message.
    {body, body_class, message} = body(p, app)

    path_body = path <> body

    client =
      case app.client do
        nil ->
          []

        {host, exchange, type, verb} ->
          [
            {"#{p}.Client",
             ~s"""
             @#{@spring}.web.service.annotation.HttpExchange(url = "http://#{host}")
             public interface Client {
               @#{@spring}.web.service.annotation.#{exchange} #{type} #{verb}(#{path_body});
             }
             """}
          ]
      end

    {base, mapping, method} = app.endpoint

    calls =
      Enum.join(
        [
          if(app.client, do: "client.#{elem(app.client, 3)}(#{args(app)});"),
          if(app.publishes, do: ~s|kafka.send("#{app.publishes}", #{sent(app, message)});|)
        ]
        |> Enum.reject(&is_nil/1),
        " "
      )

    fields =
      if(app.client, do: "Client client; ", else: "") <>
        if(app.publishes,
          do: "#{@spring}.kafka.core.KafkaTemplate<String, #{message}> kafka; ",
          else: ""
        )

    listener =
      case app.listens do
        nil ->
          []

        topic ->
          [
            {"#{p}.Listener",
             ~s"""
             @#{@spring}.stereotype.Service public class Listener {
               Work work;
               @#{@spring}.kafka.annotation.KafkaListener(topics = "#{topic}")
               public void on(#{message} m) { work.run(#{received(app)}); }
             }
             """}
          ]
      end

    body_class ++
      client ++
      listener ++
      [
        {"#{p}.Work",
         "@#{@spring}.stereotype.Service public class Work { #{fields}public void run(Long id) { #{calls} } }"},
        {"#{p}.Api",
         ~s"""
         import #{@spring}.web.bind.annotation.*;
         @RestController @RequestMapping("#{base}") public class Api {
           Work work;
           @#{mapping} public void #{method}(#{path_body}) { work.run(id); }
         }
         """}
      ]
  end

  defp body(p, %{body: {name, fields}}) do
    {", @#{@spring}.web.bind.annotation.RequestBody #{p}.#{name} body",
     [{"#{p}.#{name}", "public class #{name} { public #{fields} }"}], "#{p}.#{name}"}
  end

  defp body(_p, _app), do: {"", [], "String"}

  defp args(%{body: {name, _}}), do: "id, new #{name}()"
  defp args(_app), do: "id"

  defp sent(%{body: {name, _}}, _message), do: "new #{name}()"
  defp sent(_app, _message), do: ~s|"" + id|

  defp received(%{body: _}), do: "m.id"
  defp received(_app), do: "Long.valueOf(m)"

  defp add_maps(dir, apps \\ @apps) do
    home = Path.join(dir, "home")
    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", home)
    config_dir = Path.join(home, ".config/sdmap")
    File.mkdir_p!(Path.join(config_dir, "projects"))

    for {map, app} <- apps do
      root = Path.join(dir, map)

      files =
        for {class, code} <- frameworks(app) ++ sources(map, app) do
          path = Path.join([root, "src", String.replace(class, ".", "/") <> ".java"])
          File.mkdir_p!(Path.dirname(path))
          [_, package] = Regex.run(~r/^(.*)\.[^.]+$/, class)
          File.write!(path, "package #{package};\n#{code}\n")
          path
        end

      classes = Path.join(root, "classes")
      args = ~w(-nowarn -proc:none -g -parameters --release 17 -d #{classes}) ++ files
      {_, 0} = System.cmd("javac", args, stderr_to_stdout: true)

      {_, 0} =
        System.cmd("jar", ["--create", "--file", Path.join(root, "app.jar"), "-C", classes, "."])

      doc =
        %{
          "config_version" => "0.1.0",
          "name" => map,
          "sources" => [
            %{
              "id" => "app",
              "type" => "jar",
              "mode" => "refreshed",
              "options" => %{"path" => "app.jar"}
            }
          ],
          "outputs" => [%{"type" => "json"}, %{"type" => "webmap"}, %{"type" => "mermaid"}]
        }
        |> Map.merge(if app.services, do: %{"services" => app.services}, else: %{})

      File.write!(Path.join(config_dir, "projects/#{map}.json"), JSON.encode!(doc))
    end

    File.write!(
      Path.join(config_dir, "config.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "projects" =>
          for(
            map <- apps |> Map.keys() |> Enum.sort(),
            do: %{"name" => map, "path" => Path.join(dir, map)}
          )
      })
    )

    home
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

  # Runs the server of the user in a task, looking at its state file often.
  defp serve do
    Task.async(fn ->
      ExUnit.CaptureLog.capture_log(fn ->
        code = SdmapCli.Server.run("serve", [check_interval: 20], SdmapCli.plugins())
        send(self(), {:code, code})
      end)

      receive do: ({:code, code} -> code)
    end)
  end

  defp await_status(tries \\ 200) do
    case run(["server", "status"]) do
      {0, "state     ready" <> _, ""} ->
        :ok

      _loading_or_not_yet when tries > 0 ->
        Process.sleep(50)
        await_status(tries - 1)
    end
  end

  defp golden(name, text) do
    path = Path.join(@golden, name)

    if System.get_env("SDMAP_UPDATE_GOLDEN") do
      File.mkdir_p!(@golden)
      File.write!(path, text)
    end

    assert text == File.read!(path)
  end

  test "a web map lists the code of other maps by its name, not by its number" do
    to = [
      ["b", nil, nil, nil, "Air", false],
      ["b", 3, "f", "3", "Shop.pay(…)", false],
      ["b", 7, "f", "7", "Bank.pay(…)", false]
    ]

    from = [["b", 2, "pay", false], ["b", 9, "book", false]]
    lists = {%{"a" => %{"a:5" => to}}, %{"a" => %{"a:5" => from}}}
    contracts = %{"a" => {"/a/web", %{}}, "b" => {"/b/web", %{}}}

    "SDMAP_ACROSS(" <> json =
      IO.iodata_to_binary(SdmapCli.Across.web("a", lists, contracts, false))

    %{"to" => to, "from" => from} = json |> String.trim_trailing(");\n") |> JSON.decode!()

    assert for([_, n | _] <- to["a:5"], do: n) == [7, 3, nil]
    assert for([_, n | _] <- from["a:5"], do: n) == [9, 2]
  end

  test "what was not read of a map may hold what no map has", %{tmp_dir: dir} do
    add_maps(dir)
    half = binary_part(File.read!(class_file(dir, "orders")), 0, 40)

    lines = fn args ->
      args |> run() |> elem(1) |> String.split("\n") |> Enum.filter(&(&1 =~ "no "))
    end

    impact = ["query", "impact", "POST /orders/{id}/pay", "--map", "orders"]

    # The class file of a map that a flow leaves for, then one of the map itself.
    for {broken, alone} <- [{"shipping", ""}, {"orders", "possibly "}] do
      for map <- ["shipping", "orders"], do: break(dir, map, if(map == broken, do: half))
      for map <- ["orders", "payments", "shipping"], do: run(["run", map])

      assert [_ | _] = across = lines.(impact)
      assert Enum.all?(across, &(&1 =~ "possibly no provider among the maps"))
      assert [_ | _] = own = lines.(impact ++ ["--no-cross"])

      assert Enum.all?(
               own,
               &(&1 =~ "(#{alone}no provider in the map)" or
                   &1 =~ "#{alone}no listener in the map")
             )

      out = Path.join(dir, "home/.local/share/sdmap")
      assert File.read!(Path.join(out, "#{broken}/webmap.across.js")) =~ ~s("unread":true)
      diagrams = File.read!(Path.join(out, "shipping/mermaid.across.md"))
      assert diagrams =~ "(possibly no provider among the maps)"
    end

    json = JSON.decode!(elem(run(impact ++ ["--no-cross", "--format", "json"]), 1))
    assert %{"results" => [%{"unread" => true}]} = json

    chain = ["query", "chain", "POST /orders/{id}/pay", "--map", "orders", "--no-cross"]
    assert elem(run(chain), 1) =~ "(possibly no provider in the map)"

    %{"results" => steps} =
      JSON.decode!(elem(run(chain ++ ["--format", "json"]), 1))

    assert for(%{"end" => "no_provider"} = s <- steps, uniq: true, do: s["unread"]) == [true]

    drawn = ["diagram", "sequence", "POST /orders/{id}/pay", "--map", "orders", "--no-cross"]
    assert elem(run(drawn), 1) =~ "#40;possibly outside the map#41;"
  end

  # A class file of a map.
  defp class_file(dir, map),
    do: [dir, map, "classes/**/*.class"] |> Path.join() |> Path.wildcard() |> hd()

  # Puts a class file with these bytes into the JAR of a map, or takes it out.
  defp break(dir, map, bytes) do
    root = Path.join(dir, map)
    file = Path.join(root, "classes/Broken.class")
    if bytes, do: File.write!(file, bytes), else: File.rm(file)

    jar = [
      "--create",
      "--file",
      Path.join(root, "app.jar"),
      "-C",
      Path.join(root, "classes"),
      "."
    ]

    {_, 0} = System.cmd("jar", jar, stderr_to_stdout: true)
  end

  test "a flow goes on in the maps that offer its contracts", %{tmp_dir: dir} do
    add_maps(dir)
    for map <- ["orders", "payments", "shipping"], do: assert({0, _, _} = run(["run", map]))

    # Not built yet: warehouse takes no part.
    assert {0, text, ""} = run(["query", "impact", "POST /orders/{id}/pay", "--map", "orders"])
    golden("impact-orders.txt", text)

    # Asked of all maps, the one that has it answers under its name.
    assert {0, all, "note: not built yet, skipped: warehouse\n"} =
             run(["query", "impact", "POST /orders/{id}/pay"])

    assert all =~ "\n    → map payments: «http» POST /payments/{id}\n"

    assert {0, alone, ""} =
             run(["query", "impact", "POST /orders/{id}/pay", "--map", "orders", "--no-cross"])

    assert alone =~ "(no provider in the map)"
    refute alone =~ "→"

    # Built now: the stock is served twice, and a call reaches one of them.
    assert {0, _, _} = run(["run", "warehouse"])
    assert {0, text, ""} = run(["query", "impact", "POST /payments/{id}", "--map", "payments"])
    golden("impact-payments.txt", text)

    assert {0, json, ""} =
             run([
               "query",
               "impact",
               "POST /orders/{id}/pay",
               "--map",
               "orders",
               "--format",
               "json"
             ])

    %{"results" => [result]} = JSON.decode!(json)
    assert result["map"] == "orders"
    [pay] = for e <- result["downstream"], e["across"] != nil, e["link"] == "requests", do: e

    assert [%{"map" => "payments", "certain" => true, "basis" => "service", "then" => then}] =
             pay["across"]

    assert then["map"] == "payments"

    # Backward, too: what triggers it lies in the map that sends to it.
    assert {0, paid, ""} = run(["query", "impact", "orders.paid", "--map", "shipping"])
    assert paid =~ ~r/## triggered by\n\n- ← map orders: «\w+» orders.paid.*\n  - «http» POST/

    assert {0, json, ""} =
             run([
               "query",
               "impact",
               "POST /payments/{id}",
               "--map",
               "payments",
               "--format",
               "json"
             ])

    %{"results" => [%{"upstream" => [%{"self" => true, "across" => [from]}]}]} =
      JSON.decode!(json)

    assert %{"map" => "orders", "certain" => true, "then" => %{"upstream" => upstream}} = from
    assert [%{"self" => true}, %{"entry" => entry, "later" => nil}] = upstream
    assert entry["name"] == "POST /orders/{id}/pay"

    # A contract names where it meets contracts of other maps, both ways.
    request = "operation:http payments POST /payments/{}"
    assert {0, shown, ""} = run(["query", "show", request, "--map", "orders"])
    assert shown =~ ~r/across out +→ map payments: «http» POST \/payments\/\{id\} [0-9a-f]{12}\n/

    assert {0, offered, ""} = run(["query", "show", "POST /payments/{id}", "--map", "payments"])
    assert offered =~ ~r/across in +← map orders: «http» POST \/payments\/\{id\} [0-9a-f]{12}\n/

    assert {0, links, ""} =
             run([
               "query",
               "links",
               "POST /payments/{id}",
               "--map",
               "payments",
               "--direction",
               "in"
             ])

    assert links =~ ~r/1 +in +meets +← map orders +«http» POST \/payments\/\{id\}/

    assert {0, json, ""} =
             run(["query", "show", request, "--map", "orders", "--format", "json"])

    assert %{"results" => [%{"across" => %{"out" => [out], "in" => []}}]} = JSON.decode!(json)
    assert %{"map" => "payments", "certain" => true, "basis" => "service"} = out

    assert {0, chain, ""} = run(["query", "chain", "POST /orders/{id}/pay", "--map", "orders"])
    golden("chain-orders.txt", chain)

    assert {0, path, ""} =
             run(["query", "path", "POST /orders/{id}/pay", "GET /orders/{id}/state"])

    golden("path-orders-shipping.txt", path)

    # The stock is asked in payments and served twice: no map is chosen.
    assert {2, "", err} = run(["query", "path", "POST /orders/{id}/pay", "GET /items/{id}"])
    assert err =~ "names elements in several maps: payments, shipping, warehouse"

    # The sequence diagram goes on in the other maps, each in a box.
    assert {0, diagram, _} =
             run(["diagram", "sequence", "POST /orders/{id}/pay", "--map", "orders"])

    golden("sequence-orders.mmd", diagram)

    assert {0, alone, _} =
             run([
               "diagram",
               "sequence",
               "POST /orders/{id}/pay",
               "--map",
               "orders",
               "--no-cross"
             ])

    golden("sequence-orders-no-cross.mmd", alone)
    refute alone =~ "box map"

    # A server draws it from the maps it keeps, the same.
    server = serve()

    try do
      await_status()

      assert {0, ^diagram, _} =
               run(["diagram", "sequence", "POST /orders/{id}/pay", "--map", "orders"])

      assert {0, status, ""} = run(["server", "status"])
      assert status =~ ~r/requests  1\b/
    after
      assert {0, "server: stopping\n", ""} = run(["server", "stop"])
      assert Task.await(server) == 0
    end

    # The web maps of the maps meet where their flows go on; warehouse's
    # flows go on in no other map, but payments' request comes to it.
    data = Path.join(dir, "home/.local/share/sdmap")
    golden("orders-webmap.across.txt", File.read!(Path.join(data, "orders/webmap.across.js")))

    golden(
      "warehouse-webmap.across.txt",
      File.read!(Path.join(data, "warehouse/webmap.across.js"))
    )

    # So are their Mermaid diagrams, where a sequence's flow leaves the map.
    for map <- ~w(orders payments shipping),
        do:
          golden(
            "#{map}-mermaid.across.txt",
            File.read!(Path.join(data, "#{map}/mermaid.across.md"))
          )

    golden(
      "warehouse-mermaid.across.txt",
      File.read!(Path.join(data, "warehouse/mermaid.across.md"))
    )

    # The same answer twice, whatever was paired before.
    File.rm!(Path.join(dir, "home/.cache/sdmap/across.bin"))
    assert {0, ^text, ""} = run(["query", "impact", "POST /payments/{id}", "--map", "payments"])
  end

  test "a path leaves its map and comes back, from and to the maps named", %{tmp_dir: dir} do
    add_maps(dir, @round)
    for map <- ["orders", "payments"], do: assert({0, _, _} = run(["run", map]))

    # Within orders, no way leads from the endpoint to what it listens to:
    # the way goes through payments.
    assert {0, round, ""} = run(["query", "path", "POST /orders/{id}/pay", "payments.done"])
    golden("path-round-trip.txt", round)

    assert {0, ^round, ""} =
             run(["query", "path", "POST /orders/{id}/pay", "payments.done", "--map", "orders"])

    assert {0, "", "note: no path from" <> _} =
             run([
               "query",
               "path",
               "POST /orders/{id}/pay",
               "payments.done",
               "--map",
               "orders",
               "--no-cross"
             ])

    # The message is in both maps: --to-map says which is meant.
    assert {2, "", err} = run(["query", "path", "POST /payments/{id}", "payments.done"])
    assert err =~ "[ambiguous_element]"

    assert {0, across, ""} =
             run([
               "query",
               "path",
               "POST /payments/{id}",
               "payments.done",
               "--from-map",
               "payments",
               "--to-map",
               "orders"
             ])

    assert across =~ "payments\n"
    assert across =~ "← leaves the map"
    assert across =~ "→ map orders: «kafka» payments.done"

    # A start that is the request itself goes on where it is met.
    assert {0, request, ""} =
             run([
               "query",
               "path",
               "operation:http payments POST /payments/{}",
               "POST /payments/{id}",
               "--from-map",
               "orders",
               "--to-map",
               "payments"
             ])

    assert request =~ "→ map payments: «http» POST /payments/{id}"

    assert {2, "", unknown} =
             run(["query", "path", "x", "y", "--from-map", "nope"])

    assert unknown =~ "[unknown_map]"

    assert {2, "", only} = run(["query", "chain", "x", "--from-map", "orders"])
    assert only =~ "query chain has no option --from-map"
  end

  test "the same data in other maps, proven by the contracts that carry it", %{tmp_dir: dir} do
    add_maps(dir, @data)
    for map <- ["orders", "payments"], do: assert({0, _, _} = run(["run", map]))

    assert {0, order, _} = run(["query", "similar", "unit:com.orders.Order", "--map", "orders"])
    golden("similar-orders.txt", order)

    # Both ways: payments names the order of orders, by the body it takes
    # and by the message it listens to.
    assert {0, payment, _} =
             run(["query", "similar", "unit:com.payments.Payment", "--map", "payments"])

    assert payment =~ "map orders"
    assert payment =~ "«http» POST /payments/{id}"
    assert payment =~ "fields id=id, total=total"

    assert {0, json, _} =
             run([
               "query",
               "similar",
               "unit:com.payments.Payment",
               "--map",
               "payments",
               "--format",
               "json"
             ])

    across = for %{"other_map" => "orders"} = r <- JSON.decode!(json)["results"], do: r
    assert [%{"proven" => "across", "fields" => [["id", "id"], ["total", "total"]]}] = across

    assert {0, table, _} =
             run([
               "diagram",
               "structure",
               "unit:com.orders.Order",
               "--similar",
               "--map",
               "orders"
             ])

    golden("similar-orders-table.txt", table)

    # --no-cross keeps to the map.
    assert {0, alone, _} =
             run(["query", "similar", "unit:com.orders.Order", "--map", "orders", "--no-cross"])

    refute alone =~ "across"
  end
end
