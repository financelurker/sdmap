# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapJpa.TestHelper

  alias SdmapJpa.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  doctest SdmapJpa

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
    names = Map.new(elements ++ c.elements, &{&1.id, qualified(&1)})
    c.links |> Enum.filter(&(&1.type == "maps")) |> Enum.map(&{names[&1.from], names[&1.to]})
  end

  # The tables of the order package; the catalog package has its own tests.
  defp order_tables(c),
    do:
      Enum.filter(c.elements, fn e ->
        Enum.all?(
          e.attributes["jpa"]["entities"],
          &String.starts_with?(&1, "io.sdmap.shop.order.")
        )
      end)

  @catalog ~w(Attachment Book CardPayment Gadget Invoice Payment Product StockLevel Tag)

  test "matches the golden file for the shop app with the flyway tables" do
    actual = canonical(analyze(with_flyway()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  @callbacks_golden Path.expand("golden/callbacks-app.jsonl", __DIR__)

  test "matches the golden file for the callbacks app" do
    actual = canonical(analyze(input(callbacks(), callbacks_elements())))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@callbacks_golden, actual)

    assert actual == File.read!(@callbacks_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  # The callbacks of the callbacks app: {code, entity, attributes}, by
  # entity and order.
  defp callbacks_of(c, elements) do
    keys = Map.new(elements ++ c.elements, &{&1.id, &1.key})

    c.links
    |> Enum.filter(&(&1.type == "intercepts"))
    |> Enum.map(&{keys[&1.from], keys[&1.to], &1.attributes})
    |> Enum.sort_by(fn {code, to, a} -> {to, a["order"] || 99, code} end)
  end

  test "Envers writes the audit table of each audited entity's table and REVINFO" do
    elements = callbacks_elements()
    c = analyze(input(callbacks(), elements))
    keys = Map.new(elements ++ c.elements, &{&1.id, &1.key})

    writes =
      for %{type: "writes", from: from, to: to, attributes: a} <- c.links,
          keys[from] == "aspect hibernate_envers audit",
          do: {keys[to] |> String.split(" ") |> List.last(), a}

    assert Enum.sort(writes) == [
             {"customer_aud", %{"entities" => ["io.sdmap.cb.Customer"]}},
             {"orders_aud", %{"entities" => ["io.sdmap.cb.Order"]}},
             {"revinfo", %{}}
           ]

    orders_aud = Enum.find(c.elements, &(&1.name == "orders_AUD"))
    assert orders_aud.attributes["sql"]["primary_key"] == ["id", "REV"]
    assert orders_aud.attributes["jpa"] == %{"audits" => ["io.sdmap.cb.Order"]}
  end

  test "audit tables take the configured prefix and suffix and join entities of one table" do
    class = fn key -> SdmapSdk.Element.new("unit", "app", key, name: key) end
    book = class.("p.Book")
    gadget = class.("p.Gadget")
    product = %{name: "product", schema: nil, columns: [], primary_key: ["id"]}

    tables =
      SdmapJpa.Envers.tables(
        [{book, [product]}, {gadget, [product]}],
        MapSet.new([book.id, gadget.id]),
        {"log_", "_history"}
      )

    assert Enum.map(tables, &{&1.name, &1.address, &1.audits}) == [
             {"log_product_history", "log_product_history", ["p.Book", "p.Gadget"]},
             {"REVINFO", "revinfo", []}
           ]

    assert SdmapJpa.Envers.tables([{book, [product]}], MapSet.new(), {"", "_AUD"}) == []
  end

  # The callbacks of Customer but for its converters, whose first two come before.
  defp of_customer(c, elements) do
    for {code, "io.sdmap.cb.Customer", _} = found <- callbacks_of(c, elements),
        not (code =~ "Converter#"),
        do: found
  end

  test "the converters of an entity's fields run when it is loaded, and before it is stored" do
    elements = callbacks_elements()

    # One that the field names, one that applies by itself, but not where it is switched off.
    assert [
             {"LocaleConverter#convertToEntityAttribute", "load", "after_returning", 0},
             {"NameConverter#convertToEntityAttribute", "load", "after_returning", 1},
             {"LocaleConverter#convertToDatabaseColumn", ["persist", "update"], "before", 5},
             {"NameConverter#convertToDatabaseColumn", ["persist", "update"], "before", 6}
           ] =
             for(
               {"io.sdmap.cb." <> code, "io.sdmap.cb.Customer", a} <-
                 callbacks_of(analyze(input(callbacks(), elements)), elements),
               code =~ "Converter#",
               do: {code |> String.split("(") |> hd(), a["event"], a["phase"], a["order"]}
             )
             |> Enum.sort_by(&elem(&1, 3))

    named =
      update_in_class(elements, "io.sdmap.cb.Customer", fn fields ->
        Enum.reject(fields, &(&1["name"] == "language"))
      end)

    refute Enum.any?(
             callbacks_of(analyze(input(callbacks(), named)), named),
             &(elem(&1, 0) =~ "LocaleConverter#")
           )
  end

  defp update_in_class(elements, key, fun) do
    for e <- elements do
      if e.key == key,
        do: %{e | attributes: Map.update!(e.attributes, "fields", fun)},
        else: e
    end
  end

  test "links callbacks, listeners, auditing and Envers to each concrete entity in JPA order" do
    elements = callbacks_elements()
    c = analyze(input(callbacks(), elements))

    # Customer is audited as well; orm.xml adds a default listener and
    # names renamed() as a callback.
    assert [
             {"io.sdmap.cb.AuditTrail#stamp(Ljava/lang/Object;)V", "io.sdmap.cb.Customer", trail},
             {"io.sdmap.cb.Stamped#touch()V", "io.sdmap.cb.Customer", customer},
             {"io.sdmap.cb.Customer#renamed()V", "io.sdmap.cb.Customer", renamed},
             {"aspect hibernate_envers audit", "io.sdmap.cb.Customer", _}
           ] = of_customer(c, elements)

    assert trail == %{
             "mechanism" => "callback",
             "binding" => "registration",
             "event" => "persist",
             "phase" => "after_returning",
             "order" => 2
           }

    assert customer == %{
             "mechanism" => "callback",
             "binding" => "annotation",
             "event" => "update",
             "phase" => "before",
             "order" => 3
           }

    assert %{"binding" => "registration", "event" => "update", "order" => 4} = renamed

    # OrderLine excludes the default listener.
    assert [{"io.sdmap.cb.OrderLine#priced()V", _, %{"event" => "persist", "order" => 0}}] =
             Enum.filter(callbacks_of(c, elements), &(elem(&1, 1) == "io.sdmap.cb.OrderLine"))

    order = Enum.filter(callbacks_of(c, elements), &(elem(&1, 1) == "io.sdmap.cb.Order"))

    assert Enum.map(order, fn {code, _, a} -> {code, a["event"], a["phase"], a["order"]} end) ==
             [
               {"io.sdmap.cb.AuditTrail#stamp(Ljava/lang/Object;)V", "persist", "after_returning",
                0},
               {"aspect spring_data audit", ~w(persist update), "before", 1},
               {"io.sdmap.cb.OrderListener#check(Lio/sdmap/cb/Order;)V", ~w(persist update),
                "before", 2},
               {"io.sdmap.cb.OrderListener#created(Lio/sdmap/cb/Order;)V", "persist",
                "after_returning", 3},
               {"io.sdmap.cb.OrderListener#mixed(Lio/sdmap/cb/Order;)V", ~w(persist update),
                "around", 4},
               {"io.sdmap.cb.OrderListener#removing(Ljava/lang/Object;)V", "remove", "before", 5},
               {"io.sdmap.cb.Stamped#touch()V", "update", "before", 6},
               {"io.sdmap.cb.Order#loaded()V", "load", "after_returning", 7},
               {"io.sdmap.cb.Order#number()V", "persist", "before", 8},
               {"aspect hibernate_envers audit", ~w(persist remove update), "after_returning",
                nil}
             ]

    assert Enum.all?(order, fn {_, _, a} -> a["mechanism"] == "callback" end)

    assert [envers] = Enum.filter(c.elements, &(&1.key == "aspect hibernate_envers audit"))
    assert envers.attributes["aspect"] == %{"concerns" => ["audit"], "mechanism" => "callback"}
    assert c.diagnostics == []
  end

  test "a listener of a super class counts unless excluded; an unknown one is reported" do
    elements =
      Enum.map(callbacks_elements(), fn
        %Element{key: "io.sdmap.cb.Customer"} = e ->
          annotations =
            Enum.reject(
              e.attributes["annotations"],
              &(&1["type"] == "jakarta.persistence.ExcludeSuperclassListeners")
            ) ++
              [
                %{
                  "type" => "jakarta.persistence.EntityListeners",
                  "values" => %{"value" => [%{"class" => "org.other.Missing"}]}
                }
              ]

          put_in(e.attributes["annotations"], annotations)

        e ->
          e
      end)

    c = analyze(input(callbacks(), elements))
    customer = of_customer(c, elements)

    assert Enum.map(customer, fn {code, _, a} -> {code, a["event"], a["binding"], a["order"]} end) ==
             [
               {"io.sdmap.cb.AuditTrail#stamp(Ljava/lang/Object;)V", "persist", "registration",
                2},
               {"aspect spring_data audit", ~w(persist update), "registration", 3},
               {"io.sdmap.cb.Stamped#touch()V", "update", "annotation", 4},
               {"io.sdmap.cb.Customer#renamed()V", "update", "registration", 5},
               {"aspect hibernate_envers audit", ~w(persist remove update), "annotation", nil}
             ]

    assert [%{code: :listener_not_found, message: message}] = c.diagnostics
    assert message =~ "org.other.Missing"
  end

  test "names the column of each mapped field on the maps link" do
    input = with_flyway()
    c = analyze(input)
    names = Map.new(input.elements, &{&1.id, &1.name})
    link = Enum.find(c.links, &(&1.type == "maps" and names[&1.from] == "PurchaseOrder"))

    # `customer` has `@Column(name = "customer_name")`.
    assert link.attributes["fields"] == [
             %{"field" => "customer", "column" => "customer_name"},
             %{"field" => "id", "column" => "id", "key" => true},
             %{"field" => "status", "column" => "status"}
           ]
  end

  test "marks the key, its generation and the version, and names the stored values of an enum" do
    ann = &%{"type" => "jakarta.persistence." <> &1, "values" => &2}
    string = %{"value" => %{"enum" => "jakarta.persistence.EnumType", "constant" => "STRING"}}
    field = &%{"name" => &1, "type" => &2, "access" => [], "annotations" => &3}
    enum = "io.sdmap.shop.order.Status"

    fields = [
      field.("id", "java.lang.Long", [ann.("Id", %{}), ann.("GeneratedValue", %{})]),
      field.("version", "java.lang.Long", [ann.("Version", %{})]),
      field.("status", enum, [ann.("Enumerated", string)]),
      field.("number", enum, [ann.("Enumerated", %{})])
    ]

    constants = &for(n <- &1, do: %{"name" => n, "type" => enum, "access" => ["enum", "static"]})

    fields_with = fn constants ->
      input = input()
      order = Enum.find(input.elements, &(&1.key == "io.sdmap.shop.order.PurchaseOrder"))

      status =
        Element.new("unit", order.source, enum,
          parent: order.parent,
          attributes: %{"kind" => "enum", "annotations" => [], "fields" => constants}
        )

      order = put_in(order.attributes["fields"], fields)
      elements = [order, status | Enum.reject(input.elements, &(&1.key == order.key))]
      c = analyze(%{input | elements: elements})
      [link] = for l <- c.links, l.type == "maps", l.from == order.id, do: l
      Map.new(link.attributes["fields"], &{&1["field"], Map.drop(&1, ["field", "column"])})
    end

    stored = &%{"value" => %{"static" => enum <> "#" <> &1}, "stored" => &1}

    assert fields_with.(constants.(~w(PAID NEW))) == %{
             "id" => %{"key" => true, "generated" => true},
             "version" => %{"version" => true},
             "status" => %{"values" => [stored.("NEW"), stored.("PAID")]},
             "number" => %{}
           }

    # An enum that names another text for its constants, or has too many.
    text = %{"name" => "code", "access" => [], "annotations" => [ann.("EnumeratedValue", %{})]}
    assert fields_with.([text | constants.(["NEW"])])["status"] == %{}
    assert fields_with.(constants.(for i <- 1..33, do: "C#{i}"))["status"] == %{}
  end

  test "says which operations write a column, if not each save does" do
    ann = &%{"type" => "jakarta.persistence." <> &1, "values" => &2}
    column = &ann.("Column", &1)
    field = &%{"name" => &1, "type" => "int", "access" => [], "annotations" => [&2]}
    immutable = %{"type" => "org.hibernate.annotations.Immutable", "values" => %{}}

    fields = [
      field.("made", column.(%{"updatable" => false})),
      field.("sum", column.(%{"insertable" => false, "updatable" => false})),
      field.("later", column.(%{"insertable" => false})),
      field.("renamed", column.(%{})),
      field.("plain", column.(%{"updatable" => true}))
    ]

    override =
      ann.("AttributeOverride", %{
        "name" => "renamed",
        "column" => column.(%{"name" => "other", "updatable" => false})
      })

    written_on = fn annotations ->
      input = input()
      order = Enum.find(input.elements, &(&1.key == "io.sdmap.shop.order.PurchaseOrder"))

      changed =
        order
        |> put_in([Access.key!(:attributes), "fields"], fields)
        |> update_in([Access.key!(:attributes), "annotations"], &(&1 ++ annotations))

      c = analyze(%{input | elements: [changed | List.delete(input.elements, order)]})
      [link] = for l <- c.links, l.type == "maps", l.from == order.id, do: l
      Map.new(link.attributes["fields"], &{&1["field"], &1["written_on"]})
    end

    on = %{"made" => ["create"], "sum" => [], "later" => ["update"], "plain" => nil}
    assert written_on.([]) == Map.put(on, "renamed", nil)
    assert written_on.([override]) == Map.put(on, "renamed", ["create"])

    # Changes of the objects of an immutable entity are ignored.
    assert written_on.([immutable]) ==
             Map.new(on, fn {f, by} -> {f, (by || ["create"]) -- ["update"]} end)
             |> Map.put("renamed", ["create"])
  end

  test "applies to an artifact with an entity or a JPA library, whose XML may map entities" do
    assert Analyzer.applies?(input())
    plain = Enum.reject(shop_elements(), &(&1.type == "unit"))
    refute Analyzer.applies?(%{elements: plain})

    hibernate = %SdmapSdk.Element{
      id: "lib",
      type: "library",
      key: "pkg:maven/org.hibernate.orm/hibernate-core@6.4.0",
      name: "hibernate-core 6.4.0",
      source: "app",
      attributes: %{"group" => "org.hibernate.orm", "artifact" => "hibernate-core"}
    }

    assert Analyzer.applies?(%{elements: [hibernate | plain]})
  end

  test "reads properties, secondary tables, formulas, order and map key columns" do
    input = with_flyway()
    c = analyze(input)
    carrier = "io.sdmap.shop.shipping.Carrier"
    by_id = Map.new(c.elements ++ input.elements, &{&1.id, &1})

    fields =
      for %{type: "maps", from: from, to: to, attributes: a} <- c.links,
          by_id[from].key == carrier,
          into: %{},
          do: {by_id[to].name, Enum.map(a["fields"], &{&1["field"], &1["column"]})}

    # The id is on a getter: the state is in the properties; @Transient and
    # @Formula ones have no column, @Column(table) is in the secondary table.
    assert fields == %{
             # orm.xml renames the column of `@Column(name = "carrier_name")`.
             "carrier" => [{"id", "id"}, {"name", "display_name"}],
             "carrier_contract" => [{"id", "id"}, {"terms", "terms"}],
             "carrier_hubs" => [{"hubs", "carrier_id"}, {"hubs", "hubs"}, {"hubs", "hubs_order"}],
             "carrier_rates" => [{"rates", "carrier_id"}, {"rates", "rates"}, {"rates", "zone"}]
           }
  end

  test "maps entities to the tables that flyway found, and creates the others" do
    input = with_flyway()
    c = analyze(input)

    assert input.elements
           |> then(&maps(c, &1))
           |> Enum.reject(&(elem(&1, 0) in @catalog))
           |> Enum.sort() == [
             {"Carrier", "carrier"},
             {"Carrier", "carrier_contract"},
             {"Carrier", "carrier_hubs"},
             {"Carrier", "carrier_rates"},
             {"CustomerAccount", "customer"},
             {"ExpressShipment", "express_shipments"},
             {"ExpressShipment", "parcels"},
             {"ExpressShipment", "shipment_notes"},
             {"ExpressShipment", "shipments"},
             {"OrderAudit", "shop.order_audit"},
             {"Parcel", "parcel_labels"},
             {"Parcel", "parcels"},
             {"PurchaseOrder", "shop.orders"},
             {"Shipment", "parcels"},
             {"Shipment", "shipment_notes"},
             {"Shipment", "shipments"}
           ]

    assert [customer] = order_tables(c)
    assert customer.type == "dataset"
    assert customer.attributes["jpa"] == %{"entities" => ["io.sdmap.shop.order.CustomerAccount"]}

    assert customer.attributes["sql"] == %{
             "columns" => [
               %{"name" => "account_id", "type" => "java.lang.Long"},
               %{"name" => "display_name", "type" => "java.lang.String"},
               %{"name" => "last_order_id", "type" => "io.sdmap.shop.order.PurchaseOrder"}
             ],
             "primary_key" => ["account_id"],
             "references" => ["shop.orders"]
           }

    assert customer.attributes["contract"] ==
             SdmapSpec.Contract.attribute("data", "sql", "io.sdmap:shop-app", "customer")

    assert c.diagnostics == []
  end

  # The JAR with an entry added or replaced.
  defp with_entry(jar, name, content) do
    {:ok, files} = :zip.extract(jar, [:memory])

    files =
      List.keystore(files, String.to_charlist(name), 0, {String.to_charlist(name), content})

    {:ok, {_, bytes}} = :zip.create(~c"app.jar", files, [:memory])
    bytes
  end

  test "a relation's targetEntity names the entity it joins" do
    many_to_one = %{
      "type" => "jakarta.persistence.ManyToOne",
      "values" => %{"targetEntity" => %{"class" => "io.sdmap.shop.order.CustomerAccount"}}
    }

    buyer = %{"name" => "buyer", "type" => "java.lang.Object", "annotations" => [many_to_one]}

    elements =
      Enum.map(shop_elements(), fn
        %{key: "io.sdmap.shop.order.PurchaseOrder"} = e ->
          put_in(e.attributes["fields"], e.attributes["fields"] ++ [buyer])

        e ->
          e
      end)

    orders =
      Enum.find(order_tables(analyze(input(shop(), elements))), &(qualified(&1) == "shop.orders"))

    assert "buyer_account_id" in Enum.map(orders.attributes["sql"]["columns"], & &1["name"])
    assert orders.attributes["sql"]["references"] == ["customer"]
  end

  test "the named queries of orm.xml outside the entities are on the artifact" do
    entry = "BOOT-INF/classes/META-INF/orm.xml"
    {:ok, [{_, xml}]} = :zip.extract(shop(), [:memory, {:file_list, [String.to_charlist(entry)]}])
    query = "<named-query name=\"Parcel.all\"><query>select p from Parcel p</query></named-query>"
    xml = String.replace(xml, "<entity class=\"Parcel\"", query <> "<entity class=\"Parcel\"")
    c = analyze(input(with_entry(shop(), entry, xml)))
    artifact = Enum.find(shop_elements(), &(&1.type == "artifact"))

    assert [%{attributes: %{"jpa" => %{"named_queries" => queries}}}] =
             Enum.filter(c.enrichments, &(&1.element == artifact.id))

    assert queries == [%{"name" => "Parcel.all", "query" => "select p from Parcel p"}]
  end

  test "with metadata-complete in orm.xml, a callback annotation does not count" do
    entry = "BOOT-INF/classes/META-INF/orm.xml"

    {:ok, [{_, xml}]} =
      :zip.extract(callbacks(), [:memory, {:file_list, [String.to_charlist(entry)]}])

    complete = "<entity class=\"OrderLine\" metadata-complete=\"true\"/>"
    xml = String.replace(xml, "</entity-mappings>", complete <> "</entity-mappings>")
    elements = callbacks_elements()
    c = analyze(input(with_entry(callbacks(), entry, xml), elements))

    # Neither @PrePersist on priced() nor @ExcludeDefaultListeners count.
    assert [{"io.sdmap.cb.AuditTrail#stamp(Ljava/lang/Object;)V", _, _}] =
             Enum.filter(callbacks_of(c, elements), &(elem(&1, 1) == "io.sdmap.cb.OrderLine"))
  end

  @order "io.sdmap.shop.order.PurchaseOrder"
  @account "io.sdmap.shop.order.CustomerAccount"

  test "says which entities a delete may keep, by annotation and XML, above and below" do
    kept = fn jar, changes ->
      elements =
        Enum.map(shop_elements(), fn e ->
          %{e | attributes: Map.merge(e.attributes, changes[e.key] || %{})}
        end)

      by_id = Map.new(elements, &{&1.id, &1.key})

      for(
        %{attributes: %{"jpa" => %{"own_delete" => true}}} = e <-
          analyze(input(jar, elements)).enrichments,
        do: by_id[e.element]
      )
      |> Enum.sort()
    end

    own = %{
      "annotations" => [
        jpa("Entity"),
        %{"type" => "org.hibernate.annotations.SoftDelete", "values" => %{}}
      ]
    }

    below = %{"super" => @account}
    assert kept.(shop(), %{}) == []
    assert kept.(shop(), %{@account => own}) == [@account]
    assert kept.(shop(), %{@account => own, @order => below}) == [@account, @order]
    assert kept.(shop(), %{@order => Map.merge(own, below)}) == [@account, @order]

    xml =
      ~s(<hibernate-mapping><class name="#{@order}"><id name="id"/><sql-delete>x</sql-delete></class></hibernate-mapping>)

    assert kept.(with_entry(shop(), "BOOT-INF/classes/a.hbm.xml", xml), %{}) == [@order]
  end

  # The associations of an entity of the shop app, with its class and
  # members changed by `fun`.
  defp associations(key, fun) do
    elements = Enum.map(shop_elements(), fun)
    id = Enum.find(elements, &(&1.type == "unit" and &1.key == key)).id
    c = analyze(input(shop(), elements))
    Enum.find(c.enrichments, &(&1.element == id)).attributes["jpa"]["associations"]
  end

  defp jpa(simple, values \\ %{}),
    do: %{"type" => "jakarta.persistence." <> simple, "values" => values}

  defp cascade(names), do: for(n <- names, do: %{"enum" => "CascadeType", "constant" => n})

  defp fetch(name), do: %{"enum" => "FetchType", "constant" => name}

  test "an entity names its associations and how they cascade and load, also embedded ones" do
    embeddable = "io.sdmap.shop.order.OrderAudit"
    hibernate = "org.hibernate.annotations.Cascade"
    to_one = &%{"name" => &1, "type" => @account, "annotations" => &2}

    found =
      associations(@order, fn
        %{key: @order} = e ->
          fields = [
            to_one.("plain", [jpa("ManyToOne")]),
            to_one.("lazy", [
              jpa("ManyToOne", %{"cascade" => cascade(["DETACH"]), "fetch" => fetch("LAZY")})
            ]),
            to_one.("tags", [jpa("ElementCollection", %{"fetch" => fetch("EAGER")})]),
            to_one.("notes", [jpa("ElementCollection")]),
            to_one.("back", [jpa("OneToMany", %{"mappedBy" => "order"})]),
            to_one.("own", [
              jpa("ManyToOne", %{"fetch" => fetch("LAZY")}),
              %{"type" => hibernate, "values" => %{"value" => cascade(~w(SAVE_UPDATE DELETE))}}
            ]),
            %{"name" => "details", "type" => embeddable, "annotations" => []}
          ]

          put_in(e.attributes["fields"], e.attributes["fields"] ++ fields)

        %{key: ^embeddable, type: "unit"} = e ->
          field = to_one.("payer", [jpa("OneToOne", %{"orphanRemoval" => true})])

          %{
            e
            | attributes:
                Map.merge(e.attributes, %{
                  "annotations" => [jpa("Embeddable")],
                  "fields" => [field]
                })
          }

        e ->
          e
      end)

    assert %{
             "fetch" => "EAGER",
             "field" => "details.payer",
             "orphan_removal" => true,
             "target" => @account
           } in found

    # To-one relations load with the entity by default, collections do not.
    assert %{"fetch" => "EAGER", "field" => "plain", "target" => @account} in found
    assert %{"fetch" => "EAGER", "field" => "tags"} in found

    assert %{"cascade" => ~w(MERGE PERSIST REMOVE), "field" => "own", "target" => @account} in found

    # Without `fetch`, they load when the code needs them.
    assert %{"field" => "lazy", "target" => @account} in found
    assert %{"field" => "notes"} in found
    assert %{"field" => "back", "target" => @account, "inverse" => true} in found
  end

  test "an entity names the fields in embeddables that are nested too deeply" do
    held = ["io.sdmap.shop.order.OrderAudit", "io.sdmap.shop.order.OrderHistory"]
    [first, second] = held
    embedded = fn type -> %{"name" => "h", "type" => type, "annotations" => [jpa("Embedded")]} end

    elements =
      Enum.map(shop_elements(), fn
        %{key: @order, type: "unit"} = e ->
          update_in(e.attributes["fields"], &[embedded.(first) | &1])

        # Each holds the other one.
        %{key: ^first, type: "unit"} = e ->
          put_in(e.attributes["fields"], [embedded.(second)])

        %{key: ^second, type: "unit"} = e ->
          put_in(e.attributes["fields"], [embedded.(first)])

        e ->
          e
      end)

    c = analyze(input(shop(), elements))
    order = Enum.find(elements, &(&1.key == @order and &1.type == "unit"))

    # The order and the entity below it.
    found = for %{code: :limit_exceeded} = d <- c.diagnostics, do: d
    assert [d] = Enum.filter(found, &(&1.location["element"] == order.id))
    assert length(found) == 2
    assert d.message =~ "the columns of h.h.h.h.h are not known"
  end

  test "classes are entities or embedded, as annotations, fields and XML files say" do
    embeddable = "io.sdmap.shop.order.OrderAudit"
    held = "io.sdmap.shop.order.OrderHistory"

    elements =
      Enum.map(shop_elements(), fn
        %{key: ^embeddable, type: "unit"} = e ->
          put_in(e.attributes["annotations"], [jpa("Embeddable")])

        %{key: @order, type: "unit"} = e ->
          field = %{"name" => "h", "type" => held, "annotations" => [jpa("Embedded")]}
          put_in(e.attributes["fields"], [field | e.attributes["fields"]])

        %{key: ^held, type: "unit"} = e ->
          put_in(e.attributes["annotations"], [])

        e ->
          e
      end)

    keys = Map.new(elements, &{&1.id, &1.key})

    stored =
      for %{attributes: %{"stored_as" => as}} = e <-
            analyze(input(shop(), elements)).enrichments,
          into: %{},
          do: {keys[e.element], as}

    assert stored[@order] == "entity"
    assert stored[embeddable] == "embedded"
    assert stored[held] == "embedded"
    # Only orm.xml and a Hibernate file say what these are.
    assert Enum.any?(stored, fn {key, as} -> key =~ ~r/\.Parcel\z/ and as == "entity" end)
    assert Enum.any?(stored, fn {key, as} -> key =~ ~r/\.Shipment\z/ and as == "entity" end)
  end

  test "applies to an artifact that has only embeddables" do
    [unit | _] = for %{type: "unit"} = e <- shop_elements(), do: e
    unit = put_in(unit.attributes["annotations"], [jpa("Embeddable")])
    assert Analyzer.applies?(input(shop(), [unit]))

    [artifact | _] = for %{type: "artifact"} = e <- shop_elements(), do: e
    unit = %{unit | attributes: %{"annotations" => [jpa("Embeddable")]}}

    assert [%{attributes: %{"stored_as" => "embedded"}}] =
             analyze(input(shop(), [artifact, unit])).enrichments
  end

  test "an association annotated on the getter cascades" do
    carrier = "io.sdmap.shop.shipping.Carrier"
    unit = Enum.find(shop_elements(), &(&1.type == "unit" and &1.key == carrier))

    getter =
      Element.new("function", unit.source, carrier <> "#getOwner()L" <> @account <> ";",
        parent: unit.id,
        attributes: %{
          "returns" => @account,
          "parameters" => [],
          "annotations" => [jpa("ManyToOne", %{"cascade" => cascade(["ALL"])})]
        }
      )

    c = analyze(input(shop(), [getter | shop_elements()]))
    jpa = Enum.find(c.enrichments, &(&1.element == unit.id)).attributes["jpa"]

    assert %{
             "cascade" => ["ALL"],
             "fetch" => "EAGER",
             "field" => "owner",
             "target" => @account
           } in jpa["associations"]
  end

  test "reads orm.xml where Spring Boot's plugins put it, in META-INF of the JAR" do
    {:ok, files} = :zip.extract(shop(), [:memory])

    moved =
      for {name, content} <- files do
        name = to_string(name)

        {String.to_charlist(
           String.replace_prefix(name, "BOOT-INF/classes/META-INF/", "META-INF/")
         ), content}
      end

    assert Enum.any?(moved, &(elem(&1, 0) == ~c"META-INF/orm.xml"))
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", moved, [:memory])
    elements = shop_elements()
    assert maps(analyze(input(bytes, elements)), elements) == maps(analyze(input()), elements)
  end

  test "an inverse one-to-one relation has no column in its entity's table" do
    one_to_one = %{"type" => "jakarta.persistence.OneToOne", "values" => %{"mappedBy" => "order"}}

    audit = %{
      "name" => "audit",
      "type" => "io.sdmap.shop.order.OrderAudit",
      "annotations" => [one_to_one]
    }

    elements =
      Enum.map(shop_elements(), fn
        %{key: "io.sdmap.shop.order.PurchaseOrder"} = e ->
          put_in(e.attributes["fields"], e.attributes["fields"] ++ [audit])

        e ->
          e
      end)

    orders =
      Enum.find(order_tables(analyze(input(shop(), elements))), &(qualified(&1) == "shop.orders"))

    assert Enum.map(orders.attributes["sql"]["columns"], & &1["name"]) ==
             ~w(id customer_name status)

    refute Map.has_key?(orders.attributes["sql"], "references")
  end

  test "creates every table without flyway, with mapped columns only" do
    c = analyze(input())
    tables = Map.new(order_tables(c), &{qualified(&1), &1})
    assert Map.keys(tables) == ["customer", "shop.order_audit", "shop.orders"]
    # The name is short; the schema is in the key and the attributes.
    assert %{name: "orders", key: "sql io.sdmap:shop-app shop.orders"} = tables["shop.orders"]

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
                 Enum.find(shop_elements(), &(&1.key == "io.sdmap.shop.order.CustomerAccount")).id
             end)
  end

  test "the naming strategy comes from the app, then the option, then the platform" do
    standard = %{"naming" => "standard"}
    # The shop app configures snake case, which wins over the option.
    names = fn c -> c |> order_tables() |> Enum.map(&qualified/1) |> Enum.sort() end

    assert names.(analyze(input(shop(), shop_elements(), standard))) ==
             ["customer", "shop.order_audit", "shop.orders"]

    # Without configuration files, the option decides, then Spring Boot.
    {:ok, {_, bare}} = :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/x.txt", "x"}], [:memory])

    assert names.(analyze(input(bare, shop_elements(), standard))) ==
             ["Customer", "shop.OrderAudit", "shop.orders"]

    assert names.(analyze(input(bare, shop_elements()))) ==
             ["customer", "shop.order_audit", "shop.orders"]
  end

  test "tables without a schema of their own are in the configured default schema" do
    props = "spring.jpa.properties.hibernate.default_schema=sales\n"

    {:ok, {_, jar}} =
      :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/application.properties", props}], [:memory])

    names = fn c -> c |> order_tables() |> Enum.map(&qualified/1) |> Enum.sort() end

    # @Table(schema = "shop") keeps its own; the customers move to sales.
    assert names.(analyze(input(jar, shop_elements()))) ==
             ["sales.customer", "shop.order_audit", "shop.orders"]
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

  # The maps links of a class, by table name, with their attributes.
  defp maps_of(c, class) do
    id = Enum.find(shop_elements(), &(&1.key == "io.sdmap.shop.catalog." <> class)).id
    names = Map.new(c.elements, &{&1.id, &1.name})
    for l <- c.links, l.type == "maps", l.from == id, into: %{}, do: {names[l.to], l.attributes}
  end

  defp table(c, name), do: Enum.find(c.elements, &(&1.name == name))

  # A table with its schema, as SQL names it; the element's name has none.
  defp qualified(%{name: name, attributes: %{"sql" => %{"schema" => schema}}})
       when is_binary(schema),
       do: schema <> "." <> name

  defp qualified(element), do: element.name

  @base "io.sdmap.shop.catalog.BaseEntity"
  @product "io.sdmap.shop.catalog.Product"

  test "a single-table hierarchy stores every class in the root's table, with a discriminator" do
    c = analyze(input())

    assert %{"product" => book} = maps_of(c, "Book")
    assert book["discriminator"] == %{"column" => "kind", "value" => "BOOK"}

    assert book["fields"] == [
             %{"field" => "createdAt", "column" => "created_at", "declared_in" => @base},
             %{"field" => "id", "column" => "id", "declared_in" => @base, "key" => true},
             %{"field" => "isbn", "column" => "isbn"},
             %{"field" => "name", "column" => "name", "declared_in" => @product},
             %{"field" => "price.amount", "column" => "price_amount", "declared_in" => @product},
             %{"field" => "price.currency", "column" => "currency", "declared_in" => @product}
           ]

    # Without @DiscriminatorValue, the value is the entity name.
    assert maps_of(c, "Gadget")["product"]["discriminator"]["value"] == "Gadget"
    assert maps_of(c, "Product")["product"]["discriminator"]["value"] == "Product"

    product = table(c, "product").attributes
    columns = Enum.map(product["sql"]["columns"], & &1["name"])

    assert Enum.sort(columns) ==
             ~w(created_at currency id isbn kind name price_amount warranty_months)

    assert product["sql"]["primary_key"] == ["id"]

    assert product["jpa"]["entities"] ==
             Enum.map(~w(Book Gadget Product), &("io.sdmap.shop.catalog." <> &1))
  end

  test "a joined hierarchy maps a subclass to its own table and to the root's" do
    c = analyze(input())

    assert %{"card_payment" => own, "payment" => root} = maps_of(c, "CardPayment")

    assert own["fields"] == [
             %{"field" => "cardLast4", "column" => "card_last4"},
             %{"field" => "id", "column" => "id", "declared_in" => @base, "key" => true}
           ]

    # The root renames a column of its mapped super class with @AttributeOverride.
    assert %{"field" => "createdAt", "column" => "paid_at", "declared_in" => @base} in root[
             "fields"
           ]

    refute Map.has_key?(root, "discriminator")

    assert table(c, "card_payment").attributes["sql"]["references"] == ["payment"]
    assert table(c, "card_payment").attributes["sql"]["primary_key"] == ["id"]
  end

  test "a table-per-class hierarchy stores all fields in each concrete class's table" do
    c = analyze(input())

    assert maps_of(c, "Document") == %{}

    assert maps_of(c, "Invoice")["invoice"]["fields"] == [
             %{
               "field" => "id",
               "column" => "id",
               "declared_in" => "io.sdmap.shop.catalog.Document",
               "key" => true
             },
             %{"field" => "number", "column" => "number"},
             %{
               "field" => "title",
               "column" => "title",
               "declared_in" => "io.sdmap.shop.catalog.Document"
             }
           ]

    refute table(c, "document")
  end

  test "an embedded id makes the embeddable's columns the primary key" do
    c = analyze(input())

    assert maps_of(c, "StockLevel")["stock_level"]["fields"] == [
             %{"field" => "key.productId", "column" => "product_id", "key" => true},
             %{"field" => "key.warehouse", "column" => "warehouse", "key" => true},
             %{"field" => "quantity", "column" => "quantity"}
           ]

    assert table(c, "stock_level").attributes["sql"]["primary_key"] == ["product_id", "warehouse"]
  end

  test "tables of a module belong to the application that bundles it" do
    boot =
      Element.new("artifact", "boot", "artifact",
        name: "boot",
        attributes: %{"group" => "io.sdmap", "artifact" => "boot-app", "version" => "1.0.0"}
      )

    library =
      Element.new("library", "boot", "pkg:maven/io.sdmap/shop-app@1.0.0",
        name: "shop-app 1.0.0",
        parent: boot.id,
        attributes: %{"group" => "io.sdmap", "artifact" => "shop-app", "version" => "1.0.0"}
      )

    base = input()
    c = analyze(%{base | elements: [boot, library | base.elements]})

    orders = Enum.find(c.elements, &(qualified(&1) == "shop.orders"))
    assert orders.source == "boot"
    assert orders.parent == boot.id
    assert orders.attributes["contract"]["namespace"] == "io.sdmap:boot-app"

    # Every table is the application's; no table stays in the module.
    assert Enum.all?(c.elements, &(&1.source == "boot"))
    targets = for l <- c.links, l.type == "maps", uniq: true, do: l.to
    assert Enum.sort(targets) == c.elements |> Enum.map(& &1.id) |> Enum.sort()
  end

  test "a module's tables are named as the applications that bundle it name them" do
    module =
      Enum.map(shop_elements(), fn
        %{type: "artifact"} = a -> %{a | attributes: Map.delete(a.attributes, "layout")}
        e -> e
      end)

    bundled = fn attributes ->
      boot =
        Element.new("artifact", "boot", "artifact",
          name: "boot",
          attributes:
            Map.merge(
              %{"group" => "io.sdmap", "artifact" => "boot-app", "version" => "1.0.0"},
              attributes
            )
        )

      library =
        Element.new("library", "boot", "pkg:maven/io.sdmap/shop-app@1.0.0",
          name: "shop-app 1.0.0",
          parent: boot.id,
          attributes: %{"group" => "io.sdmap", "artifact" => "shop-app", "version" => "1.0.0"}
        )

      [boot, library | module]
    end

    {:ok, {_, bare}} = :zip.create(~c"module.jar", [{~c"x.txt", "x"}], [:memory])
    names = fn c -> c |> order_tables() |> Enum.map(&qualified/1) |> Enum.sort() end
    snake = ["customer", "shop.order_audit", "shop.orders"]
    standard = ["Customer", "shop.OrderAudit", "shop.orders"]

    # Alone, the module is no Spring Boot application.
    assert names.(analyze(input(bare, module))) == standard
    # A Spring Boot application that bundles it names its tables.
    assert names.(analyze(input(bare, bundled.(%{"layout" => "spring-boot"})))) == snake

    # The application's configuration wins over its packaging.
    props =
      "spring.jpa.hibernate.naming.physical-strategy=" <>
        "org.hibernate.boot.model.naming.PhysicalNamingStrategyStandardImpl\n"

    {:ok, {_, jar}} =
      :zip.create(~c"boot.jar", [{~c"BOOT-INF/classes/application.properties", props}], [:memory])

    Process.put({:artifact, "boot"}, jar)
    assert names.(analyze(input(bare, bundled.(%{"layout" => "spring-boot"})))) == standard
  end

  test "a module's tables are in the default schema of the application that bundles it" do
    boot =
      Element.new("artifact", "boot", "artifact",
        name: "boot",
        attributes: %{"group" => "io.sdmap", "artifact" => "boot-app", "version" => "1.0.0"}
      )

    library =
      Element.new("library", "boot", "pkg:maven/io.sdmap/shop-app@1.0.0",
        name: "shop-app 1.0.0",
        parent: boot.id,
        attributes: %{"group" => "io.sdmap", "artifact" => "shop-app", "version" => "1.0.0"}
      )

    props = "spring.jpa.properties.hibernate.default_schema=sales\n"
    {:ok, {_, jar}} = :zip.create(~c"boot.jar", [{~c"application.properties", props}], [:memory])
    Process.put({:artifact, "boot"}, jar)

    base = input()
    c = analyze(%{base | elements: [boot, library | base.elements]})
    names = c.elements |> Enum.map(&qualified/1) |> MapSet.new()

    assert "sales.product" in names
    assert "shop.orders" in names
  end

  test "a to-many field maps to its join table, its collection table or the target's table" do
    c = analyze(input())

    # @JoinTable with its columns; the inverse side (mappedBy) maps nothing.
    assert maps_of(c, "Product")["product_tag"]["fields"] == [
             %{"field" => "tags", "column" => "product_id"},
             %{"field" => "tags", "column" => "tag_id"}
           ]

    assert table(c, "product_tag").attributes["sql"]["primary_key"] == ["product_id", "tag_id"]
    assert table(c, "product_tag").attributes["sql"]["references"] == ["product", "tag"]
    assert Map.keys(maps_of(c, "Tag")) == ["tag"]

    # Spring Boot names an implicit join table after the owner's table and the field.
    assert maps_of(c, "Invoice")["invoice_labels"]["fields"] == [
             %{"field" => "labels", "column" => "invoice_id"},
             %{"field" => "labels", "column" => "labels_id"}
           ]

    # @ElementCollection: a collection table with the owner's id and the values.
    assert %{"field" => "images", "column" => "images", "declared_in" => @product} in maps_of(
             c,
             "Book"
           )["product_images"]["fields"]

    # @OneToMany with @JoinColumn: the foreign key is in the target's table.
    assert maps_of(c, "Invoice")["attachment"]["fields"] == [
             %{
               "field" => "attachments",
               "column" => "document_id",
               "declared_in" => "io.sdmap.shop.catalog.Document"
             }
           ]

    assert "document_id" in Enum.map(
             table(c, "attachment").attributes["sql"]["columns"],
             & &1["name"]
           )

    # These links are marked as collections; the entity's own table is not.
    assert maps_of(c, "Product")["product_tag"]["collection"] == true
    assert maps_of(c, "Invoice")["attachment"]["collection"] == true
    refute Map.has_key?(maps_of(c, "Product")["product"], "collection")
  end

  test "names the named queries of an entity" do
    c = analyze(input())

    jpa = fn class ->
      id = Enum.find(shop_elements(), &(&1.key == "io.sdmap.shop.catalog." <> class)).id
      Enum.find(c.enrichments, &(&1.element == id)).attributes["jpa"]["named_queries"]
    end

    assert jpa.("Tag") == [
             %{"name" => "Tag.byName", "query" => "select t from Tag t where t.name = :name"}
           ]

    assert [%{"name" => "Attachment.large", "native" => true}] = jpa.("Attachment")
    assert jpa.("Invoice") == [%{"name" => "Invoice.close", "procedure" => "close_invoice"}]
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

  property "the callbacks do not depend on the order of the input elements" do
    expected = canonical(analyze(input(callbacks(), callbacks_elements())))

    check all(
            shuffled <-
              StreamData.constant(callbacks_elements()) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(analyze(input(callbacks(), shuffled))) == expected
    end
  end

  test "reports its progress; the result does not depend on it" do
    test = self()
    in1 = with_flyway()
    report = fn done, total, unit -> send(test, {:progress, done, total, unit}) end

    nested = fn name ->
      fn done, total, unit -> send(test, {:nested, name, done, total, unit}) end
    end

    in2 = %{in1 | progress: report, nested: nested}
    assert canonical(analyze(in2)) == canonical(analyze(in1))
    assert_received {:progress, total, total, "artifacts"}
    assert_received {:nested, _source, entities, entities, "entities"}
  end

  test "skips artifacts without a JAR, such as a Maven module that was not built" do
    input = input()
    unbuilt = SdmapSdk.Element.new("artifact", "app/core", "artifact")

    assert Analyzer.analyze(%{input | elements: [unbuilt | input.elements]}) ==
             Analyzer.analyze(input)
  end
end
