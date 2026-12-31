# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.QueryTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSql.Query

  doctest SdmapSql.Query

  test "reads a constructor expression with DISTINCT, fetch joins and more roots" do
    select =
      Query.select("""
      SELECT DISTINCT NEW org.x.Dto(o.id, concat(c.first, ' ', c.last), count(i))
      FROM Order o LEFT OUTER JOIN FETCH o.items AS i, Customer c
      WHERE o.status = :status GROUP BY o.id ORDER BY o.id
      """)

    assert select.constructor == "org.x.Dto"

    assert select.items == [
             %{paths: [["o", "id"]], alias: nil, expression: nil},
             %{
               paths: [["c", "first"], ["c", "last"]],
               alias: nil,
               expression: "concat(c.first, ' ', c.last)"
             },
             %{paths: [["i"]], alias: nil, expression: "count(i)"}
           ]

    assert select.from == [%{name: ["Order"], alias: "o"}, %{name: ["Customer"], alias: "c"}]
    assert select.joins == [%{path: ["o", "items"], alias: "i"}]
  end

  test "an entity named Order does not end the FROM clause" do
    assert %{from: [%{name: ["Order"], alias: nil}]} = Query.select("select o from Order")
  end

  test "reads aliases with and without AS, quoted, and after expressions" do
    select =
      Query.select(
        ~s[SELECT t.first_name "firstName", t.last_name last, CASE WHEN t.a > 1 THEN 1 ELSE 0 END flag, count(*) AS n FROM people t]
      )

    assert Enum.map(select.items, & &1.alias) == ["firstName", "last", "flag", "n"]

    assert Enum.map(select.items, & &1.paths) == [
             [["t", "first_name"]],
             [["t", "last_name"]],
             [["t", "a"]],
             []
           ]

    assert Enum.at(select.items, 2).expression == "CASE WHEN t.a > 1 THEN 1 ELSE 0 END"
  end

  test "reads the outermost SELECT, not a sub-query's" do
    select = Query.select("SELECT x.a AS a FROM (SELECT b AS a FROM y) x JOIN z ON z.id = x.id")

    assert [%{paths: [["x", "a"]], alias: "a"}] = select.items
    assert select.from == []
    assert select.joins == [%{path: ["z"], alias: nil}]
  end

  test "parameters are no paths" do
    assert [%{paths: [["o", "a"]]}] =
             Query.select("select coalesce(o.a, :fallback) from Order o").items
  end

  test "statements without SELECT give nil" do
    assert Query.select("update Order o set o.status = 'x'") == nil
    assert Query.select("delete from Order") == nil
    assert Query.select("") == nil
  end

  test "sources of every select, sub-queries included" do
    assert Query.sources(
             "delete from Order o where o.id in (select i.order from Item i join fetch i.tags)"
           ) ==
             [
               %{from: [%{name: ["Order"], alias: "o"}], joins: []},
               %{
                 from: [%{name: ["Item"], alias: "i"}],
                 joins: [%{path: ["i", "tags"], alias: nil}]
               }
             ]

    assert [%{from: [%{name: ["Post"], alias: "p"}]}, %{from: [%{name: ["p", "comments"]}]}] =
             Query.sources("select p, (select count(c) from p.comments c) from Post p")

    assert Query.sources("") == []
  end

  test "paths that a statement uses outside its FROM clauses" do
    paths = fn text -> Query.paths(text) end

    assert paths.("select distinct o.a, o.b as x, o.c + 1, count(o.d), 'o.e' from Order o") ==
             [{["o", "a"], true}, {["o", "b"], true}, {["o", "c"], false}, {["o", "d"], false}]

    assert paths.("from Order o left join fetch o.items i where i.a = :p.q and o.b is null") ==
             [{["i", "a"], false}, {["o", "b"], false}]

    assert paths.(
             "select o from Order o where exists (select i.a from o.items i where i.b = o.c)"
           ) ==
             [{["i", "a"], true}, {["i", "b"], false}, {["o", "c"], false}]

    assert paths.("select extract(year from o.a) from Order o group by o.b having o.c > 1") ==
             [{["o", "a"], false}, {["o", "b"], false}, {["o", "c"], false}]

    assert paths.("update Order o set o.a = 1 where o.b.c = 2") ==
             [{["o", "a"], false}, {["o", "b", "c"], false}]

    assert paths.("delete from Order where customer.name = 2") == [{["customer", "name"], false}]
    assert paths.("select o.a from Order o union select p.b from Part p") |> length() == 2
  end

  property "never raises on arbitrary input" do
    check all(bin <- one_of([binary(), string(:printable)])) do
      for text <- [bin, "SELECT " <> bin, "select new x(" <> bin, "SELECT a FROM " <> bin] do
        assert Query.select(text) == nil or is_map(Query.select(text))
        assert is_list(Query.sources(text))
        assert is_list(Query.paths(text))
      end
    end
  end
end
