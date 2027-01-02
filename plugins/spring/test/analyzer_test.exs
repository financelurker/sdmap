# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapSpring.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  doctest SdmapSpring.Web
  doctest SdmapSpring.Environment
  doctest SdmapSpring.Java

  @golden Path.expand("golden/sample-app.jsonl", __DIR__)
  @shop_golden Path.expand("golden/shop-app.jsonl", __DIR__)
  @grpc_golden Path.expand("golden/spring-grpc-app.jsonl", __DIR__)
  @pipelines_golden Path.expand("golden/pipeline-app.jsonl", __DIR__)
  @http_clients_golden Path.expand("golden/http-clients-app.jsonl", __DIR__)
  @messaging_golden Path.expand("golden/messaging-app.jsonl", __DIR__)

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

  defp by_type(c, type), do: c.elements |> Enum.filter(&(&1.type == type)) |> Enum.map(& &1.key)

  # Contracts by their names, which are easier to read than their keys.
  defp names_of(c, type),
    do: c.elements |> Enum.filter(&(&1.type == type)) |> Enum.map(& &1.name)

  @contracts ~w(operation channel dataset trigger)

  defp names(c) do
    Map.new(jar_elements() ++ c.elements, fn
      %{type: type} = e when type in @contracts -> {e.id, e.name}
      e -> {e.id, e.key}
    end)
  end

  defp links(c, type) do
    n = names(c)
    for l <- c.links, l.type == type, do: {n[l.from], n[l.to]}
  end

  test "matches the golden file for the sample app" do
    actual = canonical(analyze(input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the shop app, after the flyway and jpa analyzers" do
    actual = canonical(analyze(shop_with_tables()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@shop_golden, actual)

    assert actual == File.read!(@shop_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "Querydsl reads and writes the table of the entity of its query class" do
    input = shop_with_tables()
    c = analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.name || &1.key})

    found =
      for l <- c.links,
          l.type in ["reads", "writes"],
          String.starts_with?(keys[l.from] || "", "all(") or
            String.starts_with?(keys[l.from] || "", "purge("),
          do: {keys[l.from] |> String.split("(") |> hd(), l.type, keys[l.to]}

    assert Enum.sort(found) == [
             {"all", "reads", "orders"},
             {"purge", "writes", "orders"}
           ]
  end

  test "Spring Data REST exports public repositories under their paths and base path" do
    input = shop_with_tables()
    c = analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})
    rest = Enum.filter(c.elements, &(&1.type == "operation" and &1.name =~ " /api/rest/"))

    exposed =
      for l <- c.links,
          l.type == "exposes",
          op = Enum.find(rest, &(&1.id == l.to)),
          op != nil,
          String.starts_with?(op.name, "GET /api/rest/labels"),
          do: {keys[l.from], op.name}

    # The path and the searches of the annotations; `trending` is hidden.
    assert Enum.sort(exposed) == [
             {"io.sdmap.shop.catalog.TagRepository", "GET /api/rest/labels"},
             {"io.sdmap.shop.catalog.TagRepository", "GET /api/rest/labels/{id}"},
             {"io.sdmap.shop.catalog.TagRepository#byName(Ljava/lang/String;)Ljava/util/List;",
              "GET /api/rest/labels/search/byName"},
             {"io.sdmap.shop.catalog.TagRepository#byPrefix(Ljava/lang/String;)Ljava/util/List;",
              "GET /api/rest/labels/search/prefixed"}
           ]

    names = Enum.map(rest, & &1.name)
    # Plural of the entity's name; a repository with `exported = false` and
    # bases with an open entity are not exported.
    assert "POST /api/rest/purchaseOrders" in names
    refute Enum.any?(names, &(&1 =~ ~r/reviews|catalog|named/i))

    labels = Enum.find(rest, &(&1.name == "GET /api/rest/labels"))

    from = Enum.map(labels.attributes["resolved_from"], & &1["key"])
    assert "spring.data.rest.base-path" in from
  end

  test "matches the golden file for the Spring gRPC app, after the grpc_java analyzer" do
    actual = canonical(analyze(grpc_app()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@grpc_golden, actual)

    assert actual == File.read!(@grpc_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the messaging app" do
    actual = canonical(analyze(messaging_app()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@messaging_golden, actual)

    assert actual == File.read!(@messaging_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  # KafkaConfig builds a producer factory (TracingProducerInterceptor in
  # its configuration map), which replaces Boot's (MetricsProducerInterceptor
  # of application.yml), auditTemplate on it (SigningProducerInterceptor,
  # then the factory's), isolatedTemplate on a factory of its own
  # (MetricsProducerInterceptor, as a class constant), and the listener
  # factory auditFactory (AuditRecordInterceptor). Boot's
  # kafkaListenerContainerFactory applies the GlobalRecordInterceptor
  # bean.
  # ShipmentService sends to the queue shipments through the default
  # exchange: by its routing key alone (heuristic, as the template's
  # exchange may be configured) and with the exchange "" (exact). Its send
  # to the exchange events reaches queues only through bindings: no link.
  test "RabbitMQ sends through the default exchange publish to the queue their routing key names" do
    input = messaging_app()
    c = analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    sends =
      for l <- c.links,
          l.type == "publishes",
          String.starts_with?(n[l.from], "io.sdmap.messaging.ShipmentService#"),
          do: {n[l.from] |> String.split("#") |> List.last(), n[l.to], l.attributes["heuristic"]}

    assert Enum.sort(sends) == [
             {"ship(Ljava/lang/String;)V", "amqp - shipments", true},
             {"shipNamed(Ljava/lang/String;)V", "amqp - shipments", nil}
           ]
  end

  test "a send whose topic comes from outside is a warning, not a channel" do
    c = analyze(messaging_app())

    assert [record, topic] =
             for(d <- c.diagnostics, d.code == :unresolved_channel, do: d.message)

    assert record =~ "Envelopes#outside()V"
    assert topic =~ "Notifier#forward()V (line 40)"
    refute Enum.any?(c.elements, &(&1.type == "channel" and &1.key =~ ~r/message|payload/))
  end

  test "a message or record goes to the topic it names, else to the default one" do
    input = messaging_app()
    c = analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    sends =
      for l <- c.links,
          l.type == "publishes",
          "io.sdmap.messaging.Envelopes#" <> method <- [n[l.from]],
          do: {method, n[l.to]}

    assert Enum.sort(sends) == [
             {"fallback()V", "kafka kafka ${spring.kafka.template.default-topic}"},
             {"header()V", "kafka kafka by-header"},
             {"helper()V", "kafka kafka by-helper"},
             {"map(Z)V", "kafka kafka by-map"},
             {"map(Z)V", "kafka kafka by-map-late"},
             {"record()V", "kafka kafka by-record"}
           ]
  end

  test "sends name their template; Kafka and RabbitMQ templates and listener factories run their interceptors" do
    input = messaging_app()
    c = analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})
    method = fn key -> key |> String.split("#") |> List.last() |> String.split("(") |> hd() end
    short = fn key -> key |> String.split("#") |> hd() |> String.split(".") |> List.last() end

    publishes =
      for l <- c.links,
          l.type == "publishes",
          not (n[l.from] =~ ~r/Envelopes#|Handed|FailingListeners#|RetriedListener#/),
          do: {method.(n[l.from]), n[l.to], Enum.map(l.attributes["clients"] || [], &n[&1])}

    assert Enum.sort(publishes) == [
             {"ask", "kafka kafka questions", ["spring kafka template askingTemplate"]},
             {"askAgain", "kafka kafka questions", ["spring kafka template askingTemplate"]},
             {"audit", "kafka kafka audit", ["spring kafka template auditTemplate"]},
             {"closed", "amqp - archive", ["spring rabbitmq template rabbitTemplate"]},
             {"closed", "kafka kafka closings", ["spring kafka template auditTemplate"]},
             {"isolated", "kafka kafka isolated", ["spring kafka template isolatedTemplate"]},
             {"paid", "kafka kafka receipts", ["spring kafka template auditTemplate"]},
             {"paid", "kafka kafka reminders", ["spring kafka template auditTemplate"]},
             {"ship", "amqp - shipments", ["spring rabbitmq template rabbitTemplate"]},
             {"shipNamed", "amqp - shipments", ["spring rabbitmq template rabbitTemplate"]}
           ]

    intercepts =
      for l <- c.links,
          l.type == "intercepts",
          not (n[l.to] =~ ~r/FailingListeners#|RetriedListener#|FilteredL/),
          do:
            {n[l.to] |> String.split(".") |> List.last(), l.attributes["order"],
             short.(n[l.from]), l.attributes["phase"], l.attributes["binding"]}

    assert Enum.sort(intercepts) == [
             {"Listeners#onAudit(Ljava/lang/String;)V", 0, "AuditRecordInterceptor", "before",
              "registration"},
             {"Listeners#onOrder(Ljava/lang/String;)V", 0, "GlobalRecordInterceptor", "before",
              "global"},
             {"Listeners#onShipment(Ljava/lang/String;)V", 0, "DecompressingPostProcessor",
              "before", "registration"},
             {"spring kafka template askingTemplate", 0, "TracingProducerInterceptor", "before",
              "registration"},
             {"spring kafka template auditTemplate", 0, "SigningProducerInterceptor", "before",
              "registration"},
             {"spring kafka template auditTemplate", 1, "TracingProducerInterceptor", "before",
              "registration"},
             {"spring kafka template isolatedTemplate", 0, "MetricsProducerInterceptor", "before",
              "registration"},
             {"spring rabbitmq template rabbitTemplate", 0, "CompressingPostProcessor", "before",
              "registration"}
           ]

    assert Enum.filter(c.diagnostics, &(&1.code == :interceptor_not_resolved)) == []

    # Without the producer factory bean, Boot's applies, with the
    # interceptors of application.yml.
    without =
      Enum.reject(input.elements, &String.contains?(&1.key, "KafkaConfig#producerFactory("))

    boot = analyze(%{input | elements: without})

    assert [
             {0, "SigningProducerInterceptor", "registration"},
             {1, "MetricsProducerInterceptor", "global"}
           ] ==
             for(
               l <- boot.links,
               l.type == "intercepts",
               n[l.to] == "spring kafka template auditTemplate",
               do: {l.attributes["order"], short.(n[l.from]), l.attributes["binding"]}
             )
             |> Enum.sort()

    # The setups of Kafka and AMQP share one setup component.
    assert Enum.uniq_by(c.elements, & &1.id) == c.elements

    # The same, whatever the order of the elements.
    assert canonical(analyze(%{input | elements: Enum.reverse(input.elements)})) == canonical(c)
  end

  test "matches the golden file for the HTTP clients app" do
    actual = canonical(analyze(http_clients_app()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@http_clients_golden, actual)

    assert actual == File.read!(@http_clients_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "URLs that builders assemble, and of an HTTP interface, are followed" do
    input = http_clients_app()
    c = analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    requests =
      for %{type: "requests"} = l <- c.links,
          [_, method] <- [
            Regex.run(~r/clients\.((?:Built|Stock(?:Exchange)|Stream)\w*#\w+)/, keys[l.from])
          ],
          do: {method, keys[l.to]}

    assert Enum.sort(requests) == [
             # A computed host names no service, and a computed path no operation.
             {"BuiltRequests#computed", "http - GET /computed"},
             {"BuiltRequests#entity", "http built GET /entity"},
             {"BuiltRequests#entity", "http built POST /entity"},
             {"BuiltRequests#entity", "http built PUT /entity"},
             {"BuiltRequests#host", "http other GET /host"},
             {"BuiltRequests#path", "http built GET /v1/path"},
             # The base URL of the client with which the code creates the interface.
             {"StockExchange#stock", "http stock GET /v2/exchange/stock"}
             # `StreamController#page` forwards to a JSP, which is no endpoint.
           ]
  end

  # HttpClientConfig builds six clients: paymentClient (AuthInterceptor),
  # auditClient (the TracingInterceptor bean it takes, then
  # AuthInterceptor), ledgerClient (the same, by setInterceptors and
  # getInterceptors().add), journalClient (a list it builds itself, not
  # read), catalogClient (AuthInterceptor and a lambda)
  # and the WebClient stockClient (LoggingFilter). The two built with the
  # RestTemplateBuilder then run TimingInterceptor, which the
  # RestTemplateCustomizer bean timing adds (global). PaymentService calls two of
  # them, by field name and by @Qualifier, OrderPlacer paymentClient;
  # CatalogService through a local
  # variable. The Feign clients InventoryApi and PricingApi both run the
  # component CorrelationInterceptor (global); InventoryApi also the
  # lambda of its configuration's @Bean inventoryKey. application.properties
  # adds TenantInterceptor to every Feign client (global) and
  # PricingKeyInterceptor to the pricing client (registration).
  test "requests name the client bean they are made on, which its interceptors intercept" do
    input = http_clients_app()
    c = analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})
    short = fn key -> key |> String.split("#") |> hd() |> String.split(".") |> List.last() end

    requests =
      for l <- c.links,
          l.type == "requests",
          not (n[l.from] =~ "Handed"),
          is_map_key(l.attributes, "clients"),
          do: {short.(n[l.from]), n[l.to], Enum.map(l.attributes["clients"], &n[&1])}

    assert Enum.sort(requests) == [
             {"CatalogService", "http catalog GET /products",
              ["spring http client catalogClient"]},
             {"InventoryApi", "http inventory GET /stock",
              ["spring http client io.sdmap.clients.feign.InventoryApi"]},
             {"OrderPlacer", "http orders POST /orders", ["spring http client paymentClient"]},
             {"PaymentService", "http audit POST /events", ["spring http client auditClient"]},
             {"PaymentService", "http payments POST /charges",
              ["spring http client paymentClient"]},
             {"PricingApi", "http pricing GET /prices",
              ["spring http client io.sdmap.clients.feign.PricingApi"]},
             {"StockService", "http stock GET /levels", ["spring http client stockClient"]}
           ]

    intercepts =
      for l <- c.links,
          l.type == "intercepts",
          String.starts_with?(n[l.to], "spring http client"),
          do:
            {n[l.to], l.attributes["order"], n[l.from] |> String.split("#") |> List.last(),
             l.attributes["phase"], l.attributes["binding"]}

    intercept =
      "intercept(Lorg/springframework/http/HttpRequest;[BLorg/springframework/http/client/ClientHttpRequestExecution;)Lorg/springframework/http/client/ClientHttpResponse;"

    filter =
      "filter(Lorg/springframework/web/reactive/function/client/ClientRequest;Lorg/springframework/web/reactive/function/client/ExchangeFunction;)Ljava/lang/Object;"

    inventory = "spring http client io.sdmap.clients.feign.InventoryApi"
    pricing = "spring http client io.sdmap.clients.feign.PricingApi"

    assert Enum.sort(intercepts) == [
             {"spring http client auditClient", 0, intercept, "around", "registration"},
             {"spring http client auditClient", 1, intercept, "around", "registration"},
             {"spring http client auditClient", 2, intercept, "around", "global"},
             {"spring http client catalogClient", 0, intercept, "around", "registration"},
             {"spring http client catalogClient", 1,
              "catalogClient()Lorg/springframework/web/client/RestClient;", "around",
              "registration"},
             {inventory, 0, "apply(Lfeign/RequestTemplate;)V", "before", "global"},
             {inventory, 1, "inventoryKey()Lfeign/RequestInterceptor;", "before", "registration"},
             {inventory, 2, "apply(Lfeign/RequestTemplate;)V", "before", "global"},
             {pricing, 0, "apply(Lfeign/RequestTemplate;)V", "before", "global"},
             {pricing, 1, "apply(Lfeign/RequestTemplate;)V", "before", "global"},
             {pricing, 2, "apply(Lfeign/RequestTemplate;)V", "before", "registration"},
             {"spring http client ledgerClient", 0, intercept, "around", "registration"},
             {"spring http client ledgerClient", 1, intercept, "around", "registration"},
             {"spring http client paymentClient", 0, intercept, "around", "registration"},
             {"spring http client paymentClient", 1, intercept, "around", "global"},
             {"spring http client stockClient", 0, filter, "around", "registration"}
           ]

    # journalClient sets a list built in a local variable: reported, not guessed.
    assert [%{message: message}] =
             Enum.filter(c.diagnostics, &(&1.code == :interceptor_not_resolved))

    assert message =~ "HttpClientConfig#journalClient()"

    # The same, whatever the order of the elements.
    assert canonical(analyze(%{input | elements: Enum.reverse(input.elements)})) == canonical(c)
  end

  test "matches the golden file for the pipeline app" do
    actual = canonical(analyze(pipeline_app()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@pipelines_golden, actual)

    assert actual == File.read!(@pipelines_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  describe "Spring gRPC" do
    setup do
      input = grpc_app()
      c = analyze(input)
      by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

      label = fn
        %{type: "operation"} = e -> e.key
        e -> e.key |> String.split("#") |> hd() |> String.split(".") |> List.last()
      end

      method = fn e -> e.key |> String.split("#") |> List.last() |> String.split("(") |> hd() end

      uses =
        for l <- c.links,
            %{type: "operation"} = to <- [by_id[l.to]],
            from = by_id[l.from],
            do: {"#{label.(from)}.#{method.(from)}", l.type, to.key, l.attributes}

      %{input: input, c: c, by_id: by_id, uses: Enum.sort(uses)}
    end

    test "services expose and clients request in the namespaces of their configuration", ctx do
      assert ctx.uses == [
               {"GreeterEndpoint.sayHello", "exposes",
                "grpc greeter io.sdmap.greeter.v1.Greeter/SayHello", %{}},
               {"NameCollector.collectNames", "exposes",
                "grpc greeter io.sdmap.greeter.v1.Greeter/CollectNames", %{}},
               {"OrderGateway.place", "requests",
                "grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder",
                %{"lines" => [21], "nodes" => [5]}},
               {"PricingClient.quote", "requests",
                "grpc pricing io.sdmap.greeter.v1.Greeter/SayHello",
                %{"heuristic" => true, "lines" => [21], "nodes" => [3]}},
               {"PricingClient.quote", "requests",
                "grpc pricing.prod.svc io.sdmap.greeter.v1.Greeter/SayHello",
                %{"heuristic" => true, "lines" => [21], "nodes" => [3]}}
             ]
    end

    test "the setup of gRPC holds the server and the channels that Spring gRPC builds", ctx do
      setup =
        for e <- ctx.c.elements,
            e.attributes["framework"] == "spring",
            "setup" in e.layers,
            e.attributes["setup"]["kind"] != "interceptor",
            into: %{},
            do: {e.key, e.attributes}

      from = fn key, part ->
        [
          %{
            "part" => part,
            "key" => key,
            "file" => "BOOT-INF/classes/application.yml",
            "profile" => "default"
          }
        ]
      end

      assert setup == %{
               "spring server" => %{
                 "framework" => "spring",
                 "setup" => %{"kind" => "server", "side" => "server", "port" => 9090},
                 "resolved_from" => from.("spring.grpc.server.port", "port")
               },
               "spring channel orders" => %{
                 "framework" => "spring",
                 "setup" => %{
                   "kind" => "channel",
                   "name" => "orders",
                   "target" => "static://Orders.Shop.svc:9090",
                   "namespace" => "orders.shop.svc"
                 },
                 "resolved_from" => from.("spring.grpc.client.channel.orders.target", "target")
               },
               "spring channel pricing" => %{
                 "framework" => "spring",
                 "setup" => %{
                   "kind" => "channel",
                   "name" => "pricing",
                   "target" => "dns:///pricing:443",
                   "namespace" => "pricing"
                 },
                 "resolved_from" => from.("spring.grpc.client.channel.pricing.target", "target")
               }
             }

      # The setup of the artifact and of gRPC come from grpc_java, which
      # ran before; this analyzer links to them.
      frame = Enum.find(ctx.input.elements, &(&1.key == "setup grpc"))
      refute Enum.any?(ctx.c.elements, &(&1.key in ["setup", "setup grpc"]))

      for e <- ctx.c.elements, Map.has_key?(setup, e.key) do
        assert e.parent == frame.id
      end
    end

    test "interceptors apply globally by annotation or to the services that name them", ctx do
      by_id = Map.new(ctx.input.elements ++ ctx.c.elements, &{&1.id, &1})
      name = fn id -> by_id[id].key end

      interceptors =
        for e <- ctx.c.elements,
            e.attributes["setup"]["kind"] == "interceptor",
            into: %{},
            do: {e.key, {e.name, e.attributes["setup"]["side"]}}

      assert interceptors == %{
               "spring interceptor io.sdmap.sgrpc.AuditInterceptor" =>
                 {"AuditInterceptor", "server"},
               "spring interceptor io.sdmap.sgrpc.AuthInterceptor" =>
                 {"AuthInterceptor", "server"},
               "spring interceptor io.sdmap.sgrpc.GrpcConfig#tracing()Lio/grpc/ClientInterceptor;" =>
                 {"tracing", "client"}
             }

      # Every gRPC interceptor runs around the call, in the pipeline at the
      # transport stage, bound globally or where it is registered.
      intercepts =
        for l <- ctx.c.links, l.type == "intercepts" do
          assert l.attributes["stage"] == "transport"
          assert %{"mechanism" => "pipeline", "phase" => "around"} = l.attributes

          assert l.attributes["binding"] ==
                   if(l.attributes["global"], do: "global", else: "registration")

          {name.(l.from) |> String.split(".") |> List.last(), name.(l.to),
           Map.drop(l.attributes, ~w(stage mechanism phase binding))}
        end

      assert Enum.sort(intercepts) == [
               {"AuditInterceptor", "grpc io.sdmap.sgrpc.GreeterEndpoint", %{}},
               {"AuthInterceptor", "grpc io.sdmap.sgrpc.GreeterEndpoint",
                %{"global" => true, "order" => 10}},
               {"AuthInterceptor", "grpc io.sdmap.sgrpc.NameCollector",
                %{"global" => true, "order" => 10}},
               {"GrpcConfig#tracing()Lio/grpc/ClientInterceptor;", "spring channel orders",
                %{"global" => true, "order" => 5}},
               {"GrpcConfig#tracing()Lio/grpc/ClientInterceptor;", "spring channel pricing",
                %{"global" => true, "order" => 5}}
             ]

      # The interceptor with a bean stands for the bean, the others for
      # their class or @Bean method.
      represented =
        for l <- ctx.c.links,
            l.type == "represents",
            by_id[l.from].attributes["setup"]["kind"] == "interceptor",
            into: %{},
            do: {by_id[l.from].name, {by_id[l.to].type, by_id[l.to].key}}

      assert represented == %{
               "AuditInterceptor" => {"unit", "io.sdmap.sgrpc.AuditInterceptor"},
               "AuthInterceptor" => {"component", "io.sdmap.sgrpc.AuthInterceptor"},
               "tracing" =>
                 {"function", "io.sdmap.sgrpc.GrpcConfig#tracing()Lio/grpc/ClientInterceptor;"}
             }
    end

    test "an operation records where its namespace came from", ctx do
      [prod] =
        for e <- ctx.c.elements,
            e.key == "grpc pricing.prod.svc io.sdmap.greeter.v1.Greeter/SayHello",
            do: e

      assert prod.layers == ["grpc"]

      assert prod.attributes["grpc"] == %{
               "service" => "io.sdmap.greeter.v1.Greeter",
               "method" => "SayHello",
               "streaming" => "unary"
             }

      assert prod.attributes["resolved_from"] == [
               %{
                 "part" => "namespace",
                 "key" => "spring.grpc.client.channel.pricing.target",
                 "file" => "BOOT-INF/classes/application-prod.yml",
                 "profile" => "prod"
               }
             ]
    end

    test "with grpc_java, each method has at most one link to each gRPC method", ctx do
      all =
        for l <- ctx.input.links ++ ctx.c.links,
            %{attributes: %{"contract" => %{"technology" => "grpc"} = contract}} <-
              [ctx.by_id[l.to]],
            do: {l.from, contract["address"], contract["namespace"]}

      per_method = Enum.group_by(all, &{elem(&1, 0), elem(&1, 1)}, &elem(&1, 2))

      # Only the clients that reach several namespaces over the profiles
      # have more than one link to the same gRPC method.
      for {{from, _}, namespaces} <- per_method, length(namespaces) > 1 do
        assert ctx.by_id[from].key =~ "PricingClient#quote"
        assert Enum.uniq(namespaces) == namespaces
      end

      # The classes that grpc-spring or plain grpc-java register are left
      # to their analyzers.
      refute Enum.any?(ctx.uses, fn {m, _, _, _} -> m =~ ~r/DevhGreeter|LegacyGreeter/ end)
    end

    test "a method that an earlier analyzer linked gets no second link", ctx do
      [operation] =
        for e <- ctx.c.elements,
            e.key == "grpc greeter io.sdmap.greeter.v1.Greeter/SayHello",
            do: e

      [endpoint] =
        for {_, e} <- ctx.by_id,
            e.type == "function",
            String.starts_with?(e.key, "io.sdmap.sgrpc.GreeterEndpoint#sayHello"),
            do: e

      other = %{operation | id: SdmapSpec.Id.digest("elsewhere"), key: "grpc - x"}
      earlier = SdmapSdk.Link.new("exposes", endpoint.id, other.id, %{})
      input = %{ctx.input | elements: [other | ctx.input.elements], links: [earlier]}
      c = analyze(input)

      refute Enum.any?(c.links, &(&1.from == endpoint.id))
      assert Enum.any?(c.links, &(&1.type == "exposes"))
    end

    test "no secret of the configuration reaches the result", ctx do
      refute canonical(ctx.c) =~ "fake-grpc-secret"
    end

    test "each service class gets a gRPC service component that represents its bean", ctx do
      services =
        for e <- ctx.c.elements, e.type == "component", e.attributes["framework"] == "grpc" do
          represented =
            for l <- ctx.c.links,
                l.type == "represents",
                l.from == e.id,
                to = ctx.by_id[l.to],
                do: {to.type, to.attributes["framework"], to.key}

          {e.key, e.attributes["grpc"]["services"], represented}
        end

      assert Enum.sort(services) == [
               {"grpc io.sdmap.sgrpc.GreeterEndpoint", ["io.sdmap.greeter.v1.Greeter"],
                [{"component", "spring", "io.sdmap.sgrpc.GreeterEndpoint"}]},
               {"grpc io.sdmap.sgrpc.NameCollector", ["io.sdmap.greeter.v1.Greeter"],
                [{"component", "spring", "io.sdmap.sgrpc.NameCollector"}]}
             ]

      represented = for l <- ctx.c.links, l.type == "represents", do: l.to
      assert represented == Enum.uniq(represented)
    end

    test "in a LogNet app, links no gRPC method; LogNet's services are beans" do
      input = lognet_app()
      c = analyze(input)
      by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

      refute Enum.any?(c.links, fn l ->
               match?(%{attributes: %{"contract" => %{"technology" => "grpc"}}}, by_id[l.to])
             end)

      [service] = for e <- input.elements, e.key == "io.sdmap.lgrpc.GreeterService", do: e
      assert Enum.any?(c.links, &(&1.type == "represents" and &1.to == service.id))
    end

    test "in a grpc-spring app, links only the Spring gRPC service" do
      input = devh_app()
      c = analyze(input)
      by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

      grpc =
        for l <- c.links,
            %{attributes: %{"contract" => %{"technology" => "grpc"}}} = to <- [by_id[l.to]],
            do: {by_id[l.from].key |> String.split("(") |> hd(), l.type, to.key}

      assert grpc == [
               {"io.sdmap.dgrpc.SpringGreeter#streamGreetings", "exposes",
                "grpc greeter-devh io.sdmap.greeter.v1.Greeter/StreamGreetings"}
             ]

      # grpc-spring's services are beans all the same.
      [service] = for e <- input.elements, e.key == "io.sdmap.dgrpc.GreeterService", do: e
      assert Enum.any?(c.links, &(&1.type == "represents" and &1.to == service.id))
    end

    test "the result does not depend on the order of the input elements", ctx do
      expected = canonical(ctx.c)

      check all(elements <- constant(ctx.input.elements) |> map(&Enum.shuffle/1), max_runs: 5) do
        assert canonical(analyze(%{ctx.input | elements: elements})) == expected
      end
    end
  end

  describe "gRPC channel and stub beans" do
    setup do
      input = checkout_app()
      c = analyze(input)
      [c: c, input: input, by_id: Map.new(input.elements ++ c.elements, &{&1.id, &1})]
    end

    test "a stub call on an injected channel or stub bean requests in the namespace of its target",
         ctx do
      channel = Enum.find(ctx.c.elements, &(&1.key == "spring channel shopChannel"))

      requests =
        for l <- ctx.c.links,
            l.type == "requests",
            do:
              {ctx.by_id[l.from].key |> String.split("(") |> hd(), ctx.by_id[l.to].key,
               l.attributes}

      # RefundService names its channel by @Qualifier, ReturnService gets
      # the stub bean warehouseStub built on shopChannel. QuoteService gets
      # one of three channels, unnamed, and StockService a channel whose
      # target the code reads from the environment: no link.
      attributes = fn line, node ->
        %{
          "clients" => [channel.id],
          "lines" => [line],
          "nodes" => [node]
        }
      end

      assert Enum.sort(requests) == [
               {"io.sdmap.shop.client.RefundService#refund", "grpc shop shop.v1.Pricing/GetQuote",
                attributes.(22, 6)},
               {"io.sdmap.shop.client.RefundService#refund",
                "grpc shop-staging shop.v1.Pricing/GetQuote", attributes.(22, 6)},
               {"io.sdmap.shop.client.ReturnService#restock",
                "grpc shop shop.v1.Warehouse/Reserve", attributes.(18, 6)},
               {"io.sdmap.shop.client.ReturnService#restock",
                "grpc shop-staging shop.v1.Warehouse/Reserve", attributes.(18, 6)}
             ]
    end

    test "each channel bean is a channel of the setup that represents its @Bean method", ctx do
      channels =
        for e <- ctx.c.elements,
            get_in(e.attributes, ["setup", "kind"]) == "channel",
            into: %{} do
          [method] =
            for l <- ctx.c.links,
                l.type == "represents",
                l.from == e.id,
                do: ctx.by_id[l.to].key |> String.split("#") |> List.last()

          {e.key, {e.attributes["setup"]["target"], method}}
        end

      assert channels == %{
               "spring channel legacyChannel" =>
                 {"dns:///legacy:9090", "legacyChannel()Lio/grpc/ManagedChannel;"},
               "spring channel reportChannel" =>
                 {"dns:///reports:9090", "reportChannel()Lio/grpc/ManagedChannel;"},
               "spring channel shopChannel" =>
                 {"dns:///shop:9090", "shopChannel(Ljava/lang/String;)Lio/grpc/ManagedChannel;"},
               "spring channel stockChannel" => {nil, "stockChannel()Lio/grpc/ManagedChannel;"}
             }
    end

    test "the result does not depend on the order of the input elements", ctx do
      expected = canonical(ctx.c)

      check all(elements <- constant(ctx.input.elements) |> map(&Enum.shuffle/1), max_runs: 5) do
        assert canonical(analyze(%{ctx.input | elements: elements})) == expected
      end
    end
  end

  describe "Kafka in the shop app" do
    setup do
      c = analyze(input(shop(), shop_elements()))
      names = Map.new(shop_elements() ++ c.elements, &{&1.id, &1.key})

      uses =
        for l <- c.links, l.type in ["listens", "publishes"], into: MapSet.new() do
          {l.type, names[l.from] |> String.split("#") |> List.last(), names[l.to],
           l.attributes["heuristic"] == true}
        end

      %{c: c, uses: uses}
    end

    test "sender and listener of a configured topic meet on one channel per cluster", %{uses: u} do
      for cluster <- ["kafka-1,kafka-2", "localhost"] do
        assert {"publishes", "placed(J)V", "kafka #{cluster} orders", false} in u

        assert {"listens", "onOrder(Ljava/lang/String;)Ljava/lang/String;",
                "kafka #{cluster} orders", false} in u
      end
    end

    test "constant topics, @SendTo and the default topic", %{uses: u} do
      assert {"publishes", "audited(J)V", "kafka kafka-1,kafka-2 order-audit", false} in u

      assert {"publishes", "onOrder(Ljava/lang/String;)Ljava/lang/String;",
              "kafka kafka-1,kafka-2 shipments", false} in u

      assert {"publishes", "fallback(Ljava/lang/String;)V",
              "kafka kafka-1,kafka-2 order-fallback", false} in u
    end

    test "Spring sends a reply once the listener has returned", %{c: c} do
      names = Map.new(shop_elements() ++ c.elements, &{&1.id, &1.key})

      phases =
        for l <- c.links,
            l.type == "publishes",
            uniq: true,
            do: {names[l.from] =~ "#onOrder(", l.attributes["phase"]}

      assert Enum.sort(phases) == [{false, nil}, {true, "after_returning"}]
    end

    test "the channel records the configuration values it came from", %{c: c} do
      orders = Enum.find(c.elements, &(&1.key == "kafka localhost orders"))

      assert Enum.map(orders.attributes["resolved_from"], &{&1["part"], &1["key"], &1["profile"]}) ==
               [
                 {"address", "topics.orders", "default"},
                 {"namespace", "spring.kafka.bootstrap-servers", "local"}
               ]

      assert orders.attributes["contract"]["namespace"] == "localhost"
      assert orders.attributes["kafka"] == %{"topic" => "orders"}
    end

    test "an unresolved topic stays as written and is reported" do
      jar = with_config([{"application.properties", "spring.application.name=shop\n"}], shop())
      c = analyze(input(jar, shop_elements()))
      assert Enum.any?(c.elements, &(&1.key == "kafka - ${topics.orders}"))

      assert Enum.any?(
               c.diagnostics,
               &(&1.code == :unresolved_placeholder and
                   &1.message =~ "no value or default for topics.orders")
             )

      # The topic's key is then required from the environment.
      orders =
        Enum.find(c.elements, &(&1.type == "config_property" and &1.key == "topics.orders"))

      assert orders.attributes["required"] == ["default"]
      assert Enum.any?(c.elements, &(&1.key == "env shop TOPICS_ORDERS"))
    end
  end

  describe "the shop app as a module" do
    # The shop app without configuration of its own, in these applications.
    defp shop_in(applications) do
      input =
        [{"application.properties", ""}]
        |> with_config(shop())
        |> input(shop_elements())
        |> SdmapTest.Bundling.in_applications(applications)

      {input, analyze(input)}
    end

    defp keys(c, type), do: for(e <- c.elements, e.type == type, do: e.key)

    test "has the addresses that each application which bundles it configures" do
      shop =
        "spring.application.name=shop\nserver.servlet.context-path=/s\ntopics.orders=orders\n"

      bill = "spring.application.name=bill\nserver.servlet.context-path=/b\n"

      {_, c} =
        shop_in(%{
          "bill" => %{"application.properties" => bill},
          "shop" => %{"application.properties" => shop}
        })

      operations = for "http " <> _ = key <- keys(c, "operation"), do: key
      assert Enum.any?(operations, &(&1 =~ ~r"^http shop [A-Z]+ /s/"))
      assert Enum.any?(operations, &(&1 =~ ~r"^http bill [A-Z]+ /b/"))
      refute Enum.any?(operations, &(&1 =~ ~r"^http (shop [A-Z]+ /b|bill [A-Z]+ /s)/"))
      assert "kafka - orders" in keys(c, "channel")

      # The one that does not set the topic needs it from its environment.
      sources = keys(c, "config_source")
      assert "env bill TOPICS_ORDERS" in sources
      refute "env shop TOPICS_ORDERS" in sources
    end
  end

  describe "requirements of the shop app on its environment" do
    setup do
      c = analyze(input(shop(), shop_elements()))
      names = Map.new(shop_elements() ++ c.elements, &{&1.id, &1.key})

      links =
        for l <- c.links, l.type in ["requires", "binds"], into: MapSet.new() do
          from = names[l.from] |> String.split(".") |> List.last()
          {l.type, from, names[l.to], l.attributes}
        end

      properties =
        for e <- c.elements, e.type == "config_property", into: %{}, do: {e.key, e.attributes}

      %{c: c, links: links, properties: properties}
    end

    test "keys read without value or default are required, with every way in", ctx do
      for key <- ["shipping.carrier", "mail.host", "DB_HOST", "SHOP_HOME"] do
        assert ctx.properties[key]["required"] == ["default", "local"], key
      end

      refute Map.has_key?(ctx.properties["shipping.retries"], "required")
      refute Map.has_key?(ctx.properties["mail.port"], "required")

      assert {"requires", "carrier", "env shop SHIPPING_CARRIER", %{}} in ctx.links
      assert {"binds", "carrier", "env shop SHIPPING_CARRIER", %{}} in ctx.links
      assert {"binds", "carrier", "jvm_property shop shipping.carrier", %{}} in ctx.links
      assert {"binds", "carrier", "argument shop shipping.carrier", %{}} in ctx.links
    end

    test "a secret delegated to placeholders shows their names, never a value", ctx do
      assert ctx.properties["mail.password"]["secret"]

      assert ctx.properties["MAIL_PASSWORD"] == %{
               "required" => ["default", "local"],
               "secret" => true
             }

      assert {"binds", "password", "env shop MAIL_PASSWORD", %{}} in ctx.links
      assert {"requires", "MAIL_PASSWORD", "env shop MAIL_PASSWORD", %{}} in ctx.links

      # With a default, the delegated name is not required.
      assert ctx.properties["CACHE_SECRET"] == %{"secret" => true}
      assert {"binds", "secret", "env shop CACHE_SECRET", %{}} in ctx.links
      refute canonical(ctx.c) =~ "fake-"

      source = Enum.find(ctx.c.elements, &(&1.key == "env shop MAIL_PASSWORD"))
      assert source.attributes["secret"]
      assert source.attributes["contract"]["concept"] == "configuration"
      assert source.attributes["env"] == %{"name" => "MAIL_PASSWORD"}
    end

    test "a secret with a packaged value is not required", ctx do
      assert ctx.properties["api.token"] == %{
               "defined_in" => ["BOOT-INF/classes/application.yml"],
               "profiles" => ["default"],
               "secret" => true
             }
    end

    test "files loaded from outside the artifact", ctx do
      assert {"requires", "import", "file shop /etc/shop/extra.yml", %{}} in ctx.links
      assert {"requires", "import", "file shop /etc/secrets/", %{"optional" => true}} in ctx.links

      assert {"requires", "ShippingSettings", "file shop ${SHOP_HOME}/shipping.properties",
              %{"optional" => true}} in ctx.links

      tree = Enum.find(ctx.c.elements, &(&1.key == "file shop /etc/secrets/"))
      assert tree.attributes["file"] == %{"path" => "/etc/secrets/", "config_tree" => true}
    end

    test "direct reads of environment variables and system properties", ctx do
      assert {"requires", "ShippingSettings#region()Ljava/lang/String;", "env shop SHOP_REGION",
              %{}} in ctx.links

      assert {"requires", "ShippingSettings#debug()Ljava/lang/String;",
              "jvm_property shop shop.debug", %{"optional" => true}} in ctx.links
    end
  end

  describe "HTTP clients of the shop app" do
    setup do
      # With the jar analyzer's links, whose `calls` lead to the callers.
      input = shop_with_tables()
      c = analyze(input)
      names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

      requests =
        for l <- c.links, l.type == "requests", into: MapSet.new() do
          {names[l.from] |> String.split("#") |> hd() |> String.split(".") |> List.last(),
           names[l.to], l.attributes["heuristic"] == true}
        end

      %{c: c, requests: requests}
    end

    test "RestClient with a configured base URL, one request per profile", %{requests: r} do
      # `localhost`, that of the profile `local`, names no service.
      for host <- ["inventory-service", "-"] do
        assert {"InventoryClient", "http #{host} GET /v1/items/{}/stock", false} in r
        assert {"InventoryClient", "http #{host} POST /v1/items/{}/reservations", false} in r
      end
    end

    test "RestTemplate requests to its own service meet the served operations", %{
      c: c,
      requests: r
    } do
      assert {"OrderSelfCheck", "http shop GET /api/orders/{}", false} in r
      # exchange(…, HttpMethod.DELETE, …)
      assert {"OrderSelfCheck", "http shop DELETE /api/orders/{}", false} in r

      show = Enum.find(c.elements, &(&1.key == "http shop GET /api/orders/{}"))
      assert Enum.sort(show.layers) == ["clients", "spring"]
      assert Enum.any?(c.links, &(&1.type == "exposes" and &1.to == show.id))
    end

    test "HTTP interfaces are read from their annotations, exactly", %{c: c, requests: r} do
      assert {"PricingApi", "http pricing.example GET /api/prices/{}", false} in r
      assert {"PricingApi", "http pricing.example POST /api/prices", false} in r

      price = Enum.find(c.elements, &(&1.key == "http pricing.example GET /api/prices/{}"))

      assert price.attributes["resolved_from"] == [
               %{
                 "part" => "namespace",
                 "key" => "pricing.url",
                 "file" => "BOOT-INF/classes/application.yml",
                 "profile" => "default"
               }
             ]
    end

    test "an absolute URL in the code loses its query", %{requests: r} do
      assert {"OrderSelfCheck", "http audit.example POST /entries", false} in r
    end

    test "URLs that the code assembles keep their constant parts", %{requests: r} do
      # Concatenation, StringBuilder and String.format: the id becomes {}.
      for {method, path} <- [items: "items", notes: "notes", invoice: "invoice"] do
        assert {"OrderHistory", "http shop GET /api/orders/{}/#{path}", false} in r,
               "#{method}"
      end

      # A field stands for its @Value expression, here its default.
      assert {"OrderHistory", "http shop GET /api/archive/{}", false} in r
    end

    test "a URL passed in as a parameter is looked up in the callers", %{c: c, requests: r} do
      # fetch(path) is called from history(id) with "/orders/" + id + "/history".
      assert {"OrderHistory", "http shop GET /api/orders/{}/history", false} in r

      refute Enum.any?(c.diagnostics, &(&1.message =~ "OrderHistory#fetch"))
    end

    test "a URL without any constant part gives a warning, not a request", %{c: c} do
      assert [warning] = for(d <- c.diagnostics, d.code == :unresolved_url, do: d)
      assert warning.severity == :warning
      assert warning.message =~ "OrderHistory#forward"
      assert warning.message =~ "has no constant part"
    end

    test "no secret, user info or query of a configured URL reaches the result", %{c: c} do
      text = canonical(c)

      for secret <-
            ~w(fake-db-secret fake-url-secret fake-query-secret fake-token-secret robot apikey frag) do
        refute text =~ secret
      end
    end
  end

  test "applies when the jar analyzer found Spring" do
    assert Analyzer.applies?(input())

    plain = Element.new("artifact", "app", "plain.jar")

    plain_class =
      Element.new("unit", "app", "a.B",
        attributes: %{"annotations" => [%{"type" => "jakarta.Foo", "values" => %{}}]}
      )

    refute Analyzer.applies?(input(fixture(), [plain, plain_class]))

    annotated =
      put_in(plain_class.attributes["annotations"], [
        %{"type" => "org.springframework.stereotype.Service", "values" => %{}}
      ])

    assert Analyzer.applies?(input(fixture(), [plain, annotated]))

    boot = %{plain | attributes: %{"spring_boot_version" => "3.3.0"}}
    assert Analyzer.applies?(input(fixture(), [boot]))
  end

  test "finds endpoints from class and method mappings, linked to their handlers" do
    c = analyze(input())

    assert names_of(c, "operation") |> Enum.sort() == [
             "GET /api/owners",
             "GET /api/ping",
             "GET /owners/{id}",
             "POST /api/owners/archive"
           ]

    # The mapping {"", "/"} of OwnerApi gives "/api/owners" and "/api/owners/",
    # one contract with one address and one exposes link.
    owners = Enum.find(c.elements, &(&1.name == "GET /api/owners"))
    assert owners.key == "http - GET /api/owners"
    assert owners.attributes["contract"]["address"] == "GET /api/owners"
    assert owners.attributes["contract"]["namespace"] == nil
    assert [%{type: "exposes"}] = Enum.filter(c.links, &(&1.to == owners.id))

    assert {"io.sdmap.sample.owner.OwnerController#show(J)Ljava/lang/String;", "GET /owners/{id}"} in links(
             c,
             "exposes"
           )
  end

  test "an empty name is no system property" do
    {:ok, files} = :zip.unzip(shop(), [:memory])

    files =
      for {path, content} <- files,
          do: {path, :binary.replace(content, <<1, 10::16, "shop.debug">>, <<1, 0::16>>)}

    {:ok, {_, jar}} = :zip.create(~c"shop.jar", files, [:memory])

    sources =
      for %{type: "config_source"} = e <- analyze(input(jar, shop_elements())).elements, do: e

    assert "SHOP_REGION" in Enum.map(sources, & &1.name)
    assert Enum.filter(sources, &(&1.name in ["", "shop.debug"])) == []
  end

  # The sample app with its configuration files replaced by `config`.
  defp with_config(config, jar \\ fixture()) do
    {:ok, files} = :zip.unzip(jar, [:memory])

    kept =
      Enum.reject(files, fn {name, _} ->
        name |> List.to_string() |> String.starts_with?("BOOT-INF/classes/application")
      end)

    added = for {path, content} <- config, do: {~c"BOOT-INF/classes/" ++ ~c"#{path}", content}
    {:ok, {_, jar}} = :zip.create(~c"app.jar", kept ++ added, [:memory])
    jar
  end

  test "names its endpoints' namespace after the application, per profile" do
    jar =
      with_config([
        {"application.properties",
         "spring.application.name=${app.name:petshop}\nspring.datasource.password=pw-1234\n"},
        {"application-prod.yml", "app:\n  name: shop-prod\n"},
        {"config/application-test.properties", "app.name=petshop\n"}
      ])

    c = analyze(input(jar))
    ping = for e <- c.elements, e.name == "GET /api/ping", do: e

    assert Enum.map(ping, & &1.key) |> Enum.sort() == [
             "http petshop GET /api/ping",
             "http shop-prod GET /api/ping"
           ]

    default = Enum.find(ping, &(&1.attributes["contract"]["namespace"] == "petshop"))

    assert default.attributes["resolved_from"] == [
             %{
               "part" => "namespace",
               "key" => "spring.application.name",
               "file" => "BOOT-INF/classes/application.properties",
               "profile" => "default"
             }
           ]

    prod = Enum.find(ping, &(&1.attributes["contract"]["namespace"] == "shop-prod"))

    assert prod.attributes["resolved_from"] == [
             %{
               "part" => "namespace",
               "key" => "app.name",
               "file" => "BOOT-INF/classes/application-prod.yml",
               "profile" => "prod"
             },
             %{
               "part" => "namespace",
               "key" => "spring.application.name",
               "file" => "BOOT-INF/classes/application.properties",
               "profile" => "default"
             }
           ]

    # Each handler exposes the operation in every namespace.
    for op <- ping, do: assert([%{type: "exposes"}] = Enum.filter(c.links, &(&1.to == op.id)))
    refute canonical(c) =~ "pw-1234"
  end

  test "puts the context path before all paths and the servlet path before Spring MVC's" do
    jar =
      with_config([
        {"application.properties",
         "server.servlet.context-path=/ctx\nspring.mvc.servlet.path=/mvc\n"}
      ])

    c = analyze(input(jar))
    ping = Enum.find(c.elements, &(&1.name == "GET /ctx/mvc/api/ping"))
    assert ping.attributes["contract"]["address"] == "GET /ctx/mvc/api/ping"

    assert Enum.map(ping.attributes["resolved_from"], & &1["key"]) == [
             "server.servlet.context-path",
             "spring.mvc.servlet.path"
           ]
  end

  test "never takes a namespace from a secret key" do
    jar =
      with_config([
        {"application.yml",
         "spring:\n  application:\n    name: ${spring.datasource.password}\n" <>
           "  datasource:\n    password: hunter2\n"}
      ])

    c = analyze(input(jar))
    ping = Enum.find(c.elements, &(&1.name == "GET /api/ping"))
    assert ping.attributes["contract"]["namespace"] == nil
    refute Map.has_key?(ping.attributes, "resolved_from")
    refute canonical(c) =~ "hunter2"
  end

  test "records configuration keys, never values" do
    c = analyze(input())

    assert by_type(c, "config_property") |> Enum.sort() ==
             ["sample.greeting", "sample.page-size", "spring.datasource.password"]

    refute canonical(c) =~ "not-a-real-secret"
    refute canonical(c) =~ "Hello"

    reads = links(c, "reads_config")
    assert {"io.sdmap.sample.owner.OwnerService", "sample.greeting"} in reads
    assert {"io.sdmap.sample.SampleProperties", "sample.page-size"} in reads
    refute {"io.sdmap.sample.SampleProperties", "sample.greeting"} in reads
  end

  test "files below spring.thymeleaf.prefix are templates with their view names" do
    jar =
      with_config([
        {"application.properties", "spring.thymeleaf.prefix=classpath:/views/\n"},
        {"views/owners/list.html", "<p>x</p>"},
        {"views/owners/notes.txt", "x"}
      ])

    c = analyze(input(jar))

    views =
      for e <- c.elements, e.type == "template", into: %{}, do: {e.key, e.attributes["view_name"]}

    assert views["views/owners/list.html"] == "owners/list"
    assert views["templates/owners/details.html"] == "owners/details"
    refute Map.has_key?(views, "views/owners/notes.txt")
  end

  test "finds tables, templates, jobs and other files" do
    c = analyze(input())
    assert names_of(c, "dataset") == ["owners"]
    assert by_type(c, "template") == ["templates/owners/details.html"]
    assert [trigger] = Enum.filter(c.elements, &(&1.type == "trigger"))
    assert {trigger.key, trigger.name} == {"schedule - cron 0 0 3 * * *", "CleanupJob.run"}
    assert links(c, "handles") == [{"io.sdmap.sample.jobs.CleanupJob#run()V", "CleanupJob.run"}]

    assert [%{attributes: %{"sql" => %{"schema_files" => ["BOOT-INF/classes/schema.sql"]}}}] =
             Enum.filter(c.elements, &(&1.type == "dataset"))

    # Files are the jar analyzer's; a template represents its file.
    assert by_type(c, "resource_file") == []

    assert {"templates/owners/details.html", "templates/owners/details.html"} in links(
             c,
             "represents"
           )

    assert {"io.sdmap.sample.owner.OwnerController#show(J)Ljava/lang/String;",
            "templates/owners/details.html"} in links(c, "renders")

    # A handler returns them.
    assert Enum.all?(for l <- c.links, l.type == "renders", do: l.attributes == %{})
  end

  test "enriches a table that another analyzer found instead of creating it" do
    [owners] = Enum.filter(analyze(input()).elements, &(&1.type == "dataset"))
    found = %{owners | attributes: %{"flyway" => %{}}}
    c = analyze(input(fixture(), jar_elements() ++ [found]))

    assert Enum.filter(c.elements, &(&1.type == "dataset")) == []

    assert %{attributes: %{"spring" => %{"schema_files" => ["BOOT-INF/classes/schema.sql"]}}} =
             Enum.find(c.enrichments, &(&1.element == owners.id))
  end

  describe "the tables of a module's schema files" do
    # The sample app as a module of the application `boot`, whose own
    # schema file creates what `sql` says.
    defp as_module(sql \\ "") do
      module = Enum.find(jar_elements(), &(&1.type == "artifact"))
      input = in_application(input(), [module])

      {:ok, {_name, jar}} =
        :zip.create(~c"b.jar", [{~c"BOOT-INF/classes/db/schema.sql", sql}], [:memory])

      read = fn
        "boot", "artifact" -> {:ok, jar}
        source, item -> input.read.(source, item)
      end

      boot = Enum.find(input.elements, &(&1.source == "boot" and &1.type == "artifact"))
      {%{input | read: read}, boot, module}
    end

    defp datasets(c), do: c.elements |> Enum.filter(&(&1.type == "dataset")) |> Enum.sort()

    test "belong to the application that bundles the module" do
      {input, boot, _module} = as_module()

      assert [owners] = datasets(analyze(input))
      assert {owners.source, owners.parent, owners.key} == {"boot", boot.id, "sql boot owners"}
      assert owners.attributes["sql"]["schema_files"] == ["BOOT-INF/classes/schema.sql"]
    end

    test "are there once for each application, also for one that holds the module by content" do
      {input, boot, module} = as_module()

      shop =
        Element.new("artifact", "shop", "artifact", name: "shop", attributes: boot.attributes)

      held =
        Element.new("library", "shop", "path:BOOT-INF/lib/sample-app.jar",
          parent: shop.id,
          attributes: Map.take(module.attributes, ["sha256"])
        )

      input = %{
        input
        | sources: input.sources ++ [%{hd(input.sources) | id: "shop"}],
          elements: [shop, held | input.elements],
          read: fn
            "shop", item -> input.read.("boot", item)
            source, item -> input.read.(source, item)
          end
      }

      assert for(e <- datasets(analyze(input)), do: {e.source, e.parent, e.key}) ==
               Enum.sort([
                 {"boot", boot.id, "sql boot owners"},
                 {"shop", shop.id, "sql shop owners"}
               ])
    end

    test "are one table with what the application creates itself, whatever the order" do
      {input, _boot, _module} = as_module("CREATE TABLE owners (id INT, note INT);")
      c = analyze(input)

      # The first schema file by path describes the table, and it names both.
      assert [owners] = datasets(c)
      assert Enum.map(owners.attributes["sql"]["columns"], & &1["name"]) == ~w(id note)

      assert owners.attributes["sql"]["schema_files"] ==
               ["BOOT-INF/classes/db/schema.sql", "BOOT-INF/classes/schema.sql"]

      assert datasets(analyze(%{input | sources: Enum.reverse(input.sources)})) == [owners]

      # A table that another analyzer found gets one enrichment with both.
      found = %{owners | attributes: %{"flyway" => %{}}}
      c = analyze(%{input | elements: input.elements ++ [found]})
      assert datasets(c) == []

      assert [%{attributes: %{"spring" => %{"schema_files" => files}}}] =
               Enum.filter(c.enrichments, &(&1.element == owners.id))

      assert files == ["BOOT-INF/classes/db/schema.sql", "BOOT-INF/classes/schema.sql"]
    end
  end

  describe "Spring Data and JDBC" do
    # Method or contract names of the links of a type, as {from, to}, with
    # their attributes; the lines of the calls are a test of their own.
    defp data_links(c, input, type) do
      for {from, to, attributes} <- lined_links(c, input, type),
          do: {from, to, Map.drop(attributes, ["lines", "nodes", "operations"])}
    end

    # A table or routine with its schema, as SQL names it; the element's
    # name has none.
    defp qualified(%{name: name, attributes: %{"sql" => %{"schema" => schema}}})
         when is_binary(schema),
         do: schema <> "." <> name

    defp qualified(element), do: element.name

    defp lined_links(c, input, type) do
      n =
        Map.new(input.elements ++ c.elements, fn
          %{type: t} = e when t in ["dataset", "operation"] -> {e.id, qualified(e)}
          e -> {e.id, e.key |> String.split(".") |> List.last()}
        end)

      for l <- c.links, l.type == type, do: {n[l.from], n[l.to], l.attributes}
    end

    # The lifecycle of an access to the entities (class names) with events.
    defp lifecycle(entities, events),
      do: %{"lifecycle" => for(e <- entities, do: %{"entity" => e, "events" => events})}

    @order ["io.sdmap.shop.order.PurchaseOrder"]
    @products for c <- ~w(Book Gadget Product), do: "io.sdmap.shop.catalog." <> c

    test "repository methods read and write the tables of their entity or query" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      writes = data_links(c, input, "writes")

      repo = "OrderRepository#"

      # A finder loads entities, a count does not; a projection loads none.
      assert {repo <> "findByStatus(Ljava/lang/String;)Ljava/util/List;", "shop.orders",
              lifecycle(@order, ["load"])} in reads

      assert {repo <> "countByStatus(Ljava/lang/String;)J", "shop.orders", %{}} in reads

      assert {"ProductRepository#findByName(Ljava/lang/String;)Ljava/util/List;", "product", %{}} in reads

      assert {repo <> "deleteDone()I", "shop.orders", %{}} in writes
      assert {repo <> "auditEntries()J", "shop.order_audit", %{}} in reads
      refute Enum.any?(reads ++ writes, fn {from, _, _} -> from =~ ~r/#archive\(/ end)
    end

    test "inherited repository methods that the code calls read and write the entity's table" do
      input = shop_with_tables()
      c = analyze(input)

      repo = "OrderRepository#"
      writes = data_links(c, input, "writes")
      reads = data_links(c, input, "reads")

      # The map holds the inherited methods that the code calls (see the
      # jar analyzer), like the repository's own: the calls are calls links.
      assert {repo <> "save(Ljava/lang/Object;)Ljava/lang/Object;", "shop.orders",
              lifecycle(@order, ~w(persist update))} in writes

      assert {repo <> "findById(Ljava/lang/Object;)Ljava/util/Optional;", "shop.orders",
              lifecycle(@order, ["load"])} in reads

      # The service itself reads and writes only by its own SQL.
      # (`reload` and `require` are those of the repository's base class.)
      refute Enum.any?(reads ++ writes, fn {from, _, attributes} ->
               from =~ ~r/OrderService#(?!reload|require)/ and is_map_key(attributes, "lifecycle")
             end)
    end

    test "a method that returns a reference only may read, unless it is the repository's own" do
      input = shop_with_tables()

      reads = fn change ->
        elements =
          for e <- input.elements do
            if e.key =~ "OrderRepository#findById(",
              do: change.(%{e | key: String.replace(e.key, "findById", "getReferenceById")}),
              else: e
          end

        input = %{input | elements: elements}

        for {"OrderRepository#getReferenceById" <> _, table, a} <-
              data_links(analyze(input), input, "reads"),
            do: {table, a["runs"]}
      end

      assert reads.(& &1) == [{"shop.orders", "possible"}]

      own = &%{&1 | attributes: Map.delete(&1.attributes, "inherited")}
      assert reads.(own) == [{"shop.orders", nil}]
    end

    test "writes tell what they do, and inherited methods to which object" do
      input = shop_with_tables()

      operations = fn input, type ->
        for {from, table, a} <- lined_links(analyze(input), input, type),
            into: %{},
            do: {{from |> String.split("(") |> hd(), table}, a["operations"]}
      end

      writes = operations.(input, "writes")
      reads = operations.(input, "reads")
      argument = %{"parameter" => 0}
      where = [%{"field" => "id", "value" => argument}]
      create = %{"operation" => "create", "object" => argument}
      update = %{"operation" => "update", "object" => argument}
      delete = %{"operation" => "delete", "where" => where}

      assert writes[{"OrderRepository#save", "shop.orders"}] ==
               [Map.put(create, "if_unset", ["id"]), update]

      assert reads[{"OrderRepository#findById", "shop.orders"}] ==
               [%{"operation" => "read", "result" => "object", "where" => where}]

      assert writes[{"TagRepository#deleteById", "tag"}] == [delete]

      # What a cascade or a session does, without the object; SQL does not tell.
      cascades = operations.(callbacks_app(), "writes")

      assert cascades[{"OrderRepository#save", "order_lines"}] ==
               for(name <- ~w(create delete update), do: %{"operation" => name})

      # A line that leads back to its order: only that cascade may delete orders.
      back = fn e ->
        if e.key == "io.sdmap.cb.OrderLine" do
          order = %{"field" => "order", "target" => "io.sdmap.cb.Order", "cascade" => ["ALL"]}
          jpa = Map.put(e.attributes["jpa"], "associations", [order])
          put_in(e.attributes["jpa"], jpa)
        else
          e
        end
      end

      circle = Map.update!(callbacks_app(), :elements, &Enum.map(&1, back))
      saves = operations.(circle, "writes")[{"OrderRepository#save", "orders"}]

      assert %{"operation" => "delete", "runs" => "possible"} in saves
      assert for(%{"runs" => _} = o <- saves, do: o["operation"]) == ["delete"]
      assert %{"operation" => "update", "object" => argument} in saves

      assert cascades[{"OrderRepository#closeAll", "orders"}] == nil
      assert writes[{"TagImport#first", "tag"}] == [%{"operation" => "create"}]
      assert writes[{"TagImport#clean", "tag"}] == nil

      # An entity with SQL of its own for a delete may keep the row.
      elements =
        for e <- input.elements do
          if e.key == "io.sdmap.shop.catalog.Tag",
            do: put_in(e.attributes["jpa"]["own_delete"], true),
            else: e
        end

      kept = operations.(%{input | elements: elements}, "writes")
      assert kept[{"TagRepository#deleteById", "tag"}] == nil
      assert kept[{"TagImport#first", "tag"}] == [%{"operation" => "create"}]

      # A join column of a to-many field is one more update of the target.
      callbacks = callbacks_app()
      lines = Enum.find(callbacks.elements, &(&1.name == "order_lines"))
      order = Enum.find(callbacks.elements, &(&1.key == "io.sdmap.cb.Order"))

      joined = fn columns ->
        fields = for c <- columns, do: %{"field" => "lines", "column" => c}
        link = Link.new("maps", order.id, lines.id, %{"collection" => true, "fields" => fields})

        operations.(%{callbacks | links: [link | callbacks.links]}, "writes")[
          {"OrderRepository#save", "order_lines"}
        ]
      end

      assert joined.(["order_id"]) == cascades[{"OrderRepository#save", "order_lines"}]
      assert joined.(["order_id", "line_id"]) == nil

      # Spring Data asks the version of an entity whether it is new, if that
      # can be null, and an entity that tells it itself.
      asked = fn mapped, more ->
        [order] = Enum.filter(input.elements, &(&1.key == "io.sdmap.shop.order.PurchaseOrder"))
        fields = for f <- mapped, do: %{"name" => f, "type" => mapped_type(f), "access" => []}
        changed = Map.put(more, "fields", fields)
        order = %{order | attributes: Map.merge(order.attributes, changed)}

        links =
          for l <- input.links do
            if l.type == "maps" and l.from == order.id and l.attributes["collection"] != true do
              marked = for f <- mapped, do: %{"field" => f, "column" => f, mark(f) => true}
              %{l | attributes: %{"fields" => marked}}
            else
              l
            end
          end

        elements = [order | Enum.reject(input.elements, &(&1.id == order.id))]

        [create, _update] =
          operations.(%{input | elements: elements, links: links}, "writes")[
            {"OrderRepository#save", "shop.orders"}
          ]

        create["if_unset"]
      end

      assert asked.(["id", "version"], %{}) == ["version"]
      assert asked.(["id", "revision"], %{}) == ["id"]
      assert asked.(["key.shop", "key.number"], %{}) == ["key"]

      assert asked.(["id"], %{"interfaces" => ["org.springframework.data.domain.Persistable"]}) ==
               nil

      # A super class that the artifact lacks may do either.
      assert asked.(["id"], %{"super" => "org.shared.BaseEntity"}) == nil
    end

    defp mark(field), do: if(field in ["version", "revision"], do: "version", else: "key")
    defp mapped_type("revision"), do: "long"
    defp mapped_type(_field), do: "java.lang.Long"

    test "method references, and objects that other methods pass, write their entity's table" do
      input = shop_with_tables()
      writes = input |> analyze() |> data_links(input, "writes")

      persisted = lifecycle(["io.sdmap.shop.catalog.Tag"], ["persist"])
      list = "(Ljava/util/List;)V"
      # Only for the elements of a list that may be empty.
      possible = %{"runs" => "possible"}
      each = Map.merge(persisted, possible)

      assert for(
               {"TagImport#" <> method, table, attributes} <- writes,
               do: {method, table, attributes}
             )
             |> Enum.sort() == [
               {"clean()V", "product_tag", %{}},
               {"clean()V", "tag", %{}},
               {"each" <> list, "tag", persisted},
               {"either(Z)V", "product",
                lifecycle(["io.sdmap.shop.catalog.Gadget"], ["persist"])},
               # With the tables of the product's collections.
               {"either(Z)V", "product_images", possible},
               {"either(Z)V", "product_tag", possible},
               {"either(Z)V", "tag", persisted},
               {"first()V", "tag", persisted},
               {"persistAll" <> list, "tag", each},
               # `given.forEach(this::write)`: the elements that the list declares.
               {"writeAll" <> list, "tag", each}
             ]

      # The caller names the class that `load` finds.
      assert [{"TagImport#loadTag" <> _, "tag", loaded}] =
               for(
                 {"TagImport#" <> _, _, _} = read <- data_links(analyze(input), input, "reads"),
                 do: read
               )

      assert loaded == lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"])

      # `given.forEach(tags::save)` calls the repository's method.
      calls = for l <- input.links, l.type == "calls", do: {l.from, l.to}
      by_key = Map.new(input.elements, &{&1.key, &1.id})
      save = "io.sdmap.shop.catalog.TagRepository#save(Ljava/lang/Object;)Ljava/lang/Object;"
      assert {by_key["io.sdmap.shop.catalog.TagImport#saveAll" <> list], by_key[save]} in calls
      assert Enum.any?(writes, &match?({"TagRepository#save(" <> _, "tag", _}, &1))
    end

    test "an access found at a call in the code has the line of the call" do
      input = shop_with_tables()
      c = analyze(input)

      lines =
        for type <- ~w(reads writes requests),
            {from, to, attributes} <- lined_links(c, input, type),
            into: %{},
            do: {{type, from |> String.split("(") |> hd(), to}, attributes["lines"]}

      # JdbcTemplate and SimpleJdbcCall.
      assert lines[{"reads", "OrderService#notes", "shop.order_audit"}] == [39]
      assert lines[{"writes", "OrderService#forget", "shop.order_audit"}] == [43]
      assert lines[{"requests", "OrderService#placeDirect", "shop.place_order"}] == [67]
      # EntityManager and Session: a query, an entity, a procedure.
      assert lines[{"reads", "CatalogDao#byName", "product"}] == [20]
      assert lines[{"writes", "CatalogDao#addNew", "tag"}] == [51]
      assert lines[{"reads", "LegacyDao#product", "product"}] == [23]
      assert lines[{"requests", "CatalogDao#archive", "shop.archive_orders"}] == [63]
      # A method that the repository inherits, and one of a generic DAO.
      assert lines[{"reads", "OrderService#require", "shop.orders"}] == [55]
      assert lines[{"reads", "CatalogAdmin#tag", "tag"}] == [30]

      # Each names the calls themselves, too.
      for type <- ~w(reads writes requests),
          {from, _to, attributes} <- lined_links(c, input, type) do
        assert is_map_key(attributes, "nodes") == is_map_key(attributes, "lines"), from
      end

      # What belongs to a method as a whole has no line: a repository's
      # method, a declarative client's.
      assert lines[{"reads", "OrderRepository#countByStatus", "shop.orders"}] == nil
      assert lines[{"requests", "OrderRepository#archive", "shop.archive_orders"}] == nil

      for {{type, from, _to}, nil} <- lines, type != "requests" do
        assert from =~ ~r/Repository#/, "#{type} of #{from} has no line"
      end
    end

    test "JdbcTemplate SQL names tables, procedures and functions are requested" do
      input = shop_with_tables()
      c = analyze(input)

      assert {"OrderService#notes()Ljava/util/List;", "shop.order_audit", %{}} in data_links(
               c,
               input,
               "reads"
             )

      assert {"OrderService#forget()I", "shop.order_audit", %{}} in data_links(
               c,
               input,
               "writes"
             )

      requests = for {from, to, _} <- data_links(c, input, "requests"), do: {from, to}
      assert {"OrderRepository#archive()V", "shop.archive_orders"} in requests

      assert {"OrderService#placeDirect(Ljava/lang/String;)Ljava/util/Map;", "shop.place_order"} in requests

      # Both routines exist in the migrations: no new operation for them.
      # Only the procedure of a named query (see the EntityManager test) is
      # not in the migrations.
      assert for(e <- c.elements, e.type == "operation", e.layers == ["database"], do: e.name) ==
               ["close_invoice"]
    end

    test "a module's repositories use the tables of the application that bundles it" do
      input = shop_with_tables()

      boot =
        Element.new("artifact", "boot", "artifact",
          name: "boot",
          attributes: %{"group" => "io.sdmap", "artifact" => "boot-app", "version" => "1.0.0"}
        )

      library =
        Element.new("library", "boot", "pkg:maven/io.sdmap/shop-app@1.0.0",
          name: "shop-app 1.0.0",
          parent: boot.id,
          attributes: %{"group" => "io.sdmap", "artifact" => "shop-app", "version" => "1.0.0"}
        )

      # The tables and routines move to the application, as the flyway and
      # jpa analyzers would put them there.
      moved =
        for e <- input.elements,
            e.type in ["dataset", "operation"],
            %{"technology" => "sql"} = contract <- [e.attributes["contract"]],
            into: %{} do
          ns = "io.sdmap:boot-app"
          contract = %{contract | "namespace" => ns}
          key = SdmapSpec.Contract.key("sql", ns, contract["address"])

          {e.id,
           %{
             e
             | id: SdmapSpec.Id.element_id(e.type, "boot", key),
               source: "boot",
               key: key,
               parent: boot.id,
               attributes: %{e.attributes | "contract" => contract}
           }}
        end

      elements = [boot, library | Enum.map(input.elements, &Map.get(moved, &1.id, &1))]
      links = Enum.map(input.links, &%{&1 | to: Map.get(moved, &1.to, %{id: &1.to}).id})
      bundled = %{input | elements: elements, links: links}
      c = analyze(bundled)

      repo = "OrderRepository#"
      reads = data_links(c, bundled, "reads")

      assert {repo <> "findByStatus(Ljava/lang/String;)Ljava/util/List;", "shop.orders",
              lifecycle(@order, ["load"])} in reads

      assert {repo <> "auditEntries()J", "shop.order_audit", %{}} in reads

      targets = for l <- c.links, l.type in ["reads", "writes"], uniq: true, do: l.to
      assert targets != []
      assert Enum.all?(targets, &Enum.any?(Map.values(moved), fn e -> e.id == &1 end))

      requests = for {from, to, _} <- data_links(c, bundled, "requests"), do: {from, to}
      assert {"OrderRepository#archive()V", "shop.archive_orders"} in requests
      # Only the procedure of a named query (see the EntityManager test) is
      # not in the migrations.
      assert for(e <- c.elements, e.type == "operation", e.layers == ["database"], do: e.name) ==
               ["close_invoice"]
    end

    test "repositories through base interfaces use the entity they bind" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      writes = data_links(c, input, "writes")

      # ProductRepository binds CatalogRepository<E, K> (@NoRepositoryBean)
      # to Product: its own derived query reads Product's table.
      assert {"ProductRepository#countByName(Ljava/lang/String;)J", "product", %{}} in reads

      # Methods of the bases that the service calls read and write the
      # table of the entity the repository binds: those of the artifact's
      # bases from the calling method, Spring Data's (which the map holds
      # as inherited methods of the repository) from that method.
      calls = "CatalogService#"
      # The entity of the repository and each concrete entity below it.
      assert {calls <> "recent(J)I", "product", lifecycle(@products, ["load"])} in reads

      tag = ["io.sdmap.shop.catalog.Tag"]

      assert {calls <> "tag(Ljava/lang/String;)Lio/sdmap/shop/catalog/Tag;", "tag",
              lifecycle(tag, ["load"])} in reads

      # deleteById finds what it removes.
      assert {"TagRepository#deleteById(Ljava/lang/Object;)V", "tag",
              lifecycle(tag, ~w(load remove))} in writes

      # Only the entity's own table, not its join and collection tables
      # (which only a query's joins read).
      refute Enum.any?(reads, fn {_, table, attrs} ->
               table in ["product_tag", "product_images"] and attrs["via"] == nil
             end)

      # The bases are no repositories of their own, nor beans.
      refute Enum.any?(reads ++ writes, fn {from, _, _} ->
               from =~ ~r/^(CatalogRepository|NamedRepository)#/
             end)

      components =
        for e <- c.elements, e.type == "component", into: %{}, do: {e.name, e.attributes}

      assert components["ProductRepository"]["stereotypes"] == ["repository"]
      assert components["TagRepository"]["stereotypes"] == ["repository"]
      refute Map.has_key?(components, "CatalogRepository")
      refute Map.has_key?(components, "NamedRepository")
    end

    test "a named query of the XML mapping files outside the entities is on the artifact" do
      input = shop_with_tables()

      # Tag.byName moves from the entity to the artifact.
      tag = Enum.find(input.elements, &(&1.key == "io.sdmap.shop.catalog.Tag"))

      {[query], rest} =
        Enum.split_with(tag.attributes["jpa"]["named_queries"], &(&1["name"] == "Tag.byName"))

      elements =
        Enum.map(input.elements, fn
          %{key: "io.sdmap.shop.catalog.Tag"} = e ->
            put_in(e.attributes["jpa"]["named_queries"], rest)

          %{type: "artifact", source: "app"} = e ->
            put_in(e.attributes["jpa"], %{"named_queries" => [query]})

          e ->
            e
        end)

      input = %{input | elements: elements}
      reads = data_links(analyze(input), input, "reads")
      tags = lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"])
      assert {"CatalogDao#named()Ljava/util/List;", "tag", tags} in reads
    end

    test "EntityManager, Session and HibernateTemplate read and write the tables they name" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      writes = data_links(c, input, "writes")
      requests = for {from, to, _} <- data_links(c, input, "requests"), do: {from, to}
      dao = "CatalogDao#"

      # Query strings: JPQL by entity name, native SQL by table name. One that
      # selects entities loads them.
      products = lifecycle(@products, ["load"])
      tags = lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"])
      assert {dao <> "byName(Ljava/lang/String;)Ljava/util/List;", "product", products} in reads
      assert {dao <> "purgeTags()I", "tag", %{}} in writes
      assert {dao <> "audit()Ljava/util/List;", "shop.order_audit", %{}} in reads

      # Class constants: find (which loads), getReference (which may load
      # later) and Criteria.
      assert {dao <> "product(Ljava/lang/Long;)Lio/sdmap/shop/catalog/Product;", "product",
              products} in reads

      assert {dao <> "tagReference(Lio/sdmap/shop/catalog/Product;)Lio/sdmap/shop/catalog/Tag;",
              "tag", %{"runs" => "possible"}} in reads

      assert {dao <> "criteria()Ljakarta/persistence/criteria/CriteriaQuery;", "product",
              products} in reads

      # Nothing executes what `criteriaDelete` creates.
      refute Enum.any?(writes, &match?({"CatalogDao#criteriaDelete()V", _, _}, &1))

      # The type of the object: declared or created right there;
      # persisting it goes through the life of a Tag.
      persisted = lifecycle(["io.sdmap.shop.catalog.Tag"], ["persist"])

      assert {dao <> "add(Lio/sdmap/shop/catalog/Tag;)V", "tag", persisted} in writes

      assert {dao <> "addNew()V", "tag", persisted} in writes

      # Named queries and procedures.
      assert {dao <> "named()Ljava/util/List;", "tag", tags} in reads
      assert {dao <> "close()V", "close_invoice"} in requests
      assert {dao <> "archive()V", "shop.archive_orders"} in requests

      # A query in a parameter belongs to the caller that passes it.
      assert {dao <> "allTags()Ljava/util/List;", "tag", tags} in reads
      refute Enum.any?(reads ++ writes, fn {from, _, _} -> from =~ "anything(" end)

      # Assembled queries: concatenation and a StringBuilder (HQL's delete
      # without from); an unknown part is no table.
      assert {dao <> "byField(Ljava/lang/String;)Ljava/util/List;", "product", products} in reads
      assert {dao <> "purgeProducts(Z)I", "product", %{}} in writes

      # Joins of associations read the target's table and the join or
      # collection table.
      tagged = dao <> "tagged(Ljava/lang/String;)Ljava/util/List;"

      via = fn path ->
        %{"via" => [%{"entity" => "io.sdmap.shop.catalog.Product", "path" => path}]}
      end

      assert for({^tagged, table, attrs} <- reads, do: {table, attrs}) |> Enum.sort() == [
               {"product", products},
               {"product_images", via.("images")},
               {"product_tag", via.("tags")},
               {"tag", via.("tags")}
             ]

      legacy = "LegacyDao#"

      # Hibernate's Session goes through the life of objects too.
      assert {legacy <> "product(Ljava/lang/Long;)Lio/sdmap/shop/catalog/Product;", "product",
              lifecycle(@products, ["load"])} in reads

      assert {legacy <> "store(Lio/sdmap/shop/catalog/Tag;)V", "tag", persisted} in writes
      assert {legacy <> "tags()Ljava/util/List;", "tag", tags} in reads

      assert {legacy <> "products(Ljava/lang/String;)Ljava/util/List;", "product", products} in reads

      assert {legacy <> "clearTags()I", "tag", %{}} in writes
      tag = ["io.sdmap.shop.catalog.Tag"]

      assert {legacy <> "tag(Ljava/lang/Long;)Lio/sdmap/shop/catalog/Tag;", "tag",
              lifecycle(tag, ["load"])} in reads

      assert {legacy <> "drop(Lio/sdmap/shop/catalog/Tag;)V", "tag", lifecycle(tag, ["remove"])} in writes
    end

    test "joins reach entities whose classes are in another artifact" do
      input = shop_with_tables()

      # The entity classes come from a module of entities that the
      # artifact does not bundle: not of the artifact's own code.
      model =
        ~w(io.sdmap.shop.catalog.Product io.sdmap.shop.catalog.Tag io.sdmap.shop.catalog.BaseEntity)

      elements =
        for e <- input.elements do
          if e.type == "unit" and e.key in model, do: %{e | source: "model"}, else: e
        end

      moved = %{input | elements: elements}
      reads = data_links(analyze(moved), moved, "reads")
      tagged = "CatalogDao#tagged(Ljava/lang/String;)Ljava/util/List;"

      assert for({^tagged, table, _} <- reads, do: table) |> Enum.sort() ==
               ["product", "product_images", "product_tag", "tag"]
    end

    test "accesses through the life of objects name the entities and events" do
      input = callbacks_app()
      c = analyze(input)
      order = ["io.sdmap.cb.Order"]
      repo = "OrderRepository#"

      assert {repo <> "save(Ljava/lang/Object;)Ljava/lang/Object;", "orders",
              lifecycle(order, ~w(persist update))} in data_links(c, input, "writes")

      assert {repo <> "deleteById(Ljava/lang/Object;)V", "orders",
              lifecycle(order, ~w(load remove))} in data_links(c, input, "writes")

      assert {repo <> "findByStatus(Ljava/lang/String;)Ljava/util/List;", "orders",
              lifecycle(order, ["load"])} in data_links(c, input, "reads")

      # A query that selects orders loads them; one that counts them does not.
      assert {repo <> "late()Ljava/util/List;", "orders", lifecycle(order, ["load"])} in data_links(
               c,
               input,
               "reads"
             )

      assert {repo <> "total()J", "orders", %{}} in data_links(c, input, "reads")

      # A bulk update and JDBC go past the life of objects.
      assert {repo <> "closeAll()I", "orders", %{}} in data_links(c, input, "writes")

      assert {"OrderListener#created(Lio/sdmap/cb/Order;)V", "order_log", %{}} in data_links(
               c,
               input,
               "writes"
             )
    end

    test "a derived delete may find nothing to delete" do
      input = callbacks_app()
      by_id = "OrderRepository#deleteById("
      by_name = "OrderRepository#deleteByName("

      renamed =
        for e <- input.elements, do: %{e | key: String.replace(e.key, by_id, by_name)}

      runs = fn elements ->
        input = %{input | elements: elements}

        for {"OrderRepository#deleteBy" <> _, "orders", a} <-
              data_links(analyze(input), input, "writes"),
            do: a["runs"]
      end

      assert runs.(input.elements) == [nil]
      assert runs.(renamed) == ["possible"]
    end

    test "accesses write the tables of the entities they cascade to" do
      input = callbacks_app()
      c = analyze(input)
      # An order may have no lines.
      possible = &Map.put(lifecycle(["io.sdmap.cb.OrderLine"], &1), "runs", "possible")
      repo = "OrderRepository#"
      writes = data_links(c, input, "writes")

      # cascade = ALL and orphanRemoval: an update may remove orphans.
      assert {repo <> "save(Ljava/lang/Object;)Ljava/lang/Object;", "order_lines",
              possible.(~w(persist remove update))} in writes

      assert {repo <> "deleteById(Ljava/lang/Object;)V", "order_lines", possible.(["remove"])} in writes

      # What is merged or removed with an order is loaded for that. Loading does not
      # cascade, nor do a bulk update and a query.
      loading =
        for {"OrderRepository#" <> method, "order_lines", attrs} <- data_links(c, input, "reads"),
            do: {method |> String.split("(") |> hd(), attrs["runs"]}

      assert Enum.sort(loading) == [{"deleteById", "possible"}, {"save", "possible"}]

      refute {repo <> "closeAll()I", "order_lines", %{}} in writes
    end

    test "derived queries read the tables their associations reach" do
      input = shop_with_tables()
      reads = data_links(analyze(input), input, "reads")
      repo = "ProductRepository#"
      via = %{"via" => [%{"entity" => "io.sdmap.shop.catalog.Product", "path" => "tags"}]}

      tags = repo <> "findByTags_NameOrderByNameAsc(Ljava/lang/String;)Ljava/util/List;"

      assert for({^tags, table, attrs} <- reads, do: {table, attrs}) |> Enum.sort() ==
               [{"product", lifecycle(@products, ["load"])}, {"product_tag", via}, {"tag", via}]

      # An embedded field is no association.
      price = repo <> "countByPriceAmountGreaterThan(Ljava/math/BigDecimal;)J"
      assert for({^price, table, _} <- reads, do: table) == ["product"]
    end

    test "queries with the entity name, named queries of methods and joins of sub-queries" do
      input = shop_with_tables()
      reads = data_links(analyze(input), input, "reads")
      repo = "TagRepository#"

      # They select tags, so they load them.
      tags = lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"])

      # @Query with #{#entityName}.
      assert {repo <> "byPrefix(Ljava/lang/String;)Ljava/util/List;", "tag", tags} in reads

      # @NamedQuery Tag.byName, and Tag.trending of
      # META-INF/jpa-named-queries.properties with a join.
      assert {repo <> "byName(Ljava/lang/String;)Ljava/util/List;", "tag", tags} in reads
      trending = repo <> "trending()Ljava/util/List;"
      via = %{"via" => [%{"entity" => "io.sdmap.shop.catalog.Tag", "path" => "products"}]}

      assert for({^trending, table, attrs} <- reads, do: {table, attrs}) |> Enum.sort() ==
               [{"product", Map.merge(via, tags)}, {"tag", tags}]

      # A join of a sub-query, from the sub-query's own root.
      sub = "CatalogDao#tagsWithImages()Ljava/util/List;"

      assert {sub, "product_images",
              %{
                "via" => [%{"entity" => "io.sdmap.shop.catalog.Product", "path" => "images"}]
              }} in reads

      # A table that the query names and also joins: `named` keeps the
      # direct read next to the join.
      related = "CatalogDao#relatedTags(Ljava/lang/String;)Ljava/util/List;"
      tags_via = [%{"entity" => "io.sdmap.shop.catalog.Tag", "path" => "products.tags"}]

      assert for({^related, table, attrs} <- reads, do: {table, attrs}) |> Enum.sort() == [
               {"product",
                %{
                  "via" => [%{"entity" => "io.sdmap.shop.catalog.Tag", "path" => "products"}]
                }},
               {"product_tag", %{"via" => tags_via}},
               {"tag", Map.merge(tags, %{"named" => true, "via" => tags_via})}
             ]
    end

    test "methods of a custom repository base class act on the repository's entity" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      writes = data_links(c, input, "writes")
      h = %{"heuristic" => true}
      service = "OrderService#"

      # @EnableJpaRepositories(repositoryBaseClass = OrderRepositoryBase.class):
      # em.refresh(entity), an assembled update and its own findById.
      loaded = lifecycle(@order, ["load"])

      assert {service <> "reload(Lio/sdmap/shop/order/PurchaseOrder;)V", "shop.orders", loaded} in reads
      assert {service <> "archiveAll()I", "shop.orders", h} in writes

      assert {service <> "require(J)Lio/sdmap/shop/order/PurchaseOrder;", "shop.orders",
              Map.merge(h, loaded)} in reads

      refute Enum.any?(writes, fn {from, _, _} -> from =~ "reload" or from =~ "require" end)
      refute Enum.any?(reads, fn {from, _, _} -> from =~ "archiveAll" end)
    end

    test "a base class from a factory tells what a generic service does to its entity" do
      input = shop_with_tables()
      writes = input |> analyze() |> data_links(input, "writes")
      tag = "io.sdmap.shop.catalog.Tag"

      at = fn method ->
        for {"LabelDesk#" <> rest, "tag", a} <- writes, String.starts_with?(rest, method), do: a
      end

      # `save("added", tag)` is a method of the base class; `save(tag)` and `deleteById(id)`
      # are Spring Data's, although a class that wraps the repositories has them as well.
      for method <- ["write(", "rewrite("] do
        assert [%{"lifecycle" => [%{"entity" => ^tag, "events" => ["persist", "update"]}]}] =
                 at.(method)
      end

      assert [%{"lifecycle" => [%{"entity" => ^tag, "events" => ["load", "remove"]}]}] =
               at.("tear(")
    end

    test "JDBC queries that the code assembles, and FROM lists" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      service = "OrderService#"

      assert {service <> "notesWhere(Ljava/lang/String;)Ljava/util/List;", "shop.order_audit",
              %{}} in reads

      assert {service <> "withOrders()Ljava/util/List;", "shop.order_audit", %{}} in reads
      assert {service <> "withOrders()Ljava/util/List;", "shop.orders", %{}} in reads
    end

    test "callers of generic DAOs and services read and write the entity their subclass binds" do
      input = shop_with_tables()
      c = analyze(input)
      reads = data_links(c, input, "reads")
      writes = data_links(c, input, "writes")
      facade = "CatalogFacade#"

      # GenericDao<T>: em.find(type, id) and em.persist(entity); TagDao binds
      # Tag, which is also what the caller passes.
      loaded = Map.put(lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"]), "heuristic", true)

      assert {facade <> "tag(Ljava/lang/Long;)Lio/sdmap/shop/catalog/Tag;", "tag", loaded} in reads

      persisted = lifecycle(["io.sdmap.shop.catalog.Tag"], ["persist"])

      assert {facade <> "keepTag(Lio/sdmap/shop/catalog/Tag;)V", "tag", persisted} in writes

      # The generic method stores only under a condition, or in either branch.
      assert {facade <> "keepWanted(Lio/sdmap/shop/catalog/Tag;Z)V", "tag",
              Map.put(persisted, "runs", "possible")} in writes

      kept = facade <> "keepAs(Lio/sdmap/shop/catalog/Tag;Z)V"
      assert [{_, "tag", attrs}] = for({^kept, _, _} = w <- writes, do: w)
      refute is_map_key(attrs, "runs")

      # One link for two calls, of which the second may not store: no sure one.
      both = facade <> "keepBoth(Lio/sdmap/shop/catalog/Tag;ZZ)V"
      assert [{_, "tag", attrs}] = for({^both, _, _} = w <- writes, do: w)
      assert attrs["runs"] == "possible"

      # EntityService<K, E> over a JpaRepository<E, K>, called through an
      # interface that its subclass, bound to Product, implements: the same as
      # a call of the repository, whose type tells which one is the entity.
      saved = lifecycle(@products, ["persist", "update"])

      assert {facade <> "add(Lio/sdmap/shop/catalog/Product;)Lio/sdmap/shop/catalog/Product;",
              "product", saved} in writes

      # A method of the generic service that calls one of its own (update
      # calls keep), through the subclass bound to Product.
      admin = "CatalogAdmin#"

      assert {admin <> "change(Lio/sdmap/shop/catalog/Product;)Lio/sdmap/shop/catalog/Product;",
              "product", saved} in writes

      # The subclass calls the generic method itself (super.keep).
      assert {"ProductCatalogService#rename(Lio/sdmap/shop/catalog/Product;)Lio/sdmap/shop/catalog/Product;",
              "product", saved} in writes

      # A field of the generic type binds the entity (GenericDao<Tag>).
      assert {admin <> "tag(Ljava/lang/Long;)Lio/sdmap/shop/catalog/Tag;", "tag", loaded} in reads

      # The generic classes themselves get no links.
      refute Enum.any?(reads ++ writes, fn {from, _, _} ->
               from =~ ~r/^(GenericDao|EntityService)#/
             end)

      # A fragment's method reads by its code, not by its name.
      assert {"TagRepositoryImpl#findPopular()Ljava/util/List;", "tag",
              lifecycle(["io.sdmap.shop.catalog.Tag"], ["load"])} in reads

      refute Enum.any?(reads, fn {from, _, _} -> from =~ "popular" end)
    end

    test "callers of a generic service say what they do to which object" do
      input = shop_with_tables()
      c = analyze(input)

      does = fn type, method ->
        for {from, "tag", a} <- lined_links(c, input, type),
            String.starts_with?(from, "TagService##{method}("),
            do: {a["operations"], a["heuristic"]}
      end

      where = fn value -> [%{"field" => "id", "value" => value}] end
      read = %{"operation" => "read", "where" => where.(%{"parameter" => 0})}

      # Over a base repository of the application, which leaves the entity open.
      assert does.("reads", "load") == [{[Map.put(read, "result", "object")], nil}]
      assert does.("reads", "check") == [{[read], nil}]

      create = %{"operation" => "create", "if_unset" => ["id"], "object" => %{"parameter" => 1}}
      update = %{"operation" => "update", "object" => %{"parameter" => 1}}
      assert [{operations, nil}] = does.("writes", "add")
      assert Enum.sort(operations) == Enum.sort([create, update])

      # Two objects in one link, and one that changes after it is saved.
      kinds = [%{"operation" => "create"}, %{"operation" => "update"}]
      assert does.("writes", "addBoth") == [{kinds, nil}]
      assert does.("writes", "addAndList") == [{kinds, nil}]
    end

    test "warns of repositories of other stores and of entities without a table" do
      input = shop_with_tables()
      c = analyze(input)

      warnings =
        for d <- c.diagnostics, d.code in [:unsupported_data_store, :unresolved_entity] do
          {d.code, d.message}
        end

      assert Enum.sort(warnings) == [
               {:unresolved_entity,
                "io.sdmap.shop.catalog.NoteRepository: its entity io.sdmap.shop.catalog.Note maps to no table"},
               {:unsupported_data_store,
                "io.sdmap.shop.catalog.ReviewRepository: a MongoDB repository; its data access is not analyzed"}
             ]

      refute Enum.any?(data_links(c, input, "reads"), fn {from, _, _} ->
               from =~ "ReviewRepository#"
             end)
    end

    test "without the jpa and flyway analyzers, only the tables that SQL names are known" do
      c = analyze(input(shop(), shop_elements()))
      tables = for %{type: "dataset"} = e <- c.elements, do: {e.name, e.attributes["known_from"]}

      assert Enum.sort(tables) ==
               for(name <- ~w(order_audit orders product product_tag tag), do: {name, "sql"})

      assert c |> data_links(input(shop(), shop_elements()), "writes") |> Enum.sort() == [
               {"OrderService#forget()I", "shop.order_audit", %{}},
               {"TagImport#clean()V", "product_tag", %{}},
               {"TagImport#clean()V", "tag", %{}}
             ]

      # Named without the schema, which the key and the attributes hold.
      assert [
               %{name: "archive_orders", key: "sql io.sdmap:shop-app shop.archive_orders"},
               %{name: "place_order", attributes: %{"sql" => %{"schema" => "shop"}}}
             ] =
               c.elements
               |> Enum.filter(&(&1.type == "operation" and &1.layers == ["database"]))
               |> Enum.sort_by(& &1.name)
    end
  end

  test "says what a ResponseEntity holds, where the code names one" do
    containers = fn input ->
      for %{attributes: %{"containers" => c}} <- analyze(input).enrichments, do: c
    end

    input = input()
    assert containers.(input) == []

    type = "org.springframework.http.ResponseEntity"

    elements =
      for e <- input.elements do
        if e.type == "function",
          do: %{e | attributes: Map.put(e.attributes, "generic_returns", type <> "<a.Pet>")},
          else: e
      end

    assert containers.(%{input | elements: elements}) == [%{type => %{"holds" => "one"}}]
  end

  test "marks Spring classes and methods through enrichments" do
    c = analyze(input())
    n = names(c)
    e = Map.new(c.enrichments, &{n[&1.element], &1})

    assert e["io.sdmap.sample.owner.OwnerService"].attributes == %{
             "spring" => %{"stereotypes" => ["service"]}
           }

    assert e["io.sdmap.sample.owner.OwnerService"].layers == ["spring"]

    assert e["io.sdmap.sample.jobs.CleanupJob#run()V"].attributes == %{
             "spring" => %{"roles" => ["scheduled"]}
           }

    refute Map.has_key?(e, "io.sdmap.sample.owner.Owner")

    assert {"io.sdmap.sample.owner.OwnerService", "io.sdmap.sample.owner.OwnerRepository"} in links(
             c,
             "injects"
           )
  end

  test "a collection, map or provider of beans injects beans of its element type" do
    constructor =
      "io.sdmap.sample.owner.OwnerService#<init>(Lio/sdmap/sample/owner/OwnerRepository;)V"

    for generic <- [
          "java.util.List<io.sdmap.sample.owner.OwnerRepository>",
          "java.util.Map<java.lang.String, io.sdmap.sample.owner.OwnerRepository>",
          "org.springframework.beans.factory.ObjectProvider<? extends io.sdmap.sample.owner.OwnerRepository>"
        ] do
      elements =
        Enum.map(jar_elements(), fn
          %{key: ^constructor} = e ->
            base = generic |> String.split("<") |> hd()
            attributes = %{e.attributes | "parameters" => [base]}
            %{e | attributes: Map.put(attributes, "generic_parameters", [generic])}

          e ->
            e
        end)

      injects = links(analyze(input(fixture(), elements)), "injects")

      assert {"io.sdmap.sample.owner.OwnerService", "io.sdmap.sample.owner.OwnerRepository"} in injects
    end
  end

  test "resolves the artifact's own meta-annotations" do
    elements =
      Enum.map(jar_elements(), fn
        %{key: "io.sdmap.sample.owner.OwnerService"} = e ->
          put_in(e.attributes["annotations"], [
            %{"type" => "io.sdmap.sample.MyService", "values" => %{}}
          ])

        e ->
          e
      end)

    artifact = Enum.find(elements, &(&1.type == "artifact"))
    package = Enum.find(elements, &(&1.key == "io.sdmap.sample"))

    meta =
      Element.new("unit", "app", "io.sdmap.sample.MyService",
        parent: package.id,
        attributes: %{
          "kind" => "annotation",
          "annotations" => [
            %{"type" => "io.sdmap.sample.MyService", "values" => %{}},
            %{"type" => "org.springframework.stereotype.Service", "values" => %{}}
          ]
        }
      )

    assert artifact
    c = analyze(input(fixture(), [meta | elements]))
    n = names(c)

    stereotypes =
      for x <- c.enrichments, n[x.element] == "io.sdmap.sample.owner.OwnerService", do: x

    assert [%{attributes: %{"spring" => %{"stereotypes" => ["service"]}}}] = stereotypes

    components = for e <- c.elements, e.type == "component", do: e.key
    assert "io.sdmap.sample.owner.OwnerService" in components
    refute "io.sdmap.sample.MyService" in components
  end

  test "each bean is a component that represents its class" do
    c = analyze(input(fixture(), jar_elements()))
    n = names(c)
    components = for e <- c.elements, e.type == "component", into: %{}, do: {e.key, e}

    assert %{
             layers: ["spring"],
             name: "OwnerService",
             attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
           } = components["io.sdmap.sample.owner.OwnerService"]

    beans = MapSet.new(Map.values(components), & &1.id)

    represents =
      for l <- c.links,
          l.type == "represents",
          MapSet.member?(beans, l.from),
          do: {n[l.from], n[l.to]}

    assert length(represents) == map_size(components)

    assert {"io.sdmap.sample.owner.OwnerService", "io.sdmap.sample.owner.OwnerService"} in represents

    refute Map.has_key?(components, "io.sdmap.sample.owner.Owner")
  end

  test "reads the keys of YAML configuration files" do
    files = [
      {~c"BOOT-INF/classes/application.properties", "server.port=8080\n"},
      {~c"BOOT-INF/classes/application.yml",
       "server:\n  port: 8081\n  bad\tkey\nsecret:\n  token: s3cr3t-value\n"},
      {~c"BOOT-INF/classes/config/application-dev.yaml", "server.port: 9090\n"}
    ]

    {:ok, {_, jar}} = :zip.create(~c"app.jar", files, [:memory])
    artifact = Enum.find(jar_elements(), &(&1.type == "artifact"))
    c = analyze(input(jar, [artifact]))

    properties =
      for e <- c.elements, e.type == "config_property", into: %{}, do: {e.key, e.attributes}

    assert properties["server.port"] == %{
             "defined_in" => [
               "BOOT-INF/classes/application.properties",
               "BOOT-INF/classes/application.yml",
               "BOOT-INF/classes/config/application-dev.yaml"
             ],
             "profiles" => ["default", "dev"]
           }

    assert Map.keys(properties) |> Enum.sort() == ["secret.token", "server.port"]
    refute canonical(c) =~ "s3cr3t"

    assert [%{code: :skipped_yaml_line, severity: :warning, location: location}] = c.diagnostics
    assert location["entry"] == "BOOT-INF/classes/application.yml"
  end

  test "inherits mappings from interfaces and super classes" do
    package = Enum.find(jar_elements(), &(&1.key == "io.sdmap.sample"))

    ann = fn type, values ->
      %{"type" => "org.springframework.web.bind.annotation." <> type, "values" => values}
    end

    class = fn name, attrs ->
      Element.new("unit", "app", "io.sdmap.sample." <> name,
        parent: package.id,
        attributes: attrs
      )
    end

    method = fn owner, sig, attrs ->
      Element.new("function", "app", owner.key <> "#" <> sig, parent: owner.id, attributes: attrs)
    end

    # An interface as an OpenAPI generator writes it, and its implementation.
    api =
      class.("PetApi", %{
        "kind" => "interface",
        "annotations" => [ann.("RequestMapping", %{"value" => ["/pets"]})]
      })

    impl =
      class.("PetController", %{
        "interfaces" => ["io.sdmap.sample.PetApi"],
        "annotations" => [ann.("RestController", %{})]
      })

    # A base class with a handler, and a controller that only extends it.
    base = class.("BaseController", %{"access" => ["abstract", "public"]})

    status =
      class.("StatusController", %{
        "super" => "io.sdmap.sample.BaseController",
        "annotations" => [
          ann.("RestController", %{}),
          ann.("RequestMapping", %{"value" => ["/status"]})
        ]
      })

    get = "getPet(J)Ljava/lang/String;"

    elements = [
      api,
      impl,
      base,
      status,
      method.(api, get, %{
        "access" => ["abstract", "public"],
        "annotations" => [ann.("GetMapping", %{"value" => ["/{id}"]})]
      }),
      method.(impl, get, %{"access" => ["public"]}),
      method.(base, "health()Ljava/lang/String;", %{
        "access" => ["public"],
        "annotations" => [ann.("GetMapping", %{"value" => ["/health"]})]
      }),
      # A default method, which the class inherits.
      method.(api, "ping()Ljava/lang/String;", %{
        "access" => ["public"],
        "annotations" => [ann.("GetMapping", %{"value" => ["/ping"]})]
      })
      | jar_elements()
    ]

    c = analyze(input(fixture(), elements))
    n = Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})
    exposes = for l <- c.links, l.type == "exposes", do: {n[l.from], n[l.to]}
    assert {"io.sdmap.sample.PetApi#ping()Ljava/lang/String;", "GET /pets/ping"} in exposes

    # A link names the class that inherits its method.
    beans = for l <- c.links, l.type == "exposes", b = l.attributes["beans"], do: {n[l.to], b}

    assert Enum.sort(beans) == [
             {"GET /pets/ping", [impl.key]},
             {"GET /status/health", [status.key]}
           ]

    assert {"io.sdmap.sample.PetController#" <> get, "GET /pets/{id}"} in exposes

    assert {"io.sdmap.sample.BaseController#health()Ljava/lang/String;", "GET /status/health"} in exposes

    # The interface and the abstract base class serve nothing themselves.
    refute "GET /{id}" in names_of(c, "operation")
    refute "GET /health" in names_of(c, "operation")
  end

  test "inherits mappings from an interface bundled from a module's map" do
    library = Enum.find(jar_elements(), &(&1.type == "library"))
    package = Enum.find(jar_elements(), &(&1.key == "io.sdmap.sample"))

    ann = fn type, values ->
      %{"type" => "org.springframework.web.bind.annotation." <> type, "values" => values}
    end

    origin = fn key -> %{"map" => "Pet API", "id" => SdmapSpec.Id.digest(key)} end

    # The interface lives in a module; the sdmap analyzer bundled it below
    # the library, with the id of its source "petapi".
    module_package =
      Element.new("namespace", "petapi", "io.sdmap.api",
        parent: library.id,
        attributes: %{"origin" => origin.("p")}
      )

    api =
      Element.new("unit", "petapi", "io.sdmap.api.PetApi",
        parent: module_package.id,
        attributes: %{
          "kind" => "interface",
          "annotations" => [ann.("RequestMapping", %{"value" => ["/pets"]})],
          "origin" => origin.("c")
        }
      )

    get = "getPet(J)Ljava/lang/String;"

    api_get =
      Element.new("function", "petapi", api.key <> "#" <> get,
        parent: api.id,
        attributes: %{
          "access" => ["abstract", "public"],
          "annotations" => [ann.("GetMapping", %{"value" => ["/{id}"]})],
          "origin" => origin.("m")
        }
      )

    impl =
      Element.new("unit", "app", "io.sdmap.sample.PetController",
        parent: package.id,
        attributes: %{
          "interfaces" => ["io.sdmap.api.PetApi"],
          "annotations" => [ann.("RestController", %{})]
        }
      )

    impl_get =
      Element.new("function", "app", impl.key <> "#" <> get,
        parent: impl.id,
        attributes: %{"access" => ["public"]}
      )

    elements = [module_package, api, api_get, impl, impl_get | jar_elements()]
    c = analyze(input(fixture(), elements))
    n = Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})
    exposes = for l <- c.links, l.type == "exposes", do: {n[l.from], n[l.to]}

    assert {"io.sdmap.sample.PetController#" <> get, "GET /pets/{id}"} in exposes

    # The bundled interface is not a controller of this artifact.
    refute "GET /{id}" in names_of(c, "operation")
    refute Enum.any?(c.enrichments, &(&1.element == api.id))
  end

  test "resolves Spring's own composed annotations" do
    annotate = fn key, type ->
      fn
        %{key: ^key} = e ->
          put_in(e.attributes["annotations"], [%{"type" => type, "values" => %{}}])

        e ->
          e
      end
    end

    elements =
      jar_elements()
      |> Enum.map(
        annotate.(
          "io.sdmap.sample.owner.OwnerService",
          "org.springframework.boot.autoconfigure.AutoConfiguration"
        )
      )
      |> Enum.map(annotate.("io.sdmap.sample.owner.OwnerRepository", "jakarta.inject.Named"))

    c = analyze(input(fixture(), elements))
    n = names(c)
    e = Map.new(c.enrichments, &{n[&1.element], &1.attributes})

    assert e["io.sdmap.sample.owner.OwnerService"] == %{
             "spring" => %{"stereotypes" => ["configuration"]}
           }

    assert e["io.sdmap.sample.owner.OwnerRepository"] == %{
             "spring" => %{"stereotypes" => ["component"]}
           }

    # A configuration gets its dependencies injected like any bean.
    assert {"io.sdmap.sample.owner.OwnerService", "io.sdmap.sample.owner.OwnerRepository"} in links(
             c,
             "injects"
           )
  end

  test "summarizes Spring on the artifact" do
    c = analyze(input())
    n = names(c)
    [summary] = for x <- c.enrichments, n[x.element] == "artifact", do: x
    assert summary.attributes == %{"spring" => %{"libraries" => 0, "classes" => 7}}
    assert summary.layers == []
    assert c.diagnostics == []
  end

  test "warns when Spring is bundled but the artifact has no beans of its own" do
    artifact = Enum.find(jar_elements(), &(&1.type == "artifact"))

    spring =
      Element.new("library", "app", "pkg:maven/org.springframework/spring-web@7.0.0",
        name: "spring-web 7.0.0",
        parent: artifact.id,
        attributes: %{"group" => "org.springframework", "path" => "BOOT-INF/lib/spring-web.jar"}
      )

    # Only the application class is left of the artifact's own code.
    elements =
      for e <- jar_elements(),
          e.type not in ["unit", "function"] or
            String.starts_with?(e.key, "io.sdmap.sample.SampleApplication"),
          do: e

    c = analyze(input(fixture(), [spring | elements]))

    assert [%{code: :no_own_spring_beans, severity: :warning, message: message}] =
             c.diagnostics

    assert message =~ "bundles 1 Spring libraries"
    assert message =~ "(of its own group: greeting-lib 1.0.0)"
    n = names(c)
    [summary] = for x <- c.enrichments, n[x.element] == "artifact", do: x
    assert summary.attributes == %{"spring" => %{"libraries" => 1, "classes" => 1}}

    # A library that the artifact needs but does not bundle does not count.
    needed = put_in(spring.attributes["bundled"], false)
    assert analyze(input(fixture(), [needed | elements])).diagnostics == []

    # Without Spring libraries, nothing is said about Spring.
    c = analyze(input(fixture(), elements))
    assert c.diagnostics == []
  end

  test "the result does not depend on the order of the input elements" do
    expected = canonical(analyze(input()))

    check all(elements <- constant(jar_elements()) |> map(&Enum.shuffle/1), max_runs: 10) do
      assert canonical(analyze(input(fixture(), elements))) == expected
    end
  end

  test "a source without an artifact element is skipped; a broken JAR is reported" do
    without = Enum.reject(jar_elements(), &(&1.type == "artifact"))
    c = analyze(input(fixture(), without))
    assert c.elements == [] and c.links == [] and c.enrichments == []

    c = analyze(input("not a jar"))
    assert [%{code: :invalid_jar, severity: :error}] = c.diagnostics
    assert c.elements == []
  end

  test "validates its options" do
    assert Analyzer.validate_options(%{}) == :ok
    assert Analyzer.validate_options(%{"max_entries" => 10}) == :ok

    assert {:error, [{"/max_entries", _}, {"/other", _}]} =
             Analyzer.validate_options(%{"max_entries" => 0, "other" => 1})
  end

  test "each operation it creates carries the messages that grpc_java read" do
    input = grpc_app()
    c = analyze(input)
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})
    operations = for e <- c.elements, e.type == "operation", do: e.id

    carried =
      for l <- c.links, l.type == "carries", do: {l.from, l.attributes["role"], by_id[l.to].type}

    assert operations != []

    for op <- operations, role <- ["request", "response"] do
      assert {op, role, "data_type"} in carried
    end
  end

  test "reports its progress; the result does not depend on it" do
    test = self()
    in1 = input()
    report = fn done, total, unit -> send(test, {:progress, done, total, unit}) end

    nested = fn name ->
      fn done, total, unit -> send(test, {:nested, name, done, total, unit}) end
    end

    in2 = %{in1 | progress: report, nested: nested}
    assert canonical(analyze(in2)) == canonical(analyze(in1))
    assert_received {:progress, total, total, "sources"}
    assert_received {:nested, source, 0, 29, "steps"}

    # One step after each analysis of the artifact, in order.
    assert steps(source) == Enum.to_list(1..29)
  end

  defp steps(source) do
    receive do
      {:nested, ^source, done, 29, "steps"} -> [done | steps(source)]
    after
      0 -> []
    end
  end
end
