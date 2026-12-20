# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.NamingTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJpa.Naming

  doctest SdmapJpa.Naming

  test "knows Hibernate's and Spring Boot's strategies by class name" do
    assert Naming.from_class(
             "org.hibernate.boot.model.naming.CamelCaseToUnderscoresNamingStrategy"
           ) ==
             {:ok, :snake}

    assert Naming.from_class(
             " org.hibernate.boot.model.naming.PhysicalNamingStrategyStandardImpl"
           ) ==
             {:ok, :standard}

    assert Naming.from_class("com.example.MyStrategy") == :error
  end

  test "snake case follows Hibernate's rule" do
    for {name, expected} <- [
          {"PurchaseOrder", "purchase_order"},
          {"accountId", "account_id"},
          {"order.item", "order_item"},
          {"ABC", "abc"},
          {"aB", "ab"},
          {"lastOrder_id", "last_order_id"},
          {"x2Y", "x2y"}
        ] do
      assert Naming.apply(:snake, name) == expected
    end
  end

  property "snake case is lower case and standard keeps the name" do
    check all(name <- StreamData.string(:alphanumeric, min_length: 1)) do
      assert Naming.apply(:snake, name) == String.downcase(Naming.apply(:snake, name))
      assert Naming.apply(:standard, name) == name
    end
  end
end
