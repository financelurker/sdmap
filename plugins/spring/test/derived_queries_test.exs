# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DerivedQueriesTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.DerivedQueries

  doctest DerivedQueries

  test "reads the properties of a derived query's name as Spring Data does" do
    cases = %{
      "findByStatusOrderByCustomerNameAsc" => ["status", "customerName"],
      "findDistinctByLastnameAndFirstnameAllIgnoreCase" => ["lastname", "firstname"],
      "findTop10ByOrderByCreatedAtDescIdAsc" => ["createdAt", "id"],
      "findFirstByStatus" => ["status"],
      "streamAllByActiveTrue" => ["active"],
      "existsByEmailOrPhoneIsNull" => ["email", "phone"],
      "findByOrderDateBetween" => ["orderDate"],
      "findByOrderNumber" => ["orderNumber"],
      "deleteByItems_SkuIn" => ["items_Sku"],
      "countByNameNotLikeAndAgeGreaterThanEqual" => ["name", "age"],
      "findAll" => [],
      "save" => [],
      "byName" => []
    }

    for {name, expected} <- cases, do: assert(DerivedQueries.properties(name) == expected, name)
  end

  # Classes `C1` to `Cn`, each with a field `next` of the next one, and the
  # last with `name`.
  defp chain(n) do
    types =
      for i <- 1..n, into: %{} do
        field =
          if i == n,
            do: %{"name" => "name", "type" => "java.lang.String"},
            else: %{"name" => "next", "type" => "C#{i + 1}"}

        {"C#{i}", Element.new("unit", "s", "C#{i}", attributes: %{"fields" => [field]})}
      end

    java(types)
  end

  defp java(types),
    do: %SdmapSpring.Java{
      artifact: nil,
      classes: types,
      types: types,
      methods_of: %{},
      by_id: %{}
    }

  test "a property leads through any number of associations" do
    path = fn n ->
      DerivedQueries.path(chain(n), "C1", String.duplicate("Next", n - 1) <> "Name")
    end

    assert path.(9) == List.duplicate("next", 8) ++ ["name"]
  end

  test "a name that can be split in many ways is read in a few steps" do
    # Of a class with a field of its own type for one, two and three words.
    fields = for n <- 1..3, do: %{"name" => "a" <> String.duplicate("A", n - 1), "type" => "C"}

    java = java(%{"C" => Element.new("unit", "s", "C", attributes: %{"fields" => fields})})

    name = String.duplicate("A", 60) <> "x"

    assert DerivedQueries.path(java, "C", name) == nil
  end
end
