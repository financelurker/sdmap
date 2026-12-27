# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.OrmMapping do
  @moduledoc """
  What JPA's XML mapping files (the files of `SdmapJpa.OrmXml.paths/1`) say
  about the mapping of classes to tables, as the annotations that would
  say the same, laid over the classes before the analyzer reads them.

  From `<entity-mappings>`:

    * `<entity>` (with `name`), `<mapped-superclass>` and `<embeddable>`
      by `class`, which a class name without a package qualifies with the
      file's `<package>`; `access="FIELD|PROPERTY"`; on an entity
      `<table>`, `<secondary-table>`, `<inheritance>`,
      `<discriminator-value>`, `<discriminator-column>`,
      `<attribute-override>`, `<named-query>`, `<named-native-query>` and
      `<named-stored-procedure-query>`;
    * in `<attributes>`, by `name`: `<id>`, `<embedded-id>`, `<basic>`,
      `<version>`, `<many-to-one>`, `<one-to-one>`, `<one-to-many>`,
      `<many-to-many>`, `<element-collection>`, `<embedded>` and
      `<transient>`, with their `<column>`, `<join-column>`,
      `<join-table>`, `<collection-table>`, `<order-column>`,
      `<map-key-column>` and `<attribute-override>`;
    * the file's `<schema>`, for the tables of its classes that name no
      schema, and `<persistence-unit-defaults><schema>`, the default
      schema of the unit;
    * `<named-query>`, `<named-native-query>` and
      `<named-stored-procedure-query>` outside the classes (`queries`, as
      `@NamedQueries` and the like);
    * `target-entity`, `<cascade>`, `orphan-removal` and `fetch` of a
      relation, as `targetEntity`, `cascade`, `orphanRemoval` and `fetch`;
    * `<persistence-unit-metadata><xml-mapping-metadata-complete/>`.

  As in JPA, the XML wins over the annotations: an element of a class
  replaces the annotations of its kind (`<table>` replaces `@Table`), and
  an attribute replaces all JPA annotations of its field. A named query
  of the XML replaces one of the same name. With `metadata-complete="true"`
  on a class, or `<xml-mapping-metadata-complete/>` for all classes, the
  JPA and Hibernate annotations of the class, its fields and its getters
  do not count. A class that several files describe keeps what the first
  says.

  The files are read as `SdmapJpa.OrmXml` reads them (`SdmapXml`, limits);
  `SdmapJpa.OrmXml.read/2` reports a file that cannot be read.
  """

  alias SdmapSdk.{Diagnostic, Element}

  @max_bytes 4 * 1024 * 1024
  @jpa "jakarta.persistence."
  @stripped ["jakarta.persistence.", "javax.persistence.", "org.hibernate.annotations."]
  @persistence ["jakarta.persistence.", "javax.persistence."]

  # The annotations that an element of a class replaces, by the simple
  # name of the annotation the element gives.
  @groups %{
    "Entity" => ["Entity", "MappedSuperclass", "Embeddable"],
    "MappedSuperclass" => ["Entity", "MappedSuperclass", "Embeddable"],
    "Embeddable" => ["Entity", "MappedSuperclass", "Embeddable"],
    "Access" => ["Access"],
    "Table" => ["Table"],
    "SecondaryTables" => ["SecondaryTable", "SecondaryTables"],
    "Inheritance" => ["Inheritance"],
    "DiscriminatorValue" => ["DiscriminatorValue"],
    "DiscriminatorColumn" => ["DiscriminatorColumn"],
    "AttributeOverrides" => ["AttributeOverride", "AttributeOverrides"]
  }

  @queries [
    {"named-query", "NamedQuery", "NamedQueries"},
    {"named-native-query", "NamedNativeQuery", "NamedNativeQueries"},
    {"named-stored-procedure-query", "NamedStoredProcedureQuery", "NamedStoredProcedureQueries"}
  ]

  @to_one %{"many-to-one" => "ManyToOne", "one-to-one" => "OneToOne"}
  @to_many %{"one-to-many" => "OneToMany", "many-to-many" => "ManyToMany"}

  @kinds %{
    "entity" => "Entity",
    "mapped-superclass" => "MappedSuperclass",
    "embeddable" => "Embeddable"
  }

  @typedoc """
  What the files say about a class: the file it is in, whether its
  annotations count (`complete`), whether only the attributes it names
  are mapped (`explicit`, as in Hibernate's files), the annotations of
  the class, the schema of its file, and the annotations of each
  attribute by name.
  """
  @type class_mapping :: %{
          entry: String.t(),
          complete: boolean(),
          explicit: boolean(),
          annotations: [map()],
          schema: String.t() | nil,
          attributes: %{String.t() => [map()]}
        }

  @typedoc """
  What the files say: the classes by name, whether no annotation counts
  (`complete`), and the default schema of the persistence unit.
  """
  @type t :: %{
          classes: %{String.t() => class_mapping()},
          complete: boolean(),
          schema: String.t() | nil,
          queries: [map()]
        }

  @doc "Nothing: no mapping file."
  @spec empty() :: t()
  def empty, do: %{classes: %{}, complete: false, schema: nil, queries: []}

  @doc """
  Reads the mapping files (`%{entry: name in the archive, content:
  bytes}`, in the order of `SdmapJpa.OrmXml.paths/1`); a file that cannot
  be read is left out.
  """
  @spec read([%{entry: String.t(), content: binary()}]) :: t()
  def read(files) do
    Enum.reduce(files, empty(), fn file, acc ->
      case parse(file.content) do
        {:ok, %{name: "entity-mappings"} = root} -> merge(acc, mappings(root, file.entry))
        _ -> acc
      end
    end)
  end

  @doc """
  What JPA's files (`orm`) and Hibernate's (`hbm`, `SdmapJpa.HbmMapping`)
  say together: JPA's for a class that both map.
  """
  @spec combine(t(), t()) :: t()
  def combine(orm, hbm),
    do: %{
      classes: Map.merge(hbm.classes, orm.classes),
      complete: orm.complete,
      schema: orm.schema,
      queries: orm.queries
    }

  @doc """
  The classes (by key) and their methods (by the class's id) with the
  annotations that the XML gives or takes away from the classes
  themselves: kind, access, tables, inheritance, overrides and queries;
  and, where the annotations do not count, without the JPA and Hibernate
  annotations of fields and getters. Runs before `SdmapJpa.Access.apply/2`.
  """
  @spec classes(%{String.t() => Element.t()}, %{String.t() => [Element.t()]}, t()) ::
          {%{String.t() => Element.t()}, %{String.t() => [Element.t()]}}
  def classes(classes, methods, %{classes: by_name, complete: complete}) do
    if by_name == %{} and not complete do
      {classes, methods}
    else
      Enum.reduce(Enum.sort(classes), {classes, methods}, fn {key, class}, {cs, ms} ->
        {class, ms} = overlay(class, by_name[key], complete, ms)
        {Map.put(cs, key, class), ms}
      end)
    end
  end

  defp overlay(class, nil, false, methods), do: {class, methods}
  defp overlay(class, nil, true, methods), do: strip_all(class, methods)

  defp overlay(class, mapping, complete, methods) do
    {class, methods} =
      if complete or mapping.complete, do: strip_all(class, methods), else: {class, methods}

    {overlay_class(class, mapping), methods}
  end

  defp strip_all(class, methods),
    do:
      {strip_class(class), Map.update(methods, class.id, [], &Enum.map(&1, fn m -> strip(m) end))}

  @doc """
  The classes (by key) with the annotations that the XML gives the
  attributes of each: an attribute replaces all JPA annotations of the
  field of its name; where only the named attributes are mapped
  (`explicit`), the other fields are transient. Runs after `SdmapJpa.Access.apply/2`, which makes the
  properties of a class with property access its fields.
  """
  @spec attributes(%{String.t() => Element.t()}, t()) :: %{String.t() => Element.t()}
  def attributes(classes, %{classes: by_name}) do
    Map.new(classes, fn {key, class} ->
      case by_name[key] do
        %{attributes: attributes, explicit: explicit} when attributes != %{} or explicit ->
          {key, with_attributes(class, attributes, explicit)}

        _ ->
          {key, class}
      end
    end)
  end

  defp with_attributes(class, attributes, explicit) do
    fields =
      Enum.map(List.wrap(class.attributes["fields"]), &with_attribute(&1, attributes, explicit))

    %{class | attributes: Map.put(class.attributes, "fields", fields)}
  end

  defp with_attribute(f, attributes, explicit) do
    case attributes[f["name"]] do
      nil when explicit ->
        Map.put(f, "annotations", without_jpa(f["annotations"]) ++ [transient()])

      nil ->
        f

      annotations ->
        Map.put(f, "annotations", without_jpa(f["annotations"]) ++ annotations)
    end
  end

  @doc """
  A warning at `location` for each class the files name that the artifact
  (`classes`, by key) does not have (`mapping_class_unknown`).
  """
  @spec unknown(t(), %{String.t() => Element.t()}, map()) :: [Diagnostic.t()]
  def unknown(%{classes: by_name}, classes, location) do
    for {name, mapping} <- Enum.sort(by_name), not Map.has_key?(classes, name) do
      Diagnostic.warning(
        :mapping_class_unknown,
        "the JPA mapping file #{mapping.entry} maps the class #{name}, which the artifact does not have",
        Map.put(location, "entry", mapping.entry)
      )
    end
  end

  ## Reading

  defp parse(bytes) when byte_size(bytes) > @max_bytes, do: {:error, :too_large}
  defp parse(bytes), do: SdmapXml.parse(bytes)

  defp merge(acc, found) do
    %{
      classes: Map.merge(found.classes, acc.classes),
      complete: acc.complete or found.complete,
      schema: acc.schema || found.schema,
      queries: acc.queries ++ found.queries
    }
  end

  defp mappings(root, entry) do
    package = text(SdmapXml.child_text(root, "package"))
    schema = text(SdmapXml.child_text(root, "schema"))
    access = text(SdmapXml.child_text(root, "access"))
    meta = SdmapXml.children(root, "persistence-unit-metadata")

    classes =
      for element <- root.children,
          Map.has_key?(@kinds, element.name),
          class = qualified(element.attrs["class"], package),
          class != nil,
          reduce: %{} do
        acc -> Map.put_new(acc, class, class_mapping(element, entry, {schema, package}, access))
      end

    %{
      classes: classes,
      complete: Enum.any?(meta, &(SdmapXml.children(&1, "xml-mapping-metadata-complete") != [])),
      queries: queries(root),
      schema:
        Enum.find_value(meta, fn m ->
          Enum.find_value(SdmapXml.children(m, "persistence-unit-defaults"), fn d ->
            text(SdmapXml.child_text(d, "schema"))
          end)
        end)
    }
  end

  defp class_mapping(element, entry, {schema, package}, file_access) do
    kind = @kinds[element.name]

    annotations =
      [ann(kind, %{"name" => text(element.attrs["name"])})] ++
        access(text(element.attrs["access"]) || file_access) ++
        table(element, schema) ++
        secondary_tables(element, schema) ++
        inheritance(element) ++
        discriminator(element) ++
        overrides(element) ++
        queries(element) ++
        own_delete(element)

    attributes =
      for list <- SdmapXml.children(element, "attributes"),
          a <- list.children,
          name = text(a.attrs["name"]),
          name != nil,
          found = attribute(a, schema),
          found != nil,
          reduce: %{} do
        acc -> Map.put_new(acc, name, Enum.map(found, &qualify_target(&1, package)))
      end

    %{
      entry: entry,
      complete: String.trim(element.attrs["metadata-complete"] || "") == "true",
      explicit: false,
      annotations: annotations,
      schema: schema,
      attributes: attributes
    }
  end

  defp access(nil), do: []

  defp access(value) do
    case String.upcase(value) do
      v when v in ["FIELD", "PROPERTY"] ->
        [ann("Access", %{"value" => constant("AccessType", v)})]

      _ ->
        []
    end
  end

  defp table(element, schema) do
    case SdmapXml.children(element, "table") do
      [t | _] -> [ann("Table", table_values(t, schema))]
      [] -> []
    end
  end

  defp secondary_tables(element, schema) do
    case SdmapXml.children(element, "secondary-table") do
      [] ->
        []

      list ->
        [
          ann("SecondaryTables", %{
            "value" => Enum.map(list, &ann("SecondaryTable", table_values(&1, schema)))
          })
        ]
    end
  end

  defp table_values(t, schema),
    do: %{"name" => text(t.attrs["name"]), "schema" => text(t.attrs["schema"]) || schema}

  defp inheritance(element) do
    with [i | _] <- SdmapXml.children(element, "inheritance"),
         s when is_binary(s) <- text(i.attrs["strategy"]) do
      [ann("Inheritance", %{"strategy" => constant("InheritanceType", String.upcase(s))})]
    else
      _ -> []
    end
  end

  defp discriminator(element) do
    value =
      case text(SdmapXml.child_text(element, "discriminator-value")) do
        nil -> []
        v -> [ann("DiscriminatorValue", %{"value" => v})]
      end

    column =
      case SdmapXml.children(element, "discriminator-column") do
        [c | _] -> [ann("DiscriminatorColumn", %{"name" => text(c.attrs["name"])})]
        [] -> []
      end

    value ++ column
  end

  defp overrides(element) do
    case for(
           o <- SdmapXml.children(element, "attribute-override"),
           name = text(o.attrs["name"]),
           name != nil,
           do: ann("AttributeOverride", %{"name" => name, "column" => column_values(o)})
         ) do
      [] -> []
      list -> [ann("AttributeOverrides", %{"value" => list})]
    end
  end

  defp column_values(element) do
    case SdmapXml.children(element, "column") do
      [c | _] ->
        ann(
          "Column",
          Map.merge(written_on(c.attrs, "insertable", "updatable"), %{
            "name" => text(c.attrs["name"]),
            "table" => text(c.attrs["table"])
          })
        )

      [] ->
        ann("Column", %{})
    end
  end

  defp queries(element) do
    for {tag, single, plural} <- @queries,
        list = for(q <- SdmapXml.children(element, tag), v = query(q, single), v != nil, do: v),
        list != [],
        do: ann(plural, %{"value" => list})
  end

  defp query(q, "NamedStoredProcedureQuery") do
    with name when is_binary(name) <- text(q.attrs["name"]),
         p when is_binary(p) <- text(q.attrs["procedure-name"]) do
      ann("NamedStoredProcedureQuery", %{"name" => name, "procedureName" => p})
    else
      _ -> nil
    end
  end

  defp query(q, single) do
    with name when is_binary(name) <- text(q.attrs["name"]),
         text when is_binary(text) <- text(SdmapXml.child_text(q, "query")) do
      ann(single, %{"name" => name, "query" => text})
    else
      _ -> nil
    end
  end

  # The annotations that an element of `<attributes>` gives its field.
  defp attribute(%{name: "id"} = a, _schema) do
    generated = for _ <- SdmapXml.children(a, "generated-value"), do: ann("GeneratedValue", %{})
    [ann("Id", %{})] ++ generated ++ column(a)
  end

  defp attribute(%{name: "embedded-id"} = a, _schema),
    do: [ann("EmbeddedId", %{})] ++ overrides(a)

  defp attribute(%{name: "version"} = a, _schema), do: [ann("Version", %{})] ++ column(a)

  defp attribute(%{name: "basic"} = a, _schema) do
    case text(SdmapXml.child_text(a, "enumerated")) do
      nil -> column(a)
      type -> [ann("Enumerated", %{"value" => %{"constant" => type}})] ++ column(a)
    end
  end

  defp attribute(%{name: "embedded"} = a, _schema), do: [ann("Embedded", %{})] ++ overrides(a)
  defp attribute(%{name: "transient"}, _schema), do: [ann("Transient", %{})]
  defp attribute(%{name: "element-collection"} = a, schema), do: element_collection(a, schema)

  defp attribute(%{name: n} = a, schema) when is_map_key(@to_one, n),
    do: [relation(@to_one[n], a)] ++ join_columns(a) ++ join_table(a, schema)

  defp attribute(%{name: n} = a, schema) when is_map_key(@to_many, n),
    do: [relation(@to_many[n], a)] ++ to_many(a, schema)

  defp attribute(_a, _schema), do: nil

  defp relation(simple, a) do
    target = with t when is_binary(t) <- text(a.attrs["target-entity"]), do: %{"class" => t}

    ann(simple, %{
      "mappedBy" => text(a.attrs["mapped-by"]),
      "targetEntity" => target,
      "cascade" => cascade(a),
      "fetch" => fetch(a),
      "orphanRemoval" => if(a.attrs["orphan-removal"] == "true", do: true)
    })
  end

  defp fetch(a) do
    case a.attrs["fetch"] do
      f when f in ["EAGER", "LAZY"] -> %{"enum" => @jpa <> "FetchType", "constant" => f}
      _ -> nil
    end
  end

  # `<cascade><cascade-all/></cascade>` as `cascade = CascadeType.ALL`.
  defp cascade(a) do
    names =
      for c <- SdmapXml.children(a, "cascade"),
          name <- ~w(all persist merge remove),
          SdmapXml.children(c, "cascade-" <> name) != [],
          do: %{"enum" => @jpa <> "CascadeType", "constant" => String.upcase(name)}

    if names != [], do: names
  end

  # A `target-entity` without a package is in the file's `<package>`.
  defp qualify_target(%{"values" => %{"targetEntity" => %{"class" => t}}} = a, package),
    do: put_in(a, ["values", "targetEntity", "class"], qualified(t, package))

  defp qualify_target(a, _package), do: a

  defp to_many(a, schema),
    do: join_table(a, schema) ++ join_columns(a) ++ list_columns(a)

  defp element_collection(a, schema) do
    table =
      case SdmapXml.children(a, "collection-table") do
        [t | _] ->
          [
            ann(
              "CollectionTable",
              Map.put(table_values(t, schema), "joinColumns", columns(t, "join-column"))
            )
          ]

        [] ->
          []
      end

    [ann("ElementCollection", %{"fetch" => fetch(a)})] ++
      column(a) ++ table ++ list_columns(a) ++ overrides(a)
  end

  defp column(a) do
    case SdmapXml.children(a, "column") do
      [_ | _] -> [column_values(a)]
      [] -> []
    end
  end

  defp join_columns(a) do
    case columns(a, "join-column") do
      [] -> []
      [one] -> [ann("JoinColumn", one["values"])]
      many -> [ann("JoinColumns", %{"value" => many})]
    end
  end

  defp join_table(a, schema) do
    case SdmapXml.children(a, "join-table") do
      [t | _] ->
        values =
          t
          |> table_values(schema)
          |> Map.put("joinColumns", columns(t, "join-column"))
          |> Map.put("inverseJoinColumns", columns(t, "inverse-join-column"))

        [ann("JoinTable", values)]

      [] ->
        []
    end
  end

  defp list_columns(a) do
    for {tag, simple} <- [{"order-column", "OrderColumn"}, {"map-key-column", "MapKeyColumn"}],
        c <- Enum.take(SdmapXml.children(a, tag), 1),
        do: ann(simple, %{"name" => text(c.attrs["name"])})
  end

  defp columns(element, tag) do
    for c <- SdmapXml.children(element, tag),
        do:
          ann(
            "JoinColumn",
            Map.put(
              written_on(c.attrs, "insertable", "updatable"),
              "name",
              text(c.attrs["name"])
            )
          )
  end

  @doc """
  The annotation for a class whose element has SQL of its own for a delete
  (`<sql-delete>`), or only marks its rows as deleted (`<soft-delete>`).
  """
  @spec own_delete(map()) :: [map()]
  def own_delete(element) do
    for {tag, simple} <- [{"sql-delete", "SQLDelete"}, {"soft-delete", "SoftDelete"}],
        SdmapXml.children(element, tag) != [],
        do: %{"type" => "org.hibernate.annotations." <> simple, "values" => %{}}
  end

  @doc "What a column of a mapping file says of whether a save writes it."
  @spec written_on(map(), String.t(), String.t()) :: map()
  def written_on(attrs, insertable, updatable) do
    for {name, attribute} <- [{"insertable", insertable}, {"updatable", updatable}],
        String.trim(attrs[attribute] || "") == "false",
        into: %{},
        do: {name, false}
  end

  ## Overlay

  defp overlay_class(class, mapping) do
    given = mapping.annotations
    replaced = given |> Enum.flat_map(&Map.get(@groups, simple(&1), [])) |> MapSet.new()

    kept =
      for a <- List.wrap(class.attributes["annotations"]),
          not (persistence?(a) and MapSet.member?(replaced, simple(a))),
          do: a

    annotations =
      (kept ++ Enum.reject(given, &query_list?/1))
      |> merge_queries(Enum.filter(given, &query_list?/1))
      |> default_schema(mapping.schema)

    %{class | attributes: Map.put(class.attributes, "annotations", annotations)}
  end

  defp query_list?(a), do: simple(a) in Enum.map(@queries, &elem(&1, 2))

  # The named queries of the annotations, with those of the XML in place
  # of any of the same name.
  defp merge_queries(annotations, []), do: annotations

  defp merge_queries(annotations, given) do
    Enum.reduce(@queries, annotations, fn {_tag, single, plural}, acc ->
      xml = for a <- given, simple(a) == plural, q <- list(a), do: q
      if xml == [], do: acc, else: merge_query_kind(acc, xml, single, plural)
    end)
  end

  defp merge_query_kind(annotations, xml, single, plural) do
    names = MapSet.new(xml, &name/1)

    {own, rest} =
      Enum.split_with(annotations, &(persistence?(&1) and simple(&1) in [single, plural]))

    old =
      for a <- own,
          q <- if(simple(a) == plural, do: list(a), else: [a]),
          not MapSet.member?(names, name(q)),
          do: q

    rest ++ [ann(plural, %{"value" => old ++ xml})]
  end

  defp list(%{"values" => %{"value" => l}}) when is_list(l), do: l
  defp list(_), do: []

  defp name(%{"values" => %{"name" => n}}), do: n
  defp name(_), do: nil

  # The schema of the file for a `@Table` without one.
  defp default_schema(annotations, nil), do: annotations

  defp default_schema(annotations, schema) do
    case Enum.find_index(annotations, &(persistence?(&1) and simple(&1) == "Table")) do
      nil -> add_table(annotations, schema)
      i -> List.update_at(annotations, i, &fill_schema(&1, schema))
    end
  end

  defp add_table(annotations, schema) do
    if Enum.any?(annotations, &(persistence?(&1) and simple(&1) == "Entity")),
      do: annotations ++ [ann("Table", %{"schema" => schema})],
      else: annotations
  end

  defp fill_schema(%{"values" => %{"schema" => s}} = table, _schema)
       when is_binary(s) and s != "",
       do: table

  defp fill_schema(table, schema),
    do: Map.put(table, "values", Map.put(table["values"] || %{}, "schema", schema))

  defp strip_class(class) do
    fields =
      for f <- List.wrap(class.attributes["fields"]),
          do: Map.put(f, "annotations", without(f["annotations"]))

    attributes =
      class.attributes
      |> Map.put("annotations", without(class.attributes["annotations"]))
      |> then(&if(Map.has_key?(&1, "fields"), do: Map.put(&1, "fields", fields), else: &1))

    %{class | attributes: attributes}
  end

  defp strip(method),
    do: %{
      method
      | attributes:
          Map.put(method.attributes, "annotations", without(method.attributes["annotations"]))
    }

  defp without(annotations),
    do: Enum.reject(List.wrap(annotations), &String.starts_with?(&1["type"] || "", @stripped))

  defp without_jpa(annotations), do: Enum.reject(List.wrap(annotations), &persistence?/1)

  defp persistence?(a), do: String.starts_with?(a["type"] || "", @persistence)

  defp simple(a), do: (a["type"] || "") |> String.split(".") |> List.last()

  ## Helpers

  defp ann(simple, values) do
    %{
      "type" => @jpa <> simple,
      "values" => values |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
    }
  end

  defp transient, do: ann("Transient", %{})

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
