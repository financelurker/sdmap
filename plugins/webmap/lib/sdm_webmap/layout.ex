# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Layout do
  @moduledoc """
  Lays out the containment tree of the map as nested rectangles: a
  squarified treemap, where each element gets an area proportional to the
  number of elements inside it, and its children are placed inside it below
  a band for its label.

  The layout is a pure function of the tree. Children are placed in a fixed
  order (larger first, then by name and id), and every coordinate written is
  an integer, so the same map always gives the same layout, and a map that
  changes a little keeps most places where they were.
  """

  @width 1_048_576
  @height 655_360

  @typedoc "A node of the tree: an id, a name, and its children."
  @type tree :: %{id: String.t(), name: String.t(), children: [tree()]}

  @typedoc "A rectangle `[x, y, width, height]` in world units; y grows downwards."
  @type rect :: [non_neg_integer()]

  @doc "The size of the world, `{width, height}`."
  @spec world() :: {pos_integer(), pos_integer()}
  def world, do: {@width, @height}

  @doc "Places the given roots in the world and returns each node's rectangle by id."
  @spec layout([tree()]) :: %{String.t() => rect()}
  def layout(roots) do
    roots
    |> place({0.0, 0.0, @width * 1.0, @height * 1.0}, %{})
  end

  defp place([], _rect, acc), do: acc

  defp place(nodes, rect, acc) do
    nodes
    |> Enum.map(&{&1, weight(&1)})
    |> Enum.sort_by(fn {n, w} -> {-w, n.name, n.id} end)
    |> squarify(rect)
    |> Enum.reduce(acc, fn {node, r}, acc ->
      acc = Map.put(acc, node.id, to_ints(r))
      place(node.children, inner(r), acc)
    end)
  end

  defp weight(%{children: []}), do: 1
  defp weight(%{children: children}), do: 1 + Enum.sum(Enum.map(children, &weight/1))

  # The area for children: a margin all around and a band on top for the
  # label.
  defp inner({x, y, w, h}) do
    pad = min(w, h) * 0.02
    band = min(h * 0.08, w * 0.04)
    {x + pad, y + band + pad, max(w - 2 * pad, 0.0), max(h - band - 2 * pad, 0.0)}
  end

  defp to_ints({x, y, w, h}) do
    x0 = round(x)
    y0 = round(y)
    [x0, y0, max(round(x + w) - x0, 0), max(round(y + h) - y0, 0)]
  end

  ## Squarified treemap (Bruls, Huizing, van Wijk 2000)

  defp squarify(weighted, {_x, _y, w, h} = rect) do
    total = weighted |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    scale = if total == 0, do: 0.0, else: w * h / total
    items = Enum.map(weighted, fn {n, wt} -> {n, wt * scale} end)
    rows(items, rect, [])
  end

  defp rows([], _rect, acc), do: Enum.reverse(acc)

  defp rows(items, rect, acc) do
    side = short_side(rect)
    {row, rest} = take_row(items, side, [])
    {placed, rect} = lay_row(Enum.reverse(row), rect)
    rows(rest, rect, Enum.reverse(placed) ++ acc)
  end

  # Adds items to the row while that does not worsen its aspect ratio.
  defp take_row([item | rest], side, []), do: take_row(rest, side, [item])

  defp take_row([item | rest] = items, side, row) do
    if worst([item | row], side) <= worst(row, side),
      do: take_row(rest, side, [item | row]),
      else: {row, items}
  end

  defp take_row([], _side, row), do: {row, []}

  defp worst(row, side) do
    areas = Enum.map(row, &elem(&1, 1))
    sum = Enum.sum(areas)

    if sum <= 0 or side <= 0 do
      0.0
    else
      max_a = Enum.max(areas)
      min_a = Enum.min(areas)
      s2 = side * side
      max(s2 * max_a / (sum * sum), sum * sum / (s2 * max(min_a, 1.0e-12)))
    end
  end

  defp short_side({_x, _y, w, h}), do: min(w, h)

  # Lays a row along the short side and returns the remaining rectangle.
  defp lay_row(row, {x, y, w, h}) do
    sum = row |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    if w >= h do
      thickness = divide(sum, h)
      placed = stack(row, y, thickness, fn n, pos, len -> {n, {x, pos, thickness, len}} end)
      {placed, {x + thickness, y, max(w - thickness, 0.0), h}}
    else
      thickness = divide(sum, w)
      placed = stack(row, x, thickness, fn n, pos, len -> {n, {pos, y, len, thickness}} end)
      {placed, {x, y + thickness, w, max(h - thickness, 0.0)}}
    end
  end

  # Places the row's items one after another, starting at `start`.
  defp stack(row, start, thickness, place) do
    {placed, _} =
      Enum.map_reduce(row, start, fn {n, area}, pos ->
        len = divide(area, thickness)
        {place.(n, pos, len), pos + len}
      end)

    placed
  end

  defp divide(_a, b) when b <= 0, do: 0.0
  defp divide(a, b), do: a / b
end
