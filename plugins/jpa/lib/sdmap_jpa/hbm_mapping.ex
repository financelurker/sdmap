# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.HbmMapping do
  @moduledoc """
  What Hibernate's XML mapping files (`*.hbm.xml`) say about the mapping
  of classes to tables, in the form of `SdmapJpa.OrmMapping`: as the JPA
  annotations that would say the same.

  The files are all entries of the classpath whose name ends with
  `.hbm.xml`, in the order of their names: which ones Hibernate loads is
  mostly set in code (`setMappingResources`), which SDMap does not run. They
  are untrusted and read with `SdmapXml` (no entities, no external DTDs,
  limits); a file larger than 4 MiB or one that cannot be read gives the
  warning `mapping_file_unreadable` and is left out.

  From `<hibernate-mapping>` (with `package`, `schema` and
  `default-access`):

    * `<class>` (`name`, `entity-name`, `table`, `schema`,
      `discriminator-value`) as an entity, with `<discriminator>`, its
      `<query>` and `<sql-query>`, `<sql-delete>`, and `<join>` as a
      secondary table;
    * `<subclass>`, `<joined-subclass>` and `<union-subclass>` inside it,
      as entities of a `SINGLE_TABLE`, `JOINED` or `TABLE_PER_CLASS`
      hierarchy;
    * of each class: `<id>`, `<composite-id>` (its `<key-property>` and
      `<key-many-to-one>`), `<property>`, `<version>`, `<timestamp>`,
      `<many-to-one>`, `<component>`, inside `<natural-id>`,
      `<properties>` and `<join>` too, and the collections `<set>`,
      `<bag>`, `<idbag>`, `<list>`, `<map>`, `<array>` and
      `<primitive-array>` with `<key>`, `<one-to-many>`,
      `<many-to-many>`, `<element>` or `<composite-element>`,
      `<list-index>`, `<index>` and `<map-key>`; an `inverse` collection
      maps nothing, as `mappedBy` does.

  Unlike JPA, Hibernate maps only the properties a file names, so the
  other fields of a class it maps are transient (`explicit`). Access is
  by property, as in Hibernate, unless `default-access` or `access` says
  `field`. A `<one-to-one>` shares the primary key and has no column of
  its own; it is left out.
  """

  alias SdmapSdk.Diagnostic

  @max_bytes 4 * 1024 * 1024
  @jpa "jakarta.persistence."

  @collections ~w(set bag idbag list map array primitive-array)
  @subclasses %{
    "subclass" => nil,
    "joined-subclass" => "JOINED",
    "union-subclass" => "TABLE_PER_CLASS"
  }
  @groups ~w(natural-id properties)

  @doc "Whether `path`, an entry of an archive, is a Hibernate mapping file."
  @spec file?(String.t()) :: boolean()
  def file?(path), do: String.ends_with?(path, ".hbm.xml")

  @doc """
  Reads the mapping files (`%{entry: name in the archive, content:
  bytes}`, in that order) into what they say, with a warning at
  `location` for each that cannot be read.
  """
  @spec read([%{entry: String.t(), content: binary()}], map()) ::
          {SdmapJpa.OrmMapping.t(), [Diagnostic.t()]}
  def read(files, location) do
    Enum.reduce(files, {SdmapJpa.OrmMapping.empty(), []}, fn file, {acc, diagnostics} ->
      case parse(file.content) do
        {:ok, %{name: "hibernate-mapping"} = root} ->
          {%{acc | classes: Map.merge(mappings(root, file.entry), acc.classes)}, diagnostics}

        {:ok, _other} ->
          {acc, diagnostics}

        {:error, reason} ->
          warning =
            Diagnostic.warning(
              :mapping_file_unreadable,
              "the Hibernate mapping file #{file.entry} cannot be read (#{reason})",
              Map.put(location, "entry", file.entry)
            )

          {acc, diagnostics ++ [warning]}
      end
    end)
  end

  defp parse(bytes) when byte_size(bytes) > @max_bytes, do: {:error, :too_large}
  defp parse(bytes), do: SdmapXml.parse(bytes)

  defp mappings(root, entry) do
    file = %{
      entry: entry,
      package: text(root.attrs["package"]),
      schema: text(root.attrs["schema"]),
      access: text(root.attrs["default-access"])
    }

    for element <- root.children,
        element.name == "class" or Map.has_key?(@subclasses, element.name),
        {name, mapping} <- class(element, file, nil),
        reduce: %{} do
      acc -> Map.put_new(acc, name, mapping)
    end
  end

  # The class of `element` and its subclasses; `strategy` is the
  # inheritance of the hierarchy it is a subclass in, or nil for a root.
  defp class(element, file, strategy) do
    case qualified(element.attrs["name"], file.package) do
      nil ->
        []

      name ->
        subclasses = for c <- element.children, Map.has_key?(@subclasses, c.name), do: c
        own = own_strategy(element, subclasses)
        access = text(element.attrs["access"]) || file.access

        annotations =
          [ann("Entity", %{"name" => text(element.attrs["entity-name"])})] ++
            access(access) ++
            table(element, file) ++
            inheritance(own) ++
            discriminator(element) ++
            secondary_tables(element, file) ++
            queries(element) ++
            SdmapJpa.OrmMapping.own_delete(element) ++ immutable(element)

        mapping = %{
          entry: file.entry,
          complete: false,
          explicit: true,
          annotations: annotations,
          schema: file.schema,
          attributes: attributes(element, file, nil)
        }

        [{name, mapping} | Enum.flat_map(subclasses, &class(&1, file, own || strategy))]
    end
  end

  defp immutable(element) do
    if String.trim(element.attrs["mutable"] || "") == "false",
      do: [%{"type" => "org.hibernate.annotations.Immutable", "values" => %{}}],
      else: []
  end

  # The strategy a root class gives its hierarchy, by its subclasses.
  defp own_strategy(element, subclasses) do
    if element.name == "class",
      do: Enum.find_value(subclasses, &@subclasses[&1.name])
  end

  defp access(nil), do: [ann("Access", %{"value" => constant("AccessType", "PROPERTY")})]

  defp access(value) do
    case String.downcase(value) do
      "field" -> [ann("Access", %{"value" => constant("AccessType", "FIELD")})]
      _ -> access(nil)
    end
  end

  defp table(%{name: "subclass"}, _file), do: []

  defp table(element, file) do
    case {text(element.attrs["table"]), text(element.attrs["schema"]) || file.schema} do
      {nil, nil} -> []
      {name, schema} -> [ann("Table", %{"name" => name, "schema" => schema})]
    end
  end

  defp inheritance(nil), do: []

  defp inheritance(strategy),
    do: [ann("Inheritance", %{"strategy" => constant("InheritanceType", strategy)})]

  defp discriminator(element) do
    value =
      case text(element.attrs["discriminator-value"]) do
        nil -> []
        v -> [ann("DiscriminatorValue", %{"value" => v})]
      end

    column =
      case SdmapXml.children(element, "discriminator") do
        [d | _] -> [ann("DiscriminatorColumn", %{"name" => column_name(d)})]
        [] -> []
      end

    value ++ column
  end

  defp secondary_tables(element, file) do
    tables =
      for j <- SdmapXml.children(element, "join"),
          name = text(j.attrs["table"]),
          name != nil,
          do:
            ann("SecondaryTable", %{
              "name" => name,
              "schema" => text(j.attrs["schema"]) || file.schema
            })

    if tables == [], do: [], else: [ann("SecondaryTables", %{"value" => tables})]
  end

  defp queries(element) do
    for {tag, single, plural} <- [
          {"query", "NamedQuery", "NamedQueries"},
          {"sql-query", "NamedNativeQuery", "NamedNativeQueries"}
        ],
        list =
          for(
            q <- SdmapXml.children(element, tag),
            name = text(q.attrs["name"]),
            query = text(q.text),
            name != nil and query != nil,
            do: ann(single, %{"name" => name, "query" => query})
          ),
        list != [],
        do: ann(plural, %{"value" => list})
  end

  ## Attributes

  # The annotations of the properties of a class, by name; `table` is the
  # secondary table of a `<join>`.
  defp attributes(element, file, table) do
    Enum.reduce(element.children, %{}, fn child, acc ->
      Map.merge(attribute(child, file, table), acc)
    end)
  end

  defp attribute(%{name: "join"} = j, file, _table),
    do: attributes(j, file, text(j.attrs["table"]))

  defp attribute(%{name: n} = g, file, table) when n in @groups, do: attributes(g, file, table)

  # Without a name, the key properties are the class's own; with one, the
  # id is an embedded one.
  defp attribute(%{name: "composite-id"} = c, _file, _table) do
    case text(c.attrs["name"]) do
      nil ->
        for k <- c.children,
            k.name in ["key-property", "key-many-to-one"],
            name = text(k.attrs["name"]),
            name != nil,
            into: %{},
            do: {name, [ann("Id", %{}) | key(k)]}

      name ->
        %{name => [ann("EmbeddedId", %{}) | overrides(c)]}
    end
  end

  defp attribute(a, file, table) do
    with name when is_binary(name) <- text(a.attrs["name"]),
         annotations when is_list(annotations) <- property(a, file, table) do
      %{name => annotations}
    else
      _ -> %{}
    end
  end

  # The code sets an `assigned` id itself, as it does without a generator.
  defp property(%{name: "id"} = a, _file, _table) do
    generated =
      for g <- SdmapXml.children(a, "generator"),
          g.attrs["class"] != "assigned",
          do: ann("GeneratedValue", %{})

    [ann("Id", %{}) | generated] ++ column(a)
  end

  defp property(%{name: n} = a, _file, table) when n in ["version", "timestamp"],
    do: [ann("Version", %{}) | column(a, table)]

  defp property(%{name: "property"} = a, _file, table), do: column(a, table)

  defp property(%{name: "many-to-one"} = a, _file, _table),
    do: [
      ann("ManyToOne", fetch(a)),
      ann("JoinColumn", Map.put(written_on(a), "name", column_name(a)))
    ]

  defp property(%{name: "one-to-one"}, _file, _table), do: [ann("Transient", %{})]

  defp property(%{name: n} = a, _file, _table) when n in ["component", "dynamic-component"],
    do: [ann("Embedded", %{}) | overrides(a)]

  defp property(%{name: n} = a, file, _table) when n in @collections, do: collection(a, file)
  defp property(_a, _file, _table), do: nil

  defp key(%{name: "key-property"} = k), do: column(k)
  defp key(k), do: [ann("ManyToOne", fetch(k)), ann("JoinColumn", %{"name" => column_name(k)})]

  # Unlike JPA, these files load a to-one relation late by default.
  defp fetch(a) do
    eager? = a.attrs["lazy"] == "false" or a.attrs["fetch"] == "join"
    %{"fetch" => %{"constant" => if(eager?, do: "EAGER", else: "LAZY")}}
  end

  # The columns of a component's properties, as overrides of the
  # embeddable's.
  defp overrides(element) do
    list =
      for p <- element.children,
          p.name in ["property", "key-property"],
          name = text(p.attrs["name"]),
          column = column_name(p) || if(written_on(p) != %{}, do: name),
          name != nil and column != nil,
          do:
            ann("AttributeOverride", %{
              "name" => name,
              "column" => ann("Column", Map.put(written_on(p), "name", column))
            })

    if list == [], do: [], else: [ann("AttributeOverrides", %{"value" => list})]
  end

  defp column(a, table \\ nil) do
    case {column_name(a), written_on(a)} do
      {nil, on} when on == %{} -> []
      {name, on} -> [ann("Column", Map.merge(on, %{"name" => name, "table" => table}))]
    end
  end

  defp collection(a, file) do
    key = Enum.find_value(SdmapXml.children(a, "key"), &column_name/1)

    table = %{
      "name" => text(a.attrs["table"]),
      "schema" => text(a.attrs["schema"]) || file.schema
    }

    inverse? = String.trim(a.attrs["inverse"] || "") == "true"
    join = if key, do: [ann("JoinColumn", %{"name" => key})], else: []

    relation(child(a, "one-to-many"), child(a, "many-to-many"), inverse?, join, table, a) ++
      index(a)
  end

  defp relation(%{}, _mm, true, _join, _table, _a),
    do: [ann("OneToMany", %{"mappedBy" => "inverse"})]

  defp relation(%{}, _mm, false, join, _table, _a), do: [ann("OneToMany", %{}) | join]

  defp relation(nil, %{}, true, _join, _table, _a),
    do: [ann("ManyToMany", %{"mappedBy" => "inverse"})]

  defp relation(nil, %{} = mm, false, join, table, _a) do
    inverse = if c = column_name(mm), do: [ann("JoinColumn", %{"name" => c})], else: []
    values = Map.merge(table, %{"joinColumns" => join, "inverseJoinColumns" => inverse})
    [ann("ManyToMany", %{}), ann("JoinTable", values)]
  end

  defp relation(nil, nil, _inverse?, join, table, a) do
    column = if element = child(a, "element"), do: column(element), else: []

    [ann("ElementCollection", %{}), ann("CollectionTable", Map.put(table, "joinColumns", join))] ++
      column
  end

  # The column of a map's key (`<map-key>`, `<index>`) or a list's index
  # (`<list-index>`, `<index>`).
  defp index(%{name: "map"} = a), do: index_column(a, ["map-key", "index"], "MapKeyColumn")
  defp index(a), do: index_column(a, ["list-index", "index"], "OrderColumn")

  defp index_column(a, tags, simple) do
    case Enum.find_value(tags, &(child(a, &1) && column_name(child(a, &1)))) do
      nil -> []
      c -> [ann(simple, %{"name" => c})]
    end
  end

  defp child(element, name), do: List.first(SdmapXml.children(element, name))

  # The column of an element: its `column` attribute, else its first
  # `<column name>`.
  # Of a property, or of its `<column>`s; Hibernate reads it at the property.
  defp written_on(element),
    do: SdmapJpa.OrmMapping.written_on(element.attrs, "insert", "update")

  defp column_name(element) do
    text(element.attrs["column"]) ||
      Enum.find_value(SdmapXml.children(element, "column"), &text(&1.attrs["name"]))
  end

  ## Helpers

  defp ann(simple, values) do
    %{
      "type" => @jpa <> simple,
      "values" => values |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
    }
  end

  defp constant(enum, value), do: %{"enum" => @jpa <> enum, "constant" => value}

  defp text(nil), do: nil

  defp text(s) do
    case String.trim(s) do
      "" -> nil
      t -> t
    end
  end

  defp qualified(nil, _package), do: nil

  defp qualified(class, package) do
    case text(class) do
      nil ->
        nil

      name ->
        if String.contains?(name, ".") or package == nil, do: name, else: package <> "." <> name
    end
  end
end
