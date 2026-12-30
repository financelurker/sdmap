# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapGrpcSpring.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapGrpcSpring.TestHelper

  alias SdmapGrpcSpring.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @golden Path.expand("golden/grpc-spring-app.jsonl", __DIR__)

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, then diagnostics.
  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  # Links as {class.method, type, operation key, attributes}.
  defp uses(input, c) do
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    c.links
    |> Enum.reject(&(&1.type in ["represents", "intercepts", "carries"]))
    |> Enum.map(fn l ->
      [class, method] = String.split(by_id[l.from].key, "#")
      short = class |> String.split(".") |> List.last()
      name = method |> String.split("(") |> hd()

      attributes =
        case l.attributes do
          %{"clients" => ids} -> %{l.attributes | "clients" => Enum.map(ids, &by_id[&1].key)}
          a -> a
        end

      {"#{short}.#{name}", l.type, by_id[l.to].key, attributes}
    end)
    |> Enum.sort()
  end

  test "matches the golden file for the grpc-spring app" do
    actual = canonical(analyze(input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "links services and injected stubs in the namespaces of their configuration" do
    input = input()

    assert uses(input, analyze(input)) == [
             {"CollectorService.collectNames", "exposes",
              "grpc greeter-devh io.sdmap.greeter.v1.Greeter/CollectNames", %{}},
             {"GreeterService.sayHello", "exposes",
              "grpc greeter-devh io.sdmap.greeter.v1.Greeter/SayHello", %{}},
             {"MirrorClient.mirror", "requests",
              "grpc mirror-a io.sdmap.greeter.v1.Greeter/SayHello",
              %{
                "clients" => ["grpc_spring channel mirror-a"],
                "heuristic" => true,
                "lines" => [25],
                "nodes" => [6]
              }},
             {"MirrorClient.mirror", "requests",
              "grpc mirror-b io.sdmap.greeter.v1.Greeter/SayHello",
              %{
                "clients" => ["grpc_spring channel mirror-b"],
                "heuristic" => true,
                "lines" => [25],
                "nodes" => [6]
              }},
             {"OrderGateway.place", "requests",
              "grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder",
              %{"clients" => ["grpc_spring channel orders"], "lines" => [20], "nodes" => [3]}},
             {"PricingClient.quote", "requests",
              "grpc pricing io.sdmap.greeter.v1.Greeter/SayHello",
              %{"clients" => ["grpc_spring channel pricing"], "lines" => [18], "nodes" => [3]}},
             {"PricingClient.quote", "requests",
              "grpc pricing.prod.svc io.sdmap.greeter.v1.Greeter/SayHello",
              %{"clients" => ["grpc_spring channel pricing"], "lines" => [18], "nodes" => [3]}}
           ]
  end

  test "an operation records where its namespace came from" do
    c = analyze(input())
    [prod] = for e <- c.elements, e.type == "operation", e.key =~ "pricing.prod.svc", do: e

    assert prod.layers == ["grpc"]

    assert prod.attributes["grpc"] == %{
             "service" => "io.sdmap.greeter.v1.Greeter",
             "method" => "SayHello",
             "streaming" => "unary"
           }

    assert prod.attributes["resolved_from"] == [
             %{
               "part" => "namespace",
               "key" => "grpc.client.pricing.address",
               "file" => "BOOT-INF/classes/application-prod.yml",
               "profile" => "prod"
             }
           ]

    # An unconfigured client is named by its name, as grpc-spring does.
    [mirror] = for e <- c.elements, e.type == "operation", e.key =~ "mirror-a", do: e
    refute Map.has_key?(mirror.attributes, "resolved_from")
  end

  test "leaves services of other frameworks alone" do
    input = input()
    refute Enum.any?(uses(input, analyze(input)), fn {m, _, _, _} -> m =~ "SpringGreeter" end)
  end

  test "a method that an earlier analyzer linked gets no second link" do
    input = input()
    c = analyze(input)

    [operation] =
      for e <- c.elements, e.key =~ "greeter-devh io.sdmap.greeter.v1.Greeter/SayHello", do: e

    [method] =
      for e <- input.elements,
          String.starts_with?(e.key, "io.sdmap.dgrpc.GreeterService#sayHello"),
          do: e

    other = %{operation | id: SdmapSpec.Id.digest("elsewhere"), key: "grpc - x"}
    earlier = Link.new("exposes", method.id, other.id, %{})
    c = analyze(%{input | elements: [other | input.elements], links: [earlier]})

    refute Enum.any?(c.links, &(&1.from == method.id))
    assert Enum.any?(c.links, &(&1.type == "exposes"))
  end

  test "an operation that an earlier analyzer created is linked, not created again" do
    input = input()
    c = analyze(input)
    [operation] = for e <- c.elements, e.type == "operation", e.key =~ "orders.shop.svc", do: e
    c2 = analyze(%{input | elements: [operation | input.elements]})

    refute Enum.any?(c2.elements, &(&1.id == operation.id))
    assert Enum.any?(c2.links, &(&1.to == operation.id))
  end

  test "the setup of gRPC holds the server and the clients' channels" do
    c = analyze(input())

    setup =
      for e <- c.elements,
          e.attributes["framework"] == "grpc_spring",
          e.attributes["setup"]["kind"] != "interceptor",
          into: %{},
          do: {e.key, {e.attributes["setup"], e.attributes["resolved_from"]}}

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

    channel = fn name, extra -> Map.merge(%{"kind" => "channel", "name" => name}, extra) end

    assert setup == %{
             "grpc_spring server" =>
               {%{"kind" => "server", "side" => "server", "port" => 9090},
                from.("grpc.server.port", "port")},
             "grpc_spring channel mirror-a" =>
               {channel.("mirror-a", %{"namespace" => "mirror-a"}), nil},
             "grpc_spring channel mirror-b" =>
               {channel.("mirror-b", %{"namespace" => "mirror-b"}), nil},
             "grpc_spring channel orders" =>
               {channel.("orders", %{
                  "target" => "static://Orders.Shop.svc:9090",
                  "namespace" => "orders.shop.svc"
                }), from.("grpc.client.orders.address", "target")},
             "grpc_spring channel pricing" =>
               {channel.("pricing", %{"target" => "dns:///pricing:443", "namespace" => "pricing"}),
                from.("grpc.client.pricing.address", "target")}
           }

    # grpc_java, which ran before, made the setup of the artifact and of
    # gRPC for the descriptor classes; this analyzer links to them.
    refute Enum.any?(c.elements, &(&1.key in ["setup", "setup grpc"]))
  end

  test "each service class gets a gRPC service component that represents the class" do
    input = input()
    c = analyze(input)
    by_id = Map.new(input.elements, &{&1.id, &1})

    services =
      for e <- c.elements, e.type == "component", "grpc" in e.layers do
        assert e.attributes["framework"] == "grpc"
        assert e.attributes["grpc"]["services"] == ["io.sdmap.greeter.v1.Greeter"]

        represented =
          for l <- c.links, l.type == "represents", l.from == e.id, do: by_id[l.to].key

        {e.key, represented}
      end

    assert Enum.sort(services) == [
             {"grpc io.sdmap.dgrpc.CollectorService", ["io.sdmap.dgrpc.CollectorService"]},
             {"grpc io.sdmap.dgrpc.GreeterService", ["io.sdmap.dgrpc.GreeterService"]}
           ]
  end

  test "no secret of the configuration reaches the result" do
    refute canonical(analyze(input())) =~ "fake-devh-secret"
  end

  test "applies only to artifacts with grpc-spring" do
    assert Analyzer.applies?(input())

    plain =
      for e <- app_elements(),
          e.type != "library" or e.attributes["group"] != "net.devh",
          do: strip_devh(e)

    refute Analyzer.applies?(input(app(), plain))
  end

  defp strip_devh(%{attributes: attrs} = e) do
    keep = fn annotations ->
      Enum.reject(annotations || [], &String.starts_with?(&1["type"], "net.devh."))
    end

    attrs =
      attrs
      |> Map.update("annotations", [], keep)
      |> Map.update("fields", [], fn fields ->
        Enum.map(fields, &Map.update(&1, "annotations", [], keep))
      end)

    %{e | attributes: attrs}
  end

  test "reports an unreadable JAR" do
    c = analyze(input("not a jar"))
    assert [%{code: :invalid_jar, severity: :warning}] = c.diagnostics
    assert c.elements == [] and c.links == []
  end

  test "validates its options" do
    assert Analyzer.validate_options(%{}) == :ok
    assert Analyzer.validate_options(%{"max_entries" => 10}) == :ok

    assert {:error, [{"/max_entries", _}, {"/other", _}]} =
             Analyzer.validate_options(%{"max_entries" => 0, "other" => 1})
  end

  test "the result does not depend on the order of the input" do
    input = input()
    expected = canonical(analyze(input))

    check all(
            elements <- constant(input.elements) |> map(&Enum.shuffle/1),
            links <- constant(input.links) |> map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(analyze(%{input | elements: elements, links: links})) == expected
    end
  end

  test "interceptors apply globally by annotation or to the services and clients that name them" do
    input = input()
    c = analyze(input)
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})
    short = fn id -> by_id[id].key |> String.split(".") |> List.last() end

    interceptors =
      for e <- c.elements,
          e.attributes["setup"]["kind"] == "interceptor",
          into: %{},
          do: {e.name, e.attributes["setup"]["side"]}

    assert interceptors == %{
             "AuditInterceptor" => "server",
             "LoggingInterceptor" => "server",
             "RetryInterceptor" => "client",
             "tracing" => "client"
           }

    # Every gRPC interceptor runs around the call, in the pipeline at the
    # transport stage, bound globally or where it is registered.
    intercepts =
      for l <- c.links, l.type == "intercepts" do
        assert l.attributes["stage"] == "transport"
        assert %{"mechanism" => "pipeline", "phase" => "around"} = l.attributes

        assert l.attributes["binding"] ==
                 if(l.attributes["global"], do: "global", else: "registration")

        {short.(l.from), by_id[l.to].key,
         Map.drop(l.attributes, ~w(stage mechanism phase binding))}
      end

    assert Enum.sort(intercepts) == [
             {"AuditInterceptor", "grpc io.sdmap.dgrpc.GreeterService", %{}},
             {"InterceptorConfig#tracing()Lio/grpc/ClientInterceptor;",
              "grpc_spring channel mirror-a", %{"global" => true}},
             {"InterceptorConfig#tracing()Lio/grpc/ClientInterceptor;",
              "grpc_spring channel mirror-b", %{"global" => true}},
             {"InterceptorConfig#tracing()Lio/grpc/ClientInterceptor;",
              "grpc_spring channel orders", %{"global" => true}},
             {"InterceptorConfig#tracing()Lio/grpc/ClientInterceptor;",
              "grpc_spring channel pricing", %{"global" => true}},
             {"LoggingInterceptor", "grpc io.sdmap.dgrpc.CollectorService",
              %{"global" => true, "order" => 20}},
             {"LoggingInterceptor", "grpc io.sdmap.dgrpc.GreeterService",
              %{"global" => true, "order" => 20}},
             {"RetryInterceptor", "grpc_spring channel pricing", %{}}
           ]
  end

  test "each operation it creates carries the messages that grpc_java read" do
    input = input()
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

  test "a module uses the names and clients of the application that bundles it" do
    config = "spring.application.name: shop\ngrpc.client.orders.address: static://orders:9090\n"

    input =
      SdmapTest.Bundling.in_applications(input(), %{"shop" => %{"application.yml" => config}})

    found =
      for {method, _type, operation, _} <- uses(input, analyze(input)), do: {method, operation}

    assert {"GreeterService.sayHello", "grpc shop io.sdmap.greeter.v1.Greeter/SayHello"} in found
    assert {"OrderGateway.place", "grpc orders shop.orders.v1.OrderService/PlaceOrder"} in found
    refute Enum.any?(found, fn {_, operation} -> operation =~ "greeter-devh" end)
  end
end
