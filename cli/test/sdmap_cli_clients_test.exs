# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliClientsTest do
  @moduledoc """
  Clients followed to their handlers, checked on maps of the fixtures
  (VA7 of the feedback round): every request or publication that the map
  can place at a call gets a node of its own in the web map's activity,
  and every such node either jumps to its handler or says that the map
  has none.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapSdk.{Element, Link}

  @fixtures Path.expand("../../plugins/jar/test/fixtures", __DIR__)
  @moduletag :tmp_dir

  @maps %{
    "shop" => ["grpc-shop/shop-server.jar", "grpc-shop/checkout-client.jar"],
    "grpc-chain" => [
      "spring-grpc-app/spring-grpc-app.jar",
      "grpc-clients/plain-client.jar",
      "grpc-clients/spring-client.jar",
      "grpc-clients/devh-client.jar"
    ],
    "grpc" => [
      "grpc-app/grpc-app.jar",
      "grpc-spring-app/grpc-spring-app.jar",
      "lognet-app/lognet-app.jar"
    ],
    "http" => ["http-clients-app/http-clients-app.jar", "order-app/order-app.jar"]
  }

  @checkout "io.sdmap.shop.client.CheckoutService#checkout(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"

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

  # The line and the name of a lambda, drawn as a node or as the step of a chain.
  defp lambda(["lambda", line, label | _]), do: [[line, label]]

  defp lambda(["pipeline", line, _name, _, _, _, [_from, steps | _]]),
    do: for([_does, [["lam", _] | _], label | _] <- steps, do: [line, label])

  defp lambda(_node), do: []

  defp build(dir, name) do
    sources =
      for {path, i} <- Enum.with_index(@maps[name]) do
        id = "s#{i}"
        File.cp!(Path.join(@fixtures, path), Path.join(dir, id <> ".jar"))

        %{
          "id" => id,
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => id <> ".jar"}
        }
      end

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => name,
        "snapshot" => "sdmap/snapshot",
        "sources" => sources,
        "outputs" => [
          %{"type" => "json", "path" => "sdmap/json"},
          %{"type" => "webmap", "path" => "sdmap/map"}
        ]
      })
    )

    {0, _, _} = run(["run", "--config", config])
    config
  end

  defp read_map(dir) do
    map = dir |> Path.join("sdmap/json/map.json") |> File.read!() |> JSON.decode!()

    elements =
      for e <- map["elements"],
          do: %Element{
            id: e["id"],
            type: e["type"],
            key: e["key"],
            name: e["name"],
            source: e["source"],
            parent: e["parent"],
            layers: e["layers"] || [],
            attributes: e["attributes"] || %{}
          }

    links =
      for l <- map["links"], do: Link.new(l["type"], l["from"], l["to"], l["attributes"] || %{})

    {elements, links}
  end

  # The links that the map holds evidence for (`lines`, or a gRPC stub
  # the method calls) but that no call makes.
  defp unplaced_with_evidence(elements, links) do
    index = SdmapUml.Requests.index(elements, links)

    for m <- elements,
        m.type == "function",
        l <- SdmapUml.Requests.place(m, index).unplaced,
        Map.has_key?(l.attributes, "lines") or stub?(m, l, index),
        do: {m.key, l.to}
  end

  defp stub?(method, link, index) do
    address = get_in(index.by_id[link.to].attributes, ["contract", "address"])
    requests = get_in(method.attributes, ["grpc", "requests"]) || []
    Enum.any?(requests, &(&1["address"] == address))
  end

  # The activities of the web map, by the key of their method: the
  # request nodes of each, as `{line, label, target}` (those labelled
  # "contract → handler").
  defp activities(dir) do
    keys = element_keys(dir)

    for {n, %{"nodes" => nodes}} <- parts(dir, "{f,c}"),
        key = keys[n],
        key != nil,
        reduce: %{} do
      acc ->
        found =
          for ["action", line, label, target | _] <- nodes,
              is_binary(label) and String.contains?(label, " → "),
              do: {line, label, target}

        Map.update(acc, key, found, &(&1 ++ found))
    end
  end

  # The keys of the web map's elements, by their numbers.
  defp element_keys(dir) do
    for {"elements", elements} <- parts(dir, "d"),
        {n, %{"key" => key}} <- elements,
        into: %{},
        do: {n, key}
  end

  # The data of the web map's script files in `uml/<folder>/`.
  defp parts(dir, folder) do
    for file <- Path.wildcard(Path.join(dir, "sdmap/map/uml/#{folder}/*.js")),
        [_, json] <- [Regex.run(~r/^[^(]*\("[^"]*",(.*)\);?\s*$/s, File.read!(file))],
        %{} = part <- JSON.decode!("[" <> json <> "]"),
        entry <- part,
        do: entry
  end

  # The lines of the calls that make requests, for each method with any.
  defp placed(elements, links) do
    index = SdmapUml.Requests.index(elements, links)

    for m <- elements,
        m.type == "function",
        %{calls: calls} = SdmapUml.Requests.place(m, index),
        calls != %{},
        into: %{} do
      nodes = m.attributes["control_flow"]["nodes"]
      {m.key, calls |> Map.keys() |> Enum.map(&Enum.at(nodes, &1)["line"]) |> Enum.sort()}
    end
  end

  for name <- ["shop", "grpc-chain", "grpc", "http"] do
    test "VA7 on the #{name} map: clients get nodes, and nodes jump to their handlers", %{
      tmp_dir: dir
    } do
      build(dir, unquote(name))
      {elements, links} = read_map(dir)

      assert unplaced_with_evidence(elements, links) == []

      activities = activities(dir)
      nodes = activities |> Map.values() |> List.flatten()
      assert nodes != []

      # Each placed call of a method that has an activity is a node there.
      missing =
        for {key, lines} <- placed(elements, links),
            found = activities[key],
            found != nil,
            line <- lines,
            not Enum.any?(found, &(elem(&1, 0) == line)),
            do: {key, line}

      assert missing == []

      without_jump =
        for {_line, label, target} <- nodes,
            target == nil and not String.contains?(label, "no provider in the map"),
            do: label

      assert without_jump == []
    end
  end

  test "the checkout calls both shop services at their place, each to its handler", %{
    tmp_dir: dir
  } do
    config = build(dir, "shop")

    assert [
             {22, "Pricing/GetQuote → PricingEndpoint.getQuote(…)", t1},
             {24, "Warehouse/Reserve → WarehouseEndpoint.reserve(…)", t2}
           ] =
             activities(dir)[@checkout]

    assert is_integer(t1) and is_integer(t2)

    # An unconditional call is always made, after what prepares its message.
    assert {0, out, _} = run(["query", "chain", @checkout, "--depth", "1", "--config", config])

    for address <- ["shop.v1.Pricing/GetQuote", "shop.v1.Warehouse/Reserve"] do
      assert out =~
               ~r/^requests {2,}operation {2,}grpc shop #{Regex.escape(address)} {2,}.* {2,}always {2,}/m
    end

    # The sequence names each call once: as its request, not in a note.
    assert {0, out, _} = run(["diagram", "sequence", @checkout, "--config", config])
    assert out =~ "->>p2: Pricing/GetQuote"
    refute out =~ ~r/Note over p1: .*(getQuote|reserve)/

    # Impact names each method without the package of its service; the key
    # of --details keeps the full name.
    assert {0, out, _} = run(["query", "impact", @checkout, "--config", config])
    assert out =~ "- request «grpc» Pricing/GetQuote\n"
    assert out =~ "- request «grpc» Warehouse/Reserve\n"
    refute out =~ "shop.v1."

    assert {0, out, _} = run(["query", "impact", @checkout, "--details", "--config", config])
    assert out =~ ~s(key "grpc shop shop.v1.Pricing/GetQuote")
  end

  test "a request made in a lambda names the lambda's node and shows in the web sequence", %{
    tmp_dir: dir
  } do
    build(dir, "shop")
    indirect = "io.sdmap.shop.client.IndirectService#"
    keys = element_keys(dir)

    lambdas =
      for {n, %{"nodes" => nodes}} <- parts(dir, "{f,c}"),
          key = keys[n],
          is_binary(key) and String.starts_with?(key, indirect),
          [line, label] <- Enum.flat_map(nodes, &lambda/1),
          into: %{},
          do: {key |> String.trim_leading(indirect) |> String.split("(") |> hd(), {line, label}}

    # Handed to a library call (CompletableFuture.supplyAsync) or to a method of
    # the class: the lambda is a node of its own, named after its request. In a
    # chain (Optional.map), the step has that name.
    assert lambdas == %{
             "byLambda" => {30, "Pricing/GetQuote → PricingEndpoint.getQuote(…)"},
             "async" => {34, "Warehouse/Reserve → WarehouseEndpoint.reserve(…)"},
             "withRetry" => {38, "Warehouse/Reserve → WarehouseEndpoint.reserve(…)"}
           }

    calls =
      for {"elements", elements} <- parts(dir, "d"),
          {_n, %{"key" => "io.sdmap.shop.client.IndirectService#" <> rest, "calls" => calls}} <-
            elements,
          into: %{},
          do: {rest |> String.split("(") |> hd(), requested(calls)}

    # The web sequence calls the handler from inside the lambda, as it does
    # for a method reference; what runs in parallel, or only if there is an element, is a
    # part of its own.
    assert %{
             "byReference" => [{"if present", ["grpc Pricing/GetQuote (Basket)"]}],
             "byLambda" => [{"if present", ["grpc Pricing/GetQuote (Basket)"]}],
             "async" => [{"in parallel", ["grpc Warehouse/Reserve (Basket)"]}],
             "withRetry" => ["grpc Warehouse/Reserve (Basket)"]
           } = calls
  end

  defp requested(calls) do
    Enum.flat_map(calls, fn
      ["request", label | _] -> [label]
      ["frame", _kind, parts] -> for [part, calls] <- parts, do: {part, requested(calls)}
      _call -> []
    end)
  end

  test "a stub call whose channel no analyzer resolves may still reach its handler", %{
    tmp_dir: dir
  } do
    config = build(dir, "shop")
    # QuoteService gets one of three channel beans, unnamed.
    quote = "io.sdmap.shop.client.QuoteService#quote(Ljava/lang/String;Ljava/lang/String;)J"

    assert [{22, "Pricing/GetQuote → PricingEndpoint.getQuote(…) (possible)", target}] =
             activities(dir)[quote]

    assert is_integer(target)

    assert {0, out, _} = run(["query", "chain", quote, "--depth", "2", "--config", config])

    assert out =~
             ~r/^requests {2,}operation {2,}grpc - shop\.v1\.Pricing\/GetQuote {2,}.* {2,}possible {2,}/m

    assert out =~
             ~r/^  exposes {2,}component {2,}grpc io\.sdmap\.shop\.server\.PricingEndpoint {2,}/m
  end

  test "a request through a future stub says that the caller does not wait for it", %{
    tmp_dir: dir
  } do
    config = build(dir, "grpc")
    query = fn args -> run(["query" | args] ++ ["--config", config]) |> elem(1) end
    greet = "io.sdmap.grpc.app.FactoryClient#greet(Ljava/lang/String;)Ljava/lang/Object;"
    hello = "operation:grpc - io.sdmap.greeter.v1.Greeter/SayHello"

    assert query.(["impact", greet]) =~ ~r/request «grpc» Greeter\/SayHello \(.*asynchronous\)/
    assert query.(["path", greet, hello]) =~ "(asynchronous)"
  end

  test "a stub on a channel of a factory method of another class reaches the host of its target",
       %{tmp_dir: dir} do
    config = build(dir, "shop")
    audit = "io.sdmap.shop.client.AuditClient#price(Ljava/lang/String;Ljava/lang/String;)J"

    stock =
      "io.sdmap.shop.client.StockCheck#check(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"

    assert [{13, "Pricing/GetQuote → PricingEndpoint.getQuote(…)", _}] =
             activities(dir)[audit]

    assert {0, out, _} = run(["query", "chain", audit, "--depth", "1", "--config", config])
    assert out =~ ~r/^requests {2,}operation {2,}grpc shop shop\.v1\.Pricing\/GetQuote {2,}/m

    # A target from the environment names no host: only the fallback links it.
    assert {0, out, _} = run(["query", "chain", stock, "--depth", "1", "--config", config])
    assert out =~ ~r/^requests {2,}operation {2,}grpc - shop\.v1\.Warehouse\/Reserve {2,}/m
    refute out =~ "grpc audit_target"
  end

  test "a stub on a channel or stub bean that Spring injects reaches the host of its target", %{
    tmp_dir: dir
  } do
    config = build(dir, "shop")
    client = "io.sdmap.shop.client."
    refund = client <> "RefundService#refund(Ljava/lang/String;Ljava/lang/String;)J"

    restock =
      client <> "ReturnService#restock(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"

    hold = client <> "StockService#hold(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"

    assert [{22, "Pricing/GetQuote → PricingEndpoint.getQuote(…)", _}] =
             activities(dir)[refund]

    assert [{18, "Warehouse/Reserve → WarehouseEndpoint.reserve(…)", _}] =
             activities(dir)[restock]

    # In the namespace of shopChannel's target, per profile; staging's
    # shop is not in the map.
    assert {0, out, _} = run(["query", "chain", refund, "--depth", "1", "--config", config])
    assert out =~ ~r/^requests {2,}operation {2,}grpc shop shop\.v1\.Pricing\/GetQuote {2,}/m

    assert out =~
             ~r/^requests {2,}operation {2,}grpc shop-staging shop\.v1\.Pricing\/GetQuote {2,}.*\(no provider in the map\)$/m

    assert {0, out, _} = run(["query", "chain", restock, "--depth", "1", "--config", config])
    assert out =~ ~r/^requests {2,}operation {2,}grpc shop shop\.v1\.Warehouse\/Reserve {2,}/m

    # stockChannel's target comes from the environment: only the fallback.
    assert {0, out, _} = run(["query", "chain", hold, "--depth", "1", "--config", config])
    assert out =~ ~r/^requests {2,}operation {2,}grpc - shop\.v1\.Warehouse\/Reserve {2,}/m
  end

  test "a Feign call is a call of its client, also one level deep, and always requests", %{
    tmp_dir: dir
  } do
    config = build(dir, "http")
    report = "io.sdmap.clients.feign.StockReport#report()Ljava/lang/String;"

    args = ["diagram", "sequence", report, "--view", "code", "--depth", "1", "--config", config]
    assert {0, out, _} = run(args)
    assert out =~ "p1->>p2: stock#40;#41;: String"
    refute out =~ "no implementation in the map"

    assert {0, out, _} = run(["diagram", "sequence", report, "--config", config])
    assert out =~ "p1->>p2: GET /stock"
    refute out =~ "condition unknown"
  end
end
