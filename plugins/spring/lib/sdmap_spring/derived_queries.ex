# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DerivedQueries do
  @moduledoc """
  The properties that a Spring Data query method derived from its name
  uses, as Spring Data's `PartTree` reads the name: after the subject
  (`find…By`, `readDistinct…By`, `countBy`, `existsBy`, `deleteBy`,
  `findTop10By` …), the predicate's parts split at `Or` and `And`, each
  without its operator (`IsNull`, `Between`, `In`, `Containing`,
  `GreaterThanEqual`, `IgnoreCase` …), and the properties of `OrderBy`
  without `Asc` or `Desc`.

  A property is resolved to a path of fields of the entity as Spring Data
  does: `_` separates segments explicitly (`items_Sku`); otherwise the
  whole name is a field, or else the longest field whose name starts it,
  followed by the rest in that field's type (`customerName` →
  `customer.name`).

  It only reads names; a name that is no derived query has no properties.
  """

  alias SdmapSpring.Java

  @prefix ~r/\A(?:find|read|get|query|search|stream|count|exists|delete|remove)(?:[A-Z0-9].*?)??By(?=[A-Z_]|\z)/

  # Spring Data's operators (Part.Type) with their alternative keywords,
  # longest first so that `IsNotNull` wins over `NotNull` and `Null`.
  @operators ~w(IsNotNull NotNull IsNull Null IsNotIn NotIn IsIn In IsNotLike NotLike IsLike Like
                IsStartingWith StartingWith StartsWith IsEndingWith EndingWith EndsWith
                IsNotContaining NotContaining NotContains IsContaining Containing Contains
                IsNotEmpty NotEmpty IsEmpty Empty IsBetween Between IsLessThanEqual
                LessThanEqual IsLessThan LessThan IsGreaterThanEqual GreaterThanEqual
                IsGreaterThan GreaterThan IsBefore Before IsAfter After IsTrue True IsFalse
                False Exists MatchesRegex Matches Regex IsNear Near IsWithin Within IsNot Not
                Is Equals)
             |> Enum.sort_by(&(-byte_size(&1)))

  @doc """
  The property expressions of a derived query method's name, as written
  with a lower-case first letter, in order, without duplicates.

      iex> SdmapSpring.DerivedQueries.properties("findDistinctByCustomerNameIgnoreCaseAndStatusInOrderByCreatedAtDesc")
      ["customerName", "status", "createdAt"]

      iex> SdmapSpring.DerivedQueries.properties("countByItems_SkuIsNotNull")
      ["items_Sku"]

      iex> SdmapSpring.DerivedQueries.properties("save")
      []
  """
  @spec properties(String.t()) :: [String.t()]
  def properties(name) do
    case Regex.run(@prefix, name) do
      [subject] ->
        rest = binary_part(name, byte_size(subject), byte_size(name) - byte_size(subject))
        {predicate, order} = split_order(rest)

        (predicate_properties(predicate) ++ order_properties(order))
        |> Enum.reject(&(&1 == ""))
        |> Enum.map(&decapitalize/1)
        |> Enum.uniq()

      nil ->
        []
    end
  end

  defp split_order(text) do
    case String.split(text, ~r/OrderBy(?=[A-Z])/, parts: 2) do
      [predicate, order] -> {predicate, order}
      [predicate] -> {predicate, ""}
    end
  end

  defp predicate_properties(text) do
    text
    |> String.replace(~r/AllIgnor(e|ing)Case\z/, "")
    |> String.split(~r/Or(?=[A-Z])/)
    |> Enum.flat_map(&String.split(&1, ~r/And(?=[A-Z])/))
    |> Enum.map(&without_operator/1)
  end

  defp without_operator(part) do
    part = String.replace(part, ~r/Ignor(e|ing)Case\z/, "")

    case Enum.find(@operators, &(String.ends_with?(part, &1) and byte_size(part) > byte_size(&1))) do
      nil -> part
      op -> binary_part(part, 0, byte_size(part) - byte_size(op))
    end
  end

  defp order_properties(""), do: []

  defp order_properties(text),
    do: text |> String.split(~r/(Asc|Desc)(?=[A-Z]|\z)/) |> Enum.reject(&(&1 == ""))

  @doc """
  The path of field names that a property expression stands for in the
  class `key` (see the module documentation), or nil if it does not
  resolve.
  """
  @spec path(Java.t(), String.t(), String.t()) :: [String.t()] | nil
  def path(java, key, property) do
    property
    |> String.split("_", trim: true)
    |> Enum.map(&decapitalize/1)
    |> Enum.reduce_while({key, []}, fn segment, {type, acc} ->
      case along(java, type, segment, &Java.element_type/1) do
        nil -> {:halt, nil}
        {fields, last} -> {:cont, {Java.element_type(last), acc ++ fields}}
      end
    end)
    |> case do
      {_type, [_ | _] = fields} -> fields
      _ -> nil
    end
  end

  @doc """
  The names of the fields that lead from the class `key` to a property, and
  the last of them: the field itself, or else the longest field whose name
  starts it, followed by the rest in the class that `next` gives for that
  field; nil if none does.
  """
  @spec along(Java.t(), String.t(), String.t(), (map() -> String.t() | nil)) ::
          {[String.t()], map()} | nil
  def along(java, key, prop, next), do: java |> along(key, prop, next, []) |> elem(0)

  # `seen` are the classes with the rest that led nowhere, so that each is
  # looked at once.
  defp along(java, key, prop, next, seen) do
    fields = fields(java, key)

    cond do
      field = fields[prop] ->
        {{[prop], field}, seen}

      {key, prop} in seen ->
        {nil, seen}

      true ->
        fields
        |> Enum.filter(fn {name, _} -> starts_property?(prop, name) end)
        |> Enum.sort_by(fn {name, _} -> {-byte_size(name), name} end)
        |> through(java, prop, next, [{key, prop} | seen])
    end
  end

  # The first of the fields that leads on to the rest of the property.
  defp through([], _java, _prop, _next, seen), do: {nil, seen}

  defp through([{name, field} | others], java, prop, next, seen) do
    rest = binary_part(prop, byte_size(name), byte_size(prop) - byte_size(name))

    case along(java, next.(field), decapitalize(rest), next, seen) do
      {nil, seen} -> through(others, java, prop, next, seen)
      {{tail, last}, seen} -> {{[name | tail], last}, seen}
    end
  end

  defp fields(java, key) do
    case java.types[key] do
      nil -> %{}
      class -> Java.fields(java, class)
    end
  end

  defp starts_property?(prop, name),
    do:
      String.starts_with?(prop, name) and byte_size(prop) > byte_size(name) and
        String.at(prop, byte_size(name)) =~ ~r/[A-Z]/

  defp decapitalize(<<c::utf8, rest::binary>>), do: String.downcase(<<c::utf8>>) <> rest
  defp decapitalize(""), do: ""
end
