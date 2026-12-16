# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Layout.Rows do
  @moduledoc """
  Places boxes in fixed rows and routes the lines between them at right
  angles, for the diagram of a «component» (see `SdmUml.Layout`).

  Each row lies below the one before it, its boxes left to right in the
  given order, all as high as the highest of the row. A line between two
  boxes leaves the bottom of the upper one (or of either, if they share a
  row), runs horizontally in the gap below its row and enters the other
  box; if the boxes overlap horizontally in neighbouring rows, it is one
  vertical line. A *delegation* joins a box to the left or right border of
  the diagram: horizontally from the box's side if no box of its row lies
  between, else from the box's bottom down into the gap below its row and
  along it to the border.

  A line between neighbours in a row runs straight across between them
  (`vertical: :across`); there is little room for a label.

  Lines that meet the same side of a box are spread along it in the order
  of where they go, so that they do not cross on the way. In a gap, every
  horizontal segment gets a track; shorter segments get the upper tracks,
  so that lines nest instead of crossing (a delegation that leaves nearer
  to its border runs above one that leaves further from it), and segments
  that do not overlap share a track. Each gap is as high as its tracks
  need.

  Everything is integer arithmetic on the given order, so the result is a
  function of its input.
  """

  @typedoc "A box to place: id, width, height."
  @type box :: {term(), pos_integer(), pos_integer()}

  @typedoc "A line between two boxes: the ids of its source and target."
  @type edge :: {term(), term()}

  @typedoc "A line from a box to the `:left` or `:right` border of the diagram."
  @type delegation :: {term(), :left | :right}

  @type point :: {integer(), integer()}

  @type result :: %{
          positions: %{term() => point()},
          heights: %{term() => pos_integer()},
          edges: [%{points: [point()], label_at: point(), vertical: boolean() | :across}],
          delegations: [%{points: [point()], y: integer()}],
          width: non_neg_integer(),
          height: non_neg_integer()
        }

  @doc """
  Places the `rows` of boxes and routes `edges` and `delegations`, with
  `margin` around everything, `gap` between the boxes of a row, at least
  `row_gap` between rows and `track` between the tracks of a gap. Edges
  and delegations are returned in the given order: an edge's points from
  its source to its target, a delegation's from the left border to its
  box or from its box to the right border, with the `y` where it meets
  the border. The edges of a box must join it to another box of the rows.
  """
  @spec arrange([[box()]], [edge()], [delegation()], keyword()) :: result()
  def arrange(rows, edges, delegations, opts) do
    margin = Keyword.fetch!(opts, :margin)
    gap = Keyword.fetch!(opts, :gap)
    row_gap = Keyword.fetch!(opts, :row_gap)
    track = Keyword.fetch!(opts, :track)
    side_spacing = Keyword.fetch!(opts, :side_spacing)

    # An edge between rows that are not neighbours runs down (or up) a
    # lane of its own left of the boxes, so that it crosses none.
    row_index = for {row, r} <- Enum.with_index(rows), {id, _, _} <- row, into: %{}, do: {id, r}
    long = Enum.filter(edges, fn {a, b} -> abs(row_index[a] - row_index[b]) > 1 end)
    lanes = long |> Enum.with_index() |> Map.new(fn {e, k} -> {e, margin + (k + 1) * track} end)
    left = if long == [], do: margin, else: margin + (length(long) + 1) * track

    {xs, row_of, heights, right} = place_x(rows, left, gap)
    w = right + margin

    rects = for {id, {x, ww}} <- xs, into: %{}, do: {id, {x, ww, heights[id], row_of[id]}}

    # How each edge and delegation runs, before the tracks are known.
    column = for row <- rows, {{id, _, _}, k} <- Enum.with_index(row), into: %{}, do: {id, k}
    edge_plans = Enum.map(edges, &plan_edge(&1, rects, column, lanes[&1]))
    delegation_plans = Enum.map(delegations, &plan_delegation(&1, rects, rows))

    # A box is high enough for the delegations that leave its sides to be
    # side_spacing apart, and so is its row.
    rows = grow_for_sides(rows, delegation_plans, side_spacing)
    heights = for row <- rows, {id, _, h} <- row, into: %{}, do: {id, h}
    rects = Map.new(rects, fn {id, {x, ww, _, r}} -> {id, {x, ww, heights[id], r}} end)

    {edge_plans, delegation_plans} = attach(edge_plans, delegation_plans, rects, w)

    segments =
      Enum.flat_map(Enum.with_index(edge_plans), fn {p, i} -> segments({:edge, i}, p, w) end) ++
        Enum.flat_map(Enum.with_index(delegation_plans), fn {p, i} ->
          segments({:delegation, i}, p, w)
        end)

    tracks = assign_tracks(segments)
    used = tracks |> Enum.group_by(fn {_, {g, _}} -> g end, fn {_, {_, t}} -> t end)

    gap_h = fn g ->
      case used[g] do
        nil -> row_gap
        ts -> max(row_gap, (Enum.max(ts) + 2) * track)
      end
    end

    row_heights =
      rows
      |> Enum.map(fn row -> row |> Enum.map(&elem(&1, 2)) |> Enum.max(fn -> 0 end) end)

    {tops, _} =
      row_heights
      |> Enum.with_index()
      |> Enum.map_reduce(margin, fn {h, i}, y -> {y, y + h + gap_h.(i)} end)

    # Below the last row, a gap only if lines run there.
    last = length(rows) - 1
    bottom = List.last(tops, margin) + List.last(row_heights, 0)
    bottom = if used[last], do: bottom + gap_h.(last), else: bottom

    tops = tops |> Enum.with_index() |> Map.new(fn {y, i} -> {i, y} end)
    track_y = fn {g, t} -> tops[g] + Enum.at(row_heights, g) + (t + 1) * track end

    positions = Map.new(xs, fn {id, {x, _}} -> {id, {x, tops[row_of[id]]}} end)
    heights = Map.new(rects, fn {id, {_, _, _, r}} -> {id, Enum.at(row_heights, r)} end)
    geo = %{rects: rects, positions: positions, heights: heights}

    %{
      positions: positions,
      heights: heights,
      edges:
        edge_plans
        |> Enum.with_index()
        |> Enum.map(fn {p, i} ->
          edge_points(p, geo, {tracks[{:edge, i}], tracks[{:edge2, i}]}, track_y)
        end),
      delegations:
        delegation_plans
        |> Enum.with_index()
        |> Enum.map(fn {p, i} ->
          delegation_points(p, geo, tracks[{:delegation, i}], track_y, w)
        end),
      width: w,
      height: bottom + margin
    }
  end

  # The x of every box, its row, its height and where the widest row ends.
  defp place_x(rows, margin, gap) do
    {xs, row_of, right} =
      rows
      |> Enum.with_index()
      |> Enum.reduce({%{}, %{}, margin}, fn {row, r}, {xs, row_of, right} ->
        {xs, x} =
          Enum.reduce(row, {xs, margin}, fn {id, w, _h}, {xs, x} ->
            {Map.put(xs, id, {x, w}), x + w + gap}
          end)

        row_of = Enum.reduce(row, row_of, fn {id, _, _}, acc -> Map.put(acc, id, r) end)
        {xs, row_of, max(right, x - gap)}
      end)

    heights = for row <- rows, {id, _, h} <- row, into: %{}, do: {id, h}
    {xs, row_of, heights, right}
  end

  defp grow_for_sides(rows, delegation_plans, spacing) do
    need =
      delegation_plans
      |> Enum.filter(&(&1.gap == nil))
      |> Enum.frequencies_by(&{&1.box, &1.side})
      |> Enum.reduce(%{}, fn {{id, _}, n}, acc -> Map.update(acc, id, n, &max(&1, n)) end)

    Enum.map(rows, fn row ->
      Enum.map(row, fn {id, w, h} -> {id, w, max(h, (Map.get(need, id, 0) + 1) * spacing)} end)
    end)
  end

  ## Plans

  # An edge: from which side of each box it leaves and in which gap it
  # runs; :straight if the boxes are in neighbouring rows and overlap.
  # An edge that spans rows between runs in the gap next to each of its
  # boxes (`gap`, `gap2`) and down its `lane` between them; one between
  # neighbours in a row runs straight across from one to the other.
  defp plan_edge({from, to}, rects, column, lane) do
    {_, _, _, ra} = rects[from]
    {_, _, _, rb} = rects[to]
    next = ra == rb and abs(column[from] - column[to]) == 1

    plan = edge_sides(from, to, ra, rb, next and column[from] < column[to], next)

    cond do
      lane -> Map.put(plan, :lane, lane)
      Map.has_key?(plan, :pair) -> plan
      true -> %{plan | gap: min(ra, rb), gap2: nil}
    end
  end

  defp edge_sides(from, to, ra, rb, rightwards, next) do
    cond do
      rightwards ->
        %{from: from, to: to, from_side: :right, to_side: :left, gap: nil, pair: {from, :right}}

      next ->
        %{from: from, to: to, from_side: :left, to_side: :right, gap: nil, pair: {to, :right}}

      ra < rb ->
        %{from: from, to: to, from_side: :bottom, to_side: :top, gap: ra, gap2: rb - 1}

      ra > rb ->
        %{from: from, to: to, from_side: :top, to_side: :bottom, gap: ra - 1, gap2: rb}

      true ->
        %{from: from, to: to, from_side: :bottom, to_side: :bottom, gap: ra, gap2: nil}
    end
  end

  # The positions of the lines that meet one side of a box, evenly spread
  # along it.
  defp spread({{id, side}, list}, rects) do
    {x, ww, h, _} = rects[id]
    n = length(list)
    across = side in [:left, :right]
    span = if across, do: h, else: ww

    list
    |> Enum.with_index()
    |> Enum.sort_by(fn {{_, toward, key}, i} ->
      if across, do: {i, key}, else: {toward, i, key}
    end)
    |> Enum.with_index()
    |> Enum.map(fn {{{_, _, key}, _}, k} ->
      offset = div((k + 1) * span, n + 1)
      {key, if(across, do: offset, else: x + offset)}
    end)
  end

  # A delegation: straight from the box's side if it is the last box of
  # its row towards that border, else down from its bottom.
  defp plan_delegation({id, side}, rects, rows) do
    {_, _, _, r} = rects[id]
    row = Enum.at(rows, r)
    last = if side == :left, do: hd(row), else: List.last(row)

    if elem(last, 0) == id,
      do: %{box: id, side: side, from_side: side, gap: nil},
      else: %{box: id, side: side, from_side: :bottom, gap: r}
  end

  # Spreads the lines that meet each side of each box along it, in the
  # order of the x (or, on a left or right side, of the order given) of
  # where they go.
  defp attach(edge_plans, delegation_plans, rects, w) do
    center = fn id ->
      {x, ww, _, _} = rects[id]
      x + div(ww, 2)
    end

    # An edge between neighbours meets both at the same height: where it
    # leaves the right side of the left one.
    ends =
      Enum.flat_map(Enum.with_index(edge_plans), fn
        {%{pair: pair}, i} ->
          [{pair, 0, {:edge, i, :pair}}]

        {p, i} ->
          [
            {{p.from, p.from_side}, center.(p.to), {:edge, i, :from}},
            {{p.to, p.to_side}, center.(p.from), {:edge, i, :to}}
          ]
      end) ++
        Enum.map(Enum.with_index(delegation_plans), fn {p, i} ->
          toward = if p.side == :left, do: -1, else: w + 1
          {{p.box, p.from_side}, toward, {:delegation, i, :from}}
        end)

    at =
      ends
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.flat_map(&spread(&1, rects))
      |> Map.new()

    edge_plans =
      edge_plans
      |> Enum.with_index()
      |> Enum.map(fn
        {%{pair: _} = p, i} ->
          Map.merge(p, %{from_at: at[{:edge, i, :pair}], to_at: at[{:edge, i, :pair}]})

        {p, i} ->
          Map.merge(p, %{from_at: at[{:edge, i, :from}], to_at: at[{:edge, i, :to}]})
      end)

    delegation_plans =
      delegation_plans
      |> Enum.with_index()
      |> Enum.map(fn {p, i} -> Map.put(p, :at, at[{:delegation, i, :from}]) end)

    {edge_plans |> Enum.map(&straighten(&1, rects)), delegation_plans}
  end

  # An edge between overlapping boxes of neighbouring rows is one vertical
  # line, at its source's end if that lies over the target, else at its
  # target's end.
  defp straighten(%{from_side: s, to_side: t} = p, rects) when s != t do
    {xa, wa, _, ra} = rects[p.from]
    {xb, wb, _, rb} = rects[p.to]
    over = fn x, bx, bw -> x > bx and x < bx + bw end

    cond do
      abs(ra - rb) != 1 -> p
      over.(p.from_at, xb, wb) -> Map.merge(p, %{to_at: p.from_at, gap: nil})
      over.(p.to_at, xa, wa) -> Map.merge(p, %{from_at: p.to_at, gap: nil})
      true -> p
    end
  end

  defp straighten(p, _rects), do: p

  ## Tracks

  # The horizontal segment of a plan in its gap: {key, gap, from x, to x}.
  defp segments(_key, %{gap: nil}, _w), do: []

  defp segments({:edge, i}, %{lane: lane, from_at: a, to_at: b, gap: g, gap2: g2}, _w),
    do: [{{:edge, i}, g, lane, a}, {{:edge2, i}, g2, lane, b}]

  defp segments(key, %{from_at: a, to_at: b, gap: g}, _w), do: [{key, g, min(a, b), max(a, b)}]

  defp segments(key, %{side: :left, at: a, gap: g}, _w), do: [{key, g, 0, a}]
  defp segments(key, %{side: :right, at: a, gap: g}, w), do: [{key, g, a, w}]

  # Shorter segments first, each on the upper-most track of its gap where
  # it overlaps no segment already there.
  defp assign_tracks(segments) do
    segments
    |> Enum.sort_by(fn {key, g, a, b} -> {g, b - a, a, key} end)
    |> Enum.reduce({%{}, %{}}, fn {key, g, a, b}, {tracks, taken} ->
      on = Map.get(taken, g, [])
      t = Stream.iterate(0, &(&1 + 1)) |> Enum.find(&free?(on, &1, a, b))
      {Map.put(tracks, key, {g, t}), Map.put(taken, g, [{t, a, b} | on])}
    end)
    |> elem(0)
  end

  defp free?(on, t, a, b) do
    not Enum.any?(on, fn {tt, aa, bb} -> tt == t and overlap?(a, b, aa, bb) end)
  end

  defp overlap?(a, b, aa, bb), do: a <= bb and aa <= b

  ## Points

  defp edge_points(p, geo, tracked, track_y) do
    a = side_point(geo, p.from, p.from_side, p.from_at)
    b = side_point(geo, p.to, p.to_side, p.to_at)

    case tracked do
      {t1, t2} when t2 != nil ->
        {y1, y2} = {track_y.(t1), track_y.(t2)}
        {{xa, _}, {xb, _}} = {a, b}
        lane = p.lane
        points = [a, {xa, y1}, {lane, y1}, {lane, y2}, {xb, y2}, b]
        %{points: points, label_at: {div(xa + lane, 2), y1}, vertical: false}

      {nil, nil} ->
        {xa, ya} = a
        {xb, yb} = b

        if ya == yb,
          do: %{points: [a, b], label_at: {div(xa + xb, 2), ya}, vertical: :across},
          else: %{points: [a, b], label_at: {xa, div(ya + yb, 2)}, vertical: true}

      {gt, nil} ->
        y = track_y.(gt)
        {xa, _} = a
        {xb, _} = b
        %{points: [a, {xa, y}, {xb, y}, b], label_at: {div(xa + xb, 2), y}, vertical: false}
    end
  end

  defp delegation_points(%{gap: nil} = p, geo, _tracked, _track_y, w) do
    {x, y} = geo.positions[p.box]

    case p.side do
      :left -> %{points: [{0, y + p.at}, {x, y + p.at}], y: y + p.at}
      :right -> %{points: [{x + elem(geo.rects[p.box], 1), y + p.at}, {w, y + p.at}], y: y + p.at}
    end
  end

  defp delegation_points(p, geo, gt, track_y, w) do
    {bx, by} = side_point(geo, p.box, :bottom, p.at)
    y = track_y.(gt)

    case p.side do
      :left -> %{points: [{0, y}, {bx, y}, {bx, by}], y: y}
      :right -> %{points: [{bx, by}, {bx, y}, {w, y}], y: y}
    end
  end

  defp side_point(geo, id, :left, at),
    do: {elem(geo.positions[id], 0), elem(geo.positions[id], 1) + at}

  defp side_point(geo, id, :right, at) do
    {x, y} = geo.positions[id]
    {x + elem(geo.rects[id], 1), y + at}
  end

  defp side_point(geo, id, :top, at), do: {at, elem(geo.positions[id], 1)}

  defp side_point(geo, id, :bottom, at),
    do: {at, elem(geo.positions[id], 1) + geo.heights[id]}
end
