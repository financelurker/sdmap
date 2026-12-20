# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.OrmXmlTest do
  use ExUnit.Case, async: true

  alias SdmapJpa.OrmXml

  @location %{"source" => "app", "item" => "artifact"}

  defp file(entry, content), do: %{entry: entry, content: content}

  test "reads orm.xml and the mapping files that persistence.xml names, each once" do
    persistence = """
    <persistence xmlns="https://jakarta.ee/xml/ns/persistence">
      <persistence-unit name="a">
        <mapping-file>META-INF/extra.xml</mapping-file>
        <mapping-file>/META-INF/orm.xml</mapping-file>
      </persistence-unit>
    </persistence>
    """

    assert OrmXml.paths(persistence) == ["META-INF/orm.xml", "META-INF/extra.xml"]
    assert OrmXml.paths(nil) == ["META-INF/orm.xml"]
    assert OrmXml.paths("<broken") == ["META-INF/orm.xml"]
  end

  test "reads default listeners, listeners per class, exclusions and callbacks" do
    orm = """
    <entity-mappings xmlns="https://jakarta.ee/xml/ns/persistence/orm">
      <package>p</package>
      <persistence-unit-metadata>
        <persistence-unit-defaults>
          <entity-listeners>
            <entity-listener class="Trail"><post-persist method-name="stamp"/></entity-listener>
            <entity-listener class="q.Other"/>
          </entity-listeners>
        </persistence-unit-defaults>
      </persistence-unit-metadata>
      <entity class="Book">
        <entity-listeners>
          <entity-listener class="BookListener">
            <pre-remove method-name="check"/>
            <post-load method-name="check"/>
          </entity-listener>
        </entity-listeners>
        <exclude-default-listeners/>
        <pre-update method-name="touch"/>
      </entity>
      <mapped-superclass class="q.Base">
        <exclude-superclass-listeners/>
      </mapped-superclass>
    </entity-mappings>
    """

    assert {found, []} = OrmXml.read([file("META-INF/orm.xml", orm)], @location)

    assert found.defaults == [
             %{class: "p.Trail", callbacks: [{"stamp", "PostPersist"}]},
             %{class: "q.Other", callbacks: []}
           ]

    assert found.classes["p.Book"] == %{
             listeners: [
               %{
                 class: "p.BookListener",
                 callbacks: [{"check", "PreRemove"}, {"check", "PostLoad"}]
               }
             ],
             exclude_default: true,
             exclude_superclass: false,
             callbacks: [{"touch", "PreUpdate"}]
           }

    assert %{listeners: nil, exclude_superclass: true} = found.classes["q.Base"]
  end

  test "the first file that describes a class or defaults wins" do
    first =
      ~s(<entity-mappings><entity class="a.B"><pre-persist method-name="x"/></entity></entity-mappings>)

    second =
      ~s(<entity-mappings><persistence-unit-metadata><persistence-unit-defaults><entity-listeners>) <>
        ~s(<entity-listener class="a.L"/></entity-listeners></persistence-unit-defaults>) <>
        ~s(</persistence-unit-metadata><entity class="a.B"><pre-persist method-name="y"/></entity>) <>
        ~s(</entity-mappings>)

    assert {found, []} = OrmXml.read([file("one", first), file("two", second)], @location)
    assert found.classes["a.B"].callbacks == [{"x", "PrePersist"}]
    assert found.defaults == [%{class: "a.L", callbacks: []}]
  end

  test "a file that cannot be read is reported without its content and left out" do
    bomb = ~s(<!DOCTYPE m [<!ENTITY a "secret">]><entity-mappings>&a;</entity-mappings>)
    files = [file("META-INF/orm.xml", bomb), file("META-INF/b.xml", "<entity-mappings><x>")]

    assert {found, [w1, w2]} = OrmXml.read(files, @location)
    assert found == OrmXml.empty()
    assert w1.code == :mapping_file_unreadable
    assert w1.location["entry"] == "META-INF/orm.xml"
    assert w1.message =~ "entity_declaration"
    refute w1.message =~ "secret"
    assert w2.message =~ "malformed"
  end

  test "another root element says nothing" do
    assert {found, []} = OrmXml.read([file("x", "<beans/>")], @location)
    assert found == OrmXml.empty()
  end
end
