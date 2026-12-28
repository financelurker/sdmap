# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Skyline do
  @moduledoc """
  Boxes packed as tightly as they fit into a given width, in the given order:
  each at the highest free place below the boxes before it, the leftmost if
  several are as high.

  The skyline is the lower edge of the free room, in segments from left to
  right. How far down a box goes that starts at a segment depends only on
  its width and on the segments below which it lies. So an index has the
  places by the widths of the boxes, and a new box changes only those of the
  segments that it covers and of those less than the widest box to its left.
  The work for a box therefore does not grow with the number of boxes, but
  with how many segments fit below the widest one.
  """

  # Segments by their left end as `{right end, top}`, and their left ends by
  # their right ends.
  #
  # `widths` are the widths of the boxes with their gap, each once, in order.
  # `places` has for each segment how far down boxes go that start there, as
  # `{first, last, top}` with the range of the `widths` it holds for. The same
  # is in `index` as `{top, left end}` in order, at the nodes of a binary tree
  # over the widths (with `leaves` leaves, the children of node n are 2n and
  # 2n + 1) whose leaves together are that range. So all places for a width
  # are at the nodes from its leaf up to the root.
  @enforce_keys [:width, :gap, :widths, :leaves, :widest]
  defstruct @enforce_keys ++ [segments: %{}, starts: %{}, places: %{}, index: %{}]

  @doc """
  The places of `boxes` (`{id, width, height}`) as `{id, {x, y}}` in a room
  `width` wide, with `gap` between them. No box may be wider than the room.
  """
  @spec pack([{id, pos_integer(), pos_integer()}], pos_integer(), non_neg_integer()) ::
          [{id, {non_neg_integer(), non_neg_integer()}}]
        when id: term()
  def pack(boxes, width, gap) do
    widths = boxes |> Enum.map(fn {_, w, _} -> w + gap end) |> Enum.uniq() |> Enum.sort()
    count = length(widths)

    sky = %__MODULE__{
      width: width,
      gap: gap,
      widths: List.to_tuple(widths),
      leaves: count,
      widest: List.last(widths)
    }

    leaf = widths |> Enum.with_index(count) |> Map.new()

    {placed, _} =
      Enum.map_reduce(boxes, sky |> put(0, {width, 0}) |> renew(0), fn {id, w, h}, sky ->
        {y, x} = highest(sky.index, leaf[w + gap], [])
        {{id, {x, y}}, raise_to(sky, x, min(width, x + w + gap), y + h + gap)}
      end)

    placed
  end

  # The highest place at a node of the tree or above it, then the leftmost.
  # A list is more than any place.
  defp highest(_, 0, best), do: best

  defp highest(index, node, best) do
    case index do
      %{^node => places} -> highest(index, div(node, 2), min(best, :gb_sets.smallest(places)))
      _ -> highest(index, div(node, 2), best)
    end
  end

  # The skyline with what lies between `from`, where a segment starts, and
  # `to` at `y`.
  defp raise_to(sky, from, to, y) do
    sky = sky |> clear(from, to) |> put(from, {to, y})
    sky = if to < sky.width, do: renew(sky, to), else: sky
    renew_left(sky, from, from - sky.widest)
  end

  # Without the segments between `at` and `to`.
  defp clear(sky, at, to) do
    {{right, top}, segments} = Map.pop!(sky.segments, at)
    sky = change(%{sky | segments: segments}, at, [])

    cond do
      right < to -> clear(sky, right, to)
      right > to -> put(sky, to, {right, top})
      true -> sky
    end
  end

  defp put(sky, at, {right, _} = segment) do
    segments = Map.put(sky.segments, at, segment)
    %{sky | segments: segments, starts: Map.put(sky.starts, right, at)}
  end

  # Renews the places at `at` and at the segments left of it, down to `low`:
  # a box that starts there or further left ends before what has changed.
  defp renew_left(sky, at, low) do
    sky = renew(sky, at)
    left = at > 0 && sky.starts[at]
    if left && left > low, do: renew_left(sky, left, low), else: sky
  end

  # A box that starts at a segment lies as high or higher if it starts one
  # further left, unless that one is further down. So only then the segment
  # has places.
  defp renew(sky, at) do
    {right, top} = sky.segments[at]

    if at == 0 or elem(sky.segments[sky.starts[at]], 1) > top,
      do: change(sky, at, places(sky, at, {right, top}, 0, [])),
      else: change(sky, at, [])
  end

  # `done` widths have their place already; the next ones go down to `y`, as
  # many as end at or before `right`. At the right border, a box needs no gap
  # after it.
  defp places(%{width: width, leaves: count} = sky, at, {right, y}, done, places) do
    room = if right == width, do: right + sky.gap - at, else: right - at
    fit = fitting(sky.widths, room, done, count)
    places = if fit > done, do: [{done, fit - 1, y} | places], else: places

    if right == width or fit == count do
      places
    else
      {next, top} = sky.segments[right]
      places(sky, at, {next, max(y, top)}, fit, places)
    end
  end

  # How many of the `widths` are at most `room`, if at least `from` and at
  # most `to` are.
  defp fitting(_, _, from, from), do: from

  defp fitting(widths, room, from, to) do
    middle = div(from + to, 2)

    if elem(widths, middle) > room,
      do: fitting(widths, room, from, middle),
      else: fitting(widths, room, middle + 1, to)
  end

  # The places at `at` are now `places`.
  defp change(sky, at, places) do
    old = Map.get(sky.places, at, [])

    if places == old do
      sky
    else
      index = at_nodes(old -- places, at, sky, sky.index, &:gb_sets.delete/2)
      index = at_nodes(places -- old, at, sky, index, &:gb_sets.add/2)
      %{sky | places: Map.put(sky.places, at, places), index: index}
    end
  end

  defp at_nodes(places, at, %{leaves: leaves}, index, change) do
    for {first, last, y} <- places,
        node <- nodes(first + leaves, last + leaves + 1),
        reduce: index do
      index ->
        places = change.({y, at}, Map.get_lazy(index, node, &:gb_sets.new/0))

        if :gb_sets.is_empty(places),
          do: Map.delete(index, node),
          else: Map.put(index, node, places)
    end
  end

  # The fewest nodes whose leaves are those from `first` to before `last`.
  defp nodes(first, last) when first >= last, do: []

  defp nodes(first, last) do
    left = if rem(first, 2) == 1, do: [first], else: []
    right = if rem(last, 2) == 1, do: [last - 1], else: []
    left ++ right ++ nodes(div(first + 1, 2), div(last, 2))
  end
end
