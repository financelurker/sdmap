# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.JaxRsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Element
  alias SdmapSpring.Analyzer

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp elements(ns) do
    artifact =
      Element.new("artifact", "app", "artifact",
        attributes: %{"layout" => "plain", "sha256" => String.duplicate("a", 64)}
      )

    package = Element.new("namespace", "app", "org.example", parent: artifact.id)

    class = fn name, attrs ->
      Element.new("unit", "app", "org.example." <> name,
        parent: package.id,
        attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attrs)
      )
    end

    method = fn owner, sig, annotations ->
      Element.new("function", "app", owner.key <> "#" <> sig,
        parent: owner.id,
        attributes: %{"access" => ["public"], "annotations" => annotations}
      )
    end

    app =
      class.("RestApplication", %{
        "annotations" => [annotation(ns <> ".ApplicationPath", %{"value" => "/api"})]
      })

    api =
      class.("OrdersApi", %{
        "kind" => "interface",
        "access" => ["public", "interface", "abstract"],
        "annotations" => [
          annotation(ns <> ".Path", %{"value" => "/orders"}),
          annotation(ns <> ".Produces", %{"value" => ["application/json"]})
        ]
      })

    impl = class.("OrdersResource", %{"interfaces" => ["org.example.OrdersApi"]})

    [
      artifact,
      package,
      app,
      api,
      impl,
      method.(api, "list()Ljava/util/List;", [annotation(ns <> ".GET")]),
      method.(api, "get(J)Lorg/example/Order;", [
        annotation(ns <> ".GET"),
        annotation(ns <> ".Path", %{"value" => "{id}"})
      ]),
      method.(api, "create(Lorg/example/Order;)V", [
        annotation(ns <> ".POST"),
        annotation(ns <> ".Consumes", %{"value" => ["application/json"]})
      ]),
      method.(api, "items()Ljava/lang/Object;", [
        annotation(ns <> ".Path", %{"value" => "items"})
      ]),
      method.(impl, "list()Ljava/util/List;", []),
      method.(impl, "get(J)Lorg/example/Order;", []),
      method.(impl, "create(Lorg/example/Order;)V", []),
      method.(impl, "items()Ljava/lang/Object;", [])
    ]
  end

  defp analyze(elements) do
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", [{~c"x.txt", "x"}], [:memory])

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
    c
  end

  for ns <- ["javax.ws.rs", "jakarta.ws.rs"] do
    test "finds the endpoints of a resource whose interface maps them (#{ns})" do
      elements = elements(unquote(ns))
      c = analyze(elements)
      n = Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})

      endpoints =
        for e <- c.elements, e.type == "operation" do
          {e.name, e.attributes["http"]["produces"], e.attributes["http"]["consumes"]}
        end

      assert Enum.sort(endpoints) == [
               {"GET /api/orders", ["application/json"], nil},
               {"GET /api/orders/{id}", ["application/json"], nil},
               {"POST /api/orders", ["application/json"], ["application/json"]}
             ]

      exposes = for l <- c.links, l.type == "exposes", do: {n[l.from], n[l.to]}

      assert {"org.example.OrdersResource#get(J)Lorg/example/Order;", "GET /api/orders/{id}"} in exposes

      assert length(exposes) == 3

      assert Analyzer.applies?(%Input{
               sources: [],
               read: nil,
               elements: elements,
               links: [],
               options: %{}
             })
    end
  end
end
