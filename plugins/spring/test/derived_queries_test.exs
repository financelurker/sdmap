# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DerivedQueriesTest do
  use ExUnit.Case, async: true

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
end
