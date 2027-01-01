# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Unread do
  @moduledoc """
  Where the classes of a map that could not be read (attribute `unread`) may lie. What is
  said about all that is below a type, such as that one class alone implements it, is only
  possible where one of them may be below it too.
  """

  alias SdmapSdk.Element

  @doc """
  The keys of the types that an unread class among `elements` is below, with all above
  these (`supers`, asked for the key of a type of the map): `:any` if what one says of its
  super class and interfaces was not read either, or if a whole artifact was not, `nil` if
  all was read. A key that is no type of the map, such as that of a library, may lie below
  further ones of libraries.
  """
  @spec below(Enumerable.t(Element.t()), (String.t() -> [String.t()])) ::
          MapSet.t(String.t()) | :any | nil
  def below(elements, supers) do
    case Enum.filter(elements, &is_map_key(&1.attributes, "unread")) do
      [] ->
        nil

      unread ->
        {units, others} = Enum.split_with(unread, &(&1.type == "unit"))
        sources = MapSet.new(units, & &1.source)

        if Enum.all?(units, &is_map_key(&1.attributes, "super")) and
             Enum.all?(others, &(&1.source in sources)),
           do: units |> Enum.flat_map(&own/1) |> above(supers, %{}),
           else: :any
    end
  end

  defp own(%{attributes: a}), do: [a["super"] | a["interfaces"] || []]

  defp above([], _supers, seen), do: seen |> Map.keys() |> MapSet.new()

  defp above([key | rest], supers, seen) do
    if is_map_key(seen, key),
      do: above(rest, supers, seen),
      else: above(supers.(key) ++ rest, supers, Map.put(seen, key, true))
  end
end
