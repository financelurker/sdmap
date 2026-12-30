# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ProjectionsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapSpring.{Java, Projections}

  @query "org.springframework.data.jpa.repository.Query"
  @value "org.springframework.beans.factory.annotation.Value"

  defp artifact,
    do: %Element{id: "artifact a", type: "artifact", key: "a", name: "a", source: "s"}

  defp class(key, kind, fields, attributes \\ %{}),
    do: %Element{
      id: "class " <> key,
      type: "unit",
      key: key,
      name: key,
      source: "s",
      parent: "artifact a",
      attributes:
        Map.merge(
          %{"kind" => kind, "fields" => for({n, t} <- fields, do: %{"name" => n, "type" => t})},
          attributes
        )
    }

  defp method(class, sig, attributes \\ %{}),
    do: %Element{
      id: "method " <> class <> "#" <> sig,
      type: "function",
      key: class <> "#" <> sig,
      name: sig |> String.split("(") |> hd(),
      source: "s",
      parent: "class " <> class,
      attributes: attributes
    }

  defp query(text, native? \\ false) do
    values = %{"value" => text}
    values = if native?, do: Map.put(values, "nativeQuery", true), else: values
    %{"annotations" => [%{"type" => @query, "values" => values}]}
  end

  # An order with a customer, its base class with the id, a summary
  # interface, a DTO class and a record, and a repository method that
  # returns `returns`, with more attributes.
  defp world(returns, attributes \\ %{}, extra \\ []) do
    elements =
      [
        artifact(),
        class("a.Base", "class", [{"id", "java.lang.Long"}]),
        class("a.Order", "class", [{"number", "java.lang.String"}, {"customer", "a.Customer"}], %{
          "super" => "a.Base"
        }),
        class("a.Customer", "class", [{"name", "java.lang.String"}]),
        class("a.OrderSummary", "interface", []),
        class("a.OrderDto", "class", [
          {"number", "java.lang.String"},
          {"customerName", "java.lang.String"}
        ]),
        class("a.OrderView", "record", [{"id", "java.lang.Long"}, {"number", "java.lang.String"}]),
        class("a.OrderRepository", "interface", []),
        method("a.OrderSummary", "getNumber()Ljava/lang/String;"),
        method("a.OrderSummary", "getCustomerName()Ljava/lang/String;"),
        method("a.OrderSummary", "getUnknown()Ljava/lang/String;"),
        method("a.OrderSummary", "getId()Ljava/lang/Long;"),
        method("a.OrderDto", "<init>(Ljava/lang/String;Ljava/lang/String;)V", %{
          "parameters" => ["java.lang.String", "java.lang.String"],
          "parameter_names" => ["number", "customerName"]
        }),
        method("a.OrderView", "<init>(Ljava/lang/Long;Ljava/lang/String;)V", %{
          "parameters" => ["java.lang.Long", "java.lang.String"]
        }),
        method(
          "a.OrderRepository",
          "findByStatus()Ljava/util/List;",
          Map.merge(%{"returns" => "java.util.List", "generic_returns" => returns}, attributes)
        )
      ] ++ extra

    java = Java.of(Java.base(elements), artifact())

    ctx = %{
      java: java,
      entities: %{"Order" => "a.Order", "a.Order" => "a.Order", "Customer" => "a.Customer"},
      columns: %{"a.Order" => %{"order_number" => "number", "id" => "id"}}
    }

    [method] = Java.methods(java, java.classes["a.OrderRepository"])
    {ctx, [{:repository, "a.Order", method}]}
  end

  defp fields(link), do: link.attributes["fields"]

  describe "repository methods without a query" do
    test "link an interface projection to its entity, by name" do
      {ctx, sources} = world("java.util.List<a.OrderSummary>")

      assert [link] = Projections.links(ctx, sources)
      assert link.type == "derives"
      assert link.from == "class a.OrderSummary"
      assert link.to == "class a.Order"

      assert link.attributes == %{
               "fields" => [
                 %{"field" => "customerName", "path" => "customer.name"},
                 %{"field" => "id", "path" => "id"},
                 %{"field" => "number", "path" => "number"}
               ],
               "heuristic" => true
             }
    end

    test "a getter that returns a projection of an association derives it from that entity" do
      extra = [
        class("a.OrderCard", "interface", []),
        class("a.CustomerCard", "interface", []),
        method("a.OrderCard", "getNumber()Ljava/lang/String;"),
        method("a.OrderCard", "getCustomer()La/CustomerCard;", %{"returns" => "a.CustomerCard"}),
        method("a.CustomerCard", "getName()Ljava/lang/String;")
      ]

      {ctx, sources} = world("java.util.List<a.OrderCard>", %{}, extra)
      links = Projections.links(ctx, sources) |> Map.new(&{{&1.from, &1.to}, fields(&1)})

      assert links[{"class a.OrderCard", "class a.Order"}] == [
               %{"field" => "customer", "path" => "customer"},
               %{"field" => "number", "path" => "number"}
             ]

      assert links[{"class a.CustomerCard", "class a.Customer"}] == [
               %{"field" => "name", "path" => "name"}
             ]
    end

    test "unwrap nested containers" do
      {ctx, sources} =
        world("org.springframework.data.domain.Page<java.util.Optional<a.OrderSummary>>")

      assert [%{from: "class a.OrderSummary"}] = Projections.links(ctx, sources)
    end

    test "ignore the entity itself, other entities, unknown types and maps" do
      for returns <- [
            "java.util.List<a.Order>",
            "java.util.List<a.Customer>",
            "java.util.List<b.Elsewhere>",
            "java.util.Map<java.lang.String,a.OrderSummary>"
          ] do
        {ctx, sources} = world(returns)
        assert Projections.links(ctx, sources) == [], returns
      end
    end

    test "link a DTO class by the parameter names of its constructor" do
      {ctx, sources} = world("java.util.List<a.OrderDto>")

      assert [link] = Projections.links(ctx, sources)
      assert link.from == "class a.OrderDto"

      assert fields(link) == [
               %{"field" => "customerName", "path" => "customer.name"},
               %{"field" => "number", "path" => "number"}
             ]

      assert link.attributes["heuristic"] == true
    end

    test "link a record by its components where the class file has no parameter names" do
      {ctx, sources} = world("java.util.List<a.OrderView>")

      assert [link] = Projections.links(ctx, sources)

      assert fields(link) == [
               %{"field" => "id", "path" => "id"},
               %{"field" => "number", "path" => "number"}
             ]
    end

    test "skip a DTO with several constructors and none marked" do
      second =
        method("a.OrderDto", "<init>(Ljava/lang/String;)V", %{
          "parameters" => ["java.lang.String"],
          "parameter_names" => ["number"]
        })

      {ctx, sources} = world("java.util.List<a.OrderDto>", %{}, [second])
      assert Projections.links(ctx, sources) == []
    end

    test "read the paths of an open projection's SpEL expression" do
      spel = fn text ->
        %{"annotations" => [%{"type" => @value, "values" => %{"value" => text}}]}
      end

      extra = [
        method(
          "a.OrderSummary",
          "getLabel()Ljava/lang/String;",
          spel.("\#{target.number + ' ' + target.customer.name}")
        ),
        method(
          "a.OrderSummary",
          "getBuyer()Ljava/lang/String;",
          spel.("\#{target.customer.name}")
        ),
        method("a.OrderSummary", "getCode()Ljava/lang/String;", spel.("\#{target.getNumber()}")),
        method("a.OrderSummary", "getPrice()Ljava/lang/String;", spel.("\#{@prices.of(target)}"))
      ]

      {ctx, sources} = world("java.util.List<a.OrderSummary>", %{}, extra)
      assert [link] = Projections.links(ctx, sources)
      label = "\#{target.number + ' ' + target.customer.name}"
      code = "\#{target.getNumber()}"

      assert %{"field" => "buyer", "path" => "customer.name"} in fields(link)
      assert %{"field" => "code", "path" => "number", "expression" => code} in fields(link)

      assert %{"field" => "label", "path" => "customer.name", "expression" => label} in fields(
               link
             )

      assert %{"field" => "label", "path" => "number", "expression" => label} in fields(link)
      refute Enum.any?(fields(link), &(&1["field"] == "price"))
    end
  end

  # The entries of a getter `getX` of the summary with this `@Value`.
  defp open(text) do
    getter =
      method("a.OrderSummary", "getX()Ljava/lang/String;", %{
        "annotations" => [%{"type" => @value, "values" => %{"value" => text}}]
      })

    {ctx, sources} = world("java.util.List<a.OrderSummary>", %{}, [getter])
    [link] = Projections.links(ctx, sources)
    for %{"field" => "x"} = f <- fields(link), do: {f["path"], f["expression"]}
  end

  describe "open projections" do
    test "follow safe navigation and getters to the last field" do
      assert open("\#{target.customer?.name}") == [{"customer.name", nil}]
      assert open("\#{ target.customer.name }") == [{"customer.name", nil}]

      getters = "\#{target.getCustomer().getName()}"
      assert open(getters) == [{"customer.name", getters}]
    end

    test "end at a call on the value" do
      series = "\#{target.number.substring(0, 3)}"
      assert open(series) == [{"number", series}]

      size = "\#{target.customer.getFullName()}"
      assert open(size) == [{"customer", size}]
    end

    test "read expressions within text, and no text as an expression" do
      title = "Order \#{target.number} of \#{target.customer.name}"
      assert open(title) == [{"customer.name", title}, {"number", title}]

      hint = "\#{'see target.number: ' + target.id}"
      assert open(hint) == [{"id", hint}]
    end

    test "read the arguments of calls" do
      price = "\#{@prices.of(target.number, target.customer.name.concat(target.id))}"
      assert open(price) == [{"customer.name", price}, {"id", price}, {"number", price}]
    end

    test "leave out what is not read from the entity or does not parse" do
      for text <- [
            "\#{args[0]}",
            "\#{target}",
            "\#{target.unknown}",
            "\#{@numbers.all.?[target.number == '1']}",
            "\#{target.number +}",
            "\#{target.number",
            "none"
          ],
          do: assert(open(text) == [], text)
    end
  end

  describe "repository methods with a query" do
    test "link a JPQL constructor expression by position, through join aliases" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderDto>",
          query("select new a.OrderDto(o.number, c.name) from Order o join o.customer c")
        )

      assert [link] = Projections.links(ctx, sources)
      assert link.from == "class a.OrderDto"
      assert link.to == "class a.Order"
      refute Map.has_key?(link.attributes, "heuristic")

      assert fields(link) == [
               %{"field" => "customerName", "path" => "customer.name"},
               %{"field" => "number", "path" => "number"}
             ]
    end

    test "record the expression of a computed argument for each path it reads" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderDto>",
          query("select new a.OrderDto(o.number, concat(o.customer.name, '!')) from Order o")
        )

      assert [link] = Projections.links(ctx, sources)

      assert %{
               "field" => "customerName",
               "path" => "customer.name",
               "expression" => "concat(o.customer.name, '!')"
             } in fields(link)
    end

    test "link the entities of several roots each with their arguments" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderDto>",
          query("select new OrderDto(o.number, c.name) from Order o, Customer c")
        )

      links = Projections.links(ctx, sources)
      assert Enum.map(links, & &1.to) == ["class a.Customer", "class a.Order"]

      assert [[%{"field" => "customerName", "path" => "name"}], [%{"field" => "number"}]] =
               Enum.map(links, &fields/1)
    end

    test "match JPQL aliases to an interface's getters" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderSummary>",
          query("select o.number as number, o.customer.name as customername from Order o")
        )

      assert [link] = Projections.links(ctx, sources)

      assert fields(link) == [
               %{"field" => "customerName", "path" => "customer.name"},
               %{"field" => "number", "path" => "number"}
             ]
    end

    test "match native aliases to getters, and columns to the entity's fields" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderSummary>",
          query(
            "SELECT o.order_number AS number, o.id AS id, 1 AS unknown FROM shop.orders o",
            true
          )
        )

      assert [link] = Projections.links(ctx, sources)

      assert fields(link) == [
               %{"field" => "id", "path" => "id"},
               %{"field" => "number", "path" => "number"}
             ]
    end

    test "fill a projection from the entity a query selects" do
      {ctx, sources} =
        world(
          "java.util.List<a.OrderSummary>",
          query("select o from Order o where o.number = ?1")
        )

      assert [%{from: "class a.OrderSummary"}] = Projections.links(ctx, sources)
    end

    test "fill it from the entity also without a select, or with an alias" do
      for text <- ["from Order o where o.number = ?1", "from Order", "select o as o from Order o"] do
        {ctx, sources} = world("java.util.List<a.OrderSummary>", query(text))
        assert [link] = Projections.links(ctx, sources), text
        assert "customerName" in Enum.map(fields(link), & &1["field"])
      end
    end

    test "match native columns to getters by their names, not by the fields they map to" do
      for text <- [
            "SELECT * FROM orders",
            "select o.* from orders o",
            "select id, order_no from orders"
          ] do
        {ctx, sources} =
          world("java.util.List<a.OrderSummary>", query(text, true), [
            method("a.OrderSummary", "getOrderNo()Ljava/lang/String;")
          ])

        ctx = put_in(ctx.columns["a.Order"], %{"order_no" => "number", "id" => "id"})
        assert [link] = Projections.links(ctx, sources), text

        assert fields(link) == [
                 %{"field" => "id", "path" => "id"},
                 %{"field" => "orderNo", "path" => "number"}
               ]
      end
    end

    test "leave out queries that give no projection" do
      for {text, native?} <- [
            {"select o.number from Order o", false},
            {"select o, c from Order o join o.customer c", false},
            {"from Order o, Customer c", false},
            {"SELECT * FROM orders o JOIN customer c ON c.id = o.customer_id", true},
            {"SELECT count(*) FROM orders", true},
            {"update Order o set o.number = 1", false}
          ] do
        {ctx, sources} = world("java.util.List<a.OrderSummary>", query(text, native?))
        assert Projections.links(ctx, sources) == [], text
      end
    end
  end

  describe "other sources" do
    test "a JPQL constructor expression that the code runs" do
      {ctx, _} = world("java.util.List<a.Order>")
      sources = [{:query, "select new a.OrderDto(o.number, o.customer.name) from Order o"}]

      assert [%{from: "class a.OrderDto", to: "class a.Order"}] = Projections.links(ctx, sources)
    end

    test "a class constant passed to a dynamic projection" do
      {ctx, _} = world("java.util.List<a.Order>")

      assert [%{from: "class a.OrderSummary"}] =
               Projections.links(ctx, [{:dynamic, "a.Order", "a.OrderSummary"}])

      assert Projections.links(ctx, [{:dynamic, "a.Order", "a.Customer"}]) == []
    end

    test "merge what several sources find for one projection" do
      {ctx, sources} = world("java.util.List<a.OrderDto>")

      sources = [
        {:query, "select new a.OrderDto(o.number, o.customer.name) from Order o"} | sources
      ]

      assert [link] = Projections.links(ctx, sources)
      assert link.attributes["heuristic"] == true
      assert length(fields(link)) == 2
    end
  end

  property "the links do not depend on the order of the sources" do
    {ctx, repo} = world("java.util.List<a.OrderDto>")

    sources =
      repo ++
        [
          {:query, "select new a.OrderDto(o.number, c.name) from Order o, Customer c"},
          {:dynamic, "a.Order", "a.OrderSummary"}
        ]

    expected = Projections.links(ctx, sources)

    check all(keys <- StreamData.list_of(StreamData.integer(), length: length(sources))) do
      order = keys |> Enum.zip(sources) |> Enum.sort() |> Enum.map(&elem(&1, 1))
      assert Projections.links(ctx, order) == expected
    end
  end
end
