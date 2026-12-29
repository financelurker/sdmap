# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.TablesTest do
  use ExUnit.Case, async: true
  doctest SdmapSql.Tables

  alias SdmapSdk.{Element, Link}
  alias SdmapSql.Tables

  @home %Element{id: "app", type: "artifact", source: "app", key: "app", name: "app"}

  test "a name stands for the table at its address, or the only one that ends with it" do
    names = Tables.by_name(%{"shop.orders" => "a", "shop.item" => "b", "old.item" => "c"})

    assert Tables.table(names, ["Orders"]) == "a"
    assert Tables.table(names, ["old", "item"]) == "c"
    assert Tables.table(names, ["item"]) == nil
    assert Tables.table(names, ["other"]) == nil
  end

  test "the table that SQL names is known, not clear, new, or of an incomplete name" do
    own = Tables.by_name(%{"shop.item" => "b", "old.item" => "c"})
    names = [own, Tables.by_name(%{"orders" => "a", "item" => "d"})]
    uses = SdmapSql.uses("select * from orders, item, audit, log_{}")

    assert Enum.map(uses.reads, &Tables.named(names, &1)) ==
             ["a", {:several, "item"}, {:new, "audit"}, {:partial, "log_{}"}]
  end

  test "a name that goes on is the table that has the name so far, if there is one" do
    assert Tables.named([Tables.by_name(%{"orders" => "a"})], ["orders{}"]) == "a"
  end

  test "a partial name stands for the tables that match it, unless these are too many" do
    names = [
      Tables.by_name(%{"int_lock" => "a", "shop.lock" => "b", "x.item" => "c", "y.item" => "d"}),
      %{"other" => "e", "int_lock" => "f"}
    ]

    assert Tables.matching(names, ~w({}lock shop.{}k i{}l{} oth{} {}em)) == %{
             # Also the one without a prefix.
             "{}lock" => ["a", "b"],
             "shop.{}k" => ["b"],
             "i{}l{}" => ["a"],
             "oth{}" => ["e"],
             # Several schemas have it.
             "{}em" => []
           }

    many = Map.new(1..21, &{"t#{&1}", "#{&1}"})

    assert Tables.matching([many], ["t{}", "t1{}"]) |> Map.new(fn {k, v} -> {k, length(v)} end) ==
             %{"t{}" => 0, "t1{}" => 11}
  end

  test "a table that only SQL names belongs to the application, with its schema" do
    table = Tables.unknown(@home, "g:app", "log.audit")

    assert %{type: "dataset", name: "audit", parent: "app"} = table
    assert %{"known_from" => "sql", "sql" => %{"schema" => "log"}} = table.attributes
    assert Tables.contracts([table, @home], "dataset", "g:app") == %{"log.audit" => table.id}
    assert Tables.contracts([table], "dataset", "other") == %{}
  end

  test "the tables of another module count if its entities are used" do
    table = Tables.unknown(%{@home | source: "model"}, "model", "orders")
    method = Element.new("function", "model", "Order#total()", parent: "Order")
    maps = Link.new("maps", "Order", table.id, %{})
    call = Link.new("calls", "caller", method.id, %{})
    find = &Tables.of_used_entities([table, method], &1, %{"caller" => nil}, &2)

    assert find.([maps, call], []) == %{"orders" => table.id}
    assert find.([maps], []) == %{}
    assert find.([maps], ["model"]) == %{"orders" => table.id}
  end
end
