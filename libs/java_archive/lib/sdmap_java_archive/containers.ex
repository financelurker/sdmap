# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Containers do
  @moduledoc """
  The generic types that the code of an artifact names, for the attribute
  `containers` of the specification: a technology gives a table of its
  types and what they hold, and this finds the ones that a field, a
  parameter or a result is declared with.
  """

  @typedoc "What a type holds, by its name, as in the attribute `containers`."
  @type table :: %{String.t() => %{String.t() => String.t() | pos_integer()}}

  @doc """
  The entries of `table` that the classes and methods among `elements`
  name with type arguments, by the id of the artifact of their source; an
  artifact without any is left out.
  """
  @spec by_artifact([map()], table()) :: %{String.t() => table()}
  def by_artifact(elements, table) do
    artifacts = for %{type: "artifact"} = e <- elements, into: %{}, do: {e.source, e.id}

    for e <- elements,
        artifact = artifacts[e.source],
        type <- types(e),
        name <- generic(type),
        is_map_key(table, name),
        reduce: %{} do
      acc -> Map.update(acc, artifact, %{name => table[name]}, &Map.put(&1, name, table[name]))
    end
  end

  defp types(%{type: "unit", attributes: a}),
    do: for(%{"generic_type" => type} <- a["fields"] || [], do: type)

  defp types(%{type: "function", attributes: a}),
    do: List.wrap(a["generic_returns"]) ++ (a["generic_parameters"] || [])

  defp types(_element), do: []

  # The names that type arguments follow: `java.util.Map` and `a.Box` in
  # `java.util.Map<java.lang.String, ? extends a.Box<a.Pet>>`. An inner
  # class of a generic class (`a.Outer<T>$Inner<U>`) is no container of any
  # technology so far, so its name is not put together.
  defp generic(type) do
    type
    |> String.split("<")
    |> Enum.drop(-1)
    |> Enum.map(&(&1 |> String.split([" ", ",", ">"]) |> List.last()))
  end
end
