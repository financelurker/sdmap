# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapLognetGrpc.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapLognetGrpc.TestHelper

  alias SdmapLognetGrpc.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @golden Path.expand("golden/lognet-app.jsonl", __DIR__)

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

  # Links as {class.method, type, operation key}.
  defp uses(input, c) do
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    c.links
    |> Enum.reject(&(&1.type in ["represents", "intercepts", "carries"]))
    |> Enum.map(fn l ->
      [class, method] = String.split(by_id[l.from].key, "#")
      short = class |> String.split(".") |> List.last()
      {"#{short}.#{method |> String.split("(") |> hd()}", l.type, by_id[l.to].key}
    end)
    |> Enum.sort()
  end

  test "matches the golden file for the LogNet app" do
    actual = canonical(analyze(input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "links the services that LogNet registers, in the namespace of each profile" do
    input = input()

    assert uses(input, analyze(input)) == [
             {"GreeterService.chat", "exposes",
              "grpc greeter-lognet io.sdmap.greeter.v1.Greeter/Chat"},
             {"GreeterService.chat", "exposes",
              "grpc greeter-lognet-eu io.sdmap.greeter.v1.Greeter/Chat"},
             {"GreeterService.sayHello", "exposes",
              "grpc greeter-lognet io.sdmap.greeter.v1.Greeter/SayHello"},
             {"GreeterService.sayHello", "exposes",
              "grpc greeter-lognet-eu io.sdmap.greeter.v1.Greeter/SayHello"},
             {"InternalGreeter.streamGreetings", "exposes",
              "grpc greeter-lognet io.sdmap.greeter.v1.Greeter/StreamGreetings"},
             {"InternalGreeter.streamGreetings", "exposes",
              "grpc greeter-lognet-eu io.sdmap.greeter.v1.Greeter/StreamGreetings"}
           ]
  end

  test "an operation records where its namespace came from" do
    c = analyze(input())

    [eu] =
      for e <- c.elements,
          e.key == "grpc greeter-lognet-eu io.sdmap.greeter.v1.Greeter/Chat",
          do: e

    assert eu.layers == ["grpc"]

    assert eu.attributes["grpc"] == %{
             "service" => "io.sdmap.greeter.v1.Greeter",
             "method" => "Chat",
             "streaming" => "bidi"
           }

    assert eu.attributes["resolved_from"] == [
             %{
               "part" => "namespace",
               "key" => "spring.application.name",
               "file" => "BOOT-INF/classes/application-eu.yml",
               "profile" => "eu"
             }
           ]
  end

  test "a bean without @GRpcService and the plain client get no link here" do
    input = input()
    linked = uses(input, analyze(input))
    refute Enum.any?(linked, fn {m, _, _} -> m =~ ~r/UnregisteredGreeter|OrderClient/ end)
  end

  test "a method that an earlier analyzer linked gets no second link" do
    input = input()
    c = analyze(input)

    [operation] =
      for e <- c.elements, e.key == "grpc greeter-lognet io.sdmap.greeter.v1.Greeter/Chat", do: e

    [method] =
      for e <- input.elements,
          String.starts_with?(e.key, "io.sdmap.lgrpc.GreeterService#chat"),
          do: e

    other = %{operation | id: SdmapSpec.Id.digest("elsewhere"), key: "grpc - x"}
    earlier = Link.new("exposes", method.id, other.id, %{})
    c = analyze(%{input | elements: [other | input.elements], links: [earlier]})

    refute Enum.any?(c.links, &(&1.from == method.id))
    assert Enum.any?(c.links, &(&1.type == "exposes"))
  end

  test "an operation that an earlier analyzer created is linked, not created again" do
    input = input()
    [operation | _] = for e <- analyze(input).elements, e.type == "operation", do: e
    c = analyze(%{input | elements: [operation | input.elements]})

    refute Enum.any?(c.elements, &(&1.id == operation.id))
    assert Enum.any?(c.links, &(&1.to == operation.id))
  end

  test "the setup of gRPC holds the server that LogNet builds" do
    input = input()
    c = analyze(input)
    by_key = Map.new(input.elements ++ c.elements, &{&1.key, &1})
    server = by_key["lognet_grpc server"]

    # grpc_java, which ran before, made the setup for the plain client's
    # channel; this analyzer links to it.
    refute Enum.any?(c.elements, &(&1.key in ["setup", "setup grpc"]))
    assert server.parent == by_key["setup grpc"].id

    assert server.attributes == %{
             "framework" => "lognet_grpc",
             "setup" => %{"kind" => "server", "side" => "server", "port" => 6565},
             "resolved_from" => [
               %{
                 "part" => "port",
                 "key" => "grpc.port",
                 "file" => "BOOT-INF/classes/application.yml",
                 "profile" => "default"
               }
             ]
           }

    refute Enum.any?(c.links, &(&1.type == "represents" and &1.from == server.id))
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

    assert services == [
             {"grpc io.sdmap.lgrpc.InternalGreeter", ["io.sdmap.lgrpc.InternalGreeter"]},
             {"grpc io.sdmap.lgrpc.GreeterService", ["io.sdmap.lgrpc.GreeterService"]}
           ]
  end

  test "a gRPC service component represents the bean of its class, if the map has one" do
    input = input()
    [class] = for e <- input.elements, e.key == "io.sdmap.lgrpc.GreeterService", do: e
    bean = SdmapSdk.Element.new("component", class.source, class.key, parent: class.parent)
    bean_link = Link.new("represents", bean.id, class.id)

    c = analyze(%{input | elements: [bean | input.elements], links: [bean_link | input.links]})

    [service] =
      for e <- c.elements,
          e.key == "grpc io.sdmap.lgrpc.GreeterService",
          do: e

    assert for(l <- c.links, l.type == "represents", l.from == service.id, do: l.to) == [
             bean.id
           ]
  end

  test "no secret of the configuration reaches the result" do
    refute canonical(analyze(input())) =~ "fake-lognet-secret"
  end

  test "applies only to artifacts with LogNet" do
    assert Analyzer.applies?(input())

    plain =
      for e <- app_elements(),
          e.type != "library" or e.attributes["group"] != "io.github.lognet" do
        annotations =
          Enum.reject(
            e.attributes["annotations"] || [],
            &String.starts_with?(&1["type"], "org.lognet.")
          )

        %{e | attributes: Map.put(e.attributes, "annotations", annotations)}
      end

    refute Analyzer.applies?(input(app(), plain))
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

  test "global interceptors apply to the services that accept them, named ones to their service" do
    input = input()
    c = analyze(input)
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    interceptors =
      for e <- c.elements,
          e.attributes["setup"]["kind"] == "interceptor",
          into: %{},
          do: {e.key, e.attributes["setup"]}

    assert interceptors == %{
             "lognet_grpc interceptor io.sdmap.lgrpc.AuthInterceptor" => %{
               "kind" => "interceptor",
               "side" => "server"
             },
             "lognet_grpc interceptor io.sdmap.lgrpc.MetricsInterceptor" => %{
               "kind" => "interceptor",
               "side" => "server"
             }
           }

    # Every gRPC interceptor runs around the call, in the pipeline at the
    # transport stage, bound globally or where it is registered.
    intercepts =
      for l <- c.links, l.type == "intercepts" do
        assert l.attributes["stage"] == "transport"
        assert %{"mechanism" => "pipeline", "phase" => "around"} = l.attributes

        assert l.attributes["binding"] ==
                 if(l.attributes["global"], do: "global", else: "registration")

        {by_id[l.from].name, by_id[l.to].key,
         Map.drop(l.attributes, ~w(stage mechanism phase binding))}
      end

    # InternalGreeter turns the global interceptors off.
    assert Enum.sort(intercepts) == [
             {"AuthInterceptor", "grpc io.sdmap.lgrpc.GreeterService", %{}},
             {"AuthInterceptor", "grpc io.sdmap.lgrpc.InternalGreeter", %{}},
             {"MetricsInterceptor", "grpc io.sdmap.lgrpc.GreeterService",
              %{"global" => true, "order" => 1}}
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

  test "the services of a module have the names of the applications that bundle it" do
    files = &%{"application.yml" => "spring.application.name: #{&1}\n"}

    input =
      SdmapTest.Bundling.in_applications(input(), %{
        "bill" => files.("bill"),
        "shop" => files.("shop")
      })

    names =
      for {"GreeterService.sayHello", _, operation} <- uses(input, analyze(input)), do: operation

    method = "io.sdmap.greeter.v1.Greeter/SayHello"

    assert [
             "grpc bill " <> ^method,
             "grpc greeter-lognet-eu " <> ^method,
             "grpc shop " <> ^method
           ] = names
  end
end
