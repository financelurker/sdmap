# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Structure.Layout do
  @moduledoc """
  The layout of a data structure's class diagram (`SdmUml.Structure`), in
  the units of `SdmUml.Layout` (a font of #{20}, characters #{13} wide,
  lines #{26} high), with integer coordinates.

  **Layers.** The boxes stand in layers by the longest path from the
  root, which is on top. An edge to a box that is still being followed
  depth first from the root (a cycle) is a *back edge*; the others go
  down, one layer or more. An edge over several layers runs through the
  layers in between, beside their boxes.

  **Order.** In each layer, boxes are first in the order of the fields
  that reach them, then moved towards the middle of their neighbours a
  few times (barycenters), ties broken by the order in which a depth
  first walk from the root reaches them. Boxes are placed from left to
  right, each below the middle of the boxes that refer to it, then moved
  right towards the middle of the boxes it refers to where there is room.

  **Edges.** Each edge has its own port on the source's bottom and on the
  target's top, with room for its label to the right of the port. An
  edge runs straight down wherever source and target overlap enough. An
  edge to a box that lies entirely to the left or right in the next layer
  leaves the source's side at the row of its field and turns down once.
  Others go down from the source, along a track of their own between the
  layers, and down into the target. Back edges are dashed: they leave the
  source's right side at the row of the field and run in lanes right of
  the diagram into the target's right side, near its bottom.

  **Labels.** An association's label (role and multiplicity, such as
  `pets 0..*`) stands at its target, right of the port; a back edge's in
  its lane.

  The result is a pure function of the structure.
  """

  alias SdmUml.Structure

  @f 20.0
  @cw 13.0
  @lh 26.0
  @head 2.4 * @f
  @label_factor 0.62
  @gap 3.0 * @f
  @margin 0.35 * @f

  @typedoc """
  A box: its node's id, where it lies, and whether it is the root.
  An edge: its kind (`:association`, `:generalization`, or `:back` for an
  association back to a box above), its points, and its label (text and
  position of its baseline start) or `nil`. Labels use a font
  #{@label_factor} times as large as the boxes' text.
  """
  @type box :: %{
          id: String.t(),
          x: integer(),
          y: integer(),
          w: integer(),
          h: integer(),
          root: boolean()
        }
  @type edge :: %{
          from: String.t(),
          to: String.t(),
          kind: :association | :generalization | :back,
          points: [{integer(), integer()}],
          label: %{text: String.t(), x: integer(), y: integer()} | nil
        }
  @type t :: %{
          width: integer(),
          height: integer(),
          boxes: [box()],
          edges: [edge()]
        }

  @doc "The height of a box's head (stereotype and name), in units."
  @spec head() :: integer()
  def head, do: round(@head)

  @doc "The height of a box's member row, in units."
  @spec row() :: integer()
  def row, do: round(@lh)

  @doc """
  The text of a member line, as the boxes show it: `name: Type`, an enum
  constant alone, the result of a method as `→ result: Type`.
  """
  @spec member_text(map()) :: String.t()
  def member_text(%{result: true, type: type}), do: "→ result: " <> (type || "?")
  def member_text(%{name: name, type: nil}), do: name
  def member_text(%{name: name, type: type}), do: name <> ": " <> type

  @doc "The layout of a structure."
  @spec layout(Structure.t()) :: t()
  def layout(%Structure{} = s) do
    nodes = Map.new(s.nodes, &{&1.id, &1})
    edges = edges(s, nodes)
    {order, back, forward} = walk(s.root, edges)
    layer = layers(order, forward)
    {rows, chains, layer} = chains(order, forward, layer)
    {up, down} = adjacency(chains)
    rank = order |> Enum.with_index() |> Map.new()
    rows = order_rows(rows, chains, up, down, rank)
    size = sizes(nodes, rows, chains)
    {pos, cx} = place(rows, up, down, size)
    ports = ports(chains, rows, layer, pos, cx, rank)
    output(s.root, chains, back, rows, layer, size, ports)
  end

  ## Graph

  # The edges in the structure's order, with their index, the row of the
  # field they come from (nil for a generalization) and their label.
  defp edges(s, nodes) do
    s.edges
    |> Enum.with_index()
    |> Enum.map(fn {e, i} ->
      members = nodes[e.from].members

      row =
        if e.kind == :association,
          do: Enum.find_index(members, &(member_role(&1) == e.role)),
          else: nil

      label = if e.kind == :association, do: "#{e.role} #{e.multiplicity}", else: nil
      %{i: i, from: e.from, to: e.to, kind: e.kind, row: row, label: label}
    end)
  end

  defp member_role(%{result: true}), do: "result"
  defp member_role(%{name: name}), do: name

  # Depth first from the root, edges in their order: the nodes in the
  # order reached, the back edges, and the others.
  defp walk(root, edges) do
    out = Enum.group_by(edges, & &1.from)
    state = %{status: %{}, order: [], back: [], forward: []}
    state = dfs(root, out, state)
    {Enum.reverse(state.order), Enum.reverse(state.back), Enum.reverse(state.forward)}
  end

  defp dfs(n, out, state) do
    state = %{state | status: Map.put(state.status, n, :open), order: [n | state.order]}

    state =
      Enum.reduce(Map.get(out, n, []), state, fn e, state ->
        case state.status[e.to] do
          :open ->
            %{state | back: [e | state.back]}

          :done ->
            %{state | forward: [e | state.forward]}

          nil ->
            dfs(e.to, out, %{state | forward: [e | state.forward]})
        end
      end)

    %{state | status: Map.put(state.status, n, :done)}
  end

  # Layers by the longest path from the root, over the forward edges
  # (which form no cycle).
  defp layers(order, forward) do
    initial = Map.new(order, &{&1, 0})
    topo = topological(order, forward)

    Enum.reduce(topo, initial, fn n, layer ->
      forward
      |> Enum.filter(&(&1.from == n))
      |> Enum.reduce(layer, fn e, layer ->
        Map.put(layer, e.to, max(layer[e.to], layer[n] + 1))
      end)
    end)
  end

  # Kahn's algorithm, ties by the order reached.
  defp topological(order, forward) do
    rank = order |> Enum.with_index() |> Map.new()

    indegree =
      Enum.reduce(forward, Map.new(order, &{&1, 0}), &Map.update!(&2, &1.to, fn d -> d + 1 end))

    ready = order |> Enum.filter(&(indegree[&1] == 0))
    kahn(ready, indegree, forward, rank, [])
  end

  defp kahn([], _indegree, _forward, _rank, acc), do: Enum.reverse(acc)

  defp kahn([n | ready], indegree, forward, rank, acc) do
    {indegree, freed} =
      forward
      |> Enum.filter(&(&1.from == n))
      |> Enum.reduce({indegree, []}, fn e, {d, freed} ->
        d = Map.update!(d, e.to, &(&1 - 1))
        if d[e.to] == 0, do: {d, [e.to | freed]}, else: {d, freed}
      end)

    ready = Enum.sort_by(ready ++ freed, &rank[&1])
    kahn(ready, indegree, forward, rank, [n | acc])
  end

  # The rows of each layer, and a chain of nodes for each forward edge,
  # with a dummy node in each layer it passes.
  defp chains(order, forward, layer) do
    rows = Enum.group_by(order, &layer[&1])

    Enum.reduce(forward, {rows, [], layer}, fn e, {rows, chains, layer} ->
      dummies = for l <- (layer[e.from] + 1)..(layer[e.to] - 1)//1, do: {:dummy, e.i, l}

      {rows, layer} =
        Enum.reduce(dummies, {rows, layer}, fn {:dummy, _, l} = d, {rows, layer} ->
          {Map.update(rows, l, [d], &(&1 ++ [d])), Map.put(layer, d, l)}
        end)

      {rows, chains ++ [%{edge: e, nodes: [e.from] ++ dummies ++ [e.to]}], layer}
    end)
  end

  defp adjacency(chains) do
    pairs = for c <- chains, [u, v] <- Enum.chunk_every(c.nodes, 2, 1, :discard), do: {u, v}

    up = Enum.reduce(pairs, %{}, fn {u, v}, acc -> Map.update(acc, v, [u], &(&1 ++ [u])) end)
    down = Enum.reduce(pairs, %{}, fn {u, v}, acc -> Map.update(acc, u, [v], &(&1 ++ [v])) end)
    {up, down}
  end

  ## Order within the layers

  defp order_rows(rows, chains, up, down, rank) do
    key = fn
      {:dummy, i, _l} -> {rank[Enum.find(chains, &(&1.edge.i == i)).edge.from], i + 1}
      n -> {rank[n], 0}
    end

    layers = rows |> Map.keys() |> Enum.sort()

    {rows, idx} =
      Enum.reduce(layers, {rows, %{}}, fn l, {rows, idx} ->
        sorted = Enum.sort_by(rows[l], &{bary(up[&1], idx, 0), key.(&1)})
        {Map.put(rows, l, sorted), index(sorted, idx)}
      end)

    # Children in the order of the fields that reach them.
    first =
      Enum.reduce(chains, %{}, fn c, acc ->
        Map.put_new(acc, Enum.at(c.nodes, 1), {idx[c.edge.from], c.edge.row || 1_000 + c.edge.i})
      end)

    lower = Enum.drop(layers, 1)

    {rows, idx} =
      Enum.reduce(lower, {rows, idx}, fn l, {rows, idx} ->
        sorted = Enum.sort_by(rows[l], &{Map.get(first, &1, {1_000_000, 0}), key.(&1)})
        {Map.put(rows, l, sorted), index(sorted, idx)}
      end)

    upper = layers |> Enum.reverse() |> Enum.drop(1)

    {rows, _idx} =
      Enum.reduce(1..3, {rows, idx}, fn _, {rows, idx} ->
        {rows, idx} =
          Enum.reduce(lower, {rows, idx}, fn l, {rows, idx} ->
            sorted = Enum.sort_by(rows[l], &{bary(up[&1], idx, 0), key.(&1)})
            {Map.put(rows, l, sorted), index(sorted, idx)}
          end)

        Enum.reduce(upper, {rows, idx}, fn l, {rows, idx} ->
          sorted = Enum.sort_by(rows[l], &{bary(down[&1], idx, idx[&1]), key.(&1)})
          {Map.put(rows, l, sorted), index(sorted, idx)}
        end)
      end)

    rows
  end

  defp bary(nil, _idx, default), do: default / 1
  defp bary([], _idx, default), do: default / 1

  defp bary(list, idx, _default),
    do: Enum.sum(Enum.map(list, &Map.get(idx, &1, 0))) / length(list)

  defp index(sorted, idx),
    do: sorted |> Enum.with_index() |> Enum.reduce(idx, fn {n, k}, acc -> Map.put(acc, n, k) end)

  ## Sizes and places

  defp label_width(nil), do: 1.2 * @f
  defp label_width(text), do: String.length(text) * @cw * @label_factor + 1.2 * @f

  defp sizes(nodes, rows, chains) do
    incoming = Enum.group_by(chains, & &1.edge.to, & &1.edge)

    for {_l, ns} <- rows, n <- ns, into: %{} do
      case n do
        {:dummy, _, _} ->
          {n, {0.0, 0.0}}

        id ->
          node = nodes[id]

          lines =
            [node.name, "«#{node.stereotype}»"] ++
              Enum.map(node.members, &((&1.visibility || "") <> member_text(&1)))

          text = Enum.max(Enum.map(lines, &String.length/1)) * @cw + 1.6 * @f

          need =
            (incoming |> Map.get(id, []) |> Enum.map(&label_width(&1.label)) |> Enum.sum()) + @f

          h = @head + @lh * max(length(node.members), 1) + 0.5 * @f
          {n, {max(text, need), h}}
      end
    end
  end

  defp dummy?({:dummy, _, _}), do: true
  defp dummy?(_), do: false

  # Places each layer left to right, each box below the middle of its
  # parents; then moves boxes right towards their children, from the
  # bottom up, where there is room.
  defp place(rows, up, down, size) do
    layers = rows |> Map.keys() |> Enum.sort()

    {pos, cx} =
      Enum.reduce(layers, {%{}, %{}}, fn l, acc -> place_layer(rows[l], up, size, acc) end)

    {pos, _cx} =
      layers
      |> Enum.reverse()
      |> Enum.drop(1)
      |> Enum.reduce({pos, cx}, fn l, acc -> center(rows[l], down, acc) end)

    minx = pos |> Map.values() |> Enum.map(&elem(&1, 0)) |> Enum.min()
    pos = Map.new(pos, fn {n, {x, w, h}} -> {n, {x - minx, w, h}} end)
    cx = Map.new(pos, fn {n, {x, w, _h}} -> {n, x + w / 2} end)
    {pos, cx}
  end

  defp place_layer(ns, up, size, {pos, cx}) do
    {pos, cx, _x} =
      Enum.reduce(ns, {pos, cx, 0.0}, fn n, {pos, cx, x} ->
        {w, h} = size[n]
        x = max(x, below_parents(Map.get(up, n, []), cx, w, x))
        step = if dummy?(n), do: 1.6 * @f, else: @gap
        {Map.put(pos, n, {x, w, h}), Map.put(cx, n, x + w / 2), x + w + step}
      end)

    {pos, cx}
  end

  defp below_parents([], _cx, _w, x), do: x
  defp below_parents(ps, cx, w, _x), do: Enum.sum(Enum.map(ps, &cx[&1])) / length(ps) - w / 2

  defp center(ns, down, {pos, cx}) do
    count = length(ns)

    Enum.reduce((count - 1)..0//-1, {pos, cx}, fn k, acc ->
      n = Enum.at(ns, k)
      cs = Map.get(down, n, [])
      if cs == [] or dummy?(n), do: acc, else: center_one(ns, k, n, cs, acc)
    end)
  end

  defp center_one(ns, k, n, cs, {pos, cx}) do
    {x, w, h} = pos[n]
    want = Enum.sum(Enum.map(cs, &cx[&1])) / length(cs) - w / 2
    right = if k + 1 < length(ns), do: elem(pos[Enum.at(ns, k + 1)], 0) - @gap, else: 1.0e9
    left = if k > 0, do: right_end(pos[Enum.at(ns, k - 1)]) + @gap, else: -1.0e9
    nx = min(max(want, left), right - w)

    if nx > x,
      do: {Map.put(pos, n, {nx, w, h}), Map.put(cx, n, nx + w / 2)},
      else: {pos, cx}
  end

  defp right_end({x, w, _h}), do: x + w

  ## Ports

  defp ports(chains, rows, layer, pos, cx, rank) do
    plan =
      chains
      |> Enum.map(fn c ->
        e = c.edge
        {ax, aw, _} = pos[e.from]
        {rx, rw, _} = pos[e.to]
        lo = max(ax + @margin, rx + @margin)
        hi = min(ax + aw - @margin, rx + rw - @margin)
        %{chain: c, edge: e, lo: lo, hi: hi}
      end)

    state = %{
      out: %{},
      in: %{},
      used_out: %{},
      used_in: %{},
      cx: cx,
      pos: pos,
      side: %{},
      straight: MapSet.new()
    }

    # Straight edges, the narrowest overlaps first.
    state =
      plan
      |> Enum.sort_by(&{&1.hi - &1.lo, rank[&1.edge.from], &1.edge.i})
      |> Enum.reduce(state, &straight(&1, &2, rows, layer))

    by_source = Enum.sort_by(plan, &{rank[&1.edge.from], &1.edge.i})
    state = Enum.reduce(by_source, state, &side(&1, &2, rows, layer))
    Enum.reduce(by_source, state, &fallback/2)
  end

  defp straight(%{edge: e, chain: c, lo: lo, hi: hi}, state, rows, layer) do
    {ax, aw, _} = state.pos[e.from]
    {rx, rw, _} = state.pos[e.to]
    want = (rx + rw / 2 + ax + aw / 2) / 2
    lw = label_width(e.label)

    ok = fn x ->
      free?(Map.get(state.used_out, e.from, []), x, 0.01) and
        free?(Map.get(state.used_in, e.to, []), x, lw) and
        gaps_ok?(x, layer[e.from], layer[e.to], e.i, rows, state)
    end

    case pick(lo, hi, want, ok) do
      nil ->
        state

      x ->
        dummies = c.nodes |> Enum.drop(1) |> Enum.drop(-1)

        %{
          state
          | out: Map.put(state.out, e.i, x),
            in: Map.put(state.in, e.i, x),
            used_out: Map.update(state.used_out, e.from, [{x, 0.01}], &[{x, 0.01} | &1]),
            used_in: Map.update(state.used_in, e.to, [{x, lw}], &[{x, lw} | &1]),
            cx: Enum.reduce(dummies, state.cx, &Map.put(&2, &1, x)),
            pos:
              Enum.reduce(dummies, state.pos, fn d, pos ->
                Map.update!(pos, d, fn {_, w, h} -> {x, w, h} end)
              end),
            straight: MapSet.put(state.straight, e.i)
        }
    end
  end

  defp side(%{edge: e, chain: c}, state, rows, layer) do
    if MapSet.member?(state.straight, e.i) or length(c.nodes) > 2 or e.row == nil do
      state
    else
      {ax, aw, _} = state.pos[e.from]
      {rx, rw, _} = state.pos[e.to]
      lw = label_width(e.label)

      target =
        cond do
          rx >= ax + aw - @margin -> {rx + @margin, ax + aw}
          rx + rw <= ax + @margin -> {rx + rw - @margin - lw, ax}
          true -> nil
        end

      with {want, sx} <- target,
           y when y != nil <-
             pick(
               rx + @margin,
               rx + rw - @margin,
               want,
               &free?(Map.get(state.used_in, e.to, []), &1, lw)
             ),
           false <- between?(rows[layer[e.from]], e.from, sx, y, state.pos) do
        %{
          state
          | in: Map.put(state.in, e.i, y),
            used_in: Map.update(state.used_in, e.to, [{y, lw}], &[{y, lw} | &1]),
            side: Map.put(state.side, e.i, {sx, row_y(e.row)})
        }
      else
        _ -> state
      end
    end
  end

  defp between?(ns, own, sx, y, pos) do
    {lo, hi} = {min(sx, y), max(sx, y)}

    Enum.any?(ns, fn n ->
      if dummy?(n) or n == own do
        false
      else
        {x, w, _} = pos[n]
        lo < x + w and x < hi
      end
    end)
  end

  defp fallback(%{edge: e, chain: c}, state) do
    if MapSet.member?(state.straight, e.i) or Map.has_key?(state.side, e.i) do
      state
    else
      {ax, aw, _} = state.pos[e.from]
      {rx, rw, _} = state.pos[e.to]
      lw = label_width(e.label)
      long? = length(c.nodes) > 2
      next = if long?, do: state.cx[Enum.at(c.nodes, 1)], else: rx + rw / 2

      x =
        pick(
          ax + @margin,
          ax + aw - @margin,
          next,
          &free?(Map.get(state.used_out, e.from, []), &1, 0.01)
        )

      x = x || ax + aw / 2
      prev = if long?, do: state.cx[Enum.at(c.nodes, -2)], else: x
      y = pick(rx + @margin, rx + rw - lw, prev, &free?(Map.get(state.used_in, e.to, []), &1, lw))
      y = y || rx + rw / 2

      %{
        state
        | out: Map.put(state.out, e.i, x),
          in: Map.put(state.in, e.i, y),
          used_out: Map.update(state.used_out, e.from, [{x, 0.01}], &[{x, 0.01} | &1]),
          used_in: Map.update(state.used_in, e.to, [{y, lw}], &[{y, lw} | &1])
      }
    end
  end

  defp free?(used, x, wr),
    do: Enum.all?(used, fn {ux, uw} -> x + wr <= ux - 0.3 * @f or x >= ux + uw + 0.3 * @f end)

  # No box and no other edge's dummy in the way through the layers between.
  defp gaps_ok?(x, l0, l1, i, rows, state) do
    Enum.all?((l0 + 1)..(l1 - 1)//1, fn l ->
      Enum.all?(rows[l], fn
        {:dummy, ^i, _} ->
          true

        {:dummy, _, _} = d ->
          abs(state.cx[d] - x) >= @f

        n ->
          {nx, nw, _} = state.pos[n]
          not (nx - @f < x and x < nx + nw + @f)
      end)
    end)
  end

  # The candidate nearest `want` in [lo, hi] that `ok` accepts, on a grid
  # of half a font, or nil.
  defp pick(lo, hi, _want, _ok) when hi < lo, do: nil

  defp pick(lo, hi, want, ok) do
    steps = trunc((hi - lo) / (0.5 * @f))

    ([min(max(want, lo), hi), lo, hi, (lo + hi) / 2] ++ for(k <- 0..steps, do: lo + k * 0.5 * @f))
    |> Enum.uniq()
    |> Enum.sort_by(&{abs(&1 - want), &1})
    |> Enum.find(ok)
  end

  defp row_y(row), do: @head + @lh * (row + 1) - 0.45 * @f

  ## Output

  # The segments of the forward edges between the layers.
  defp segments(chains, ports, layer) do
    for c <- chains, not Map.has_key?(ports.side, c.edge.i) do
      e = c.edge
      inner = c.nodes |> Enum.drop(1) |> Enum.drop(-1)
      xs = [ports.out[e.i]] ++ Enum.map(inner, &ports.cx[&1]) ++ [ports.in[e.i]]

      for {[u, _v], k} <- Enum.with_index(Enum.chunk_every(c.nodes, 2, 1, :discard)) do
        %{layer: layer[u], from_x: Enum.at(xs, k), to_x: Enum.at(xs, k + 1), edge: e.i, k: k}
      end
    end
    |> List.flatten()
  end

  # Each segment that runs sideways gets a track of its own below its
  # layer: by layer, {track by {edge, k}, count}.
  defp tracks(segments) do
    segments
    |> Enum.group_by(& &1.layer)
    |> Map.new(fn {l, ss} ->
      lefts =
        ss |> Enum.filter(&(&1.to_x < &1.from_x - 0.01)) |> Enum.sort_by(&{&1.from_x, &1.edge})

      rights =
        ss |> Enum.filter(&(&1.to_x > &1.from_x + 0.01)) |> Enum.sort_by(&{-&1.from_x, &1.edge})

      assigned =
        (lefts ++ rights) |> Enum.with_index() |> Map.new(fn {s, t} -> {{s.edge, s.k}, t} end)

      {l, {assigned, map_size(assigned)}}
    end)
  end

  defp output(root, chains, back, rows, layer, size, ports) do
    pos = ports.pos

    tracks = chains |> segments(ports, layer) |> tracks()

    layers = rows |> Map.keys() |> Enum.sort()

    {top, bottom, _y} =
      Enum.reduce(layers, {%{}, %{}, 0.0}, fn l, {top, bottom, y} ->
        hmax = rows[l] |> Enum.map(&elem(size[&1], 1)) |> Enum.max()
        {_, count} = Map.get(tracks, l, {%{}, 0})
        {Map.put(top, l, y), Map.put(bottom, l, y + hmax), y + hmax + (3.2 + 1.0 * count) * @f}
      end)

    y_of = fn n -> top[layer[n]] end
    height = layers |> Enum.map(&bottom[&1]) |> Enum.max()
    width = pos |> Map.values() |> Enum.map(fn {x, w, _} -> x + w end) |> Enum.max()

    boxes =
      for l <- layers, n <- rows[l], not dummy?(n) do
        out_box(n, pos[n], top[l], root)
      end
      |> Enum.sort_by(&{&1.y, &1.x, &1.id})

    forward = Enum.map(chains, &forward(&1, ports, layer, {top, bottom}, tracks))

    # Whether a box right of `n` in its layer covers the height `y`.
    blocked = fn n, y ->
      {x, _, _} = pos[n]

      Enum.any?(rows[layer[n]], fn m ->
        {mx, _, mh} = pos[m]
        not dummy?(m) and m != n and mx > x and y >= y_of.(m) and y <= y_of.(m) + mh
      end)
    end

    bands = %{below: &(bottom[layer[&1]] + 0.7 * @f), above: &(top[layer[&1]] - 1.6 * @f)}
    {back_edges, lanes} = back_edges(back, pos, y_of, width, {blocked, bands})

    edges =
      (forward ++ back_edges)
      |> Enum.map(&round_edge/1)

    extra = if lanes > 0, do: (2.0 + 2.2 * lanes + 6) * @f, else: 0.0
    %{width: round(width + extra), height: round(height), boxes: boxes, edges: edges}
  end

  defp out_box(n, {x, w, h}, y, root) do
    %{
      id: n,
      x: round(x),
      y: round(y),
      w: round(x + w) - round(x),
      h: round(y + h) - round(y),
      root: n == root
    }
  end

  # A forward edge: out of its source's side at the row of its member, or
  # out of its bottom and down through the layers; into the target's top.
  defp forward(c, ports, layer, {top, bottom}, tracks) do
    e = c.edge
    from_top = top[layer[e.from]]
    target_top = top[layer[e.to]]
    tx = ports.in[e.i]

    points =
      case Map.get(ports.side, e.i) do
        {sx, ry} ->
          y = from_top + ry
          [{sx, y}, {tx, y}, {tx, target_top}]

        _ ->
          {_, _, ah} = ports.pos[e.from]
          [{ports.out[e.i], from_top + ah} | through(c, e, ports, layer, top, bottom, tracks)]
      end

    %{
      from: e.from,
      to: e.to,
      kind: e.kind,
      points: points,
      label: e.label && %{text: e.label, x: tx + 0.5 * @f, y: target_top - 0.45 * @f}
    }
  end

  # The points of an edge after its start: for each layer it leaves, along
  # its track (if it turns) and down to the next layer's top, through the
  # band of a dummy, into the target's top.
  defp through(c, e, ports, layer, top, bottom, tracks) do
    inner = c.nodes |> Enum.drop(1) |> Enum.drop(-1)
    xs = [ports.out[e.i]] ++ Enum.map(inner, &ports.cx[&1]) ++ [ports.in[e.i]]
    pairs = Enum.with_index(Enum.chunk_every(c.nodes, 2, 1, :discard))

    Enum.flat_map(pairs, fn {[u, v], k} ->
      l = layer[u]
      {assigned, _} = Map.get(tracks, l, {%{}, 0})
      xs_k = Enum.at(xs, k)
      xt = Enum.at(xs, k + 1)
      next_top = top[layer[v]]

      turn =
        case Map.get(assigned, {e.i, k}) do
          t when is_integer(t) ->
            ty = bottom[l] + (1.4 + 1.0 * t) * @f
            [{xs_k, ty}, {xt, ty}]

          _ ->
            []
        end

      down = if dummy?(v), do: [{xt, next_top}, {xt, bottom[layer[v]]}], else: [{xt, next_top}]
      turn ++ down
    end)
  end

  defp back_edges(back, pos, y_of, width, {blocked, bands}) do
    sorted = Enum.sort_by(back, &{&1.from, &1.i})

    {edges, lanes} =
      Enum.reduce(sorted, {[], []}, fn e, {edges, lanes} ->
        {ax, aw, _} = pos[e.from]
        {rx, rw, rh} = pos[e.to]
        y1 = y_of.(e.from) + if(e.row, do: row_y(e.row), else: @head / 2)
        y2 = y_of.(e.to) + rh - 1.0 * @f
        {lo, hi} = {min(y1, y2), max(y1, y2)}

        {k, lanes} = lane(lanes, lo, hi)
        lx = width + 2.0 * @f + 2.2 * @f * k

        # Around a box right of the source or the target, through the
        # band below or above their layer.
        out = back_out(blocked.(e.from, y1), ax + aw, y1, lx, bands.below.(e.from))
        into = back_out(blocked.(e.to, y2), rx + rw, y2, lx, bands.above.(e.to)) |> Enum.reverse()

        edge = %{
          from: e.from,
          to: e.to,
          kind: :back,
          points: out ++ into,
          label: e.label && %{text: e.label <> " ↻", x: lx + 0.4 * @f, y: (y1 + y2) / 2}
        }

        {[edge | edges], lanes}
      end)

    {Enum.reverse(edges), length(lanes)}
  end

  # The first lane whose spans keep clear of lo..hi, or a new one.
  defp lane(lanes, lo, hi) do
    case Enum.find_index(lanes, &clear?(&1, lo, hi)) do
      nil -> {length(lanes), lanes ++ [[{lo, hi}]]}
      k -> {k, List.update_at(lanes, k, &[{lo, hi} | &1])}
    end
  end

  defp clear?(spans, lo, hi), do: Enum.all?(spans, fn {s, t} -> hi < s - @f or lo > t + @f end)

  # From the right side of a box at (right, y) to the lane at lx: straight,
  # or, if a box is in the way, through the band at y `band`.
  defp back_out(true, right, y, lx, band),
    do: [{right, y}, {right + 0.5 * @f, y}, {right + 0.5 * @f, band}, {lx, band}]

  defp back_out(false, right, y, lx, _band), do: [{right, y}, {lx, y}]

  defp round_edge(e) do
    points =
      e.points
      |> Enum.map(fn {x, y} -> {round(x), round(y)} end)
      |> Enum.dedup()
      |> straighten()

    label = e.label && %{e.label | x: round(e.label.x), y: round(e.label.y)}
    %{e | points: points, label: label}
  end

  # Drops points in the middle of a straight run.
  defp straighten([a, b, c | rest]) do
    if collinear?(a, b, c), do: straighten([a, c | rest]), else: [a | straighten([b, c | rest])]
  end

  defp straighten(points), do: points

  defp collinear?({x1, y1}, {x2, y2}, {x3, y3}),
    do: (x1 == x2 and x2 == x3) or (y1 == y2 and y2 == y3)
end
