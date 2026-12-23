# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Struct do
  @moduledoc """
  The fields of an Elixir struct, from the literals of its module (the
  `LitT` chunk, `SdmapBeam.Literals`), since a release keeps no other
  record of them.

  The struct's default value, which `__struct__/0` returns, is a literal
  map with the key `__struct__` set to the module itself: its other keys
  are the fields. Since Elixir 1.14, `__info__(:struct)` returns another
  literal, a list of maps with the keys `field`, `default` and
  `required`, one for each field in the order of `defstruct`. Where that
  list names exactly the fields of the map, it gives their order;
  otherwise the fields are sorted by name.
  """

  @doc """
  The fields of the struct of a module, given its literals decoded
  (`SdmapBeam.Term`) and the name of its atom; none if no literal is its
  default value. Fields whose names begin with `__`, such as the
  `__exception__` of an exception, are left out.

      iex> default = {:map, [{{:atom, "__struct__"}, {:atom, "Elixir.Point"}},
      ...>   {{:atom, "x"}, {:atom, "nil"}}, {{:atom, "y"}, {:atom, "nil"}}]}
      iex> info = for f <- ["y", "x"],
      ...>   do: {:map, [{{:atom, "default"}, {:atom, "nil"}}, {{:atom, "field"}, {:atom, f}},
      ...>     {{:atom, "required"}, {:atom, "false"}}]}
      iex> SdmapBeam.Struct.fields([default, info], "Elixir.Point")
      ["y", "x"]
      iex> SdmapBeam.Struct.fields([default], "Elixir.Point")
      ["x", "y"]
      iex> SdmapBeam.Struct.fields([default], "Elixir.Other")
      []
  """
  @spec fields([SdmapBeam.Term.t()], String.t()) :: [String.t()]
  def fields(literals, module) do
    case Enum.find(literals, &default?(&1, module)) do
      {:map, pairs} ->
        names = for {{:atom, name}, _value} <- pairs, name != "__struct__", do: name
        set = MapSet.new(names)

        literals
        |> Enum.find_value(Enum.sort(names), &order(&1, set))
        |> Enum.reject(&String.starts_with?(&1, "__"))

      nil ->
        []
    end
  end

  defp default?({:map, pairs}, module),
    do: {{:atom, "__struct__"}, {:atom, module}} in pairs

  defp default?(_literal, _module), do: false

  # The fields of a list from `__info__(:struct)`, if they are those of
  # the default value.
  defp order([_ | _] = list, set) do
    if length(list) == MapSet.size(set) do
      names = for {:map, pairs} <- list, {{:atom, "field"}, {:atom, name}} <- pairs, do: name
      if length(names) == length(list) and MapSet.new(names) == set, do: names
    end
  end

  defp order(_literal, _set), do: nil
end
