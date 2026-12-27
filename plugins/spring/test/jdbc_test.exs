# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.JdbcTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Java, JdbcModel}

  doctest JdbcModel

  @package "io.sdmap.purchases."
  @parts [
    {"discount", "discounts"},
    {"line_note", "lines.notes"},
    {"order_line", "lines"},
    {"payment", "payment"}
  ]

  setup_all do
    {:ok, contribution} = Analyzer.analyze(jdbc_app())
    %{contribution: contribution}
  end

  # The links of a method or class to tables, by name; the lines of the
  # calls are a test of their own.
  defp uses(context, from),
    do:
      for(
        {type, to, attributes} <- lined(context, from),
        do: {type, to, Map.drop(attributes, ["lines", "nodes"])}
      )

  defp lined(%{contribution: c}, from) do
    names = Map.new(jdbc_app_elements() ++ c.elements, &{&1.id, &1})

    for l <- c.links,
        l.type in ["maps", "reads", "writes"],
        short(names[l.from].key) == from,
        do: {l.type, names[l.to].name, l.attributes}
  end

  defp short(key), do: key |> String.split("(") |> hd() |> String.replace(@package, "")

  defp aggregate(type, attrs \\ %{}) do
    parts =
      for {table, path} <- @parts,
          via = [%{"entity" => @package <> "Order", "path" => path}],
          do: {type, table, Map.put(attrs, "via", via)}

    parts ++ [{type, "purchase", attrs}]
  end

  defp fields(pairs),
    do: for({field, column} <- pairs, do: %{"field" => field, "column" => column})

  test "tables that no schema creates come from the classes", context do
    tables = for %{type: "dataset"} = e <- context.contribution.elements, do: e
    assert Enum.frequencies_by(tables, & &1.name)["customer"] == 1

    assert Enum.sort(Enum.map(tables, & &1.name)) ==
             ~w(customer discount line_note order_line payment purchase)

    assert %{"contract" => %{"namespace" => "io.sdmap:jdbc-app"}, "sql" => sql} =
             Enum.find(tables, &(&1.name == "order_line")).attributes

    assert sql["primary_key"] == ["id"]
    assert Enum.map(sql["columns"], & &1["name"]) == ~w(id product purchase_no position)
  end

  test "classes map to their own table, and owners to the tables of their parts", context do
    own =
      fields(%{
        "address.street" => "ship_street",
        "address.zipCode" => "ship_zip_code",
        "customer" => "customer",
        "id" => "id",
        "number" => "order_no",
        "status" => "status",
        "total" => "total"
      })

    inherited = %{
      "field" => "createdBy",
      "column" => "created_by",
      "declared_in" => @package <> "Audited"
    }

    parts = fn pairs -> %{"collection" => true, "fields" => fields(pairs)} end

    assert Enum.sort(uses(context, "Order")) == [
             {"maps", "discount",
              parts.([{"discounts", "purchase"}, {"discounts", "purchase_key"}])},
             {"maps", "order_line", parts.([{"lines", "position"}, {"lines", "purchase_no"}])},
             {"maps", "payment", parts.([{"payment", "purchase"}])},
             {"maps", "purchase", %{"fields" => Enum.sort_by([inherited | own], & &1["field"])}}
           ]

    assert Enum.sort(uses(context, "OrderLine")) == [
             {"maps", "line_note", parts.([{"notes", "order_line"}])},
             {"maps", "order_line", %{"fields" => fields([{"id", "id"}, {"product", "product"}])}}
           ]

    assert uses(context, "Address") == []
    assert uses(context, "Money") == []
  end

  test "loading, saving and deleting go for the whole aggregate", context do
    assert Enum.sort(uses(context, "OrderRepository#findByNumber")) == aggregate("reads")
    assert Enum.sort(uses(context, "OrderRepository#save")) == aggregate("writes")
    assert Enum.sort(uses(context, "OrderRepository#deleteById")) == aggregate("writes")
  end

  test "counts and projections read the root only", context do
    root = [{"reads", "purchase", %{}}]
    assert uses(context, "OrderRepository#existsByNumber") == root
    assert uses(context, "OrderRepository#findNumbersByStatus") == root
  end

  test "a query uses the tables it names, and loads the collections of what it returns",
       context do
    assert Enum.sort(uses(context, "OrderRepository#above")) ==
             Enum.reject(aggregate("reads"), &(elem(&1, 1) == "payment"))

    assert Enum.sort(uses(context, "OrderRepository#numbers")) ==
             [{"reads", "customer", %{}}, {"reads", "purchase", %{}}]

    assert uses(context, "OrderRepository#rename") == [{"writes", "order_line", %{}}]
  end

  test "JdbcAggregateTemplate goes by the class or the object it is given", context do
    assert Enum.sort(uses(context, "Purchases#load")) == aggregate("reads")
    assert Enum.sort(uses(context, "Purchases#clear")) == aggregate("writes")
    assert Enum.sort(uses(context, "Purchases#create")) == aggregate("writes")
    # `open` gives a new one to `put`, which takes any object.
    assert Enum.sort(uses(context, "Purchases#open")) == aggregate("writes")
    assert uses(context, "Purchases#put") == []

    # So does a class that a caller names.
    assert Enum.sort(uses(context, "Purchases#loadTyped")) == aggregate("reads")
    assert uses(context, "Purchases#typed") == []
    assert uses(context, "Purchases#customers") == [{"reads", "customer", %{}}]

    assert Enum.sort(uses(context, "Purchases#insert")) ==
             aggregate("writes", %{"heuristic" => true})
  end

  test "what the code does through the template has the line of the call", context do
    for from <- ~w(Purchases#load Purchases#clear Purchases#insert),
        {_type, _to, attributes} <- lined(context, from) do
      assert %{"lines" => [line], "nodes" => [_ | _]} = attributes
      assert is_integer(line) and line > 0
    end

    # A repository's method has none.
    for {_type, _to, attributes} <- lined(context, "OrderRepository#findByNumber"),
        do: refute(Map.has_key?(attributes, "lines"))
  end

  test "only a repository of R2DBC gives a warning", context do
    assert [%{code: :unsupported_data_store, message: message}] = context.contribution.diagnostics
    assert message =~ ~r/VisitRepository: a R2DBC repository/
    assert uses(context, "VisitRepository#findByCity") == []
  end

  test "an entity without annotations needs the library; one that contains itself ends" do
    library =
      Element.new("library", "app", "BOOT-INF/lib/spring-data-jdbc-4.jar",
        attributes: %{"artifact" => "spring-data-jdbc"}
      )

    {:ok, without} = Analyzer.analyze(jdbc_app())
    {:ok, with_library} = Analyzer.analyze(jdbc_app(jdbc_app_elements() ++ [library]))
    find = "CategoryRepository#findByIdGreaterThan"

    assert uses(%{contribution: without}, find) == []

    assert uses(%{contribution: with_library}, find) == [
             {"reads", "category",
              %{
                "named" => true,
                "via" => [%{"entity" => @package <> "Category", "path" => "children"}]
              }}
           ]
  end

  test "a class that many paths lead to is looked into once" do
    types =
      for i <- 0..40, into: %{} do
        parts =
          for name <- ["a", "b"], i < 40 do
            %{"name" => name, "type" => "C#{i + 1}", "access" => [], "annotations" => []}
          end

        attributes = %{"kind" => "class", "super" => "java.lang.Object", "fields" => parts}
        {"C#{i}", Element.new("unit", "app", "C#{i}", attributes: attributes)}
      end

    artifact = Element.new("artifact", "app", "app")
    java = %Java{artifact: artifact, classes: types, types: types, methods_of: %{}, by_id: %{}}
    aggregate = JdbcModel.aggregate(JdbcModel.read(java), "C0")

    assert length(aggregate) == 80

    assert Enum.take(aggregate, 4) == [
             {"C1", ["a"]},
             {"C1", ["b"]},
             {"C2", ["a", "a"]},
             {"C2", ["a", "b"]}
           ]
  end

  property "the order of the elements does not matter", context do
    elements = jdbc_app_elements()

    check all(
            order <- StreamData.list_of(StreamData.integer(), length: length(elements)),
            max_runs: 5
          ) do
      shuffled = order |> Enum.zip(elements) |> Enum.sort() |> Enum.map(&elem(&1, 1))
      assert Analyzer.analyze(jdbc_app(shuffled)) == {:ok, context.contribution}
    end
  end
end
