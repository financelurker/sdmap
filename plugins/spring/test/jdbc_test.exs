# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.JdbcTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract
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

    assert tables
           |> Enum.reject(& &1.attributes["known_from"])
           |> Enum.map(& &1.name)
           |> Enum.sort() ==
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

    assert Enum.sort(uses(context, "Purchases#insert")) == aggregate("writes")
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

  test "a repository of R2DBC and an entity without a table give a warning", context do
    assert [%{code: :unsupported_data_store, message: message}, unresolved, open] =
             context.contribution.diagnostics

    assert open.message =~ "Invoices#ofYear"

    # Without the library, nothing tells that it is one of Spring Data JDBC.
    assert unresolved.code == :unresolved_entity
    assert unresolved.message =~ "CategoryRepository: its entity"
    assert message =~ ~r/VisitRepository: a R2DBC repository/
    assert uses(context, "VisitRepository#findByCity") == []
  end

  # The accesses of the methods of `Invoices`, with the tables by address.
  defp invoices(c, elements) do
    names = Map.new(elements ++ c.elements, &{&1.id, &1})

    for l <- c.links,
        l.type in ["reads", "writes"],
        "Invoices#" <> method <- [short(names[l.from].key)],
        table = names[l.to].attributes["contract"],
        do: {method, l.type, table["address"]}
  end

  defp table(address, source \\ "app", namespace \\ "io.sdmap:jdbc-app") do
    Element.new("dataset", source, Contract.key("sql", namespace, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute("data", "sql", namespace, address),
        "shape" => "table"
      }
    )
  end

  test "tables that only SQL names are tables of their own, and say so", %{contribution: c} do
    assert Enum.sort(invoices(c, jdbc_app_elements())) == [
             {"add", "writes", "invoice"},
             {"archive", "reads", "invoice"},
             {"archive", "writes", "archive.invoice"},
             {"cleanUp", "writes", "archive.invoice"},
             {"find", "reads", "account"},
             {"find", "reads", "crm.customer"},
             {"find", "reads", "invoice"},
             {"recent", "reads", "invoice"},
             {"settle", "reads", "purchase"},
             {"settle", "writes", "invoice"},
             {"years", "reads", "invoice"}
           ]

    unknown = for %{attributes: %{"known_from" => "sql"}} = e <- c.elements, do: e

    assert unknown |> Enum.map(&{&1.name, &1.attributes["sql"]}) |> Enum.sort() == [
             {"account", nil},
             {"invoice", nil},
             {"invoice", %{"schema" => "archive"}}
           ]
  end

  test "a name that several schemas have is left out with a warning" do
    elements = jdbc_app_elements() ++ [table("a.account"), table("b.account")]
    {:ok, c} = Analyzer.analyze(jdbc_app(elements))

    refute Enum.any?(invoices(c, elements), fn {_, _, table} -> table =~ "account" end)

    messages = for %{code: :ambiguous_table} = d <- c.diagnostics, do: d.message
    left_out = "several schemas have a table account; the access is left out"
    assert [save, find] = Enum.sort(messages)
    assert save =~ "Closing$Posting#save(J)V: " <> left_out
    assert find =~ "Invoices#find()Ljava/util/List;: " <> left_out

    # One of them is the table.
    elements = jdbc_app_elements() ++ [table("a.account")]
    {:ok, c} = Analyzer.analyze(jdbc_app(elements))
    assert {"find", "reads", "a.account"} in invoices(c, elements)
  end

  test "the table of an entity in another JAR that the code uses is that table" do
    app = jdbc_app()
    entity = Element.new("unit", "model", "model.Account", name: "Account")
    getter = Element.new("function", "model", "model.Account#getId()J", parent: entity.id)
    account = table("account", "model", "io.sdmap:model")
    find = Enum.find(app.elements, &(short(&1.key) == "Invoices#find"))
    elements = app.elements ++ [entity, getter, account]
    maps = Link.new("maps", entity.id, account.id, %{"fields" => []})
    calls = Link.new("calls", find.id, getter.id)

    links = fn links ->
      {:ok, c} = Analyzer.analyze(%{app | elements: elements, links: app.links ++ links})
      for %{type: "reads", from: from, to: to} <- c.links, from == find.id, do: to
    end

    assert account.id in links.([maps, calls])
    # Without a use of the entity, nothing tells that it is the same table.
    refute account.id in links.([maps])
  end

  test "two modules of one application that name the same table share it" do
    app = jdbc_app()

    boot =
      Element.new("artifact", "boot", "boot",
        attributes: %{"group" => "io.sdmap", "artifact" => "boot"}
      )

    bundled =
      Element.new("library", "boot", "jdbc-app.jar",
        parent: boot.id,
        attributes: %{"group" => "io.sdmap", "artifact" => "jdbc-app"}
      )

    ids = Map.new(app.elements, &{&1.id, SdmapSpec.Id.element_id(&1.type, "copy", &1.key)})

    copies =
      for e <- app.elements, do: %{e | id: ids[e.id], source: "copy", parent: ids[e.parent]}

    links = for l <- app.links, do: %{l | from: ids[l.from] || l.from, to: ids[l.to] || l.to}
    [source] = app.sources

    {:ok, c} =
      Analyzer.analyze(%{
        app
        | elements: [boot, bundled] ++ app.elements ++ copies,
          links: app.links ++ links,
          sources: [source, %{source | id: "copy"}],
          read: fn _id, item -> app.read.(source.id, item) end
      })

    assert [%{source: "boot"} = account] = Enum.filter(c.elements, &(&1.name == "account"))
    assert length(for %{type: "reads", to: to} <- c.links, to == account.id, do: to) == 2
    assert length(c.elements) == length(Enum.uniq_by(c.elements, & &1.id))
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
