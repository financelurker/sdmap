# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CascadesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapSpring.{Cascades, Java}

  defp association(type, opts) do
    values =
      %{}
      |> then(&if opts[:cascade], do: Map.put(&1, "cascade", constants(opts[:cascade])), else: &1)
      |> then(&if opts[:orphans], do: Map.put(&1, "orphanRemoval", true), else: &1)

    %{"type" => "jakarta.persistence." <> type, "values" => values}
  end

  defp constants(names),
    do: for(n <- names, do: %{"enum" => "jakarta.persistence.CascadeType", "constant" => n})

  defp field(name, type, annotations, generic \\ nil) do
    %{"name" => name, "type" => type, "generic_type" => generic, "annotations" => annotations}
  end

  defp class(key, fields, super \\ nil) do
    attributes = %{"fields" => fields}
    attributes = if super, do: Map.put(attributes, "super", super), else: attributes
    Element.new("class", "app", key, attributes: attributes)
  end

  # Order → lines (ALL, orphans) → product (PERSIST) → order (MERGE): a circle.
  defp java do
    classes = [
      class("Order", [
        field(
          "lines",
          "java.util.List",
          [association("OneToMany", cascade: ["ALL"], orphans: true)],
          "java.util.List<Line>"
        ),
        field("customer", "Customer", [association("ManyToOne", [])])
      ]),
      class("Line", [
        field("product", "Product", [association("ManyToOne", cascade: ["PERSIST"])])
      ]),
      class("Product", [field("order", "Order", [association("OneToOne", cascade: ["MERGE"])])]),
      class("Customer", [])
    ]

    types = Map.new(classes, &{&1.key, &1})

    %Java{
      artifact: Element.new("artifact", "app", "app"),
      classes: types,
      types: types,
      methods_of: %{},
      by_id: %{}
    }
  end

  @lifecycles %{
    "Order" => ["Order"],
    "Line" => ["Line"],
    "Product" => ["Product"],
    "Customer" => ["Customer"]
  }

  test "events cascade along the associations that say so, each entity and event once" do
    assert Cascades.reach([{"Order", ~w(persist update)}], java(), @lifecycles) ==
             [{"Line", ~w(persist remove update)}, {"Product", ["persist"]}]

    assert Cascades.reach([{"Order", ["remove"]}], java(), @lifecycles) == [{"Line", ["remove"]}]
    assert Cascades.reach([{"Order", ["load"]}], java(), @lifecycles) == []
    assert Cascades.reach([{"Customer", ["persist"]}], java(), @lifecycles) == []
  end

  test "a circle of cascades comes back to the start only with other events" do
    # Product persists the order through MERGE; the order then persists its lines.
    assert Cascades.reach([{"Product", ["persist"]}], java(), @lifecycles) ==
             [{"Line", ["persist"]}, {"Order", ["persist"]}]
  end

  test "an abstract target cascades to its concrete entities" do
    lifecycles = Map.put(@lifecycles, "Line", ["FreeLine", "PaidLine"])

    assert Cascades.reach([{"Order", ["remove"]}], java(), lifecycles) ==
             [{"FreeLine", ["remove"]}, {"PaidLine", ["remove"]}]
  end

  property "the order of the start does not change what cascades reach" do
    start = [{"Order", ~w(persist update)}, {"Product", ["remove"]}, {"Customer", ["load"]}]
    expected = Cascades.reach(start, java(), @lifecycles)

    # Three starts have six orders: draw from them, not from unique keys,
    # which small sizes cannot always give.
    check all(permuted <- StreamData.member_of(permutations(start))) do
      assert Cascades.reach(permuted, java(), @lifecycles) == expected
    end
  end

  defp permutations([]), do: [[]]
  defp permutations(list), do: for(x <- list, rest <- permutations(list -- [x]), do: [x | rest])
end
