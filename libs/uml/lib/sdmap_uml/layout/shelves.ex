# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Shelves do
  @moduledoc """
  The boxes of a diagram as an index for lines that lead past them.

  Boxes with the same upper edge stand on one shelf, from left to right. For
  each box, a shelf knows how far down it and all boxes to its left reach, and
  all to its right. So a line from the side of a diagram to a box finds what
  is in its way without looking at each box of the shelf.

  The boxes must not overlap.
  """

  # A shelf has its upper edge `y`, its `count` boxes as `{left, right, lower
  # edge}`, and for each the lowest edge `up_to` it and `from` it on, in
  # tuples. `before` has the number of boxes that start before each of the
  # steps, `step` wide, into which the shelf is divided from its first box at
  # `x`: about as many as boxes, so that few boxes start in one step.
  #
  # `lying` has the shelves by the rows of equal height that they lie in,
  # `ending` by those in which boxes of theirs end. The rows are as high as
  # the boxes on average, so that there are about as many entries as boxes.
  @enforce_keys [:height, :lying, :ending]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{
            height: pos_integer(),
            lying: %{optional(integer()) => [map()]},
            ending: %{optional(integer()) => [map()]}
          }

  @typedoc "Two coordinates, the lower one first."
  @type range :: {integer(), integer()}

  @doc "The index of `boxes`, each with `x`, `y`, `w` and `h`."
  @spec new([%{x: integer(), y: integer(), w: integer(), h: integer()}]) :: t()
  def new(boxes) do
    height = max(1, div(Enum.sum_by(boxes, & &1.h), max(1, length(boxes))))
    row = &Integer.floor_div(&1, height)

    shelves =
      for {y, on} <- Enum.group_by(boxes, & &1.y, &{&1.x, &1.x + &1.w, &1.y + &1.h}),
          do: shelf(y, Enum.sort(on))

    lying = for s <- shelves, r <- row.(s.y)..row.(elem(s.from, 0)), do: {r, s}

    ending =
      for s <- shelves,
          r <- s.boxes |> ends(0, s.count) |> Enum.map(row) |> Enum.uniq(),
          do: {r, s}

    %__MODULE__{height: height, lying: by_row(lying), ending: by_row(ending)}
  end

  defp by_row(list), do: Enum.group_by(list, &elem(&1, 0), &elem(&1, 1))

  defp shelf(y, [{x, _, _} | _] = boxes) do
    count = length(boxes)
    ends = Enum.map(boxes, &elem(&1, 2))
    {last, _, _} = List.last(boxes)
    step = max(1, div(last - x, count))
    starting = Enum.frequencies_by(boxes, &div(elem(&1, 0) - x, step))
    before = Enum.scan(0..div(last - x, step), 0, &(Map.get(starting, &1, 0) + &2))

    %{
      y: y,
      count: count,
      boxes: List.to_tuple(boxes),
      up_to: ends |> Enum.scan(&max/2) |> List.to_tuple(),
      from: ends |> Enum.reverse() |> Enum.scan(&max/2) |> Enum.reverse() |> List.to_tuple(),
      x: x,
      step: step,
      before: List.to_tuple([0 | before])
    }
  end

  @doc """
  Whether no segment of a line of horizontal and vertical segments (its
  `points`) runs through a box.
  """
  @spec clear?(t(), [{integer(), integer()}]) :: boolean()
  def clear?(shelves, points) do
    points
    |> Enum.zip(tl(points))
    |> Enum.all?(fn {{x1, y1}, {x2, y2}} ->
      highest_start(shelves, Enum.min_max([x1, x2]), Enum.min_max([y1, y2])) == :none
    end)
  end

  @doc """
  The upper edge of the highest box that lies partly in the ranges `across`
  and `down`; `:none`, which is more than any number, if there is none.
  """
  @spec highest_start(t(), range(), range()) :: integer() | :none
  def highest_start(shelves, across, {low, high}) do
    for shelf <- lying(shelves, low, high),
        shelf.y < high,
        lowest(shelf, across) > max(low, -1),
        reduce: :none,
        do: (highest -> min(highest, shelf.y))
  end

  @doc """
  The lower edge of the lowest box that lies partly in the range `across`
  and ends at or above `limit`; 0 if there is none.
  """
  @spec lowest_end(t(), range(), integer()) :: integer()
  def lowest_end(%{height: height, ending: ending}, across, limit) do
    # A shelf also has boxes that end in rows further up: those are found
    # there, if nothing else ends further down.
    Enum.find_value(div(limit, height)..0//-1, 0, fn row ->
      best =
        for shelf <- Map.get(ending, row, []),
            reduce: -1,
            do: (best -> max(best, lowest_to(shelf, across, limit)))

      if best >= row * height, do: best
    end)
  end

  @doc """
  The nearest edge of the next box to the `side` of `x` that lies partly in
  the range `down`; nil if there is none.
  """
  @spec next(t(), :left | :right, integer(), range()) :: integer() | nil
  def next(shelves, side, x, {low, high}) do
    edges =
      for shelf <- lying(shelves, low, high),
          shelf.y < high,
          edge = next_edge(shelf, side, x, low),
          do: edge

    if side == :right, do: Enum.min(edges, fn -> nil end), else: Enum.max(edges, fn -> nil end)
  end

  defp next_edge(shelf, :right, x, low),
    do: next_edge(shelf, {shelf.from, 0, 1}, starting(shelf, x - 1), low)

  defp next_edge(shelf, :left, x, low),
    do: next_edge(shelf, {shelf.up_to, 1, -1}, ending(shelf, x) - 1, low)

  # The edge of the first box from the `i`th on that ends below `low`.
  defp next_edge(%{count: count} = shelf, {lowest, edge, step} = way, i, low)
       when i in 0..(count - 1)//1 do
    box = elem(shelf.boxes, i)

    cond do
      elem(lowest, i) <= low -> nil
      elem(box, 2) > low -> elem(box, edge)
      true -> next_edge(shelf, way, i + step, low)
    end
  end

  defp next_edge(_, _, _, _), do: nil

  # The shelves in the rows from `low` to `high`, some more than once.
  defp lying(%{height: height, lying: lying}, low, high) do
    Enum.flat_map(
      Integer.floor_div(low, height)..Integer.floor_div(high, height)//1,
      &Map.get(lying, &1, [])
    )
  end

  # The lowest edge of the boxes of a shelf that lie partly in the range
  # `{low, high}`; -1 if there is none.
  defp lowest(%{count: count} = shelf, {low, high}) do
    case {ending(shelf, low), starting(shelf, high - 1)} do
      {from, to} when from >= to -> -1
      {0, to} -> elem(shelf.up_to, to - 1)
      {from, ^count} -> elem(shelf.from, from)
      {from, to} -> shelf.boxes |> ends(from, to) |> Enum.max()
    end
  end

  # The same of those that end at or above `limit`.
  defp lowest_to(shelf, {low, high} = across, limit) do
    lowest = lowest(shelf, across)

    if lowest <= limit do
      lowest
    else
      shelf.boxes
      |> ends(ending(shelf, low), starting(shelf, high - 1))
      |> Enum.filter(&(&1 <= limit))
      |> Enum.max(fn -> -1 end)
    end
  end

  defp ends(boxes, from, to), do: for(i <- from..(to - 1)//1, do: elem(elem(boxes, i), 2))

  # How many boxes of a shelf end at or before `x`: all that start there but
  # perhaps the last one.
  defp ending(shelf, x) do
    case starting(shelf, x) do
      0 -> 0
      n -> if elem(elem(shelf.boxes, n - 1), 1) > x, do: n - 1, else: n
    end
  end

  # How many boxes of a shelf start at or before `x`.
  defp starting(shelf, x) do
    step = Integer.floor_div(x - shelf.x, shelf.step)

    cond do
      step < 0 -> 0
      step + 1 >= tuple_size(shelf.before) -> shelf.count
      true -> starting(shelf.boxes, x, elem(shelf.before, step), elem(shelf.before, step + 1))
    end
  end

  # The same if at least `from` and at most `to` do.
  defp starting(_, _, from, from), do: from

  defp starting(boxes, x, from, to) do
    middle = div(from + to, 2)

    if elem(elem(boxes, middle), 0) > x,
      do: starting(boxes, x, from, middle),
      else: starting(boxes, x, middle + 1, to)
  end
end
