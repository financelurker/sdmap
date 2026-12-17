# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.ProjectionsTest do
  use ExUnit.Case, async: true

  alias SdmSdk.Element
  alias SdmSpring.{Java, Projections}

  defp artifact,
    do: %Element{id: "artifact a", type: "artifact", key: "a", name: "a", source: "s"}

  defp class(key, kind, fields),
    do: %Element{
      id: "class " <> key,
      type: "class",
      key: key,
      name: key,
      source: "s",
      parent: "artifact a",
      attributes: %{
        "kind" => kind,
        "fields" => for({n, t} <- fields, do: %{"name" => n, "type" => t})
      }
    }

  defp method(class, sig, attributes \\ %{}),
    do: %Element{
      id: "method " <> class <> "#" <> sig,
      type: "method",
      key: class <> "#" <> sig,
      name: sig |> String.split("(") |> hd(),
      source: "s",
      parent: "class " <> class,
      attributes: attributes
    }

  defp world(returns) do
    elements = [
      artifact(),
      class("a.Order", "class", [{"number", "java.lang.String"}, {"customer", "a.Customer"}]),
      class("a.Customer", "class", [{"name", "java.lang.String"}]),
      class("a.OrderSummary", "interface", []),
      class("a.OrderRepository", "interface", []),
      method("a.OrderSummary", "getNumber()Ljava/lang/String;"),
      method("a.OrderSummary", "getCustomerName()Ljava/lang/String;"),
      method("a.OrderSummary", "getUnknown()Ljava/lang/String;"),
      method("a.OrderRepository", "findByStatus()Ljava/util/List;", %{
        "returns" => "java.util.List",
        "generic_returns" => returns
      })
    ]

    java = Java.index(artifact(), elements)

    repo = %{
      class: java.classes["a.OrderRepository"],
      entity: "a.Order",
      methods: Java.methods(java, java.classes["a.OrderRepository"])
    }

    {java, [repo]}
  end

  test "links a projection that a repository returns to its entity, with derived paths" do
    {java, repos} = world("java.util.List<a.OrderSummary>")

    assert [link] = Projections.links(java.classes, &Java.methods(java, &1), repos)
    assert link.type == "derives"
    assert link.from == "class a.OrderSummary"
    assert link.to == "class a.Order"

    assert link.attributes == %{
             "fields" => [
               %{"field" => "customerName", "path" => "customer.name"},
               %{"field" => "number", "path" => "number"}
             ],
             "heuristic" => true
           }
  end

  test "unwraps nested containers" do
    {java, repos} =
      world("org.springframework.data.domain.Page<java.util.Optional<a.OrderSummary>>")

    assert [%{from: "class a.OrderSummary"}] =
             Projections.links(java.classes, &Java.methods(java, &1), repos)
  end

  test "ignores the entity itself, unknown types and maps" do
    for returns <- [
          "java.util.List<a.Order>",
          "java.util.List<b.Elsewhere>",
          "java.util.Map<java.lang.String,a.OrderSummary>"
        ] do
      {java, repos} = world(returns)
      assert Projections.links(java.classes, &Java.methods(java, &1), repos) == [], returns
    end
  end
end
