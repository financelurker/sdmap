# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Joins do
  @moduledoc """
  The entities and collections that a JPQL or HQL query reaches through
  the associations it joins: `join o.customer c` reaches the class of the
  field `customer` of the entity behind `o`, and `join fetch o.lines` the
  element type of the collection `lines` (for a map, its values) and the
  collection itself, whose join or collection table it reads. A join
  may follow an earlier join's alias (`join o.customer c join c.address
  a`) and a path through embedded fields (`join o.billing.country`).

  The roots are the entities of the outermost `FROM` clause
  (`SdmSql.Query.select/1`; a query without `SELECT`, such as HQL's `from
  Order o join o.lines`, counts as one). A segment whose field the index
  does not know ends the path; joins of sub-queries are not followed.
  """

  alias SdmSpring.Java

  @typedoc """
  What a join reaches: an entity by its class name, or a collection field
  of an entity (`{:collection, class, field}`), whose join or collection
  table the `maps` links of the class name.
  """
  @type reached :: {:entity, String.t()} | {:collection, String.t(), String.t()}

  @doc """
  What the query's joins reach through associations, in the order of its
  joins, without duplicates. `keys` maps entity names and class names of
  entities to their class names.
  """
  @spec reached(Java.t(), %{String.t() => String.t()}, String.t()) :: [reached()]
  def reached(java, keys, text) do
    case SdmSql.Query.select(with_select(text)) do
      %{joins: [_ | _]} = select -> walk(java, keys, select)
      _ -> []
    end
  end

  # HQL allows a query to start with FROM.
  defp with_select(text) do
    if text |> String.trim_leading() |> String.downcase() |> String.starts_with?("from"),
      do: "select 1 " <> text,
      else: text
  end

  defp walk(java, keys, select) do
    roots =
      for %{name: name, alias: a} <- select.from,
          key = keys[Enum.join(name, ".")],
          key != nil,
          into: %{},
          do: {a || List.last(name), key}

    {found, _aliases} =
      Enum.reduce(select.joins, {[], roots}, fn join, {found, aliases} ->
        case target(java, keys, aliases, join.path) do
          nil ->
            {found, aliases}

          {:entity, key} ->
            {found, put_alias(aliases, join.alias, key)}

          {:association, key, uses} ->
            {Enum.reverse(uses, found), put_alias(aliases, join.alias, key)}
        end
      end)

    found |> Enum.reverse() |> Enum.uniq()
  end

  # An entity join (`join Category c on …`), which `SdmSql.uses/1` already
  # reads, or an association path from an alias: the class it ends in and
  # what it reaches (the collection the last field may be, and the entity).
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

  defp association(java, keys, key, fields) do
    case follow(java, key, fields) do
      nil ->
        nil

      {type, owner, field} ->
        entity = if Map.has_key?(keys, type), do: [{:entity, type}], else: []
        {:association, type, [{:collection, owner, field} | entity]}
    end
  end

  defp put_alias(aliases, nil, _key), do: aliases
  defp put_alias(aliases, alias, key), do: Map.put(aliases, alias, key)

  # The type at the end of the path, with the class and name of its last field.
  defp follow(java, key, [name]) do
    case field(java, key, name) do
      nil -> nil
      field -> {element_type(field), key, name}
    end
  end

  defp follow(java, key, [name | rest]) do
    case field(java, key, name) do
      nil -> nil
      field -> follow(java, element_type(field), rest)
    end
  end

  defp field(java, key, name) do
    case java.types[key] do
      nil -> nil
      class -> Java.fields(java, class)[name]
    end
  end

  # The class a field refers to: its type, or for a generic type its last
  # type argument (the element of a collection, the value of a map).
  defp element_type(field) do
    case field["generic_type"] do
      generic when is_binary(generic) ->
        case Java.type_arguments(generic) do
          {raw, []} -> raw
          {_raw, args} -> args |> List.last() |> bound() |> Java.type_arguments() |> elem(0)
        end

      _ ->
        field["type"]
    end
  end

  defp bound("? extends " <> type), do: type
  defp bound(type), do: type
end
