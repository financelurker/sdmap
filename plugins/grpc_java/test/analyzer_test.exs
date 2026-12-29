# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapGrpcJava.TestHelper

  alias SdmapGrpcJava.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  doctest SdmapGrpcJava
  doctest SdmapGrpcJava.Descriptors

  @golden Path.expand("golden/grpc-app.jsonl", __DIR__)
  @spring_golden Path.expand("golden/spring-grpc-app.jsonl", __DIR__)
  @devh_golden Path.expand("golden/grpc-spring-app.jsonl", __DIR__)
  @lognet_golden Path.expand("golden/lognet-app.jsonl", __DIR__)
  @checkout_golden Path.expand("golden/checkout-client.jsonl", __DIR__)

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, then enrichments by
  # element, then diagnostics.
  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    enrichments =
      for e <- Enum.sort_by(c.enrichments, & &1.element),
          do: %{"enrich" => e.element, "layers" => e.layers, "attributes" => e.attributes}

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(
      elements ++ links ++ enrichments ++ diagnostics,
      &(CanonicalJson.encode!(&1) <> "\n")
    )
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp keys(c) do
    keys = Map.new(app_elements() ++ c.elements, &{&1.id, &1.key})
    for l <- c.links, do: {keys[l.from], l.type, keys[l.to]}
  end

  defp enrichment(c, key) do
    id = Enum.find(app_elements(), &(&1.key == key)).id
    Enum.find(c.enrichments, &(&1.element == id))
  end

  # The app's JAR rebuilt with its entries changed by `fun`, in the same order.
  defp rebuild(fun) do
    {:ok, files} = :zip.extract(app(), [:memory])
    files = files |> fun.() |> Enum.map(fn {name, bytes} -> {to_charlist(name), bytes} end)
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", files, [:memory])
    bytes
  end

  test "matches the golden file for the gRPC app" do
    actual = canonical(analyze(input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Spring gRPC app" do
    actual = canonical(analyze(input(spring_app(), spring_elements())))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@spring_golden, actual)

    assert actual == File.read!(@spring_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the grpc-spring app" do
    actual = canonical(analyze(input(devh_app(), devh_elements())))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@devh_golden, actual)

    assert actual == File.read!(@devh_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the shop's checkout client" do
    actual = canonical(analyze(checkout_input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@checkout_golden, actual)

    assert actual == File.read!(@checkout_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "links nothing in a grpc-spring app, whose framework sets up all services and stubs" do
    c = analyze(input(devh_app(), devh_elements()))
    assert for(l <- c.links, l.type not in ["represents"], do: l) == []
  end

  test "matches the golden file for the LogNet app" do
    actual = canonical(analyze(input(lognet_app(), lognet_elements())))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@lognet_golden, actual)

    assert actual == File.read!(@lognet_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "links in a LogNet app only the plain grpc-java client" do
    c = analyze(input(lognet_app(), lognet_elements()))
    keys = Map.new(lognet_elements() ++ c.elements, &{&1.id, &1.key})

    assert for(
             l <- c.links,
             l.type not in ["represents", "carries"],
             do: {keys[l.from], l.type, keys[l.to]}
           ) == [
             {"io.sdmap.lgrpc.OrderClient#place(Ljava/lang/String;)Ljava/lang/String;",
              "requests", "grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder"}
           ]
  end

  test "links in a Spring gRPC app only what plain grpc-java code sets up" do
    c = analyze(input(spring_app(), spring_elements()))
    keys = Map.new(spring_elements() ++ c.elements, &{&1.id, &1.key})

    assert for(
             l <- c.links,
             l.type not in ["represents", "carries"],
             do: {keys[l.from], l.type, keys[l.to]}
           ) == [
             {"io.sdmap.sgrpc.LegacyServer$LegacyGreeter#streamGreetings(Lio/sdmap/grpc/greeter/HelloRequest;Lio/grpc/stub/StreamObserver;)V",
              "exposes", "grpc - io.sdmap.greeter.v1.Greeter/StreamGreetings"}
           ]
  end

  test "applies to an artifact with grpc-java or generated gRPC classes" do
    assert Analyzer.applies?(input())

    without_library = Enum.reject(app_elements(), &(&1.type == "library"))
    assert Analyzer.applies?(%{elements: without_library})

    refute Analyzer.applies?(%{
             elements: Enum.reject(app_elements(), &(&1.type in ["library", "unit"]))
           })
  end

  test "validates options" do
    assert Analyzer.validate_options(%{"max_entries" => 10}) == :ok
    assert {:error, [{"/max_entries", _}]} = Analyzer.validate_options(%{"max_entries" => 0})
    assert {:error, [{"/naming", _}]} = Analyzer.validate_options(%{"naming" => "x"})
  end

  test "links a registered service to the methods it implements" do
    exposed = for {from, "exposes", to} <- keys(analyze(input())), do: {from, to}

    assert Enum.sort(exposed) == [
             {"io.sdmap.grpc.app.GreeterService#chat(Lio/grpc/stub/StreamObserver;)Lio/grpc/stub/StreamObserver;",
              "grpc - io.sdmap.greeter.v1.Greeter/Chat"},
             {"io.sdmap.grpc.app.GreeterService#sayHello(Lio/sdmap/grpc/greeter/HelloRequest;Lio/grpc/stub/StreamObserver;)V",
              "grpc - io.sdmap.greeter.v1.Greeter/SayHello"},
             {"io.sdmap.grpc.app.GreeterService#streamGreetings(Lio/sdmap/grpc/greeter/HelloRequest;Lio/grpc/stub/StreamObserver;)V",
              "grpc - io.sdmap.greeter.v1.Greeter/StreamGreetings"}
           ]
  end

  test "links the calls of stubs that the code builds, to the host of its channel" do
    requested = for {from, "requests", to} <- keys(analyze(input())), do: {from, to}

    assert Enum.sort(requested) == [
             {"io.sdmap.grpc.app.OrderClient#find(Ljava/lang/String;)Ljava/lang/String;",
              "grpc orders.shop.svc shop.orders.v1.OrderService/GetOrder"},
             {"io.sdmap.grpc.app.OrderClient#place(Ljava/lang/String;)Ljava/lang/String;",
              "grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder"}
           ]
  end

  test "a request through a method reference that may not run is possible" do
    input = input()
    each = "java.util.List#forEach(Ljava/util/function/Consumer;)V"

    # `ids.forEach(stub::getOrder)` instead of `stub.getOrder(id).getId()`.
    handed = fn e ->
      nodes = e.attributes["control_flow"]["nodes"]
      at = Enum.find_index(nodes, &((&1["method"] || "") =~ "Stub#getOrder("))
      stub = Map.put(Enum.at(nodes, at), "lambda", true)
      loop = %{"kind" => "call", "method" => each, "on" => %{"parameter" => 0}}
      nodes = Enum.take(nodes, at) ++ [stub, Map.put(loop, "from", [%{"node" => at}])]
      put_in(e.attributes["control_flow"], %{"nodes" => nodes, "edges" => []})
    end

    find? = &(&1.type == "function" and &1.key =~ "grpc.app.OrderClient#find(")

    elements =
      for e <- input.elements,
          do: if(find?.(e), do: handed.(e), else: e)

    runs = fn input ->
      c = analyze(input)
      names = for e <- c.elements, into: %{}, do: {e.id, Path.basename(e.name)}
      for l <- c.links, l.type == "requests", into: %{}, do: {names[l.to], l.attributes["runs"]}
    end

    assert runs.(input) == %{"GetOrder" => nil, "PlaceOrder" => nil}

    assert runs.(%{input | elements: elements}) == %{
             "GetOrder" => "possible",
             "PlaceOrder" => nil
           }
  end

  test "a channel from a factory method of another class counts, if the code says its target" do
    c = analyze(checkout_input())
    keys = Map.new(checkout_elements() ++ c.elements, &{&1.id, &1.key})

    # AuditClient's channel comes from GrpcChannels.shop(); BackupClient's
    # from GrpcChannels.to(target), with a target that it says; StockCheck's
    # from GrpcChannels.audit(), whose target is an environment variable;
    # the Spring clients' channels are injected.
    assert for(l <- c.links, l.type == "requests", do: {keys[l.from], keys[l.to]}) == [
             {"io.sdmap.shop.client.BackupClient#reserve(Lio/sdmap/shop/api/Basket;)Ljava/lang/String;",
              "grpc backup shop.v1.Warehouse/Reserve"},
             {"io.sdmap.shop.client.AuditClient#price(Ljava/lang/String;Ljava/lang/String;)J",
              "grpc shop shop.v1.Pricing/GetQuote"}
           ]

    assert for(e <- c.elements, get_in(e.attributes, ["setup", "kind"]) == "channel", do: e.key) ==
             for(host <- ~w(backup shop), do: "grpc_java channel dns:///#{host}:9090")
  end

  test "a stub on a channel from elsewhere gets no link, only the mark of its call" do
    c = analyze(input())
    key = "io.sdmap.grpc.app.FactoryClient#greet(Ljava/lang/String;)Ljava/lang/Object;"

    assert enrichment(c, key).attributes["grpc"]["requests"] == [
             %{
               "address" => "io.sdmap.greeter.v1.Greeter/SayHello",
               "lines" => [19],
               "nodes" => [3],
               "request" => "io.sdmap.greeter.v1.HelloRequest",
               "streaming" => "unary",
               "response" => "io.sdmap.greeter.v1.HelloReply",
               "stub" => "io.sdmap.grpc.greeter.GreeterGrpc$GreeterFutureStub",
               "synchronous" => false
             }
           ]

    refute Enum.any?(keys(c), fn {from, _, _} -> from == key end)
  end

  test "each method has at most one link to each gRPC method" do
    c = analyze(input())
    pairs = for l <- c.links, op = Enum.find(c.elements, &(&1.id == l.to)), do: {l.from, op.name}
    assert pairs == Enum.uniq(pairs)
  end

  test "a gRPC service component represents each class with exposing methods" do
    c = analyze(input())
    keys = Map.new(app_elements() ++ c.elements, &{&1.id, &1.key})
    [service] = for e <- c.elements, e.type == "component", "grpc" in e.layers, do: e

    assert service.key == "grpc io.sdmap.grpc.app.GreeterService"
    assert service.layers == ["grpc"]

    assert service.attributes == %{
             "framework" => "grpc",
             "stereotypes" => ["grpc_service"],
             "shown_in" => "gRPC",
             "grpc" => %{"services" => ["io.sdmap.greeter.v1.Greeter"]}
           }

    assert for(
             l <- c.links,
             l.type == "represents",
             l.from == service.id,
             do: {l.from, keys[l.to]}
           ) == [
             {service.id, "io.sdmap.grpc.app.GreeterService"}
           ]
  end

  test "the setup of gRPC holds what plain grpc-java code builds" do
    c = analyze(input())
    by_id = Map.new(app_elements() ++ c.elements, &{&1.id, &1})
    setup = for e <- c.elements, "setup" in e.layers, into: %{}, do: {e.key, e}

    assert Map.keys(setup) == [
             "grpc_java channel dns:///Orders.Shop.svc:8443",
             "grpc_java descriptors",
             "grpc_java interceptor io.sdmap.grpc.app.AuditInterceptor",
             "grpc_java interceptor io.sdmap.grpc.app.LoggingInterceptor",
             "grpc_java interceptor io.sdmap.grpc.app.TracingInterceptor",
             "grpc_java server",
             "grpc_java stub com.example.orders.api.OrderServiceGrpc$OrderServiceBlockingStub",
             "grpc_java stub io.sdmap.grpc.greeter.GreeterGrpc$GreeterFutureStub",
             "setup",
             "setup grpc"
           ]

    root = setup["setup"]
    frame = setup["setup grpc"]
    assert frame.parent == root.id and by_id[root.parent].type == "artifact"
    assert frame.attributes == %{"framework" => "sdmap", "setup" => %{"technology" => "grpc"}}

    assert setup["grpc_java channel dns:///Orders.Shop.svc:8443"].attributes == %{
             "framework" => "grpc_java",
             "setup" => %{
               "kind" => "channel",
               "target" => "dns:///Orders.Shop.svc:8443",
               "namespace" => "orders.shop.svc"
             }
           }

    represents =
      for l <- c.links,
          l.type == "represents",
          from = by_id[l.from],
          "setup" in from.layers,
          do: {from.key, by_id[l.to].key}

    # The constructor of OrderClient builds the channel and the stub on
    # it; the channel represents it.
    assert Enum.sort(represents) == [
             {"grpc_java channel dns:///Orders.Shop.svc:8443",
              "io.sdmap.grpc.app.OrderClient#<init>()V"},
             {"grpc_java descriptors", "io.sdmap.grpc.greeter.GreeterGrpc"},
             {"grpc_java descriptors", "io.sdmap.grpc.greeter.GreeterProto"},
             {"grpc_java interceptor io.sdmap.grpc.app.AuditInterceptor",
              "io.sdmap.grpc.app.AuditInterceptor"},
             {"grpc_java interceptor io.sdmap.grpc.app.LoggingInterceptor",
              "io.sdmap.grpc.app.LoggingInterceptor"},
             {"grpc_java interceptor io.sdmap.grpc.app.TracingInterceptor",
              "io.sdmap.grpc.app.TracingInterceptor"},
             {"grpc_java server", "io.sdmap.grpc.app.GrpcServer#main([Ljava/lang/String;)V"},
             {"grpc_java stub io.sdmap.grpc.greeter.GreeterGrpc$GreeterFutureStub",
              "io.sdmap.grpc.app.FactoryClient#<init>(Lio/grpc/Channel;)V"}
           ]

    for e <- Map.values(setup), e.key not in ["setup", "setup grpc"] do
      assert e.parent == frame.id
    end

    represented = for l <- c.links, l.type == "represents", do: l.to
    assert represented == Enum.uniq(represented)
  end

  test "interceptors that plain code applies intercept services and channels" do
    c = analyze(input())
    by_id = Map.new(app_elements() ++ c.elements, &{&1.id, &1})

    # Every gRPC interceptor's interceptCall runs around the call, in the
    # pipeline at the transport stage.
    intercepts =
      for l <- c.links, l.type == "intercepts" do
        method = by_id[l.from]
        assert %{type: "function", name: "interceptCall" <> _} = method

        assert %{"stage" => "transport", "mechanism" => "pipeline", "phase" => "around"} =
                 l.attributes

        attributes = Map.drop(l.attributes, ~w(stage mechanism phase))
        {by_id[method.parent].name, by_id[l.to].key, attributes}
      end

    assert Enum.sort(intercepts) == [
             {"AuditInterceptor", "grpc io.sdmap.grpc.app.GreeterService",
              %{"binding" => "registration", "order" => 0, "heuristic" => true}},
             {"LoggingInterceptor", "grpc io.sdmap.grpc.app.GreeterService",
              %{"binding" => "global", "global" => true, "heuristic" => true}},
             {"TracingInterceptor", "grpc_java channel dns:///Orders.Shop.svc:8443",
              %{"binding" => "registration", "order" => 0, "heuristic" => true}}
           ]

    sides =
      for e <- c.elements,
          get_in(e.attributes, ["setup", "kind"]) == "interceptor",
          do: {e.name, e.attributes["setup"]["side"]}

    assert Enum.sort(sides) == [
             {"AuditInterceptor", "server"},
             {"LoggingInterceptor", "server"},
             {"TracingInterceptor", "client"}
           ]

    represented =
      for l <- c.links,
          l.type == "represents",
          by_id[l.from].name == "AuditInterceptor",
          do: by_id[l.to].key

    assert represented == ["io.sdmap.grpc.app.AuditInterceptor"]
  end

  test "every realization link is heuristic and every operation is a grpc call" do
    c = analyze(input())

    assert Enum.all?(
             c.links,
             &(&1.type in ["represents", "carries"] or &1.attributes["heuristic"] == true)
           )

    # A request names the source lines of its stub calls.
    assert for(l <- c.links, l.type == "requests", do: l.attributes["lines"]) |> Enum.sort() ==
             [[26], [30]]

    for op <- c.elements, op.type == "operation" do
      assert op.type == "operation"
      assert op.layers == ["grpc"]
      assert %{"concept" => "call", "technology" => "grpc"} = op.attributes["contract"]
      assert op.attributes["contract"]["address"] |> String.ends_with?("." <> op.name)
      assert op.attributes["short_name"] == op.name
    end
  end

  test "marks implementations of services that nothing registers, without links" do
    c = analyze(input())

    assert enrichment(c, "io.sdmap.grpc.app.AuditedGreeter").attributes == %{
             "grpc" => %{"implements" => ["io.sdmap.greeter.v1.Greeter"]}
           }

    method =
      "io.sdmap.grpc.app.AuditedGreeter#collectNames(Lio/grpc/stub/StreamObserver;)Lio/grpc/stub/StreamObserver;"

    assert enrichment(c, method).attributes["grpc"] == %{
             "role" => "implementation",
             "address" => "io.sdmap.greeter.v1.Greeter/CollectNames",
             "request" => "io.sdmap.greeter.v1.HelloRequest",
             "response" => "io.sdmap.greeter.v1.HelloReply",
             "streaming" => "client"
           }

    refute Enum.any?(keys(c), fn {from, _, _} -> from == method end)
  end

  test "marks calls of injected stubs, without links" do
    c = analyze(input())
    key = "io.sdmap.grpc.app.GreeterClient#greet(Ljava/lang/String;)Ljava/lang/String;"

    assert enrichment(c, key).attributes["grpc"]["requests"] == [
             %{
               "address" => "io.sdmap.greeter.v1.Greeter/SayHello",
               "lines" => [21],
               "nodes" => [8],
               "request" => "io.sdmap.greeter.v1.HelloRequest",
               "response" => "io.sdmap.greeter.v1.HelloReply",
               "streaming" => "unary",
               "stub" => "io.sdmap.grpc.greeter.GreeterGrpc$GreeterBlockingStub"
             },
             %{
               "address" => "io.sdmap.greeter.v1.Greeter/StreamGreetings",
               "lines" => [20],
               "nodes" => [3],
               "request" => "io.sdmap.greeter.v1.HelloRequest",
               "response" => "io.sdmap.greeter.v1.HelloReply",
               "streaming" => "server",
               "stub" => "io.sdmap.grpc.greeter.GreeterGrpc$GreeterBlockingStub"
             }
           ]

    refute Enum.any?(keys(c), fn {from, _, _} -> from == key end)
  end

  test "a method with the name of a gRPC method but other parameters is no implementation" do
    c = analyze(input())
    assert enrichment(c, "io.sdmap.grpc.app.GreeterService#sayHello(Ljava/lang/String;)V") == nil
  end

  test "marks generated classes and the methods that stand for gRPC methods" do
    c = analyze(input())

    assert enrichment(c, "io.sdmap.grpc.greeter.GreeterGrpc").attributes == %{
             "grpc" => %{"generated" => true, "service" => "io.sdmap.greeter.v1.Greeter"}
           }

    assert enrichment(
             c,
             "io.sdmap.grpc.greeter.GreeterGrpc$GreeterBlockingStub#sayHello(Lio/sdmap/grpc/greeter/HelloRequest;)Lio/sdmap/grpc/greeter/HelloReply;"
           ).attributes["grpc"] == %{
             "role" => "stub",
             "address" => "io.sdmap.greeter.v1.Greeter/SayHello",
             "request" => "io.sdmap.greeter.v1.HelloRequest",
             "response" => "io.sdmap.greeter.v1.HelloReply",
             "streaming" => "unary"
           }

    # bindService calls every descriptor, so it stands for none.
    assert enrichment(
             c,
             "io.sdmap.grpc.greeter.GreeterGrpc#bindService(Lio/sdmap/grpc/greeter/GreeterGrpc$AsyncService;)Lio/grpc/ServerServiceDefinition;"
           ) == nil
  end

  test "reads generated classes from a bundled library and marks the library" do
    c = analyze(input())

    assert enrichment(c, "pkg:maven/com.example/orders-api@1.0.0").attributes == %{
             "grpc" => %{"services" => ["shop.orders.v1.OrderService"]}
           }

    assert c.diagnostics == []
  end

  test "warns about generated classes that neither the artifact nor a library holds" do
    bytes =
      rebuild(fn files ->
        Enum.reject(files, fn {name, _} -> name == ~c"BOOT-INF/lib/orders-api-1.0.0.jar" end)
      end)

    c = analyze(input(bytes))
    assert [d] = c.diagnostics
    assert d.code == :generated_class_missing
    assert d.message =~ "com.example.orders.api.OrderServiceGrpc"
    refute Enum.any?(keys(c), fn {_, type, _} -> type == "requests" end)
    assert Enum.any?(keys(c), fn {_, type, _} -> type == "exposes" end)
  end

  test "a broken bundled library is a warning, not a failure" do
    bytes =
      rebuild(fn files ->
        Enum.map(files, fn
          {~c"BOOT-INF/lib/orders-api-1.0.0.jar", _} ->
            {~c"BOOT-INF/lib/orders-api-1.0.0.jar", "not a zip"}

          other ->
            other
        end)
      end)

    codes = analyze(input(bytes)).diagnostics |> Enum.map(& &1.code) |> Enum.sort()
    assert codes == [:generated_class_missing, :invalid_library]
  end

  test "an artifact that cannot be read is a warning" do
    c = analyze(input("not a jar"))
    assert [%{code: :invalid_jar}] = c.diagnostics
    assert c.elements == [] and c.links == [] and c.enrichments == []
  end

  test "the same result twice" do
    assert canonical(analyze(input())) == canonical(analyze(input()))
  end

  property "the result does not depend on the order of the input elements" do
    expected = canonical(analyze(input()))

    check all(seed <- StreamData.integer(), max_runs: 10) do
      :rand.seed(:exsss, {seed, seed, seed})
      assert canonical(analyze(input(app(), Enum.shuffle(app_elements())))) == expected
    end
  end

  property "the result does not depend on the order of the JAR's entries" do
    expected = canonical(analyze(input()))

    check all(seed <- StreamData.integer(), max_runs: 5) do
      :rand.seed(:exsss, {seed, seed, seed})
      assert canonical(analyze(input(rebuild(&Enum.shuffle/1)))) == expected
    end
  end

  describe "messages" do
    test "each message and enum of a descriptor is a data_type with its fields or values" do
      c = analyze(input())
      types = for e <- c.elements, e.type == "data_type", into: %{}, do: {e.key, e}

      assert Map.keys(types) == [
               "grpc io.sdmap.greeter.v1.HelloReply",
               "grpc io.sdmap.greeter.v1.HelloRequest",
               "grpc shop.orders.v1.GetOrderRequest",
               "grpc shop.orders.v1.OrderStatus",
               "grpc shop.orders.v1.PlaceOrderReply",
               "grpc shop.orders.v1.PlaceOrderRequest"
             ]

      request = types["grpc shop.orders.v1.PlaceOrderRequest"]
      assert request.name == "PlaceOrderRequest" and request.layers == ["grpc"]

      assert request.attributes == %{
               "shown_in" => "gRPC messages",
               "grpc" => %{
                 "kind" => "message",
                 "name" => "shop.orders.v1.PlaceOrderRequest",
                 "file" => "orders.proto",
                 "fields" => [
                   %{"name" => "item", "number" => 1, "type" => "string", "label" => "optional"},
                   %{"name" => "tags", "number" => 2, "type" => "string", "label" => "repeated"},
                   %{
                     "name" => "quantities",
                     "number" => 3,
                     "type" => "int32",
                     "label" => "map",
                     "key_type" => "string"
                   }
                 ]
               },
               "java" => %{
                 "class" => "com.example.orders.api.PlaceOrderRequest",
                 "builder" => "com.example.orders.api.PlaceOrderRequest$Builder"
               }
             }

      assert types["grpc shop.orders.v1.OrderStatus"].attributes["grpc"]["values"] == [
               %{"name" => "ORDER_STATUS_UNSPECIFIED", "number" => 0},
               %{"name" => "ORDER_STATUS_OPEN", "number" => 1}
             ]

      assert types["grpc shop.orders.v1.PlaceOrderReply"].attributes["grpc"]["fields"]
             |> Enum.map(&{&1["type"], &1["ref"], &1["always_set"]}) == [
               {"string", nil, nil},
               {"shop.orders.v1.OrderStatus", "shop.orders.v1.OrderStatus", true}
             ]
    end

    test "a data_type represents the message class, its builder and its OrBuilder" do
      c = analyze(input())
      by_id = Map.new(app_elements() ++ c.elements, &{&1.id, &1})

      represented =
        for l <- c.links,
            l.type == "represents",
            by_id[l.from].type == "data_type",
            do: {by_id[l.from].key, by_id[l.to].key}

      # The order messages are in a bundled library, whose classes the map
      # does not hold.
      assert Enum.sort(represented) == [
               {"grpc io.sdmap.greeter.v1.HelloReply", "io.sdmap.grpc.greeter.HelloReply"},
               {"grpc io.sdmap.greeter.v1.HelloRequest", "io.sdmap.grpc.greeter.HelloRequest"},
               {"grpc io.sdmap.greeter.v1.HelloRequest",
                "io.sdmap.grpc.greeter.HelloRequest$Builder"},
               {"grpc io.sdmap.greeter.v1.HelloRequest",
                "io.sdmap.grpc.greeter.HelloRequestOrBuilder"}
             ]
    end

    test "each new operation carries its request and response message" do
      c = analyze(input())
      by_id = Map.new(app_elements() ++ c.elements, &{&1.id, &1})

      carries =
        for l <- c.links,
            l.type == "carries",
            do: {by_id[l.from].name, l.attributes["role"], by_id[l.to].key}

      assert {"OrderService/PlaceOrder", "request", "grpc shop.orders.v1.PlaceOrderRequest"} in carries

      assert {"OrderService/PlaceOrder", "response", "grpc shop.orders.v1.PlaceOrderReply"} in carries

      operations = for e <- c.elements, e.type == "operation", do: e.id
      assert length(carries) == 2 * length(operations)
    end

    test "a descriptor that cannot be read is a warning, not a crash" do
      assert {:ok, file} =
               SdmapProtobufWire.FileDescriptor.decode(<<10, 7, "a.proto", 18, 1, "p">>)

      assert file.messages == []
      assert {[], [{"X", _}]} = SdmapGrpcJava.Descriptors.read([broken_proto_class()])
    end
  end

  defp broken_proto_class do
    %{
      name: "X",
      methods: [
        %{
          name: "<clinit>",
          calls: [],
          sequence: [
            {:string, "\u00FF\u00FF"},
            {:call,
             {"com.google.protobuf.Descriptors$FileDescriptor", "internalBuildGeneratedFileFrom",
              "()V"}}
          ]
        }
      ]
    }
  end
end
