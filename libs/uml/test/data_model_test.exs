# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.DataModelTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.DataModel

  defp table(name, columns, pk, references) do
    %Element{
      id: "dataset " <> name,
      type: "dataset",
      key: "db/" <> name,
      name: name,
      source: "s",
      attributes: %{
        "contract" => %{"technology" => "sql", "namespace" => "db", "address" => name},
        "sql" => %{
          "columns" => for(c <- columns, do: %{"name" => c, "type" => "varchar"}),
          "primary_key" => pk,
          "references" => references
        }
      }
    }
  end

  defp class(key, kind, fields, annotations \\ []),
    do: %Element{
      id: "class " <> key,
      type: "class",
      key: key,
      name: key |> String.split(".") |> List.last(),
      source: "s",
      attributes: %{
        "kind" => kind,
        "fields" =>
          for({n, t} <- fields, do: %{"name" => n, "type" => t, "access" => ["private"]}),
        "annotations" => for(a <- annotations, do: %{"type" => a})
      }
    }

  defp world do
    elements = [
      table("orders", ["id", "number", "customer_id"], ["id"], ["customers"]),
      table("customers", ["id", "name"], ["id"], []),
      table("unrelated", ["id"], ["id"], []),
      class(
        "a.Order",
        "class",
        [{"id", "long"}, {"number", "java.lang.String"}, {"customer", "a.Customer"}],
        ["jakarta.persistence.Entity"]
      ),
      class("a.Customer", "class", [{"id", "long"}, {"name", "java.lang.String"}], [
        "jakarta.persistence.Entity"
      ]),
      class("a.OrderSummary", "interface", [])
    ]

    links = [
      Link.new("maps", "class a.Order", "dataset orders", %{
        "fields" => [
          %{"field" => "id", "column" => "id"},
          %{"field" => "number", "column" => "number"},
          %{"field" => "customer", "column" => "customer_id"}
        ]
      }),
      Link.new("maps", "class a.Customer", "dataset customers", %{
        "fields" => [
          %{"field" => "id", "column" => "id"},
          %{"field" => "name", "column" => "name"}
        ]
      }),
      Link.new("derives", "class a.OrderSummary", "class a.Order", %{
        "fields" => [%{"field" => "number", "path" => "number"}],
        "heuristic" => true
      })
    ]

    {elements, links}
  end

  # One line for the size, one per box and one per edge, so that a change
  # of a route shows as a change of its line.
  defp canonical(l) do
    head = %{"width" => l.width, "height" => l.height}

    boxes =
      for b <- l.boxes, do: %{"box" => b.id, "x" => b.x, "y" => b.y, "w" => b.w, "h" => b.h}

    edges =
      for e <- l.edges do
        label = e[:label] && [e.label.text, e.label.x, e.label.y]

        %{
          "edge" => [e.from, e.to],
          "kind" => Atom.to_string(e.kind),
          "points" => Enum.map(e.points, &Tuple.to_list/1),
          "label" => label
        }
      end

    Enum.map_join([head | boxes ++ edges], &(SdmapSpec.CanonicalJson.encode!(&1) <> "\n"))
  end

  defp assert_golden(actual, golden) do
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(golden, actual)

    assert actual == File.read!(golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file" do
    {elements, links} = world()

    DataModel.of("dataset orders", DataModel.index(elements, links)).layout
    |> canonical()
    |> assert_golden(Path.expand("golden/data-model.layout.jsonl", __DIR__))
  end

  test "shows the tables a table reaches and the classes that map to them" do
    {elements, links} = world()
    model = DataModel.of("dataset orders", DataModel.index(elements, links))

    ids = model.layout.boxes |> Enum.map(& &1.id) |> Enum.sort()

    assert ids == [
             "class a.Customer",
             "class a.Order",
             "class a.OrderSummary",
             "dataset customers",
             "dataset orders"
           ]

    kinds = model.layout.edges |> Enum.map(& &1.kind) |> Enum.frequencies()
    assert kinds[:derive] == 1
    assert kinds[:maps] == 2

    # The database is left of the application.
    x = Map.new(model.layout.boxes, &{&1.id, &1.x})
    assert x["dataset orders"] < x["class a.Order"]
    assert x["dataset customers"] < x["class a.Order"]
  end

  test "shows a derived property once, typed by the projection's field" do
    {elements, links} = world()

    elements = [
      class("a.OrderView", "record", [{"label", "java.lang.String"}]) | elements
    ]

    expression = "concat(o.number, c.name)"

    links = [
      Link.new("derives", "class a.OrderView", "class a.Order", %{
        "fields" => [
          %{"field" => "label", "path" => "customer.name", "expression" => expression},
          %{"field" => "label", "path" => "number", "expression" => expression}
        ]
      })
      | links
    ]

    model = DataModel.of("dataset orders", DataModel.index(elements, links))
    view = Enum.find(model.nodes, &(&1.id == "class a.OrderView"))

    assert [%{name: "/label", type: "String"}] = view.members
  end

  test "joins each column, the field that maps to it and the properties derived from it" do
    {elements, links} = world()
    label = "concat(o.number, c.name)"

    links =
      Enum.map(links, fn
        %{type: "derives"} = l ->
          %{
            l
            | attributes: %{
                "fields" => [
                  %{"field" => "customerName", "path" => "customer.name"},
                  %{"field" => "label", "path" => "customer.name", "expression" => label},
                  %{"field" => "label", "path" => "number", "expression" => label},
                  %{"field" => "number", "path" => "number"}
                ]
              }
          }

        l ->
          l
      end)

    model = DataModel.of("dataset orders", DataModel.index(elements, links))
    nodes = Map.new(model.nodes, &{&1.id, &1})

    named =
      for chain <- model.chains do
        for {id, i} <- chain, do: {id, Enum.at(nodes[id].members, i).name}
      end

    assert [
             {"class a.Customer", "name"},
             {"class a.OrderSummary", "/customerName"},
             {"class a.OrderSummary", "/label"},
             {"dataset customers", "name"}
           ] =
             Enum.find(named, &({"class a.Customer", "name"} in &1))

    assert [
             {"class a.Order", "number"},
             {"class a.OrderSummary", "/label"},
             {"class a.OrderSummary", "/number"},
             {"dataset orders", "number"}
           ] =
             Enum.find(named, &({"class a.Order", "number"} in &1))

    assert [{"class a.Order", "customer"}, {"dataset orders", "customer_id"}] =
             Enum.find(named, &({"class a.Order", "customer"} in &1))

    assert model.chains == Enum.sort(model.chains)
  end

  # A JOINED hierarchy: a.CardPayment extends a.Payment; its own field is
  # in z_card, the inherited ones in the root's table payment.
  defp joined do
    payment =
      class("a.Payment", "class", [{"id", "long"}, {"status", "java.lang.String"}], [
        "jakarta.persistence.Entity"
      ])

    card =
      class("a.CardPayment", "class", [{"last4", "java.lang.String"}], [
        "jakarta.persistence.Entity"
      ])

    card = %{card | attributes: Map.put(card.attributes, "super", "a.Payment")}

    elements = [
      table("payment", ["id", "status"], ["id"], []),
      table("z_card", ["id", "last4"], ["id"], ["payment"]),
      payment,
      card
    ]

    inherited = fn f -> %{"field" => f, "column" => f, "declared_in" => "a.Payment"} end

    links = [
      Link.new("maps", payment.id, "dataset payment", %{
        "fields" => [
          %{"field" => "id", "column" => "id"},
          %{"field" => "status", "column" => "status"}
        ]
      }),
      Link.new("maps", card.id, "dataset payment", %{
        "fields" => [inherited.("id"), inherited.("status")]
      }),
      Link.new("maps", card.id, "dataset z_card", %{
        "fields" => [inherited.("id"), %{"field" => "last4", "column" => "last4"}]
      })
    ]

    {elements, links}
  end

  test "in a JOINED hierarchy, each class has its own table and lines to all of its tables" do
    {elements, links} = joined()
    index = DataModel.index(elements, links)

    # The subclass's own table holds its own field, not the root's.
    assert index.maps_to["class a.CardPayment"] == "dataset z_card"

    # The subclass's table shows the subclass with its root, and a maps
    # line from each class to each table of it that is shown.
    model = DataModel.of("dataset z_card", index)
    maps = for e <- model.layout.edges, e.kind == :maps, do: {e.from, e.to}

    assert Enum.sort(maps) == [
             {"class a.CardPayment", "dataset payment"},
             {"class a.CardPayment", "dataset z_card"},
             {"class a.Payment", "dataset payment"}
           ]

    # The root's table shows the root, not the subclass.
    model = DataModel.of("dataset payment", index)
    classes = for b <- model.layout.boxes, String.starts_with?(b.id, "class "), do: b.id
    assert classes == ["class a.Payment"]
  end

  test "is nil for anything but a table" do
    {elements, links} = world()
    index = DataModel.index(elements, links)
    assert DataModel.of("class a.Order", index) == nil
    assert DataModel.of("nothing", index) == nil
  end

  test "a table without entities shows only the database" do
    {elements, links} = world()
    model = DataModel.of("dataset unrelated", DataModel.index(elements, links))
    assert Enum.map(model.layout.boxes, & &1.id) == ["dataset unrelated"]
  end

  property "does not depend on the order of elements and links" do
    {elements, links} = world()
    expected = DataModel.of("dataset orders", DataModel.index(elements, links))

    check all(
            es <- constant(elements) |> map(&Enum.shuffle/1),
            ls <- constant(links) |> map(&Enum.shuffle/1),
            max_runs: 25
          ) do
      assert DataModel.of("dataset orders", DataModel.index(es, ls)) == expected
    end
  end
end
