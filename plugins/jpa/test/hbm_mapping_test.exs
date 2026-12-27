# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.HbmMappingTest do
  use ExUnit.Case, async: true

  alias SdmapJpa.HbmMapping

  @jpa "jakarta.persistence."

  defp read(body) do
    xml = ~s(<hibernate-mapping package="p" schema="s">#{body}</hibernate-mapping>)
    HbmMapping.read([%{entry: "p/A.hbm.xml", content: xml}], %{"source" => "app"})
  end

  defp short(annotations),
    do:
      Enum.map(annotations, fn a -> {String.replace_prefix(a["type"], @jpa, ""), a["values"]} end)

  test "maps classes, hierarchies, properties and collections explicitly" do
    {mapping, []} =
      read("""
      <class name="A" table="a">
        <id name="id"><column name="a_id"/></id>
        <discriminator column="kind"/>
        <many-to-one name="owner" column="owner_ref"/>
        <one-to-one name="twin"/>
        <bag name="tags" table="a_tags">
          <key column="a_ref"/><many-to-many class="Tag" column="tag_ref"/>
        </bag>
        <set name="items" inverse="true"><key column="a_ref"/><one-to-many class="Item"/></set>
        <subclass name="B" discriminator-value="b"><property name="size"/></subclass>
      </class>
      <class name="q.C" table="c">
        <union-subclass name="D" table="d"/>
      </class>
      """)

    a = mapping.classes["p.A"]
    assert a.explicit

    assert short(a.annotations) == [
             {"Entity", %{}},
             {"Access",
              %{"value" => %{"enum" => @jpa <> "AccessType", "constant" => "PROPERTY"}}},
             {"Table", %{"name" => "a", "schema" => "s"}},
             {"DiscriminatorColumn", %{"name" => "kind"}}
           ]

    assert short(a.attributes["id"]) == [{"Id", %{}}, {"Column", %{"name" => "a_id"}}]
    assert short(a.attributes["twin"]) == [{"Transient", %{}}]
    assert short(a.attributes["items"]) == [{"OneToMany", %{"mappedBy" => "inverse"}}]

    assert [{"ManyToMany", %{}}, {"JoinTable", table}] = short(a.attributes["tags"])
    assert table["name"] == "a_tags" and table["schema"] == "s"
    assert [%{"values" => %{"name" => "a_ref"}}] = table["joinColumns"]
    assert [%{"values" => %{"name" => "tag_ref"}}] = table["inverseJoinColumns"]

    assert short(mapping.classes["p.B"].annotations) |> Enum.take(-1) == [
             {"DiscriminatorValue", %{"value" => "b"}}
           ]

    assert {"Inheritance",
            %{
              "strategy" => %{
                "enum" => @jpa <> "InheritanceType",
                "constant" => "TABLE_PER_CLASS"
              }
            }} in short(mapping.classes["q.C"].annotations)

    assert {"Table", %{"name" => "d", "schema" => "s"}} in short(
             mapping.classes["p.D"].annotations
           )
  end

  test "tells a generated id and the version" do
    {mapping, []} =
      read("""
      <class name="A"><id name="id"><generator class="native"/></id><version name="v"/></class>
      <class name="B"><id name="id"><generator class="assigned"/></id></class>
      """)

    a = mapping.classes["p.A"].attributes
    assert [{"Id", %{}}, {"GeneratedValue", %{}} | _] = short(a["id"])
    assert [{"Version", %{}} | _] = short(a["v"])
    refute List.keymember?(short(mapping.classes["p.B"].attributes["id"]), "GeneratedValue", 0)
  end

  test "tells which properties a save does not write" do
    {mapping, []} =
      read("""
      <class name="A" mutable="false"><id name="id"/>
        <property name="made" update="false"/>
        <property name="sum" column="total" insert="false" update="false"/>
        <many-to-one name="owner" column="owner_ref" update="false"/>
        <component name="place"><property name="city" update="false"/></component>
        <property name="note" update="true"/>
      </class>
      """)

    %{annotations: annotations, attributes: a} = mapping.classes["p.A"]
    assert List.last(annotations)["type"] == "org.hibernate.annotations.Immutable"
    assert [{"Column", %{"updatable" => false}}] = short(a["made"])

    assert [{"Column", %{"name" => "total", "insertable" => false, "updatable" => false}}] =
             short(a["sum"])

    assert {"JoinColumn", %{"name" => "owner_ref", "updatable" => false}} in short(a["owner"])
    assert [_, {"AttributeOverrides", %{"value" => [%{"values" => city}]}}] = short(a["place"])
    assert %{"name" => "city", "column" => %{"values" => %{"updatable" => false}}} = city
    assert short(a["note"]) == []
  end

  test "tells SQL of its own for a delete, of a subclass too" do
    {mapping, []} =
      read("""
      <class name="A"><id name="id"/><sql-delete>update a set gone = 1 where id = ?</sql-delete></class>
      <class name="B"><id name="id"/>
        <joined-subclass name="C"><key column="id"/><sql-delete>call c_gone(?)</sql-delete></joined-subclass>
      </class>
      """)

    own = %{"type" => "org.hibernate.annotations.SQLDelete", "values" => %{}}

    for {name, own?} <- [{"p.A", true}, {"p.B", false}, {"p.C", true}],
        do: assert(own in mapping.classes[name].annotations == own?)
  end

  test "reads composite ids, components, joins, maps and queries" do
    {mapping, []} =
      read("""
      <class name="E" table="e">
        <composite-id>
          <key-property name="code" column="e_code"/>
          <key-many-to-one name="shop" column="shop_ref"/>
        </composite-id>
        <component name="address"><property name="city" column="town"/></component>
        <join table="e_extra"><key column="e_ref"/><property name="note" column="text"/></join>
        <map name="prices" table="e_prices">
          <key column="e_ref"/><map-key column="currency" type="string"/><element column="amount" type="big_decimal"/>
        </map>
        <query name="E.all">from E</query>
        <sql-query name="E.raw">select * from e</sql-query>
      </class>
      <class name="F"><composite-id name="key" class="FKey"><key-property name="a" column="f_a"/></composite-id></class>
      """)

    e = mapping.classes["p.E"]
    assert short(e.attributes["code"]) == [{"Id", %{}}, {"Column", %{"name" => "e_code"}}]

    assert short(e.attributes["shop"]) == [
             {"Id", %{}},
             {"ManyToOne", %{"fetch" => %{"constant" => "LAZY"}}},
             {"JoinColumn", %{"name" => "shop_ref"}}
           ]

    assert [{"Embedded", %{}}, {"AttributeOverrides", %{"value" => [city]}}] =
             short(e.attributes["address"])

    assert city["values"]["name"] == "city"
    assert short(e.attributes["note"]) == [{"Column", %{"name" => "text", "table" => "e_extra"}}]

    assert [{"ElementCollection", %{}}, {"CollectionTable", %{"name" => "e_prices"}}, _, _] =
             short(e.attributes["prices"])
             |> Enum.map(fn {k, v} -> {k, Map.take(v, ["name"])} end)

    assert {"MapKeyColumn", %{"name" => "currency"}} in short(e.attributes["prices"])
    kinds = e.annotations |> short() |> Enum.map(&elem(&1, 0))
    assert ["SecondaryTables", "NamedQueries", "NamedNativeQueries"] -- kinds == []

    assert [{"EmbeddedId", %{}}, {"AttributeOverrides", _}] =
             short(mapping.classes["p.F"].attributes["key"])
  end

  test "an unreadable file is reported and left out" do
    {mapping, [warning]} =
      HbmMapping.read([%{entry: "x.hbm.xml", content: "<broken"}], %{"source" => "app"})

    assert mapping.classes == %{}
    assert warning.code == :mapping_file_unreadable
    assert HbmMapping.file?("a/B.hbm.xml") and not HbmMapping.file?("a/orm.xml")
  end
end
