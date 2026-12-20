# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Joins do
  @moduledoc """
  The entities and collections that a JPQL or HQL query reaches through
  the associations it joins: `join o.customer c` reaches the class of the
  field `customer` of the entity behind `o`, and `join fetch o.lines` the
  element type of the collection `lines` (for a map, its values) and the
  collection itself, whose join or collection table it reads. A join
  may follow an earlier join's alias (`join o.customer c join c.address
  a`) and a path through embedded fields (`join o.billing.country`).

  The roots are the entities of the `FROM` clauses of the query and its
  sub-queries (`SdmapSql.Query.sources/1`; a query without `SELECT`, such as
  HQL's `from Order o join o.lines`, counts as one); a sub-query sees the
  aliases of the query around it. Each table reached is reported with
  the root entity and the path of fields it is reached by. A segment
  whose field the index does not know ends the path.
  """

  alias SdmapSpring.Java

  @typedoc """
  How a join reaches a table: the class name of the query's root entity
  and the path of fields from it (`availabilities.prices`).
  """
  @type via :: {String.t(), String.t()}

  @typedoc """
  What a join reaches: an entity by its class name, or a collection field
  of an entity (`{:collection, class, field, via}`), whose join or
  collection table the `maps` links of the class name; each with how.
  """
  @type reached :: {:entity, String.t(), via()} | {:collection, String.t(), String.t(), via()}

  @doc """
  What the joins of the query and of its sub-queries reach through
  associations, in the order of its joins, without duplicates. `keys` maps
  entity names and class names of entities to their class names.
  """
  @spec reached(Java.t(), %{String.t() => String.t()}, String.t()) :: [reached()]
  def reached(java, keys, text) do
    sources = SdmapSql.Query.sources(with_select(text))

    case Enum.flat_map(sources, & &1.joins) do
      [] -> []
      joins -> walk(java, keys, sources, joins)
    end
  end

  @doc """
  What a path of fields from the entity `root` (a class name) reaches,
  as a join along it would: each association on the way, such as the
  path of a property of a derived query (`customer.address.city`).
  """
  @spec along(Java.t(), %{String.t() => String.t()}, String.t(), [String.t()]) :: [reached()]
  def along(java, keys, root, fields) do
    for n <- 1..length(fields)//1,
        prefix = Enum.take(fields, n),
        {type, owner, field} <- List.wrap(follow(java, root, prefix)),
        via = {root, Enum.join(prefix, ".")},
        found <- [
          {:collection, owner, field, via}
          | List.wrap(if(Map.has_key?(keys, type), do: {:entity, type, via}))
        ],
        uniq: true,
        do: found
  end

  # HQL allows a query to start with FROM.
  defp with_select(text) do
    if text |> String.trim_leading() |> String.downcase() |> String.starts_with?("from"),
      do: "select 1 " <> text,
      else: text
  end

  # Aliases name {class, root class, path of fields from the root}. A
  # sub-query sees the aliases of the query around it; an alias defined
  # twice keeps its first meaning.
  defp walk(java, keys, sources, joins) do
    roots =
      for %{from: from} <- sources,
          %{name: name, alias: a} <- from,
          key = keys[Enum.join(name, ".")],
          key != nil,
          reduce: %{},
          do: (acc -> Map.put_new(acc, a || List.last(name), {key, key, []}))

    {found, _aliases} =
      Enum.reduce(joins, {[], roots}, fn join, {found, aliases} ->
        case target(java, keys, aliases, join.path) do
          nil ->
            {found, aliases}

          {:entity, key} ->
            {found, put_alias(aliases, join.alias, {key, key, []})}

          {:association, alias_value, uses} ->
            {Enum.reverse(uses, found), put_alias(aliases, join.alias, alias_value)}
        end
      end)

    found |> Enum.reverse() |> Enum.uniq()
  end

  # An entity join (`join Category c on …`), which `SdmapSql.uses/1` already
  # reads, or an association path from an alias: what the alias of the
  # join then stands for and what it reaches (the collection the last
  # field may be, and the entity).
  defp target(java, keys, aliases, path) do
    case {keys[Enum.join(path, ".")], path} do
      {key, _} when key != nil ->
        {:entity, key}

      {nil, [first | [_ | _] = fields]} ->
        association(java, keys, aliases[first], fields)

      _ ->
        nil
    end
  end

  defp association(_java, _keys, nil, _fields), do: nil

  defp association(java, keys, {key, root, prefix}, fields) do
    case follow(java, key, fields) do
      nil ->
        nil

      {type, owner, field} ->
        path = prefix ++ fields
        via = {root, Enum.join(path, ".")}
        entity = if Map.has_key?(keys, type), do: [{:entity, type, via}], else: []
        {:association, {type, root, path}, [{:collection, owner, field, via} | entity]}
    end
  end

  defp put_alias(aliases, nil, _value), do: aliases
  defp put_alias(aliases, alias, value), do: Map.put_new(aliases, alias, value)

  # The type at the end of the path, with the class and name of its last field.
  defp follow(java, key, [name]) do
    case field(java, key, name) do
      nil -> nil
      field -> {Java.element_type(field), key, name}
    end
  end

  defp follow(java, key, [name | rest]) do
    case field(java, key, name) do
      nil -> nil
      field -> follow(java, Java.element_type(field), rest)
    end
  end

  defp field(java, key, name) do
    case java.types[key] do
      nil -> nil
      class -> Java.fields(java, class)[name]
    end
  end
end
