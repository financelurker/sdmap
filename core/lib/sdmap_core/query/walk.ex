# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Walk do
  @moduledoc false

  alias SdmapCore.Query
  alias SdmapSdk.{Element, Link}

  # The elements reached from `start`, breadth first, with the options
  # `direction` and `depth` of `SdmapCore.Query.links/4`: `links_of` gives the
  # links of an element by direction and id, `element` an element by id.
  @spec hops(
          Element.t(),
          keyword(),
          (:in | :out, String.t() -> [Link.t()]),
          (String.t() -> Element.t() | nil)
        ) :: [Query.hop()]
  def hops(start, opts, links_of, element) do
    directions = directions(Keyword.get(opts, :direction, :out))
    depth = Keyword.get(opts, :depth, 1)
    walk([start], 1, depth, directions, links_of, element, %{start.id => true}, [])
  end

  # The first `limit` of the items, `:all` for each, and how many there are.
  @spec page([item], non_neg_integer() | :all) :: Query.page(item) when item: term()
  def page(items, :all), do: %{items: items, total: length(items)}
  def page(items, limit), do: %{items: Enum.take(items, limit), total: length(items)}

  defp directions(:both), do: [:in, :out]
  defp directions(direction), do: [direction]

  defp walk([], _depth, _max, _dirs, _links_of, _element, _seen, acc), do: Enum.reverse(acc)

  defp walk(_frontier, depth, max, _dirs, _links_of, _element, _seen, acc) when depth > max,
    do: Enum.reverse(acc)

  defp walk(frontier, depth, max, dirs, links_of, element, seen, acc) do
    candidates =
      for via <- frontier,
          dir <- dirs,
          link <- links_of.(dir, via.id),
          other = element.(if(dir == :out, do: link.to, else: link.from)),
          other != nil,
          do: %{depth: depth, direction: dir, link: link, via: via, element: other}

    {hops, seen} =
      candidates
      |> Enum.sort_by(&{&1.direction, &1.link.type, &1.element.key, &1.element.id, &1.via.id})
      |> Enum.reduce({[], seen}, fn hop, {hops, seen} ->
        if Map.has_key?(seen, hop.element.id),
          do: {hops, seen},
          else: {[hop | hops], Map.put(seen, hop.element.id, true)}
      end)

    frontier = hops |> Enum.reverse() |> Enum.map(& &1.element)
    walk(frontier, depth + 1, max, dirs, links_of, element, seen, hops ++ acc)
  end
end
