# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Found do
  @moduledoc """
  The elements and links that the analyzers of a build have found so far,
  sorted as in a map.

  What an analyzer adds is sorted alone and merged into what is there. So a
  small addition costs one walk over the lists, and the map is never sorted
  as a whole.
  """

  alias SdmapSdk.{Element, Link}

  defstruct by_id: %{}, elements: [], links: []

  @type t :: %__MODULE__{
          by_id: %{String.t() => Element.t()},
          elements: [Element.t()],
          links: [Link.t()]
        }

  # The analyzer that knows the transactions is not the one that finds the calls.
  @added ~w(persists transaction)

  @doc "The attributes that an analyzer may add to a `calls` link of another one."
  @spec added() :: [String.t()]
  def added, do: @added

  @doc "The link as the analyzer found it that the others add to."
  @spec found(Link.t()) :: Link.t()
  def found(link), do: %{link | attributes: Map.drop(link.attributes, @added)}

  @doc """
  With new elements and links, and with the elements that were `enriched` in
  place of what they were. Of several links that say the same, one that is
  sure counts, else the first one, with what another adds to it (`added/0`).
  """
  @spec add(t(), [Element.t()], %{String.t() => Element.t()}, [Link.t()]) :: t()
  def add(found, elements, enriched, links) do
    %__MODULE__{
      by_id: found.by_id |> Map.merge(enriched) |> Map.merge(Map.new(elements, &{&1.id, &1})),
      elements:
        found.elements
        |> replace(enriched)
        |> merge(Enum.sort_by(elements, & &1.id), & &1.id),
      links: merge(found.links, sorted(links), &Link.sort_key/1)
    }
  end

  defp replace(elements, enriched) when enriched == %{}, do: elements

  defp replace(elements, enriched),
    do: Enum.map(elements, fn %{id: id} = e -> Map.get(enriched, id, e) end)

  defp sorted(links) do
    {possible, sure} = Enum.split_with(links, &possible?/1)
    (sure ++ possible) |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1)
  end

  defp completed(%Link{attributes: own} = link, %Link{attributes: a}),
    do: %{link | attributes: Map.merge(own, Map.take(a, @added))}

  defp completed(item, _other), do: item

  defp possible?(%Link{attributes: a}), do: a["heuristic"] == true
  defp possible?(_element), do: false

  # Of two with the same key, the old one stays unless only the new one is sure.
  defp merge(old, [], _key), do: old
  defp merge([], new, _key), do: new
  defp merge([a | old], [b | new], key), do: merge({key.(a), a}, old, {key.(b), b}, new, key)

  defp merge({ka, a}, [], {kb, b}, new, _key) when ka < kb, do: [a, b | new]

  defp merge({ka, a}, [next | old], {kb, _} = b, new, key) when ka < kb,
    do: [a | merge({key.(next), next}, old, b, new, key)]

  defp merge({ka, a}, old, {kb, b}, [], _key) when ka > kb, do: [b, a | old]

  defp merge({ka, _} = a, old, {kb, b}, [next | new], key) when ka > kb,
    do: [b | merge(a, old, {key.(next), next}, new, key)]

  defp merge({_, a}, old, {_, b}, new, key),
    do: [
      if(possible?(a) and not possible?(b), do: completed(b, a), else: completed(a, b))
      | merge(old, new, key)
    ]
end
