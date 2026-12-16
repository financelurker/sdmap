# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJpa.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmJpa.TestHelper

  alias SdmJpa.Analyzer
  alias SdmSdk.{Element, Link}
  alias SdmSpec.CanonicalJson

  doctest SdmJpa

  @golden Path.expand("golden/shop-app.jsonl", __DIR__)

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, then enrichments by
  # element, then diagnostics.
  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    enrichments =
      for e <- Enum.sort_by(c.enrichments, & &1.element),
          do: %{"enrich" => e.element, "layers" => e.layers, "attributes" => e.attributes}

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(
      elements ++ links ++ enrichments ++ diagnostics,
      &(CanonicalJson.encode!(&1) <> "\n")
    )
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  defp with_flyway, do: input(shop(), shop_elements() ++ flyway_elements())

  defp maps(c, elements) do
    names = Map.new(elements ++ c.elements, &{&1.id, &1.name})
    c.links |> Enum.filter(&(&1.type == "maps")) |> Enum.map(&{names[&1.from], names[&1.to]})
  end

  test "matches the golden file for the shop app with the flyway tables" do
    actual = canonical(analyze(with_flyway()))
    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "names the column of each mapped field on the maps link" do
    input = with_flyway()
    c = analyze(input)
    names = Map.new(input.elements, &{&1.id, &1.name})
    link = Enum.find(c.links, &(&1.type == "maps" and names[&1.from] == "PurchaseOrder"))

    # `customer` has `@Column(name = "customer_name")`.
    assert link.attributes["fields"] == [
             %{"field" => "customer", "column" => "customer_name"},
             %{"field" => "id", "column" => "id"},
             %{"field" => "status", "column" => "status"}
           ]
  end

  test "applies to an artifact with an entity" do
    assert Analyzer.applies?(input())
    refute Analyzer.applies?(%{elements: Enum.reject(shop_elements(), &(&1.type == "class"))})
  end

  test "maps entities to the tables that flyway found, and creates the others" do
    input = with_flyway()
    c = analyze(input)

    assert Enum.sort(maps(c, input.elements)) == [
             {"CustomerAccount", "customer"},
             {"OrderAudit", "shop.order_audit"},
             {"PurchaseOrder", "shop.orders"}
           ]

    assert [customer] = c.elements
    assert customer.type == "dataset"
    assert customer.attributes["jpa"] == %{"entities" => ["org.sdm.shop.order.CustomerAccount"]}

    assert customer.attributes["sql"] == %{
             "columns" => [
               %{"name" => "account_id", "type" => "java.lang.Long"},
               %{"name" => "display_name", "type" => "java.lang.String"},
               %{"name" => "last_order_id", "type" => "org.sdm.shop.order.PurchaseOrder"}
             ],
             "primary_key" => ["account_id"],
             "references" => ["shop.orders"]
           }

    assert customer.attributes["contract"] ==
             SdmSpec.Contract.attribute("data", "sql", "org.sdm:shop-app", "customer")

    assert c.diagnostics == []
  end

  test "creates every table without flyway, with mapped columns only" do
    c = analyze(input())
    tables = Map.new(c.elements, &{&1.name, &1})
    assert Map.keys(tables) == ["customer", "shop.order_audit", "shop.orders"]

    assert Enum.map(tables["shop.orders"].attributes["sql"]["columns"], & &1["name"]) ==
             ~w(id customer_name status)

    assert Enum.map(tables["shop.order_audit"].attributes["sql"]["columns"], & &1["name"]) ==
             ~w(id note order_id)

    assert tables["shop.order_audit"].attributes["sql"]["references"] == ["shop.orders"]
  end

  test "marks entity classes through enrichments" do
    c = analyze(input())

    assert %{
             layers: ["jpa"],
             attributes: %{"jpa" => %{"entity" => "Customer", "table" => "customer"}}
           } =
             Enum.find(c.enrichments, fn e ->
               e.element ==
                 Enum.find(shop_elements(), &(&1.key == "org.sdm.shop.order.CustomerAccount")).id
             end)
  end

  test "the naming strategy comes from the app, then the option, then the platform" do
    standard = %{"naming" => "standard"}
    # The shop app configures snake case, which wins over the option.
    names = fn c -> c.elements |> Enum.map(& &1.name) |> Enum.sort() end

    assert names.(analyze(input(shop(), shop_elements(), standard))) ==
             ["customer", "shop.order_audit", "shop.orders"]

    # Without configuration files, the option decides, then Spring Boot.
    {:ok, {_, bare}} = :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/x.txt", "x"}], [:memory])

    assert names.(analyze(input(bare, shop_elements(), standard))) ==
             ["Customer", "shop.OrderAudit", "shop.orders"]

    assert names.(analyze(input(bare, shop_elements()))) ==
             ["customer", "shop.order_audit", "shop.orders"]
  end

  test "reports a naming strategy it does not know" do
    yml = "spring.jpa.hibernate.naming.physical-strategy=com.example.Custom\n"

    {:ok, {_, jar}} =
      :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/application.properties", yml}], [:memory])

    c = analyze(input(jar, shop_elements(), %{"naming" => "standard"}))
    assert [%{code: :unknown_naming_strategy} = d] = c.diagnostics
    assert d.location["entry"] == "BOOT-INF/classes/application.properties"
    assert "Customer" in Enum.map(c.elements, & &1.name)
  end

  test "validates its options" do
    assert Analyzer.validate_options(%{"naming" => "snake"}) == :ok
    assert {:error, [{"/naming", _}]} = Analyzer.validate_options(%{"naming" => "camel"})
    assert {:error, [{"/x", _}]} = Analyzer.validate_options(%{"x" => 1})
  end

  property "the result does not depend on the order of the input elements" do
    expected = canonical(analyze(with_flyway()))
    elements = shop_elements() ++ flyway_elements()

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(analyze(input(shop(), shuffled))) == expected
    end
  end
end
