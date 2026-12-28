# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Rows do
  @moduledoc """
  Places boxes in fixed rows and routes the lines between them at right
  angles, for the diagram of a «component» (see `SdmapUml.Layout`).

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
  need, with two tracks free above and below them: its lines lie in its
  middle, and a line that runs only below lower boxes of its row moves up
  to two tracks below them. An edge between rows that are not neighbours
  runs in a lane left or right of the boxes, on the side nearer to them,
  two tracks from the boxes.

  Everything is integer arithmetic on the given order, so the result is a
  function of its input.
  """

  # How many tracks lines keep from the boxes: between a gap's lines and
  # the rows above and below it, and between the lanes and the boxes.
  @clear 2

  @typedoc "A box to place: id, width, height."
  @type box :: {term(), pos_integer(), pos_integer()}

  @typedoc """
  A line between two boxes: the ids of its source and target, and how far
  the lines it carries fan out to either side of it where it meets a box
  (else none).
  """
  @type edge :: {term(), term()} | {term(), term(), non_neg_integer()}

  @typedoc """
  A line from a box to the `:left` or `:right` border of the diagram, with
  the room it takes along the box's side (else `side_spacing`).
  """
  @type delegation :: {term(), :left | :right} | {term(), :left | :right, pos_integer()}

  @type point :: {integer(), integer()}

  @type result :: %{
          positions: %{term() => point()},
          widths: %{term() => pos_integer()},
          heights: %{term() => pos_integer()},
          edges: [%{points: [point()], label_at: point(), vertical: boolean() | :across}],
          delegations: [%{points: [point()], y: integer(), meets: :left | :right | :bottom}],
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
  the border, and the side of the box it `meets`. The edges of a box must
  join it to another box of the rows.

  With `port_room`, the diagram keeps that much room beside each box for
  a port where a delegation meets it: between the boxes and a border that
  delegations reach, and between a row and the tracks of the gap below
  it where delegations leave the bottom of boxes. With `label_width`, the
  segment of an edge that carries its label (in the middle) rises beside
  the boxes of a row only where they are clear of a label that wide, which
  keeps `label_margin` from the borders of the diagram.
  """
  @spec arrange([[box()]], [edge()], [delegation()], keyword()) :: result()
  def arrange(rows, edges, delegations, opts) do
    margin = Keyword.fetch!(opts, :margin)
    gap = Keyword.fetch!(opts, :gap)
    row_gap = Keyword.fetch!(opts, :row_gap)
    track = Keyword.fetch!(opts, :track)
    side_spacing = Keyword.fetch!(opts, :side_spacing)
    port_room = Keyword.get(opts, :port_room, 0)
    edge_port_room = Keyword.get(opts, :edge_port_room, 0)
    label_width = Keyword.get(opts, :label_width, 0)
    label_margin = Keyword.get(opts, :label_margin, 0)

    delegations = Enum.map(delegations, &with_room(&1, side_spacing))
    fans = Enum.map(edges, &fan/1)
    edges = Enum.map(edges, &{elem(&1, 0), elem(&1, 1)})

    room = &port_room(delegations, &1, port_room)

    {sides, left_lanes, right_lanes} = lanes(rows, edges, gap)
    left = margin + lanes_width(left_lanes, track) + room.(:left)

    pair_gaps = Keyword.get(opts, :pair_gaps, %{})
    {xs, row_of, heights, right} = place_x(rows, left, gap, pair_gaps)
    w = right + lanes_width(right_lanes, track) + margin + room.(:right)

    lanes = Map.new(sides, fn {e, side} -> {e, lane_x(side, margin, right, track)} end)

    rects = for {id, {x, ww}} <- xs, into: %{}, do: {id, {x, ww, heights[id], row_of[id]}}

    # How each edge and delegation runs, before the tracks are known.
    column = for row <- rows, {{id, _, _}, k} <- Enum.with_index(row), into: %{}, do: {id, k}

    edge_plans =
      edges
      |> Enum.with_index()
      |> Enum.zip(fans)
      |> Enum.map(fn {{e, i}, fan} ->
        e |> plan_edge(rects, column, lanes[i]) |> Map.put(:fan, fan)
      end)

    delegation_plans = Enum.map(delegations, &plan_delegation(&1, rects, rows))

    # A box is high enough for the delegations that leave its sides to be
    # side_spacing apart; its row as high as its highest box.
    rows = grow_for_sides(rows, delegation_plans)
    heights = for row <- rows, {id, _, h} <- row, into: %{}, do: {id, h}
    rects = Map.new(rects, fn {id, {x, ww, _, r}} -> {id, {x, ww, heights[id], r}} end)

    {edge_plans, delegation_plans} =
      attach(edge_plans, delegation_plans, rects, {w, side_spacing, track})

    drops = drops(edge_plans, delegation_plans)
    edge_plans = Enum.map(edge_plans, &clear_of_drops(&1, drops, rects, track))
    delegation_plans = clear_of_tops(delegation_plans, edge_plans, drops, rects, track)

    {tracks, used, offset, spans} =
      route(edge_plans, delegation_plans, w, {track, port_room, edge_port_room})

    # A gap keeps @clear tracks free above and below its lines, or the
    # room for the ports where its lines end and half a track more
    # (above and below alike).
    room = fn g -> max(@clear * track, Map.get(offset, g, 0) + div(track, 2)) end

    gap_h = fn g ->
      case used[g] do
        nil -> row_gap
        ts -> max(row_gap, 2 * room.(g) + Enum.max(ts) * track)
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

    # The lines of a gap lie in its middle, at least @clear tracks below
    # the highest box of its row (`first`); a line that runs only below
    # lower boxes of the row moves up to @clear tracks below them (`floor`).
    first = fn g ->
      spread = Enum.max(used[g]) * track
      tops[g] + Enum.at(row_heights, g) + max(room.(g), div(gap_h.(g) - spread, 2))
    end

    # It stays below the delegations that leave a side of a box of its
    # row straight for the border, too.
    fans =
      for {%{fan: fan}, i} <- Enum.with_index(edge_plans),
          key <- [{:edge, i}, {:edge2, i}],
          into: %{},
          do: {key, fan}

    floor = fn key, g, lo, hi ->
      # The lines a segment carries fan out to either side of it.
      fan = Map.get(fans, key, 0)

      {lo, hi} =
        if match?({:edge, _}, key) do
          # A label that would reach into the margin moves back from it.
          x = div(lo + hi, 2) - div(label_width, 2)
          left = min(x, w - label_margin - label_width)
          right = max(x, label_margin) + label_width
          {min(lo, left), max(hi, right)}
        else
          {lo, hi}
        end

      under = {lo - fan - track, hi + fan + track}
      tops[g] + lowest(rects, delegation_plans, g, under, {track, w}) + room.(g)
    end

    ys =
      (segments_of(edge_plans, :edge, w) ++ segments_of(delegation_plans, :delegation, w))
      |> Enum.filter(&Map.has_key?(tracks, elem(&1, 0)))
      |> track_ys(tracks, {first, floor}, {track, spans})

    track_y = &Map.fetch!(ys, &1)

    positions = Map.new(xs, fn {id, {x, _}} -> {id, {x, tops[row_of[id]]}} end)
    # Each box keeps its own height, at the top of its row: a box as high
    # as the highest of its row would be mostly empty.
    heights = Map.new(rects, fn {id, {_, _, h, _}} -> {id, h} end)
    # Where the row of each box ends, below its highest box.
    row_bottoms =
      Map.new(rects, fn {id, {_, _, _, r}} -> {id, tops[r] + Enum.at(row_heights, r)} end)

    geo = %{rects: rects, positions: positions, heights: heights, row_bottoms: row_bottoms}

    %{
      positions: positions,
      widths: Map.new(xs, fn {id, {_, ww}} -> {id, ww} end),
      heights: heights,
      edges:
        edge_plans
        |> Enum.with_index()
        |> Enum.map(fn {p, i} ->
          edge_points(
            p,
            geo,
            {track_of(tracks, {:edge, i}), track_of(tracks, {:edge2, i})},
            track_y
          )
        end),
      delegations:
        delegation_plans
        |> Enum.with_index()
        |> Enum.map(fn {p, i} ->
          delegation_points(p, geo, track_of(tracks, {:delegation, i}), track_y, w)
        end),
      width: w,
      height: bottom + margin
    }
  end

  # The x of every box, its row, its height and where the widest row ends.
  defp place_x(rows, margin, gap, pair_gaps \\ %{}) do
    {xs, row_of, right} =
      rows
      |> Enum.with_index()
      |> Enum.reduce({%{}, %{}, margin}, fn {row, r}, {xs, row_of, right} ->
        {xs, x, _} = Enum.reduce(row, {xs, margin, nil}, &place_box(&1, &2, gap, pair_gaps))

        row_of = Enum.reduce(row, row_of, fn {id, _, _}, acc -> Map.put(acc, id, r) end)
        {xs, row_of, max(right, x)}
      end)

    heights = for row <- rows, {id, _, h} <- row, into: %{}, do: {id, h}
    {xs, row_of, heights, right}
  end

  # A box placed after its left neighbour, if any. Neighbours that lines
  # join directly keep the room those lines ask for.
  defp place_box({id, w, _h}, {xs, x, prev}, gap, pair_gaps) do
    x = if prev, do: x + Map.get(pair_gaps, {prev, id}, gap), else: x
    {Map.put(xs, id, {x, w}), x + w, id}
  end

  # A box is high enough for the delegations that leave its left or right
  # side: the room of each, which is at least `side_spacing`; so the first
  # lies half of that below the top (see `spread/3`) and the last at least
  # as far above the bottom.
  defp grow_for_sides(rows, delegation_plans) do
    need =
      delegation_plans
      |> Enum.filter(&(&1.gap == nil))
      |> Enum.group_by(&{&1.box, &1.side}, & &1.room)
      |> Enum.reduce(%{}, fn {{id, _}, rooms}, acc ->
        Map.update(acc, id, Enum.sum(rooms), &max(&1, Enum.sum(rooms)))
      end)

    Enum.map(rows, fn row ->
      Enum.map(row, fn {id, w, h} -> {id, w, max(h, Map.get(need, id, 0))} end)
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

  # The positions of the lines that meet one side of a box: on a left or
  # right side where only delegations meet it, one below the other from
  # half of `spacing` below the top, each the room of the one before below
  # it; else evenly spread along it, on a left or right side no lower than
  # `limits` allows for the box (the height of a neighbour it is joined to).
  # Along a top or bottom, the gaps lie between the outer lines of edges
  # whose lines fan out (`fans`, by key), where the box is wide enough.
  defp spread({{id, side}, list}, rects, spacing, limits, fans) do
    {x, ww, h, _} = rects[id]
    across = side in [:left, :right]
    span = if across, do: min(h, Map.get(limits, id, h)), else: ww

    sorted =
      list
      |> Enum.with_index()
      |> Enum.sort_by(fn {{_, toward, key, _}, i} ->
        if across, do: {i, key}, else: {toward, i, key}
      end)
      |> Enum.map(&elem(&1, 0))

    if across and Enum.all?(sorted, &(elem(&1, 3) != nil)) do
      sorted
      |> Enum.map_reduce(div(spacing, 2), fn {_, _, key, room}, y -> {{key, y}, y + room} end)
      |> elem(0)
    else
      fans = if across, do: %{}, else: fans
      at = if across, do: 0, else: x

      sorted
      |> spread_evenly(span, fn {_, _, key, _} -> Map.get(fans, key, 0) end)
      |> Enum.map(fn {key, offset} -> {key, at + offset} end)
    end
  end

  # How far below the top of row `g` its boxes and the delegations that
  # leave their sides (a track below those) reach between x `lo` and `hi`.
  defp lowest(rects, delegation_plans, g, {lo, hi}, {track, w}) do
    below = for {_, {x, ww, h, ^g}} <- rects, x < hi, x + ww > lo, do: h

    beside =
      for %{gap: nil, box: id, side: side, at: at} <- delegation_plans,
          {x, ww, _, r} = rects[id],
          r == g,
          {a, b} = border_run(side, x, ww, w),
          a < hi and b > lo,
          do: at + track

    Enum.max(below ++ beside, fn -> 0 end)
  end

  defp border_run(:left, x, _ww, _w), do: {0, x}
  defp border_run(:right, x, ww, w), do: {x + ww, w}

  # Positions spread evenly along a side of length `span`, the gaps between
  # the outer lines of the fanned out ones (`fan`) where they fit.
  defp spread_evenly(sorted, span, fan) do
    n = length(sorted)
    fanned = 2 * Enum.sum_by(sorted, fan)
    {free, fan} = if fanned < span, do: {span - fanned, fan}, else: {span, fn _ -> 0 end}

    sorted
    |> Enum.with_index()
    |> Enum.map_reduce(0, fn {e, k}, before ->
      {{elem(e, 2), div((k + 1) * free, n + 1) + before + fan.(e)}, before + 2 * fan.(e)}
    end)
    |> elem(0)
  end

  # A delegation: straight from the box's side if it is the last box of
  # its row towards that border, else down from its bottom.
  defp plan_delegation({id, side, room}, rects, rows) do
    {_, _, _, r} = rects[id]
    row = Enum.at(rows, r)
    last = if side == :left, do: hd(row), else: List.last(row)

    if elem(last, 0) == id,
      do: %{box: id, side: side, from_side: side, gap: nil, room: room},
      else: %{box: id, side: side, from_side: :bottom, gap: r, room: room}
  end

  # Spreads the lines that meet each side of each box along it, in the
  # order of the x (or, on a left or right side, of the order given) of
  # where they go.
  defp attach(edge_plans, delegation_plans, rects, {w, spacing, track}) do
    center = fn id ->
      {x, ww, _, _} = rects[id]
      x + div(ww, 2)
    end

    # An edge between neighbours meets both at the same height: where it
    # leaves the right side of the left one.
    ends =
      Enum.flat_map(Enum.with_index(edge_plans), fn
        {%{pair: pair}, i} ->
          [{pair, 0, {:edge, i, :pair}, nil}]

        {p, i} ->
          [
            {{p.from, p.from_side}, center.(p.to), {:edge, i, :from}, nil},
            {{p.to, p.to_side}, center.(p.from), {:edge, i, :to}, nil}
          ]
      end) ++
        Enum.map(Enum.with_index(delegation_plans), fn {p, i} ->
          toward = if p.side == :left, do: -1, else: w + 1
          {{p.box, p.from_side}, toward, {:delegation, i, :from}, p.room}
        end)

    end_fans =
      for {p, i} <- Enum.with_index(edge_plans), side <- [:from, :to], into: %{} do
        {{:edge, i, side}, p.fan}
      end

    # Boxes keep their own heights, so an edge between neighbours spreads
    # along the shorter of the two sides it joins.
    limits =
      for %{pair: {box, _}} = p <- edge_plans, reduce: %{} do
        acc ->
          other = if p.from == box, do: p.to, else: p.from
          {_, _, h, _} = rects[other]
          Map.update(acc, box, h, &min(&1, h))
      end

    at =
      ends
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.flat_map(&spread(&1, rects, spacing, limits, end_fans))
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

    # Straightening moves an end along its side; the ends already there
    # (with the ends moved before) keep it a track apart from them, and
    # from the outer lines where lines fan out.
    sides = ends |> Enum.group_by(&elem(&1, 0), &elem(&1, 2))
    fans = edge_plans |> Enum.with_index() |> Map.new(fn {p, i} -> {i, p.fan} end)

    fan_of = fn
      {:edge, j, _} -> fans[j]
      _ -> 0
    end

    {edge_plans, _} =
      edge_plans
      |> Enum.with_index()
      |> Enum.map_reduce(at, fn {p, i}, at ->
        clear? = fn box_side, x, own ->
          sides
          |> Map.get(box_side, [])
          |> Enum.all?(&(&1 == own or abs(at[&1] - x) >= track + p.fan + fan_of.(&1)))
        end

        q = straighten(p, i, rects, clear?)
        {q, moved(at, p, q, i)}
      end)

    {edge_plans, delegation_plans}
  end

  defp moved(at, %{pair: _}, _q, _i), do: at

  defp moved(at, _p, q, i),
    do: at |> Map.put({:edge, i, :from}, q.from_at) |> Map.put({:edge, i, :to}, q.to_at)

  # The track of each horizontal segment in its gap, the tracks used in
  # each gap and the room kept above a gap's tracks for ports.
  defp route(edge_plans, delegation_plans, w, {track, port_room, edge_port_room}) do
    segments =
      Enum.flat_map(Enum.with_index(edge_plans), fn {p, i} -> segments({:edge, i}, p, w) end) ++
        Enum.flat_map(Enum.with_index(delegation_plans), fn {p, i} ->
          segments({:delegation, i}, p, w)
        end)

    # A delegation to a border takes as many tracks as its port needs room
    # on that border, so that ports lie apart as their delegations do.
    spans =
      for {p, i} <- Enum.with_index(delegation_plans),
          into: %{},
          do: {{:delegation, i}, max(1, div(p.room + track - 1, track))}

    # An edge whose lines fan out takes two tracks and runs between them,
    # so that its outer lines keep a track from the lines beside it.
    spans =
      for {%{fan: fan}, i} <- Enum.with_index(edge_plans),
          fan > 0,
          key <- [{:edge, i}, {:edge2, i}],
          into: spans,
          do: {key, 2}

    {tracks, taken} = assign_tracks(segments, spans)
    used = Map.new(taken, fn {g, on} -> {g, Enum.map(on, &elem(&1, 0))} end)

    # A gap where delegations leave the bottom of boxes keeps room for
    # their ports above its tracks.
    offset =
      for %{gap: g} <- delegation_plans, g != nil, into: %{}, do: {g, port_room}

    # A gap that edges with ports at their ends cross keeps
    # room for those ports above its tracks too.
    edge_gaps = for p <- edge_plans, g <- [p.gap, Map.get(p, :gap2)], g != nil, uniq: true, do: g

    offset =
      Enum.reduce(edge_gaps, offset, fn g, acc ->
        Map.update(acc, g, edge_port_room, &max(&1, edge_port_room))
      end)

    {tracks, used, offset, spans}
  end

  # An edge between rows that are not neighbours runs down (or up) a lane
  # of its own beside the boxes, so that it crosses none: on the side
  # nearer the middle of its two boxes, but neither side takes more than
  # two thirds of the lanes. Returns the side and number of each edge's
  # lane, counted from the margin on the left and from the boxes on the
  # right, and the number of lanes on each side.
  defp lanes(rows, edges, gap) do
    row_index = for {row, r} <- Enum.with_index(rows), {id, _, _} <- row, into: %{}, do: {id, r}
    {xs, _, _, right} = place_x(rows, 0, gap)
    # Four times the x of the middle between the boxes' centres, against
    # twice the width of the rows: left of their middle or right of it.
    mid = fn {{a, b}, _} -> centre2(xs[a]) + centre2(xs[b]) end

    long =
      edges
      |> Enum.with_index()
      |> Enum.filter(fn {{a, b}, _} -> abs(row_index[a] - row_index[b]) > 1 end)
      |> Enum.sort_by(&{mid.(&1), &1})

    n = length(long)
    nearer_left = Enum.count(long, &(mid.(&1) <= 2 * right))
    {left, right_side} = Enum.split(long, nearer_left |> max(div(n, 3)) |> min(n - div(n, 3)))

    sides =
      Enum.with_index(Enum.reverse(left), &{elem(&1, 1), {:left, &2}}) ++
        Enum.with_index(right_side, &{elem(&1, 1), {:right, &2}})

    {Map.new(sides), length(left), length(right_side)}
  end

  defp centre2({x, w}), do: 2 * x + w

  defp fan({_, _, fan}), do: fan
  defp fan(_), do: 0

  # The room beside the boxes for ports on a side that delegations reach.
  defp port_room(delegations, side, room) do
    if Enum.any?(delegations, &(elem(&1, 1) == side)), do: room, else: 0
  end

  # Lanes lie a track apart, the outermost a track inside the margins,
  # the innermost @clear tracks from the boxes.
  defp lane_x({:left, k}, margin, _right, track), do: margin + (k + 1) * track
  defp lane_x({:right, k}, _margin, right, track), do: right + (@clear + k) * track

  # The room that lanes take beside the boxes: a track each, a track from
  # the margin and @clear tracks from the boxes; none without lanes.
  defp lanes_width(0, _track), do: 0
  defp lanes_width(n, track), do: (n + @clear) * track

  defp segments_of(plans, kind, w) do
    plans
    |> Enum.with_index()
    |> Enum.flat_map(fn {p, i} -> segments({kind, i}, p, w) end)
  end

  defp track_of(tracks, key), do: if(Map.has_key?(tracks, key), do: key)

  # The y of each segment: on its track below the first line of its gap,
  # or higher where it runs only below lower boxes of the row (`floor`),
  # but always a track below the segments of upper tracks that it
  # overlaps, so that lines still nest.
  defp track_ys(segments, tracks, {first, floor}, {track, spans}) do
    segments
    |> Enum.sort_by(fn {key, _, lo, hi, _} -> {elem(tracks[key], 1), lo, hi} end)
    |> Enum.reduce({%{}, []}, fn {key, g, lo, hi, _}, {ys, placed} ->
      {^g, t} = tracks[key]

      above =
        for {g2, lo2, hi2, y2} <- placed,
            g2 == g,
            lo2 <= hi + track and lo <= hi2 + track,
            do: y2 + track

      y = min(first.(g) + t * track, Enum.max([floor.(key, g, lo, hi) | above]))
      # An edge over two tracks runs between them; the lines below it keep
      # a track from the second.
      extra = if elem(key, 0) == :delegation, do: 0, else: (Map.get(spans, key, 1) - 1) * track
      {Map.put(ys, key, y + div(extra, 2)), [{g, lo, hi, y + extra} | placed]}
    end)
    |> elem(0)
  end

  defp with_room({id, side}, spacing), do: {id, side, spacing}
  defp with_room({_, _, _} = d, _spacing), do: d

  # Where lines leave the bottom of a box above each gap: {gap, x}.
  defp drops(edge_plans, delegation_plans) do
    Enum.flat_map(delegation_plans, fn
      %{gap: g, at: at} when g != nil -> [{g, at, 0}]
      _ -> []
    end) ++
      for p <- edge_plans, {g, :bottom, at} <- ends(p), do: {g, at, p.fan}
  end

  # The ends of an edge in its gaps: {gap, side, x}. An edge down a lane
  # ends in a gap at each of its boxes.
  defp ends(%{gap: nil}), do: []

  defp ends(%{lane: _, gap: g, gap2: g2} = p),
    do: [{g, p.from_side, p.from_at}, {g2, p.to_side, p.to_at}]

  defp ends(%{gap: g} = p), do: [{g, p.from_side, p.from_at}, {g, p.to_side, p.to_at}]

  # Where edges enter (or leave) the top of a box in the row below a gap:
  # {gap, x, fan}.
  # An edge straight down between neighbouring rows counts too.
  defp tops(edge_plans, rects) do
    for p <- edge_plans, {g, :top, at} <- ends(p) do
      {g, at, p.fan}
    end ++
      for %{gap: nil, from_side: s, to_side: t} = p <- edge_plans,
          s in [:top, :bottom] and t in [:top, :bottom],
          {_, _, _, ra} = rects[p.from],
          {_, _, _, rb} = rects[p.to] do
        {min(ra, rb), p.from_at, p.fan}
      end
  end

  # A delegation that leaves the bottom of a box still runs close beside an
  # edge into the row below where that box was too narrow for the edge to
  # move aside (see `clear_of_drops/4`): it moves along the bottom of its
  # own box instead, clear of those edges and of the other lines that
  # leave the bottoms of the row.
  defp clear_of_tops(delegation_plans, edge_plans, drops, rects, track) do
    tops = tops(edge_plans, rects)

    delegation_plans
    |> Enum.map_reduce(drops, &clear_of_top(&1, &2, tops, rects, track))
    |> elem(0)
  end

  defp clear_of_top(%{gap: g, at: at} = p, drops, tops, rects, track) when g != nil do
    edges = for {^g, x, fan} <- tops, do: {x, track + fan}
    rest = List.delete(drops, {g, at, 0})

    if Enum.any?(edges, fn {x, apart} -> abs(x - at) < apart end) do
      others = for {^g, x, fan} <- rest, do: {x, track + fan}
      moved = clear_x(at, edges ++ others, rects[p.box], track)
      {%{p | at: moved}, [{g, moved, 0} | rest]}
    else
      {p, drops}
    end
  end

  defp clear_of_top(p, drops, _tops, _rects, _track), do: {p, drops}

  # An edge that enters (or leaves) the top of a box in the row below a gap
  # moves along that top, by a track at a time, while it would run close
  # beside a line that leaves the bottom of a box above the gap. Lines
  # that fan out keep the track from their outermost line.
  defp clear_of_drops(%{gap: g} = p, drops, rects, track) when g != nil do
    # Its own drops do not count: it may run straight down.
    rest = drops -- for {gg, :bottom, at} <- ends(p), do: {gg, at, p.fan}
    [from_end, to_end] = ends(p)
    taken = fn gg -> for {^gg, at, fan} <- rest, do: {at, track + fan + p.fan} end

    p =
      case to_end do
        {gg, :top, at} -> %{p | to_at: clear_x(at, taken.(gg), rects[p.to], track, p.fan)}
        _ -> p
      end

    case from_end do
      {gg, :top, at} -> %{p | from_at: clear_x(at, taken.(gg), rects[p.from], track, p.fan)}
      _ -> p
    end
  end

  defp clear_of_drops(p, _drops, _rects, _track), do: p

  # The nearest place to `at`, a track at a time along the box or just
  # clear of a taken place, where a line with its fan keeps clear of the
  # `taken` places and inside the box.
  defp clear_x(at, taken, {x, ww, _, _}, track, fan \\ 0) do
    near? = fn a -> Enum.any?(taken, fn {d, apart} -> abs(d - a) < apart end) end

    steps = for k <- 1..(div(ww, track) + 1), c <- [at + k * track, at - k * track], do: c
    edges = for {d, apart} <- taken, c <- [d + apart, d - apart], do: c

    candidates =
      (steps ++ edges)
      |> Enum.filter(&(&1 - fan > x and &1 + fan < x + ww))
      |> Enum.sort_by(&{abs(&1 - at), &1 < at})

    if near?.(at), do: Enum.find(candidates, at, &(not near?.(&1))), else: at
  end

  # An edge between overlapping boxes of neighbouring rows is one vertical
  # line, at its source's end if that lies over the target, else at its
  # target's end, where the moved end keeps a track apart from the other
  # lines on its side (`clear?`); otherwise it runs through the gap.
  defp straighten(%{from_side: s, to_side: t} = p, i, rects, clear?) when s != t do
    {xa, wa, _, ra} = rects[p.from]
    {xb, wb, _, rb} = rects[p.to]
    # Its lines fan out to either side of it on both boxes.
    over = fn x, bx, bw -> x - p.fan > bx and x + p.fan < bx + bw end

    cond do
      abs(ra - rb) != 1 ->
        p

      over.(p.from_at, xb, wb) and clear?.({p.to, t}, p.from_at, {:edge, i, :to}) ->
        Map.merge(p, %{to_at: p.from_at, gap: nil})

      over.(p.to_at, xa, wa) and clear?.({p.from, s}, p.to_at, {:edge, i, :from}) ->
        Map.merge(p, %{from_at: p.to_at, gap: nil})

      true ->
        p
    end
  end

  defp straighten(p, _i, _rects, _clear?), do: p

  ## Tracks

  # The horizontal segment of a plan in its gap: {key, gap, from x, to x,
  # verticals}, the verticals being where it turns up into the row above
  # the gap or down into the row below it: {x, :up | :down}.
  defp segments(_key, %{gap: nil}, _w), do: []

  defp segments({:edge, i}, %{lane: lane, from_at: a, to_at: b, gap: g, gap2: g2} = p, _w) do
    [
      {{:edge, i}, g, min(lane, a), max(lane, a),
       [{a, turn(p.from_side)}, {lane, toward(g, g2)}]},
      {{:edge2, i}, g2, min(lane, b), max(lane, b), [{b, turn(p.to_side)}, {lane, toward(g2, g)}]}
    ]
  end

  defp segments(key, %{from_at: a, to_at: b, gap: g} = p, _w),
    do: [{key, g, min(a, b), max(a, b), [{a, turn(p.from_side)}, {b, turn(p.to_side)}]}]

  defp segments(key, %{side: :left, at: a, gap: g}, _w), do: [{key, g, 0, a, [{a, :up}]}]
  defp segments(key, %{side: :right, at: a, gap: g}, w), do: [{key, g, a, w, [{a, :up}]}]

  # A line that leaves or enters the bottom of a box turns up from its
  # gap, one at the top of a box down.
  defp turn(:bottom), do: :up
  defp turn(:top), do: :down

  defp toward(g, other) when other > g, do: :down
  defp toward(_g, _other), do: :up

  # Whether segment `a` has to lie below `b` where they overlap, so that
  # neither crosses the other: it does if `a` turns down within `b`, or `b`
  # turns up within `a`.
  defp below?({_, _, a1, a2, va}, {_, _, b1, b2, vb}) do
    Enum.any?(va, fn {x, dir} -> dir == :down and x >= b1 and x <= b2 end) or
      Enum.any?(vb, fn {x, dir} -> dir == :up and x >= a1 and x <= a2 end)
  end

  # Each segment on the upper-most track of its gap where it overlaps no
  # segment already there and lies below those it has to (see `below?/2`),
  # with as many tracks below it free as its span (one, if not given).
  # Shorter segments go first, so that lines nest, unless a segment has
  # to lie above one: then that one waits for it. Returns the track of
  # each segment and the tracks taken in each gap.
  defp assign_tracks(segments, spans) do
    segments
    |> Enum.group_by(&elem(&1, 1))
    |> Enum.sort()
    |> Enum.flat_map(fn {_g, list} ->
      list |> Enum.sort_by(fn {key, _, a, b, _} -> {b - a, a, key} end) |> ordered([])
    end)
    |> Enum.reduce({%{}, %{}}, fn {key, g, a, b, _} = seg, {tracks, taken} ->
      on = Map.get(taken, g, [])
      span = Map.get(spans, key, 1)

      floor =
        on
        |> Enum.filter(fn {_tt, aa, bb, other} ->
          overlap?(a, b, aa, bb) and below?(seg, other)
        end)
        |> Enum.map(fn {tt, _, _, _} -> tt + 1 end)
        |> Enum.max(fn -> 0 end)

      t =
        Stream.iterate(floor, &(&1 + 1))
        |> Enum.find(fn t -> Enum.all?(t..(t + span - 1)//1, &free?(on, &1, a, b)) end)

      band = for tt <- t..(t + span - 1)//1, do: {tt, a, b, seg}
      {Map.put(tracks, key, {g, t}), Map.put(taken, g, band ++ on)}
    end)
  end

  # The segments of a gap in the given order, each moved behind the
  # overlapping ones it has to lie below; where they would wait for each
  # other, the given order holds.
  defp ordered([], acc), do: Enum.reverse(acc)

  defp ordered(list, acc) do
    ready? = fn {_, _, a, b, _} = s ->
      not Enum.any?(list, fn {_, _, aa, bb, _} = o ->
        o != s and overlap?(a, b, aa, bb) and below?(s, o)
      end)
    end

    next = Enum.find(list, hd(list), ready?)
    ordered(List.delete(list, next), [next | acc])
  end

  defp free?(on, t, a, b) do
    not Enum.any?(on, fn {tt, aa, bb, _} -> tt == t and overlap?(a, b, aa, bb) end)
  end

  defp overlap?(a, b, aa, bb), do: a <= bb and aa <= b

  ## Points

  # The middle of the part of a vertical edge that lies in the gap between
  # the rows, past the higher boxes beside the box that ends higher up,
  # where its label goes.
  defp gap_middle(p, geo, ya, yb) do
    {upper, top, bottom} = if ya < yb, do: {p.from, ya, yb}, else: {p.to, yb, ya}
    top = max(top, min(geo.row_bottoms[upper], bottom))
    div(top + bottom, 2)
  end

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
          else: %{points: [a, b], label_at: {xa, gap_middle(p, geo, ya, yb)}, vertical: true}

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
      :left ->
        %{points: [{0, y + p.at}, {x, y + p.at}], y: y + p.at, meets: :left}

      :right ->
        %{
          points: [{x + elem(geo.rects[p.box], 1), y + p.at}, {w, y + p.at}],
          y: y + p.at,
          meets: :right
        }
    end
  end

  defp delegation_points(p, geo, gt, track_y, w) do
    {bx, by} = side_point(geo, p.box, :bottom, p.at)
    y = track_y.(gt)

    case p.side do
      :left -> %{points: [{0, y}, {bx, y}, {bx, by}], y: y, meets: :bottom}
      :right -> %{points: [{bx, by}, {bx, y}, {w, y}], y: y, meets: :bottom}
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
