# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.RoutesTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Java, Routes}

  @pkg "org.springframework.web.servlet.function."
  @router_descriptor "()Lorg/springframework/web/servlet/function/RouterFunction;"

  defp elements do
    artifact =
      Element.new("artifact", "app", "artifact",
        attributes: %{"layout" => "plain", "sha256" => String.duplicate("a", 64)}
      )

    package = Element.new("namespace", "app", "org.example", parent: artifact.id)

    config =
      Element.new("unit", "app", "org.example.Routes",
        parent: package.id,
        attributes: %{
          "kind" => "class",
          "super" => "java.lang.Object",
          "annotations" => [
            %{"type" => "org.springframework.context.annotation.Configuration", "values" => %{}}
          ]
        }
      )

    handler =
      Element.new("unit", "app", "org.example.OwnerHandler",
        parent: package.id,
        attributes: %{"kind" => "class", "super" => "java.lang.Object"}
      )

    method = fn owner, sig, attrs ->
      Element.new("function", "app", owner.key <> "#" <> sig, parent: owner.id, attributes: attrs)
    end

    [
      artifact,
      package,
      config,
      handler,
      method.(config, "routes" <> @router_descriptor, %{
        "returns" => @pkg <> "RouterFunction",
        "annotations" => [
          %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}
        ]
      }),
      method.(handler, "list(Lorg/springframework/web/servlet/function/ServerRequest;)V", %{}),
      method.(handler, "create(Lorg/springframework/web/servlet/function/ServerRequest;)V", %{})
    ]
  end

  defp java(elements), do: Java.of(Java.base(elements), hd(elements))

  @list {"org.example.OwnerHandler", "list",
         "(Lorg/springframework/web/servlet/function/ServerRequest;)V"}
  @create {"org.example.OwnerHandler", "create",
           "(Lorg/springframework/web/servlet/function/ServerRequest;)V"}

  test "reads routes from predicates and from the builder" do
    elements = elements()
    java = java(elements)
    router = Enum.at(elements, 4)

    sequence = [
      {:string, "/owners"},
      {:call, {@pkg <> "RequestPredicates", "GET", "(Ljava/lang/String;)Lx;"}},
      {:lambda, @list},
      {:call, {@pkg <> "RouterFunctions", "route", "(Lx;Ly;)Lz;"}},
      {:call, {@pkg <> "RouterFunctions", "route", "()Lb;"}},
      {:string, "/owners"},
      {:lambda, @create},
      {:call, {@pkg <> "RouterFunctions$Builder", "POST", "(Ljava/lang/String;Ly;)Lb;"}},
      {:string, "/health"},
      {:lambda, {"org.example.Routes", "lambda$routes$0", "(Lx;)Ly;"}},
      {:call, {@pkg <> "RouterFunctions$Builder", "GET", "(Ljava/lang/String;Ly;)Lb;"}},
      {:call, {@pkg <> "RouterFunctions$Builder", "build", "()Lz;"}}
    ]

    routes =
      for {h, p, m, true} <- Routes.routes(java, router, %{sequence: sequence}), do: {h, p, m.key}

    assert routes == [
             {"GET", "/owners", "org.example.OwnerHandler#" <> elem(@list, 1) <> elem(@list, 2)},
             {"POST", "/owners",
              "org.example.OwnerHandler#" <> elem(@create, 1) <> elem(@create, 2)},
             # An inline lambda that the artifact does not list: the router method.
             {"GET", "/health", router.key}
           ]
  end

  test "routes of a method that nests them are a guess" do
    elements = elements()

    sequence = [
      {:string, "/owners"},
      {:lambda, @create},
      {:call, {@pkg <> "RouterFunctions$Builder", "POST", "(Ljava/lang/String;Ly;)Lb;"}},
      {:string, "/api"},
      {:call, {@pkg <> "RouterFunctions$Builder", "path", "(Ljava/lang/String;Ly;)Lb;"}}
    ]

    assert [{"POST", "/owners", _, false}] =
             Routes.routes(java(elements), Enum.at(elements, 4), %{sequence: sequence})
  end

  # A class file whose method `routes` calls `RequestPredicates.GET("/owners")`
  # and `RouterFunctions.route(..)`, as javac compiles it (without the
  # handler argument).
  defp class_file do
    utf8 = fn s -> <<1, byte_size(s)::16, s::binary>> end

    pool = [
      # 1, 2: this class
      utf8.("org/example/Routes"),
      <<7, 1::16>>,
      # 3, 4: super class
      utf8.("java/lang/Object"),
      <<7, 3::16>>,
      # 5, 6, 7: method, descriptor, Code
      utf8.("routes"),
      utf8.(@router_descriptor),
      utf8.("Code"),
      # 8, 9: "/owners"
      utf8.("/owners"),
      <<8, 8::16>>,
      # 10, 11: RequestPredicates
      utf8.("org/springframework/web/servlet/function/RequestPredicates"),
      <<7, 10::16>>,
      # 12, 13, 14, 15: GET(String)
      utf8.("GET"),
      utf8.("(Ljava/lang/String;)Lorg/springframework/web/servlet/function/RequestPredicate;"),
      <<12, 12::16, 13::16>>,
      <<10, 11::16, 14::16>>,
      # 16, 17: RouterFunctions
      utf8.("org/springframework/web/servlet/function/RouterFunctions"),
      <<7, 16::16>>,
      # 18, 19, 20, 21: route(RequestPredicate, HandlerFunction)
      utf8.("route"),
      utf8.(
        "(Lorg/springframework/web/servlet/function/RequestPredicate;Lorg/springframework/web/servlet/function/HandlerFunction;)" <>
          "Lorg/springframework/web/servlet/function/RouterFunction;"
      ),
      <<12, 18::16, 19::16>>,
      <<10, 17::16, 20::16>>
    ]

    # ldc "/owners"; invokestatic GET; aconst_null; invokestatic route; areturn
    code = <<0x12, 9, 0xB8, 15::16, 0x01, 0xB8, 21::16, 0xB0>>
    code_attr = <<2::16, 1::16, byte_size(code)::32, code::binary, 0::16, 0::16>>

    IO.iodata_to_binary([
      <<0xCAFEBABE::32, 0::16, 52::16, length(pool) + 1::16>>,
      pool,
      <<0x21::16, 2::16, 4::16, 0::16, 0::16, 1::16>>,
      <<0x01::16, 5::16, 6::16, 1::16, 7::16, byte_size(code_attr)::32, code_attr::binary>>,
      <<0::16>>
    ])
  end

  test "finds the endpoints of a router bean in the JAR" do
    {:ok, {_, bytes}} =
      :zip.create(~c"app.jar", [{~c"org/example/Routes.class", class_file()}], [:memory])

    elements = elements()

    input = %Input{
      sources: [
        %SnapshotSource{
          id: "app",
          type: "jar",
          mode: :frozen,
          items: [%{key: "artifact", sha256: "", size: 0, origin: "x", revision: "r"}]
        }
      ],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: %{}
    }

    {:ok, c} = Analyzer.analyze(input)
    n = Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})

    assert [%{name: "GET /owners"}] = Enum.filter(c.elements, &(&1.type == "operation"))

    assert [%{attributes: %{"heuristic" => true}} = link] =
             Enum.filter(c.links, &(&1.type == "exposes"))

    assert n[link.from] == "org.example.Routes#routes" <> @router_descriptor
    assert c.diagnostics == []
  end
end
