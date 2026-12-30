# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.OrmMappingTest do
  use ExUnit.Case, async: true

  alias SdmapJpa.OrmMapping

  @jpa "jakarta.persistence."

  defp file(content, entry \\ "META-INF/orm.xml"),
    do: %{source: "app", entry: entry, content: content}

  defp mappings(body, head \\ "") do
    """
    <entity-mappings xmlns="https://jakarta.ee/xml/ns/persistence/orm" version="3.1">
      <package>p</package>
      #{head}
      #{body}
    </entity-mappings>
    """
  end

  defp ann(simple, values \\ %{}), do: %{"type" => @jpa <> simple, "values" => values}

  defp class(key, annotations, fields) do
    %SdmapSdk.Element{
      id: "class " <> key,
      type: "unit",
      key: key,
      name: key,
      source: "app",
      attributes: %{"annotations" => annotations, "fields" => fields}
    }
  end

  defp field(name, annotations \\ []),
    do: %{"name" => name, "type" => "java.lang.String", "annotations" => annotations}

  defp method(class, name, annotations) do
    %SdmapSdk.Element{
      id: "method " <> name,
      type: "function",
      key: class.key <> "#" <> name <> "()",
      name: name <> "()",
      source: "app",
      parent: class.id,
      attributes: %{"annotations" => annotations}
    }
  end

  defp overlay(classes, xml) do
    mapping = OrmMapping.read([file(xml)])
    by_key = Map.new(classes, &{&1.key, &1})
    {by_key, _methods} = OrmMapping.classes(by_key, %{}, mapping)
    OrmMapping.attributes(by_key, mapping)
  end

  defp annotations(class), do: Enum.map(class.attributes["annotations"], &short/1)

  defp field_annotations(class, name),
    do:
      class.attributes["fields"]
      |> Enum.find(&(&1["name"] == name))
      |> Map.fetch!("annotations")
      |> Enum.map(&short/1)

  defp short(%{"type" => type, "values" => values}),
    do: {type |> String.split(".") |> List.last(), values}

  test "maps a class without annotations as the annotations would" do
    xml =
      mappings("""
      <entity class="Parcel" name="Box" access="FIELD">
        <table name="parcels" schema="ship"/>
        <secondary-table name="parcel_notes"/>
        <inheritance strategy="joined"/>
        <discriminator-column name="kind"/>
        <discriminator-value>P</discriminator-value>
        <attribute-override name="code"><column name="parcel_code"/></attribute-override>
        <named-native-query name="Parcel.all"><query>select * from parcels</query></named-native-query>
        <attributes>
          <id name="id"><column name="parcel_id"/></id>
          <basic name="note"><column name="text" table="parcel_notes" updatable="false"/></basic>
          <many-to-one name="carrier"><join-column name="carrier_ref" insertable="false" updatable="false"/></many-to-one>
          <many-to-many name="tags">
            <join-table name="parcel_tags">
              <join-column name="parcel_ref"/>
              <inverse-join-column name="tag_ref"/>
            </join-table>
            <order-column name="position"/>
          </many-to-many>
          <one-to-many name="items" mapped-by="parcel"/>
          <element-collection name="rates">
            <collection-table name="parcel_rates"><join-column name="parcel_ref"/></collection-table>
            <map-key-column name="zone"/>
          </element-collection>
          <embedded name="size"/>
          <transient name="scratch"/>
        </attributes>
      </entity>
      """)

    names = ~w(id note carrier tags items rates size scratch)
    classes = overlay([class("p.Parcel", [], Enum.map(names, &field/1))], xml)
    parcel = classes["p.Parcel"]

    assert annotations(parcel) == [
             {"Entity", %{"name" => "Box"}},
             {"Access", %{"value" => %{"enum" => @jpa <> "AccessType", "constant" => "FIELD"}}},
             {"Table", %{"name" => "parcels", "schema" => "ship"}},
             {"SecondaryTables",
              %{"value" => [ann("SecondaryTable", %{"name" => "parcel_notes"})]}},
             {"Inheritance",
              %{"strategy" => %{"enum" => @jpa <> "InheritanceType", "constant" => "JOINED"}}},
             {"DiscriminatorValue", %{"value" => "P"}},
             {"DiscriminatorColumn", %{"name" => "kind"}},
             {"AttributeOverrides",
              %{
                "value" => [
                  ann("AttributeOverride", %{
                    "name" => "code",
                    "column" => ann("Column", %{"name" => "parcel_code"})
                  })
                ]
              }},
             {"NamedNativeQueries",
              %{
                "value" => [
                  ann("NamedNativeQuery", %{
                    "name" => "Parcel.all",
                    "query" => "select * from parcels"
                  })
                ]
              }}
           ]

    assert field_annotations(parcel, "id") == [{"Id", %{}}, {"Column", %{"name" => "parcel_id"}}]

    assert field_annotations(parcel, "note") == [
             {"Column", %{"name" => "text", "table" => "parcel_notes", "updatable" => false}}
           ]

    assert field_annotations(parcel, "carrier") == [
             {"ManyToOne", %{}},
             {"JoinColumn",
              %{"name" => "carrier_ref", "insertable" => false, "updatable" => false}}
           ]

    assert field_annotations(parcel, "tags") == [
             {"ManyToMany", %{}},
             {"JoinTable",
              %{
                "name" => "parcel_tags",
                "joinColumns" => [ann("JoinColumn", %{"name" => "parcel_ref"})],
                "inverseJoinColumns" => [ann("JoinColumn", %{"name" => "tag_ref"})]
              }},
             {"OrderColumn", %{"name" => "position"}}
           ]

    assert field_annotations(parcel, "items") == [{"OneToMany", %{"mappedBy" => "parcel"}}]

    assert field_annotations(parcel, "rates") == [
             {"ElementCollection", %{}},
             {"CollectionTable",
              %{
                "name" => "parcel_rates",
                "joinColumns" => [ann("JoinColumn", %{"name" => "parcel_ref"})]
              }},
             {"MapKeyColumn", %{"name" => "zone"}}
           ]

    assert field_annotations(parcel, "size") == [{"Embedded", %{}}]
    assert field_annotations(parcel, "scratch") == [{"Transient", %{}}]
  end

  test "the XML replaces the annotations of its kind, of its attributes, and queries by name" do
    xml =
      mappings("""
      <entity class="Book">
        <table name="books"/>
        <named-query name="Book.a"><query>select b from Book b where b.id = 1</query></named-query>
        <attributes>
          <basic name="title"><column name="book_title"/></basic>
        </attributes>
      </entity>
      """)

    hibernate = %{"type" => "org.hibernate.annotations.Formula", "values" => %{}}

    book =
      class(
        "p.Book",
        [
          ann("Entity"),
          ann("Table", %{"name" => "book"}),
          ann("Cacheable"),
          ann("NamedQuery", %{"name" => "Book.a", "query" => "old"}),
          ann("NamedQuery", %{"name" => "Book.b", "query" => "kept"})
        ],
        [
          field("title", [ann("Column", %{"name" => "title"}), ann("Lob"), hibernate]),
          field("isbn", [ann("Column", %{"name" => "isbn"})])
        ]
      )

    book = overlay([book], xml)["p.Book"]

    assert annotations(book) == [
             {"Cacheable", %{}},
             {"Entity", %{}},
             {"Table", %{"name" => "books"}},
             {"NamedQueries",
              %{
                "value" => [
                  ann("NamedQuery", %{"name" => "Book.b", "query" => "kept"}),
                  ann("NamedQuery", %{
                    "name" => "Book.a",
                    "query" => "select b from Book b where b.id = 1"
                  })
                ]
              }}
           ]

    # The attribute replaces the JPA annotations of its field, not
    # Hibernate's; a field the XML does not name keeps its own.
    assert field_annotations(book, "title") == [
             {"Formula", %{}},
             {"Column", %{"name" => "book_title"}}
           ]

    assert field_annotations(book, "isbn") == [{"Column", %{"name" => "isbn"}}]
  end

  test "reads target-entity in the file's package and the named queries outside the classes" do
    xml =
      mappings("""
      <named-query name="All"><query>select b from Book b</query></named-query>
      <entity class="Book">
        <attributes><many-to-one name="owner" target-entity="Person"/></attributes>
      </entity>
      """)

    book = overlay([class("p.Book", [], [field("owner")])], xml)["p.Book"]

    assert field_annotations(book, "owner") == [
             {"ManyToOne", %{"targetEntity" => %{"class" => "p.Person"}}}
           ]

    assert OrmMapping.read([file(xml)]).queries == [
             ann("NamedQueries", %{
               "value" => [
                 ann("NamedQuery", %{"name" => "All", "query" => "select b from Book b"})
               ]
             })
           ]
  end

  test "reads the cascades, orphan removal and fetch type of a relation" do
    xml =
      mappings("""
      <entity class="Book"><attributes>
        <one-to-many name="pages" orphan-removal="true" fetch="EAGER">
          <cascade><cascade-persist/><cascade-remove/><cascade-detach/></cascade>
        </one-to-many>
      </attributes></entity>
      """)

    book = overlay([class("p.Book", [], [field("pages")])], xml)["p.Book"]
    assert [{"OneToMany", values}] = field_annotations(book, "pages")
    assert values["orphanRemoval"] == true
    assert values["fetch"]["constant"] == "EAGER"
    assert Enum.map(values["cascade"], & &1["constant"]) == ["PERSIST", "REMOVE"]
  end

  test "with metadata-complete, the annotations of a class, its fields and getters do not count" do
    xml =
      mappings("""
      <entity class="Note" metadata-complete="true">
        <attributes><id name="id"/></attributes>
      </entity>
      """)

    hibernate = %{"type" => "org.hibernate.annotations.Formula", "values" => %{}}
    other = %{"type" => "com.example.Audited", "values" => %{}}

    note =
      class("p.Note", [ann("Entity"), ann("Table", %{"name" => "old"}), other], [
        field("id"),
        field("body", [ann("Column", %{"name" => "text"}), hibernate])
      ])

    getter = method(note, "getBody", [ann("Column", %{"name" => "text"}), other])
    mapping = OrmMapping.read([file(xml)])
    {classes, methods} = OrmMapping.classes(%{"p.Note" => note}, %{note.id => [getter]}, mapping)
    note = OrmMapping.attributes(classes, mapping)["p.Note"]

    assert annotations(note) == [{"Audited", %{}}, {"Entity", %{}}]
    assert field_annotations(note, "id") == [{"Id", %{}}]
    assert field_annotations(note, "body") == []
    assert [%{attributes: %{"annotations" => [^other]}}] = methods[note.id]
  end

  test "xml-mapping-metadata-complete applies to every class" do
    xml =
      mappings(
        "",
        "<persistence-unit-metadata><xml-mapping-metadata-complete/></persistence-unit-metadata>"
      )

    classes = overlay([class("p.Plain", [ann("Entity")], [field("id", [ann("Id")])])], xml)
    assert annotations(classes["p.Plain"]) == []
    assert field_annotations(classes["p.Plain"], "id") == []
  end

  test "the schema of a file is the default of its tables; the unit's is read" do
    xml =
      mappings(
        """
        <entity class="A"/>
        <entity class="B"><table name="b" schema="own"/></entity>
        <entity class="C"/>
        <mapped-superclass class="Base"/>
        """,
        """
        <persistence-unit-metadata>
          <persistence-unit-defaults><schema>unit</schema></persistence-unit-defaults>
        </persistence-unit-metadata>
        <schema>file</schema>
        """
      )

    classes =
      overlay(
        [
          class("p.A", [], []),
          class("p.B", [], []),
          class("p.C", [ann("Entity"), ann("Table", %{"name" => "c"})], []),
          class("p.Base", [], [])
        ],
        xml
      )

    assert {"Table", %{"schema" => "file"}} in annotations(classes["p.A"])
    assert {"Table", %{"name" => "b", "schema" => "own"}} in annotations(classes["p.B"])
    assert {"Table", %{"name" => "c", "schema" => "file"}} in annotations(classes["p.C"])
    assert annotations(classes["p.Base"]) == [{"MappedSuperclass", %{}}]
    assert OrmMapping.read([file(xml)]).schema == "unit"
  end

  test "the first file that maps a class wins; unknown classes are reported" do
    first = mappings(~s(<entity class="A"><table name="first"/></entity>))

    second =
      mappings("""
      <entity class="A"><table name="second"/></entity>
      <entity class="Missing"/>
      """)

    mapping = OrmMapping.read([file(first), file(second, "META-INF/extra.xml"), file("<broken")])
    classes = %{"p.A" => class("p.A", [], [])}
    {classes, _} = OrmMapping.classes(classes, %{}, mapping)

    assert {"Table", %{"name" => "first"}} in annotations(classes["p.A"])

    assert [warning] = OrmMapping.unknown(mapping, classes)
    assert warning.code == :mapping_class_unknown

    assert warning.location ==
             %{"source" => "app", "item" => "artifact", "entry" => "META-INF/extra.xml"}

    assert warning.message =~ "p.Missing"
  end

  test "nothing to do without mapping files" do
    classes = %{"p.A" => class("p.A", [ann("Entity")], [])}
    assert OrmMapping.classes(classes, %{}, OrmMapping.empty()) == {classes, %{}}
    assert OrmMapping.attributes(classes, OrmMapping.empty()) == classes
  end
end
