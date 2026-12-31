# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Joins do
  @moduledoc """
  The entities and collections that a JPQL or HQL statement reaches through
  associations, by its joins and by the paths that it uses: `join o.customer
  c` and `where o.customer.name = …` reach the class of the field `customer`
  of the entity behind `o`, `join fetch o.lines` the element type of the
  collection `lines` (for a map, its values) and the collection itself, whose
  join or collection table it reads. A path may follow the alias of a join
  (`join o.customer c join c.address a`), go through embedded fields
  (`o.billing.country`) or be the root of a sub-query (`from o.lines l`).

  A path reads the table of an association that it goes through. One that
  ends at a to-one association, or at the key of its entity, needs only the
  foreign key in the table before it (`o.customer = ?1`, `o.customer.id`),
  unless the association is the inverse side (`mappedBy`), whose table has no
  such key, or the value selected. One that ends at a collection (`size(o.lines)`)
  reads its join or collection table, or else that of the elements.

  The roots are the entities of the `FROM` clauses of the statement and its
  sub-queries (`SdmapSql.Query.sources/1`; a query without `SELECT`, such as
  HQL's `from Order o join o.lines`, counts as one), and what an `UPDATE` or
  `DELETE` changes; a sub-query sees the aliases of the query around it. A path that
  starts with no alias starts at the root if there is only one. Each table reached is
  reported with the root entity and the path of fields it is reached by. A
  segment whose field the index does not know ends the path.
  """

  alias SdmapSpring.Java

  @typedoc """
  How a path reaches a table: the class name of the statement's root entity
  and the path of fields from it (`availabilities.prices`).
  """
  @type via :: {String.t(), String.t()}

  @typedoc """
  What a path reaches: an entity by its class name; a collection field of an
  entity (`{:collection, class, field, via}`), whose join or collection table
  the `maps` links of the class name; or what tells the elements of one
  (`{:elements, class, field, type, via}`), the table of the collection or
  else of the class `type`; each with how.
  """
  @type reached ::
          {:entity, String.t(), via()}
          | {:collection, String.t(), String.t(), via()}
          | {:elements, String.t(), String.t(), String.t(), via()}

  @typedoc """
  The classes (`java`), the class names of entities by their entity and class
  names (`keys`), and what gives the key fields of an entity (`key_of`).
  """
  @type entities :: %{
          java: Java.t(),
          keys: %{String.t() => String.t()},
          key_of: (String.t() -> [String.t()])
        }

  @doc """
  What the statement and its sub-queries reach through associations, first
  by its joins, in their order, then by its other paths, without duplicates.
  """
  @spec reached(entities(), String.t()) :: [reached()]
  def reached(entities, text) do
    text = plain(text)
    {roots, found, aliases} = named(entities, SdmapSql.Query.sources(text))

    only =
      case roots do
        [{_a, key, _name}] when key != nil -> {key, key, []}
        _ -> nil
      end

    used =
      for {[first | fields] = path, whole?} <- text |> SdmapSql.Query.paths() |> Enum.uniq(),
          {start, fields} = if(aliases[first], do: {aliases[first], fields}, else: {only, path}),
          start != nil,
          do: through(entities, start, fields, whole?)

    [Enum.reverse(found) | used] |> Enum.concat() |> Enum.uniq()
  end

  @doc """
  The entities (class names) that a statement selects as they are, such as those
  behind `o` and `o.customer` in `select o, o.customer from Order o`.
  """
  @spec selected(entities(), String.t()) :: [String.t()]
  def selected(entities, text) do
    case SdmapSql.Query.select(text) do
      %{constructor: nil} = select -> selected_by(entities, select)
      _ -> []
    end
  end

  defp selected_by(entities, select) do
    {roots, _found, aliases} = named(entities, [select])

    # Without `SELECT`, all entities of the `FROM` clause.
    paths =
      if select.items == [],
        do: for({a, key, _name} <- roots, key != nil, do: [a]),
        else: for(%{paths: [path], expression: nil} <- select.items, do: path)

    for [first | fields] <- paths,
        {key, _root, _prefix} <- [aliases[first]],
        entity = entities.keys[type_at(entities.java, key, fields)],
        entity != nil,
        uniq: true,
        do: entity
  end

  # The entities that a statement names in its clauses, what its joins reach, and
  # what its aliases stand for.
  defp named(entities, sources) do
    roots =
      for %{from: from} <- sources, %{name: name, alias: a} <- from do
        {a || List.last(name), entities.keys[Enum.join(name, ".")], name}
      end

    aliases =
      for {a, key, _name} <- roots,
          key != nil,
          reduce: %{},
          do: (acc -> Map.put_new(acc, a, {key, key, []}))

    joins =
      for({a, nil, [_, _ | _] = path} <- roots, do: %{path: path, alias: a}) ++
        Enum.flat_map(sources, & &1.joins)

    {found, aliases} = Enum.reduce(joins, {[], aliases}, &join(entities, &1, &2))
    {roots, found, aliases}
  end

  @doc """
  What a path of fields from the entity `root` (a class name) reaches,
  such as that of a property of a derived query (`customer.address.city`).
  With `whole?`, it also reads the table of an association that it ends at.
  """
  @spec along(entities(), String.t(), [String.t()], boolean()) :: [reached()]
  def along(entities, root, fields, whole? \\ false),
    do: entities |> through({root, root, []}, fields, whole?) |> Enum.uniq()

  # HQL allows a query to start with FROM. An expression of Spring (`:#{…}`) is a
  # parameter.
  defp plain(text) do
    text = String.replace(text, ~r/[:?]?#\{[^}]*\}/, "?")

    if text |> String.trim_leading() |> String.downcase() |> String.starts_with?("from"),
      do: "select 1 " <> text,
      else: text
  end

  # An entity join (`join Category c on …`), which `SdmapSql.uses/1` already
  # reads, or an association path from an alias. Aliases name {class, root
  # class, path of fields from the root}; one defined twice keeps its first
  # meaning.
  defp join(entities, %{path: path} = join, {found, aliases}) do
    with nil <- entities.keys[Enum.join(path, ".")],
         [first | [_ | _] = fields] <- path,
         {key, root, prefix} = start <- aliases[first],
         type when type != nil <- type_at(entities.java, key, fields) do
      uses = through(entities, start, fields, true)
      {Enum.reverse(uses, found), put_alias(aliases, join.alias, {type, root, prefix ++ fields})}
    else
      key when is_binary(key) -> {found, put_alias(aliases, join.alias, {key, key, []})}
      _ -> {found, aliases}
    end
  end

  defp put_alias(aliases, nil, _value), do: aliases
  defp put_alias(aliases, alias, value), do: Map.put_new(aliases, alias, value)

  defp type_at(_java, key, []), do: key

  defp type_at(java, key, [name | rest]) do
    if field = field(java, key, name), do: type_at(java, Java.element_type(field), rest)
  end

  # What a path from an alias reads; with `whole?` also what it ends at.
  defp through(_entities, _start, [], _whole?), do: []

  defp through(entities, {key, root, prefix}, [name | rest], whole?) do
    case field(entities.java, key, name) do
      nil ->
        []

      field ->
        type = Java.element_type(field)
        path = prefix ++ [name]
        via = {root, Enum.join(path, ".")}

        step(entities, {key, field, type, via}, rest, whole?) ++
          through(entities, {type, root, path}, rest, whole?)
    end
  end

  # What a path reads for one of its fields, with the rest of the path after it.
  defp step(entities, {key, %{"name" => name} = field, type, via}, rest, whole?) do
    many? = field["type"] != type
    collection = {:collection, key, name, via}

    cond do
      many? and rest == [] and not whole? -> [{:elements, key, name, type, via}]
      not is_map_key(entities.keys, type) -> [collection]
      not many? and keeps?(entities, field, type, rest, whole?) -> []
      true -> [collection, {:entity, type, via}]
    end
  end

  # Whether the table with the association has all that the rest of a path reads: the
  # key of the entity at its other end.
  defp keeps?(entities, field, type, rest, whole?) do
    not inverse?(field) and
      case rest do
        [] -> not whole?
        [name] -> name in entities.key_of.(type)
        _ -> false
      end
  end

  defp inverse?(field) do
    Enum.any?(field["annotations"] || [], fn a ->
      String.ends_with?(a["type"], ".persistence.OneToOne") and a["values"]["mappedBy"] != nil
    end)
  end

  # As `Java.fields/2` has it, which reads all fields of the class for each question.
  defp field(java, key, name) do
    with %{} = class <- java.types[key] do
      java
      |> Java.super_classes(class)
      |> Enum.find_value(fn %{attributes: attributes} ->
        Enum.find(
          attributes["fields"] || [],
          &(&1["name"] == name and "static" not in (&1["access"] || []))
        )
      end)
    end
  end
end
