# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CascadesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapSpring.{Cascades, Java}

  defp association(field, target, cascade, orphans? \\ false) do
    association = %{"field" => field, "target" => target, "cascade" => cascade}
    if orphans?, do: Map.put(association, "orphan_removal", true), else: association
  end

  # An entity as the jpa analyzer leaves it.
  defp class(key, associations),
    do: Element.new("unit", "app", key, attributes: %{"jpa" => %{"associations" => associations}})

  # Order → lines (ALL, orphans) → product (PERSIST) → order (MERGE): a circle.
  defp java do
    classes = [
      class("Order", [association("lines", "Line", ["ALL"], true)]),
      class("Line", [association("product", "Product", ["PERSIST"])]),
      class("Product", [association("order", "Order", ["MERGE"])]),
      Element.new("unit", "app", "Customer")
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

  test "changes also write the join and collection tables, also of the entities reached" do
    method = Element.new("function", "app", "OrderRepository#save")
    tables = %{"Order" => ["orders"], "Line" => ["lines"], "Product" => ["products"]}
    collections = %{"Order" => ["order_tags"], "Line" => ["line_notes"]}

    accesses = fn events, attrs ->
      attrs = Map.put(attrs, "lifecycle", [%{"entity" => "Order", "events" => events}])

      {"writes", method, "orders", attrs}
      |> Cascades.accesses(java(), @lifecycles, tables, collections)
      |> Enum.map(fn {"writes", ^method, table, attrs} -> {table, attrs} end)
    end

    assert [
             {"lines", %{"lifecycle" => [%{"entity" => "Line", "events" => ["remove"]}]}},
             {"order_tags", %{}},
             {"line_notes", %{}}
           ] = accesses.(["remove"], %{})

    possible = %{"heuristic" => true, "runs" => "possible"}
    found = accesses.(["persist"], %{"heuristic" => true})
    assert {"order_tags", possible} in found
    # An order may have no lines and no tags.
    assert Enum.all?(found, fn {_table, attrs} -> attrs["runs"] == "possible" end)

    assert accesses.(["load"], %{}) == []

    # A bulk update goes past the life of objects.
    assert Cascades.accesses(
             {"writes", method, "orders", %{}},
             java(),
             @lifecycles,
             tables,
             collections
           ) == []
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
