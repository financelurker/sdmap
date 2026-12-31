# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Labels do
  @moduledoc """
  Places the labels of the lines of one diagram where they cover nothing:
  no box, no line (their own neither) and no other label.

  A label lies beside a segment of its line: at a few places along it, on
  either side, so close that it reads as this line's. The first place that is
  clear counts: the given one (`at`), then those beside vertical segments,
  where the diagram keeps room, for all lines; then those beside the other
  segments, each time from the segment `on` outwards. If none is clear, the
  label takes the place that covers least: rather lines than labels or boxes.

  What lies at a place is looked up: boxes and lines are kept by bands of the
  diagram's height, in each band as the sorted starts and ends of what they
  take of its width, so that counting what meets a label takes two binary
  searches a band. The work grows with the number of segments and its
  logarithm, not with labels times lines.
  """

  @typedoc """
  A line with a label: its `points`, the zoom `levels` it shows on, the `width` of
  its label (nil for a line without one), the index `on` of the segment the
  label should lie at and, if it has one, the place `at` that is tried first.
  """
  @type line :: %{
          points: [point()],
          levels: Range.t() | {0..2, 0..2} | nil,
          width: pos_integer() | nil,
          on: non_neg_integer(),
          at: point() | nil
        }

  @type point :: {integer(), integer()}

  # The height of a label and how far its baseline lies below its top.
  @height 26
  @baseline 20
  # Between a label and the line beside it.
  @beside 12
  @above 2
  # The heights of the bands, each a multiple of the one before.
  @low 13
  @bands [@low, 8 * @low, 64 * @low, 512 * @low, 4096 * @low]
  # Wider than any label (32 columns), so that one lies in at most two cells.
  @cell 512
  # Where along a segment, in 32nds, the best place first.
  @along [16, 8, 24, 4, 12, 20, 28, 31, 1]

  @doc """
  The places of the labels of `lines` among `boxes` (`{x, y, width, height}`):
  for each line the left end of its label's baseline, or nil. Within `{left, right}`, if given.
  """
  @spec place([line()], [{integer(), integer(), integer(), integer()}], point() | nil) ::
          [point() | nil]
  def place(lines, boxes, bounds \\ nil) do
    lines = Enum.map(lines, &segmented/1)

    boxes =
      index(for {x, y, w, h} <- boxes, band <- stacked(y, y + h, @bands), do: {band, x, x + w})

    levels =
      for level <- lines |> Enum.flat_map(&levels/1) |> Enum.uniq(), into: %{} do
        shown = for l <- lines, level in levels(l), s <- l.segments, piece <- pieces(s), do: piece
        {level, index(shown)}
      end

    # First the labels beside vertical segments, where the diagram keeps room
    # for them, then those that find none there.
    {tried, placed} =
      Enum.map_reduce(lines, %{}, fn line, placed ->
        found = find(line, upright(line, bounds), {boxes, levels, placed})
        {found, if(clear?(found), do: put(placed, found, line), else: placed)}
      end)

    {found, _} =
      lines
      |> Enum.zip(tried)
      |> Enum.map_reduce(placed, fn {line, tried}, placed ->
        if line.width == nil or clear?(tried) do
          {tried, placed}
        else
          found = find(line, others(line, tried, bounds), {boxes, levels, placed})
          {found, put(placed, found, line)}
        end
      end)

    Enum.map(found, &(&1 && elem(&1.place, 0)))
  end

  defp levels(%{levels: {first, last}}), do: Enum.to_list(first..last)
  defp levels(_), do: [0]

  # A line with its segments: what runs straight on through several points is
  # one, and `on` is the index of that which the given segment is part of.
  defp segmented(line) do
    segments =
      line.points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.with_index()
      |> Enum.reject(fn {[a, b], _} -> a == b end)
      |> Enum.reduce([], fn
        {[b, c], _} = segment, [{[a, b], i} | before] = segments ->
          if straight?(a, b, c), do: [{[a, c], i} | before], else: [segment | segments]

        segment, [] ->
          [segment]
      end)
      |> Enum.reverse()

    on = max(Enum.count(segments, fn {_, i} -> i <= line.on end) - 1, 0)
    Map.merge(line, %{segments: Enum.map(segments, &elem(&1, 0)), on: on})
  end

  # Whether a line that goes from `a` to `b` goes on to `c` in the same direction.
  defp straight?({ax, ay}, {bx, by}, {cx, cy}) do
    {dx, dy, ex, ey} = {bx - ax, by - ay, cx - bx, cy - by}
    dx * ey == dy * ex and dx * ex + dy * ey > 0
  end

  ## Choosing a place

  # The first of the places that is clear, else the first that covers least.
  defp find(line, places, known) do
    Enum.reduce_while(places, nil, fn place, best ->
      case covered(place, line, known, best) do
        {0, 0} -> {:halt, %{place: place, covers: {0, 0}}}
        cost when best == nil or cost < best.covers -> {:cont, %{place: place, covers: cost}}
        _ -> {:cont, best}
      end
    end)
  end

  defp clear?(found), do: match?(%{covers: {0, 0}}, found)

  # The places of a label with the segment each lies at, the best first: the
  # given one and those beside vertical segments ...
  defp upright(%{width: nil}, _bounds), do: []

  defp upright(%{at: at, on: on} = line, bounds) do
    given = if at, do: [{at, on}], else: []
    Stream.concat(given, places(line, &vertical?/1, bounds))
  end

  # ... then, after the best of these, those beside the other segments.
  # Without a place within the bounds: the start of the line.
  defp others(line, tried, bounds) do
    best = if tried, do: [tried.place], else: []
    places = Stream.concat(best, places(line, &(not vertical?(&1)), bounds))
    if Enum.empty?(places), do: [{hd(line.points), 0}], else: places
  end

  defp vertical?([{ax, _}, {bx, _}]), do: ax == bx

  defp places(%{width: w, on: on, segments: segments}, which?, bounds) do
    segments
    |> Enum.with_index()
    |> Enum.filter(fn {segment, _} -> which?.(segment) end)
    |> Enum.sort_by(fn {_, i} -> {abs(i - on), i} end)
    |> Stream.flat_map(fn {segment, i} ->
      for t <- along(segment, w),
          {x, _} = at <- beside(segment, t, w),
          inside?(x, w, bounds),
          do: {at, i}
    end)
  end

  # Fewer places along a segment where they would be much the same.
  defp along([{ax, ay}, {bx, by}], w) do
    case max(div(abs(by - ay), @height), div(abs(bx - ax), max(w, 1))) do
      n when n < 2 -> Enum.take(@along, 1)
      n when n < 4 -> Enum.take(@along, 3)
      _ -> @along
    end
  end

  defp inside?(_x, _w, nil), do: true
  defp inside?(x, w, {left, right}), do: x >= left and x + w <= right

  # Next to the point `t` 32nds along a segment, on both sides of it: left
  # and right of a steep one, above and below a flat one, as far off as the
  # segment reaches along the label.
  defp beside([{ax, ay}, {bx, by}], t, w) do
    {dx, dy} = {abs(bx - ax), abs(by - ay)}
    {x, y} = {ax + div((bx - ax) * t, 32), ay + div((by - ay) * t, 32)}
    middle = y - div(@height, 2) + @baseline

    if dx * @height <= dy * w do
      off = @beside + div(dx * @height, 2 * dy)
      [{x + off, middle}, {x - off - w, middle}]
    else
      off = @above + div(dy * w, 2 * dx)
      left = x - div(w, 2)
      [{left, y - off - @height + @baseline}, {left, y + off + @baseline}]
    end
  end

  # What a label at a place covers: boxes and labels, then lines. Counting stops
  # where the place cannot be better than the best so far, as then no more matters.
  defp covered({{x, y}, _} = place, line, {boxes, levels, placed}, best) do
    rect = {x, y - @baseline, x + line.width, y - @baseline + @height}
    {most, most_lines} = if best, do: best.covers, else: {:any, :any}

    case count(boxes, rect, labels(placed, rect, line), most) do
      n when n > most -> {n, 0}
      n when n < most -> {n, crossed(place, rect, line, levels, :any)}
      n -> {n, crossed(place, rect, line, levels, most_lines - 1)}
    end
  end

  defp crossed({_, i}, rect, line, levels, most) do
    own = Enum.slice(line.segments, max(i - 1, 0)..(i + 1))
    # The bands say of the line's own segments only that they are near.
    near = own |> Enum.map(&near(&1, rect)) |> Enum.sum()
    crossed = Enum.count(own, &crosses?(&1, rect))

    for level <- levels(line), reduce: 0 do
      n -> count(levels[level], rect, n - near + crossed, most)
    end
  end

  ## Labels placed so far, by cell

  defp put(placed, %{place: {{x, baseline}, _}}, %{width: w} = line) do
    label = {x, baseline - @baseline, x + w, line}

    for cell <- cells(x, baseline - @baseline, x + w), reduce: placed do
      placed -> Map.update(placed, cell, [label], &[label | &1])
    end
  end

  defp labels(placed, {x1, y1, x2, _}, line) do
    cells(x1, y1, x2)
    |> Enum.flat_map(&Map.get(placed, &1, []))
    |> Enum.count(fn {a, y, b, other} ->
      a < x2 and x1 < b and abs(y - y1) < @height and
        Enum.any?(levels(other), &(&1 in levels(line)))
    end)
  end

  defp cells(x1, y, x2) do
    for column <- Integer.floor_div(x1, @cell)..Integer.floor_div(x2, @cell),
        row <- Integer.floor_div(y, @height)..Integer.floor_div(y + @height, @height),
        do: {column, row}
  end

  ## Boxes and lines, by band

  # What a segment takes of each band it runs through: `{band, from, to}`,
  # only between the given heights.
  defp pieces(segment, top \\ nil, bottom \\ nil)

  defp pieces([{x, y1}, {x, y2}], _, _) do
    for band <- stacked(min(y1, y2), max(y1, y2), @bands), do: {band, x, x}
  end

  defp pieces([{ax, ay}, {bx, by}], top, bottom) when ay > by,
    do: pieces([{bx, by}, {ax, ay}], top, bottom)

  defp pieces([{ax, ay}, {bx, by}], top, bottom) do
    at = fn y -> if ay == by, do: bx, else: ax + div((bx - ax) * (y - ay), by - ay) end
    bands = low(max(ay, top || ay), min(by, bottom || by))

    for {_, band} = key <- bands do
      from = if ay == by, do: ax, else: at.(max(ay, band * @low))
      to = at.(min(by, (band + 1) * @low))
      {key, min(from, to), max(from, to)}
    end
  end

  # How many pieces of a segment `count/4` takes for ones that meet the rect.
  defp near([{x, _}, {x, _}], {x1, _, x2, _}) when x <= x1 or x >= x2, do: 0

  defp near(segment, {x1, top, x2, bottom}) do
    Enum.count(pieces(segment, top, bottom - 1), fn {{size, band}, from, to} ->
      from < x2 and to > x1 and band * size < bottom and (band + 1) * size > top
    end)
  end

  # The bands from one height to another: the highest that they fill, and
  # lower ones above and below, so that their number hardly grows with the height.
  defp stacked(y1, y2, [size]), do: bands(y1, y2, size)

  defp stacked(y1, y2, [size, higher | rest]) do
    {from, to} = {div_floor(y1 - 1, higher) + 1, div_floor(y2 + 1, higher)}

    if from < to do
      bands(y1, from * higher - 1, size) ++
        stacked(from * higher, to * higher - 1, [higher | rest]) ++
        bands(to * higher, y2, size)
    else
      bands(y1, y2, size)
    end
  end

  defp low(y1, y2), do: bands(y1, y2, @low)

  defp bands(y1, y2, size),
    do: for(band <- div_floor(y1, size)..div_floor(y2, size)//1, y1 <= y2, do: {size, band})

  defp div_floor(a, b), do: Integer.floor_div(a, b)

  defp index(pieces) do
    pieces
    |> Enum.group_by(&elem(&1, 0), fn {_, from, to} -> {from, to} end)
    |> Map.new(fn {band, spans} ->
      {starts, ends} = Enum.unzip(spans)
      {band, {starts |> Enum.sort() |> List.to_tuple(), ends |> Enum.sort() |> List.to_tuple()}}
    end)
  end

  # `n` and how many pieces meet the rect, which are those that start before its
  # right end but do not end before its left one; no more once above `most`.
  defp count(index, rect, n, most, bands \\ @bands)

  defp count(index, {x1, top, x2, bottom} = rect, n, most, [size | higher]) when n <= most do
    n =
      for band <- bands(top, bottom - 1, size), {starts, ends} <- [index[band]], reduce: n do
        n -> n + below(starts, x2) - below(ends, x1 + 1)
      end

    count(index, rect, n, most, higher)
  end

  defp count(_index, _rect, n, _most, _bands), do: n

  # How many of the sorted values are smaller than `x`.
  defp below(sorted, x), do: below(sorted, x, 0, tuple_size(sorted))
  defp below(_sorted, _x, lo, hi) when lo == hi, do: lo

  defp below(sorted, x, lo, hi) do
    middle = div(lo + hi, 2)

    if elem(sorted, middle) < x,
      do: below(sorted, x, middle + 1, hi),
      else: below(sorted, x, lo, middle)
  end

  # Whether a segment runs through the inside of the rect (Liang-Barsky).
  defp crosses?([{ax, ay}, {bx, by}], {x1, y1, x2, y2}) do
    {dx, dy} = {bx - ax, by - ay}

    [{-dx, ax - x1}, {dx, x2 - ax}, {-dy, ay - y1}, {dy, y2 - ay}]
    |> Enum.reduce_while({0.0, 1.0}, fn {p, q}, {from, to} ->
      cond do
        p == 0 and q <= 0 -> {:halt, {1.0, 0.0}}
        p == 0 -> {:cont, {from, to}}
        p < 0 -> {:cont, {max(from, q / p), to}}
        true -> {:cont, {from, min(to, q / p)}}
      end
    end)
    |> then(fn {from, to} -> to - from > 1.0e-9 end)
  end
end
