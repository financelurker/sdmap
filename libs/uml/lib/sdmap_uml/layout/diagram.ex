# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Diagram do
  @moduledoc """
  Places the boxes of one diagram and routes its edges.

  Boxes with edges are laid out in layers (the Sugiyama method), with the
  target of each edge above its source, so that super classes, interfaces
  and the things used are drawn above what uses them:

    1. Cycles are broken by reversing the edges that a depth-first search
       in box order finds going back.
    2. A box with no outgoing edge is in the top layer; any other box one
       layer below the lowest of its targets (longest path).
    3. Edges that span several layers get a dummy point in each layer
       between, which reserves room for the edge.
    4. The order in each layer is improved by a fixed number of sweeps that
       sort by the average position of the neighbours (barycenter), ties
       kept in the previous order.
    5. Each box is moved towards its neighbours, left to right, never
       closer than a fixed gap to the box before it.

  Boxes in a layer share their top; layers are separated by a gap that
  holds the edges' slanted segments and labels. An edge leaves the top of
  its lower box, crosses each gap diagonally, runs vertically through the
  layers between (in its reserved slot) and enters the bottom of its upper
  box, so it never crosses another box. Boxes without edges follow in rows
  below: the highest first, so that boxes of about the same height share a
  row, in the width (of a few candidates) that needs the least area.

  With `grid: true`, a diagram of more than 40 boxes with edges, such as
  the package diagram of a large JAR, would put hundreds of boxes side by side in one
  layer and draw hundreds of long edges across them. It is laid out as a
  grid instead: the boxes in rows (see below), with boxes of equal height
  in the order of their layers (as computed above, then in the given
  order), about four thirds as wide as high, and no edge is routed (`grid: true`, `paths: []`); viewers show the edges of
  a selected box.

  With `pack: true`, the boxes are packed as tightly as they fit, in the
  given order, whatever their number and edges: each at the highest free
  place below the boxes before it (left first if several are as high), so
  that small boxes fill the room beside a high one. No edge is routed
  (`grid: true`, `paths: []`). The width is the one of a few candidates
  that needs the least area; among those that need at most a tenth more,
  the one closest to four thirds as wide as high.

  Everything is integer arithmetic on the given order, so the result is a
  function of its input.
  """

  @sweeps 4
  @placement_rounds 2
  @dummy_width 20
  @label_rows 3
  @grid_threshold 40

  @typedoc "A box to place: id, width, height."
  @type box :: {term(), pos_integer(), pos_integer()}

  @typedoc "An edge: the ids of its source and target box."
  @type edge :: {term(), term()}

  @type point :: {integer(), integer()}

  @type result :: %{
          positions: %{term() => point()},
          paths: [%{points: [point()], label_at: point()}],
          width: non_neg_integer(),
          height: non_neg_integer(),
          grid: boolean()
        }

  @doc "Above this number of boxes, a diagram with edges is laid out as a grid."
  @spec grid_threshold() :: pos_integer()
  def grid_threshold, do: @grid_threshold

  @doc """
  Places the boxes and routes the edges, with `gap` the horizontal space
  between boxes and `layer_gap` the vertical space between layers and rows.
  `grid: true` allows the grid for many boxes (see above). `pack: true`
  packs the boxes (see above) with `gap` between them in both directions.
  Paths are in the order of `edges`, each from the source to the target.
  Edges must join two different boxes of the list.
  """
  @spec arrange([box()], [edge()], pos_integer(), pos_integer(), keyword()) :: result()
  def arrange(boxes, edges, gap, layer_gap, opts \\ []) do
    cond do
      Keyword.get(opts, :pack, false) and boxes != [] ->
        pack(boxes, gap)

      Keyword.get(opts, :grid, false) and length(boxes) > @grid_threshold and edges != [] ->
        grid(boxes, edges, gap, layer_gap)

      true ->
        layered_and_rows(boxes, edges, gap, layer_gap)
    end
  end

  defp layered_and_rows(boxes, edges, gap, layer_gap) do
    sizes = Map.new(boxes, fn {id, w, h} -> {id, {w, h}} end)
    connected = edges |> Enum.flat_map(fn {a, b} -> [a, b] end) |> MapSet.new()
    {linked, loose} = Enum.split_with(boxes, fn {id, _, _} -> MapSet.member?(connected, id) end)

    layered =
      if linked == [],
        do: %{positions: %{}, paths: [], width: 0, height: 0},
        else: layered(Enum.map(linked, &elem(&1, 0)), edges, sizes, gap, layer_gap)

    top = if linked == [], do: 0, else: layered.height + layer_gap
    {rows, rows_w, rows_h} = packed(loose, layered.width, {2, 1}, gap, layer_gap)

    positions =
      Map.merge(layered.positions, Map.new(rows, fn {id, {x, y}} -> {id, {x, y + top}} end))

    %{
      positions: positions,
      paths: layered.paths,
      width: max(layered.width, rows_w),
      height: if(loose == [], do: layered.height, else: top + rows_h),
      grid: false
    }
  end

  ## Grid of many boxes

  defp grid(boxes, edges, gap, row_gap) do
    ids = Enum.map(boxes, &elem(&1, 0))
    index = ids |> Enum.with_index() |> Map.new()
    connected = edges |> Enum.flat_map(fn {a, b} -> [a, b] end) |> MapSet.new()
    linked = Enum.filter(ids, &MapSet.member?(connected, &1))
    dag = acyclic(linked, Enum.with_index(edges), index)
    layer = layers(linked, dag)
    loose_layer = (layer |> Map.values() |> Enum.max(fn -> -1 end)) + 1

    ordered =
      Enum.sort_by(boxes, fn {id, _, _} -> {Map.get(layer, id, loose_layer), index[id]} end)

    {placed, w, h} = packed(ordered, 0, {4, 3}, gap, row_gap)
    %{positions: Map.new(placed), paths: [], width: w, height: h, grid: true}
  end

  ## Packed boxes

  # The skyline is the lower edge of the free room: segments {x, width,
  # top}, left to right, together as wide as the diagram.
  defp pack(boxes, gap) do
    area = boxes |> Enum.map(fn {_, w, h} -> (w + gap) * (h + gap) end) |> Enum.sum()
    widest = boxes |> Enum.map(fn {_, w, _} -> w end) |> Enum.max()

    candidates =
      [{1, 1}, {4, 3}, {3, 2}, {2, 1}, {5, 2}]
      |> Enum.map(fn {n, d} -> max(widest, isqrt(div(area * n, d))) end)
      |> Enum.uniq()
      |> Enum.map(&skyline(boxes, &1, gap))

    least = candidates |> Enum.map(fn {_, w, h} -> w * h end) |> Enum.min()

    {placed, w, h} =
      candidates
      |> Enum.filter(fn {_, w, h} -> w * h * 10 <= least * 11 end)
      |> Enum.min_by(fn {_, w, h} -> {abs(w * 3 - h * 4), w} end)

    %{positions: Map.new(placed), paths: [], width: w, height: h, grid: true}
  end

  defp skyline(boxes, width, gap) do
    {placed, _sky} =
      Enum.reduce(boxes, {[], [{0, width, 0}]}, fn {id, w, h}, {acc, sky} ->
        {y, x} =
          sky |> Enum.map(fn {sx, _, _} -> {top(sky, sx, w + gap), sx} end) |> lowest(width, w)

        {[{id, {x, y}} | acc], raise_sky(sky, x, min(width, x + w + gap), y + h + gap)}
      end)

    at = Map.new(placed)

    {w, h} =
      Enum.reduce(boxes, {0, 0}, fn {id, bw, bh}, {w, h} ->
        {x, y} = at[id]
        {max(w, x + bw), max(h, y + bh)}
      end)

    {Enum.reverse(placed), w, h}
  end

  # The highest of the places that fit (a box wider than the skyline still
  # fits at its left end), then the leftmost.
  defp lowest(places, width, w) do
    places
    |> Enum.filter(fn {_, x} -> x == 0 or x + w <= width end)
    |> Enum.min()
  end

  # How far down a box at `x` must go so that `w` (its width and the gap
  # after it) is free: below every segment that overlaps.
  defp top(sky, x, w) do
    for {sx, sw, sy} <- sky, sx < x + w, sx + sw > x, reduce: 0, do: (y -> max(y, sy))
  end

  # The skyline with the segments between `from` and `to` raised to `y`;
  # neighbours of the same height are merged.
  defp raise_sky(sky, from, to, y) do
    sky
    |> Enum.flat_map(&outside(&1, from, to))
    |> Enum.concat([{from, to - from, y}])
    |> Enum.sort()
    |> Enum.reduce([], fn
      {x, w, y}, [{px, pw, y} | rest] when px + pw == x -> [{px, pw + w, y} | rest]
      seg, acc -> [seg | acc]
    end)
    |> Enum.reverse()
  end

  # What of a segment lies outside `from` to `to`.
  defp outside({sx, sw, _} = seg, from, to) when sx + sw <= from or sx >= to, do: [seg]

  defp outside({sx, sw, sy}, from, to) do
    for {x, w} <- [{sx, from - sx}, {to, sx + sw - to}], w > 0, do: {x, w, sy}
  end

  ## Rows of boxes without edges

  # Boxes in rows, the highest first (equal heights in the given order),
  # so that boxes of about the same height share a row and a row is not
  # mostly empty below its boxes. The width is the one of a few candidates
  # (at least `min_width`, from square to three times as wide as high)
  # that needs the least area; ties go to the shape closest to `target`
  # (width to height).
  defp packed([], _min_width, _target, _gap, _row_gap), do: {[], 0, 0}

  defp packed(boxes, min_width, {tw, th}, gap, row_gap) do
    sorted =
      boxes
      |> Enum.with_index()
      |> Enum.sort_by(fn {{_, _, h}, i} -> {-h, i} end)
      |> Enum.map(&elem(&1, 0))

    area = boxes |> Enum.map(fn {_, w, h} -> (w + gap) * (h + row_gap) end) |> Enum.sum()
    widest = boxes |> Enum.map(fn {_, w, _} -> w end) |> Enum.max()

    [{1, 1}, {4, 3}, {3, 2}, {2, 1}, {5, 2}, {3, 1}]
    |> Enum.map(fn {n, d} -> Enum.max([widest, min_width, isqrt(div(area * n, d))]) end)
    |> Enum.uniq()
    |> Enum.map(&rows(sorted, &1, gap, row_gap))
    |> Enum.min_by(fn {_, w, h} -> {max(w, min_width) * h, abs(w * th - h * tw), w} end)
  end

  defp rows([], _width, _gap, _row_gap), do: {[], 0, 0}

  defp rows(boxes, width, gap, row_gap) do
    {placed, _x, y, row_h, w} =
      Enum.reduce(boxes, {[], 0, 0, 0, 0}, fn {id, bw, bh}, {acc, x, y, row_h, w} ->
        {x, y, row_h} =
          if x > 0 and x + bw > width, do: {0, y + row_h + row_gap, 0}, else: {x, y, row_h}

        {[{id, {x, y}} | acc], x + bw + gap, y, max(row_h, bh), max(w, x + bw)}
      end)

    {Enum.reverse(placed), w, y + row_h}
  end

  defp isqrt(0), do: 0

  defp isqrt(n) do
    Stream.iterate(n, fn x -> div(x + div(n, x), 2) end)
    |> Enum.reduce_while(nil, fn x, prev ->
      if prev != nil and x >= prev, do: {:halt, prev}, else: {:cont, x}
    end)
  end

  ## Layers

  defp layered(ids, edges, sizes, gap, layer_gap) do
    index = ids |> Enum.with_index() |> Map.new()
    indexed = Enum.with_index(edges)

    # {edge index, lower, upper, reversed?}
    dag = acyclic(ids, indexed, index)
    layer = layers(ids, dag)
    max_layer = layer |> Map.values() |> Enum.max()

    chains = Map.new(dag, fn {e, lower, upper, _} -> {e, chain(e, lower, upper, layer)} end)
    order = order(ids, dag, chains, layer, max_layer)
    {up, down} = neighbours(chains)
    width = fn v -> width(v, sizes) end
    x = place(order, up, down, width, gap)

    min_x = order |> Enum.flat_map(& &1) |> Enum.map(&x[&1]) |> Enum.min()
    x = Map.new(x, fn {v, value} -> {v, value - min_x} end)

    heights = Enum.map(order, fn vs -> vs |> Enum.map(&height(&1, sizes)) |> Enum.max() end)

    {tops, _} =
      heights
      |> Enum.with_index()
      |> Enum.map_reduce(0, fn {h, l}, top -> {{l, top}, top + h + layer_gap} end)

    tops = Map.new(tops)
    bottoms = heights |> Enum.with_index() |> Map.new(fn {h, l} -> {l, tops[l] + h} end)

    positions = for id <- ids, into: %{}, do: {id, {x[{:n, id}], tops[layer[id]]}}

    ports = ports(dag, chains, x, width, positions)

    ctx = %{
      x: x,
      ports: ports,
      positions: positions,
      sizes: sizes,
      tops: tops,
      bottoms: bottoms,
      layer: layer,
      width: width
    }

    paths = dag |> Enum.sort() |> Enum.map(&path(&1, chains, ctx)) |> place_labels()

    right = order |> Enum.flat_map(& &1) |> Enum.map(&(x[&1] + width.(&1))) |> Enum.max()

    %{positions: positions, paths: paths, width: right, height: bottoms[max_layer]}
  end

  # Depth-first search in box order; an edge to a box on the current path
  # is reversed. Returns {edge index, lower box, upper box, reversed?},
  # with the target of an edge as its upper box.
  defp acyclic(ids, indexed, index) do
    out =
      indexed
      |> Enum.group_by(fn {{from, _}, _} -> from end, fn {{_, to}, e} -> {index[to], to, e} end)
      |> Map.new(fn {from, list} -> {from, Enum.sort(list)} end)

    {_state, back} = Enum.reduce(ids, {%{}, MapSet.new()}, &visit(&1, &2, out))

    for {{from, to}, e} <- indexed do
      if MapSet.member?(back, e), do: {e, to, from, true}, else: {e, from, to, false}
    end
  end

  defp visit(id, {state, back}, out) do
    if Map.has_key?(state, id) do
      {state, back}
    else
      {state, back} =
        out
        |> Map.get(id, [])
        |> Enum.reduce({Map.put(state, id, :open), back}, &follow(&1, &2, out))

      {Map.put(state, id, :done), back}
    end
  end

  defp follow({_, to, e}, {state, back}, out) do
    case state[to] do
      :open -> {state, MapSet.put(back, e)}
      :done -> {state, back}
      nil -> visit(to, {state, back}, out)
    end
  end

  # Longest path: a box with no edge going up is in layer 0.
  defp layers(ids, dag) do
    ups = Enum.group_by(dag, fn {_, lower, _, _} -> lower end, fn {_, _, upper, _} -> upper end)
    Enum.reduce(ids, %{}, fn id, memo -> elem(layer_of(id, ups, memo), 1) end)
  end

  defp layer_of(id, ups, memo) do
    case memo do
      %{^id => l} ->
        {l, memo}

      _ ->
        {l, memo} =
          ups
          |> Map.get(id, [])
          |> Enum.reduce({0, memo}, fn upper, {l, memo} ->
            {ul, memo} = layer_of(upper, ups, memo)
            {max(l, ul + 1), memo}
          end)

        {l, Map.put(memo, id, l)}
    end
  end

  # The vertices of an edge from its lower to its upper box, with a dummy
  # in each layer between.
  defp chain(e, lower, upper, layer) do
    dummies = for l <- (layer[lower] - 1)..(layer[upper] + 1)//-1, do: {:d, e, l}
    [{:n, lower}] ++ dummies ++ [{:n, upper}]
  end

  defp neighbours(chains) do
    pairs = chains |> Map.values() |> Enum.flat_map(&Enum.chunk_every(&1, 2, 1, :discard))
    up = Enum.group_by(pairs, fn [lower, _] -> lower end, fn [_, upper] -> upper end)
    down = Enum.group_by(pairs, fn [_, upper] -> upper end, fn [lower, _] -> lower end)
    {up, down}
  end

  ## Order within layers

  defp order(ids, dag, chains, layer, max_layer) do
    real = Enum.group_by(ids, &layer[&1], &{:n, &1})

    dummies =
      dag
      |> Enum.sort()
      |> Enum.flat_map(fn {e, _, _, _} -> chains[e] |> Enum.drop(1) |> Enum.drop(-1) end)
      |> Enum.group_by(fn {:d, _, l} -> l end)

    initial = for l <- 0..max_layer, do: Map.get(real, l, []) ++ Map.get(dummies, l, [])
    {up, down} = neighbours(chains)

    Enum.reduce(1..@sweeps, initial, fn _, order ->
      order |> sweep(up, 1..max_layer//1, -1) |> sweep(down, (max_layer - 1)..0//-1, 1)
    end)
  end

  # Sorts each layer in `range` by the barycenter of its neighbours in the
  # layer at `offset`.
  defp sweep(order, neighbours, range, offset) do
    Enum.reduce(range, order, fn l, order ->
      pos = order |> Enum.at(l + offset) |> Enum.with_index() |> Map.new()

      sorted =
        order
        |> Enum.at(l)
        |> Enum.with_index()
        |> Enum.sort_by(fn {v, i} -> barycenter(Map.get(neighbours, v, []), pos, i) end)
        |> Enum.map(&elem(&1, 0))

      List.replace_at(order, l, sorted)
    end)
  end

  # In thousandths of a position; a vertex without neighbours keeps its own.
  defp barycenter(neighbours, pos, i) do
    case for(n <- neighbours, p = pos[n], p != nil, do: p) do
      [] -> {i * 1000, i}
      ps -> {div(Enum.sum(ps) * 1000, length(ps)), i}
    end
  end

  ## Horizontal placement

  defp width({:n, id}, sizes), do: elem(sizes[id], 0)
  defp width({:d, _, _}, _sizes), do: @dummy_width

  defp height({:n, id}, sizes), do: elem(sizes[id], 1)
  defp height({:d, _, _}, _sizes), do: 0

  defp place(order, up, down, width, gap) do
    x = order |> Enum.flat_map(&pack(&1, %{}, width, gap)) |> Map.new()
    n = length(order)

    Enum.reduce(1..@placement_rounds, x, fn _, x ->
      x =
        Enum.reduce(1..(n - 1)//1, x, fn l, x ->
          Map.merge(
            x,
            pack(Enum.at(order, l), desired(Enum.at(order, l), up, x, width), width, gap)
          )
        end)

      Enum.reduce((n - 2)..0//-1, x, fn l, x ->
        Map.merge(
          x,
          pack(Enum.at(order, l), desired(Enum.at(order, l), down, x, width), width, gap)
        )
      end)
    end)
  end

  # Where each vertex would like its left edge: centred on its neighbours.
  defp desired(vertices, neighbours, x, width) do
    for v <- vertices, ns = Map.get(neighbours, v, []), ns != [], into: %{} do
      centre = div(Enum.sum(Enum.map(ns, &(x[&1] + div(width.(&1), 2)))), length(ns))
      {v, centre - div(width.(v), 2)}
    end
  end

  # Left to right, each vertex at its desired place or right after the
  # previous one.
  defp pack(vertices, desired, width, gap) do
    {placed, _} =
      Enum.reduce(vertices, {[], nil}, fn v, {acc, next} ->
        x =
          case {Map.get(desired, v), next} do
            {nil, nil} -> 0
            {nil, next} -> next
            {d, nil} -> d
            {d, next} -> max(d, next)
          end

        {[{v, x} | acc], x + width.(v) + gap}
      end)

    Map.new(placed)
  end

  ## Edges

  # Where each edge leaves the top of its lower box and enters the bottom of
  # its upper box: spread over the border, ordered by where the edge goes.
  defp ports(dag, chains, x, width, positions) do
    centre = fn v -> x[v] + div(width.(v), 2) end

    ends =
      Enum.flat_map(dag, fn {e, lower, upper, _} ->
        chain = chains[e]

        [
          {{:top, lower}, e, centre.(Enum.at(chain, 1))},
          {{:bottom, upper}, e, centre.(Enum.at(chain, -2))}
        ]
      end)

    ends
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.flat_map(fn {{_, id} = side, list} ->
      {bx, _} = positions[id]
      w = width.({:n, id})
      n = length(list)

      list
      |> Enum.sort_by(fn {_, e, other} -> {other, e} end)
      |> Enum.with_index(1)
      |> Enum.map(fn {{_, e, _}, k} -> {{side, e}, bx + div(w * k, n + 1)} end)
    end)
    |> Map.new()
  end

  defp path({e, lower, upper, reversed}, chains, ctx) do
    {_, ly} = ctx.positions[lower]
    {_, uy} = ctx.positions[upper]
    {_, uh} = ctx.sizes[upper]
    start = {ctx.ports[{{:top, lower}, e}], ly}
    out = ctx.ports[{{:bottom, upper}, e}]

    middle =
      for {:d, _, l} = d <- chains[e] do
        cx = ctx.x[d] + div(ctx.width.(d), 2)
        [{cx, ctx.bottoms[l]}, {cx, ctx.tops[l]}]
      end

    middle = List.flatten(middle)
    entry = {out, ctx.bottoms[ctx.layer[upper]]}
    points = Enum.dedup([start] ++ middle ++ [entry, {out, uy + uh}])

    # The label sits on the segment across the gap below the upper box.
    %{
      points: if(reversed, do: Enum.reverse(points), else: points),
      label_on: {ctx.layer[upper], List.last(middle, start), entry}
    }
  end

  # Labels in the same gap go into #{@label_rows} rows, by where their
  # segments cross the middle of the gap, so that neighbours do not overlap.
  defp place_labels(paths) do
    rows =
      paths
      |> Enum.with_index()
      |> Enum.group_by(fn {%{label_on: {layer, _, _}}, _} -> layer end)
      |> Enum.flat_map(fn {_, group} ->
        group
        |> Enum.sort_by(fn {%{label_on: {_, {ax, _}, {bx, _}}}, i} -> {ax + bx, i} end)
        |> Enum.with_index()
        |> Enum.map(fn {{_, i}, k} -> {i, rem(k, @label_rows)} end)
      end)
      |> Map.new()

    paths
    |> Enum.with_index()
    |> Enum.map(fn {%{points: points, label_on: {_, {ax, ay}, {bx, by}}}, i} ->
      # From the lower end (a) up to the upper end (b) at 1/4, 2/4 or 3/4.
      t = rows[i] + 1
      n = @label_rows + 1
      %{points: points, label_at: {ax + div((bx - ax) * t, n), ay + div((by - ay) * t, n)}}
    end)
  end
end
