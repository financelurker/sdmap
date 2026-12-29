# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarityTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Inferencer, Link}

  doctest SdmapSimilarity.Names
  doctest SdmapSimilarity.Types
  doctest SdmapSimilarity.Assignment
  doctest SdmapSimilarity.Matcher

  # A Java class with fields and, for each field, a plain getter.
  defp class(name, fields, opts \\ []) do
    class =
      Element.new("unit", "app", name,
        name: name |> String.split(".") |> List.last(),
        attributes: %{
          "kind" => Keyword.get(opts, :kind, "class"),
          "access" => ["public"],
          "annotations" => Keyword.get(opts, :annotations, []),
          "fields" =>
            for({f, type} <- fields, do: %{"name" => f, "type" => type, "access" => ["private"]})
        }
      )

    getters =
      for {f, type} <- fields do
        getter = "get" <> String.capitalize(f)

        Element.new("function", "app", "#{name}##{getter}()L#{type};",
          parent: class.id,
          attributes: %{"property" => %{"name" => f, "access" => "read"}}
        )
      end

    others =
      for m <- Keyword.get(opts, :methods, []),
          do: Element.new("function", "app", "#{name}##{m}()V", parent: class.id)

    [class | getters ++ others]
  end

  defp table(name, columns) do
    Element.new("dataset", "app", SdmapSpec.Contract.key("sql", "app", name),
      name: name,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute("data", "sql", "app", name),
        "sql" => %{"columns" => for({c, t} <- columns, do: %{"name" => c, "type" => t})}
      }
    )
  end

  defp message(name, fields) do
    Element.new("data_type", "app", "grpc #{name}",
      name: name |> String.split(".") |> List.last(),
      attributes: %{
        "grpc" => %{
          "kind" => "message",
          "name" => name,
          "fields" =>
            for(
              {{f, t}, i} <- Enum.with_index(fields, 1),
              do: %{"name" => f, "type" => t, "number" => i, "label" => "optional"}
            )
        }
      }
    )
  end

  defp elements do
    class("com.shop.Customer", [
      {"id", "java.lang.Long"},
      {"name", "java.lang.String"},
      {"email", "java.lang.String"},
      {"created", "java.time.Instant"}
    ]) ++
      class("com.shop.api.CustomerDto", [
        {"customerId", "java.lang.Long"},
        {"name", "java.lang.String"},
        {"mail", "java.lang.String"},
        {"creationDate", "java.lang.String"}
      ]) ++
      class("com.shop.Product", [
        {"sku", "java.lang.String"},
        {"price", "java.math.BigDecimal"},
        {"stock", "int"}
      ]) ++
      class(
        "com.shop.CustomerService",
        [{"repository", "com.shop.Repo"}, {"mailer", "com.shop.Mailer"}],
        annotations: [%{"type" => "org.springframework.stereotype.Service"}]
      ) ++
      class("com.shop.Worker", [{"name", "java.lang.String"}, {"email", "java.lang.String"}],
        methods: ~w(run stop pause)
      ) ++
      [
        table("shop.customers", [
          {"customer_id", "BIGINT"},
          {"name", "VARCHAR(80)"},
          {"email", "VARCHAR(120)"},
          {"created_at", "TIMESTAMP"}
        ]),
        message("shop.v1.Customer", [
          {"id", "int64"},
          {"name", "string"},
          {"email", "string"},
          {"created", "google.protobuf.Timestamp"}
        ])
      ]
  end

  defp infer(elements, links \\ []) do
    {:ok, result} =
      SdmapSimilarity.infer(%Inferencer.Input{elements: elements, links: links, options: %{}})

    result.inferences
  end

  # Structures by a short label: the class or message name, or the table.
  defp labels(elements) do
    for e <- elements, e.type != "function", into: %{} do
      label =
        case e.type do
          "data_type" -> "proto " <> e.name
          _ -> e.name
        end

      {e.id, label}
    end
  end

  defp pairs(inferences, elements) do
    labels = labels(elements)

    for i <- inferences,
        i.kind == "similar",
        do: {i.elements |> Enum.map(&labels[&1]) |> Enum.sort(), i.value}
  end

  test "finds the same data in a class, a DTO, a table and a message" do
    found = pairs(infer(elements()), elements())
    customers = ["Customer", "proto Customer", "CustomerDto", "shop.customers"]

    for {[a, b], value} <- found do
      assert a in customers and b in customers, "unexpected pair #{a} #{b}"
      assert value in 50..100
    end

    assert length(found) == 6
    assert {["Customer", "proto Customer"], 100} in found
  end

  test "pairs fields one to one and names the signals" do
    elements = elements()
    labels = labels(elements)

    [estimate] =
      for i <- infer(elements),
          Enum.sort(Enum.map(i.elements, &labels[&1])) == ["Customer", "shop.customers"],
          do: i

    assert estimate.kind == "similar"
    assert estimate.method == "schema_matching"
    assert estimate.model == SdmapSimilarity.model()

    pairs =
      for p <- estimate.attributes["fields"],
          into: MapSet.new(),
          do: Enum.sort([p["first"], p["second"]])

    assert MapSet.member?(pairs, ["customer_id", "id"])
    assert MapSet.member?(pairs, ["created", "created_at"])
    assert %{"fields" => f, "name" => n} = estimate.attributes["signals"]
    assert f in 0..100 and n in 0..100
  end

  test "leaves out services, behaviour classes and pairs that facts join" do
    elements = elements()
    labels = labels(elements)
    ids = Map.new(labels, fn {id, label} -> {label, id} end)

    refute Enum.any?(infer(elements), fn i ->
             Enum.any?(i.elements, &(labels[&1] in ["CustomerService", "Worker", "Product"]))
           end)

    proven = [Link.new("copies", ids["Customer"], ids["CustomerDto"])]
    found = pairs(infer(elements, proven), elements)
    refute Enum.any?(found, fn {pair, _} -> pair == ["Customer", "CustomerDto"] end)
  end

  test "groups the structures of one record into a family with its meanings" do
    elements = elements()
    labels = labels(elements)
    ids = Map.new(labels, fn {id, label} -> {label, id} end)

    assert [family] = for(i <- infer(elements), i.kind == "family", do: i)

    assert Enum.sort(Enum.map(family.elements, &labels[&1])) ==
             ["Customer", "CustomerDto", "proto Customer", "shop.customers"]

    similar =
      for i <- infer(elements),
          i.kind == "similar",
          i.elements -- family.elements == [],
          do: i.value

    # The family holds together down to its weakest join.
    assert family.value in 50..100 and family.value <= Enum.max(similar)
    assert family.method == "schema_matching" and family.model == SdmapSimilarity.model()

    [first | _] = meanings = family.attributes["meanings"]
    names = Enum.map(meanings, & &1["name"])
    assert "name" in names and "email" in names
    assert length(first["fields"]) == 4
    name = Enum.find(meanings, &(&1["name"] == "name"))

    assert Enum.map(name["fields"], &labels[&1["element"]]) |> Enum.sort() ==
             ["Customer", "CustomerDto", "proto Customer", "shop.customers"]

    assert name["fields"] == Enum.sort_by(name["fields"], &{&1["element"], &1["field"]})

    # A copies link joins its pair as a fact, with its field pairs.
    proven = [
      Link.new("copies", ids["Customer"], ids["CustomerDto"], %{
        "fields" => [%{"from" => "email", "to" => "mail"}, %{"from" => "name", "to" => "name"}]
      })
    ]

    assert [with_fact] = for(i <- infer(elements, proven), i.kind == "family", do: i)
    assert with_fact.elements == family.elements
    email = Enum.find(with_fact.attributes["meanings"], &(&1["name"] == "email"))
    assert %{"element" => ids["CustomerDto"], "field" => "mail"} in email["fields"]
  end

  test "nodes of a graph database are structures" do
    node =
      Element.new("dataset", "app", SdmapSpec.Contract.key("neo4j", "app", "(:Customer)"),
        name: "(:Customer)",
        attributes: %{
          "graph" => %{
            "kind" => "node",
            "properties" => [
              %{"name" => "tags", "type" => "java.util.List<java.lang.String>"},
              %{"name" => "email", "type" => "java.lang.String"}
            ]
          }
        }
      )

    assert [%{technology: "graph", tokens: ["customer"], fields: [email, tags]}] =
             SdmapSimilarity.Structures.all([node], [])

    assert {email.name, email.kind} == {"email", :text}

    assert {tags.name, tags.kind} ==
             {"tags", SdmapSimilarity.Types.java("java.util.List", MapSet.new())}
  end

  test "rejects options" do
    assert SdmapSimilarity.validate_options(%{}) == :ok
    assert {:error, [{"/threshold", _}]} = SdmapSimilarity.validate_options(%{"threshold" => 1})
  end

  property "the estimates do not depend on the order of the elements" do
    elements = elements()
    expected = infer(elements)

    check all(shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1)) do
      assert infer(shuffled) == expected
    end
  end

  test "estimates are valid in a map" do
    elements = elements()

    map = %{
      "spec_version" => SdmapSpec.version(),
      "name" => "test",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "frozen",
          "snapshot" => String.duplicate("a", 64)
        }
      ],
      "analyzers" => [],
      "elements" => elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1),
      "links" => [],
      "inferencers" => [%{"type" => "similarity", "version" => "0.0.0-dev", "status" => "ran"}],
      "inferences" => elements |> infer() |> Enum.map(&SdmapSdk.Inference.to_json/1)
    }

    assert SdmapSpec.validate(:map, map) == :ok
  end

  test "says what its limits leave out" do
    wide = class("a.Wide", for(i <- 1..101, do: {"field#{i}", "java.lang.String"}))
    many = for i <- 1..30, e <- class("a.C#{i}", [{"alpha", "int"}, {"beta", "int"}]), do: e

    limits = fn elements ->
      {:ok, r} =
        SdmapSimilarity.infer(%Inferencer.Input{elements: elements, links: [], options: %{}})

      for %{code: :limit_exceeded, message: m} <- r.diagnostics, do: m
    end

    assert ["1 structures have more than 100 fields" <> _] = limits.(wide)
    assert limits.(Enum.take(many, 30)) == []
    # A word that most structures have says nothing, so there are others.
    others = for i <- 1..35, e <- class("b.D#{i}", [{"x#{i}", "int"}, {"y#{i}", "int"}]), do: e
    assert ["30 structures are compared" <> _] = limits.(many ++ others)
  end
end
