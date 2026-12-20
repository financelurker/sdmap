# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFlyway.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapFlyway.TestHelper

  alias SdmapFlyway.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  doctest SdmapFlyway

  @golden Path.expand("golden/shop-app.jsonl", __DIR__)

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, then diagnostics.
  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp of_type(c, type), do: for(e <- c.elements, e.type == type, into: %{}, do: {e.name, e})

  defp links(c, type) do
    names = Map.new(c.elements, &{&1.id, {&1.type, &1.name}})
    for l <- c.links, l.type == type, do: {names[l.from], names[l.to]}
  end

  test "matches the golden file for the shop app" do
    actual = canonical(analyze(input()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "applies to an artifact that bundles Flyway" do
    assert Analyzer.applies?(input())
    {_bytes, [artifact, library]} = plain_jar([])
    assert Analyzer.applies?(%{elements: [artifact, library]})
    refute Analyzer.applies?(%{elements: [artifact]})

    other = %{library | attributes: %{"group" => "org.example", "path" => "lib/flyway-x.jar"}}
    refute Analyzer.applies?(%{elements: [artifact, other]})
  end

  test "records the tables after the last migration, in version order" do
    tables = of_type(analyze(input()), "dataset")
    assert Map.keys(tables) == ["shop.order_audit", "shop.orders"]

    orders = tables["shop.orders"]

    assert Enum.map(orders.attributes["sql"]["columns"], & &1["name"]) ==
             ~w(id customer_name status)

    assert orders.attributes["sql"]["primary_key"] == ["id"]

    assert orders.attributes["flyway"]["migrations"] == [
             "BOOT-INF/classes/db/migration/V1__create_orders.sql",
             "BOOT-INF/classes/db/migration/V2__order_status.sql",
             "BOOT-INF/classes/db/migration/V10__order_routines.sql"
           ]

    assert orders.attributes["contract"] ==
             SdmapSpec.Contract.attribute("data", "sql", "io.sdmap:shop-app", "shop.orders")

    assert orders.layers == ["database"]
  end

  test "records routines as operations they expose, with the tables they use" do
    c = analyze(input())

    assert Map.keys(of_type(c, "db_routine")) ==
             ~w(shop.archive_orders shop.open_orders shop.place_order)

    place = of_type(c, "operation")["shop.place_order"]
    assert place.attributes["contract"]["concept"] == "call"
    assert place.attributes["sql"] == %{"routine" => "function", "schema" => "shop"}

    assert {{"db_routine", "shop.place_order"}, {"operation", "shop.place_order"}} in links(
             c,
             "exposes"
           )

    assert Enum.sort(links(c, "writes")) == [
             {{"db_routine", "shop.archive_orders"}, {"dataset", "shop.orders"}},
             {{"db_routine", "shop.place_order"}, {"dataset", "shop.order_audit"}},
             {{"db_routine", "shop.place_order"}, {"dataset", "shop.orders"}}
           ]

    assert Enum.sort(links(c, "reads")) == [
             {{"db_routine", "shop.open_orders"}, {"dataset", "shop.order_audit"}},
             {{"db_routine", "shop.open_orders"}, {"dataset", "shop.orders"}}
           ]

    assert c.diagnostics == []
  end

  test "the map is valid against the specification's rules" do
    c = analyze(input())
    elements = shop_elements() ++ c.elements
    ids = MapSet.new(elements, & &1.id)

    for l <- c.links do
      assert MapSet.member?(ids, l.from) and MapSet.member?(ids, l.to)
    end

    for e <- c.elements, e.type in ["dataset", "operation"] do
      contract = e.attributes["contract"]

      assert contract["id"] ==
               SdmapSpec.Contract.id(
                 contract["concept"],
                 "sql",
                 contract["namespace"],
                 contract["address"]
               )
    end
  end

  test "warns about invalid and duplicate versions, and reads other locations" do
    {bytes, elements} =
      plain_jar([
        {"db/migration/V1__a.sql", "CREATE TABLE a (x INT);"},
        {"db/migration/V1.0__b.sql", "CREATE TABLE b (x INT);"},
        {"db/migration/Vx__c.sql", "CREATE TABLE c (x INT);"},
        {"sql/more/V3__d.sql", "CREATE TABLE d (x INT);"},
        {"db/migration/README.md", "not a migration"}
      ])

    c = analyze(input(bytes, elements))
    assert Map.keys(of_type(c, "dataset")) == ~w(a b)
    assert of_type(c, "dataset")["a"].attributes["contract"]["namespace"] == "app"

    assert Enum.map(c.diagnostics, &{&1.code, &1.location["entry"]}) == [
             {:invalid_migration_name, "db/migration/Vx__c.sql"},
             {:duplicate_migration_version, "db/migration/V1__a.sql"}
           ]

    c = analyze(input(bytes, elements, %{"locations" => ["classpath:sql/", "db/migration"]}))
    assert Map.keys(of_type(c, "dataset")) == ~w(a b d)
  end

  test "validates its options" do
    assert Analyzer.validate_options(%{"locations" => ["db/migration"], "max_entries" => 5}) ==
             :ok

    assert {:error, errors} =
             Analyzer.validate_options(%{"locations" => ["../x"], "colour" => 1})

    assert Enum.map(errors, &elem(&1, 0)) == ["/colour", "/locations"]
    assert {:error, _} = Analyzer.validate_options(%{"locations" => []})
    assert {:error, _} = Analyzer.validate_options(%{"locations" => ["filesystem:/x"]})
  end

  test "reports a JAR it cannot read" do
    {_bytes, elements} = plain_jar([])
    c = analyze(input("not a zip", elements))
    assert [%{code: :invalid_jar}] = c.diagnostics
    assert c.elements == []
  end

  property "the result does not depend on the order of the input elements" do
    expected = canonical(analyze(input()))

    check all(
            elements <- StreamData.constant(shop_elements()) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(analyze(input(shop(), elements))) == expected
    end
  end
end
