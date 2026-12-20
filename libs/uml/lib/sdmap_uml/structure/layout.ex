# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Structure.Layout do
  @moduledoc """
  The layout of a data structure's class diagram (`SdmapUml.Structure`), in
  the units of `SdmapUml.Layout` (a font of #{20}, characters #{13} wide,
  lines #{26} high), with integer coordinates.

  **Layers.** The boxes stand in layers by the longest path from the
  root, which is on top. An edge to a box that is still being followed
  depth first from the root (a cycle) is a *back edge*; the others go
  down, one layer or more. Two classes that refer to each other have one
  line without arrow heads (kind `:both`) instead of an edge and a back
  edge. A layer much wider than the diagram is high wraps into several
  rows, so that the diagram stays near the aspect ratio asked for
  (`aspect`, width to height, default #{1.6}).

  **Order.** In each layer, boxes are first in the order of the fields
  that reach them, then moved towards the middle of their neighbours a
  few times (barycenters), ties broken by the order in which a depth
  first walk from the root reaches them. Boxes are placed from left to
  right, each below the middle of the boxes that refer to it, then moved
  right towards the middle of the boxes it refers to where there is room.

  **Edges.** An edge leaves the source's bottom and enters the target's
  top; one to a box above leaves the source's side at the row of its
  field. Each end has a port of its own on its side, where the line can
  run straight to the other box clear of the boxes between, else as close
  to the other box as the side allows; ports on one side keep at least
  the font size apart. The lines are routed around the boxes by
  `SdmapUml.Structure.Route`, at least the font size away from them. Back
  edges are dashed.

  **Labels.** An association's label (role and multiplicity, such as
  `pets 0..*`) stands at the end of its line, beside its last part.

  The result is a pure function of the structure.
  """

  alias SdmapUml.Structure
  alias SdmapUml.Structure.Route

  @f 20.0
  @cw 13.0
  @lh 26.0
  @head 2.4 * @f
  @label_factor 0.62
  @gap 3.0 * @f
  @aspect 1.6
  @clearance 20
  @spacing 12

  @typedoc """
  A box: its node's id, where it lies, and whether it is the root.
  An edge: its kind (`:association`, `:generalization`, `:both` for an
  association in both directions, drawn as one line without arrow heads,
  or `:back` for an association back to a box above), its points (an
  orthogonal route around the other boxes, see `SdmapUml.Structure.Route`), and its label (text and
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
          kind: :association | :generalization | :both | :back,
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
  @spec layout(Structure.t(), keyword()) :: t()
  def layout(%Structure{} = s, opts \\ []) do
    nodes = Map.new(s.nodes, &{&1.id, &1})
    edges = edges(s, nodes)
    {order, back, forward} = walk(s.root, edges)
    {back, forward} = mutual(back, forward)
    layer = order |> layers(forward) |> wrap(order, nodes, Keyword.get(opts, :aspect, @aspect))
    {rows, chains, layer} = chains(order, forward, layer)
    {up, down} = adjacency(chains)
    rank = order |> Enum.with_index() |> Map.new()
    rows = order_rows(rows, chains, up, down, rank)
    size = sizes(nodes, rows, chains)
    {pos, _cx} = place(rows, up, down, size)
    output(s.root, forward ++ back, back, rows, layer, size, pos)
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

  # An association back to a box that has one to it (a bidirectional
  # association) is no line of its own: the forward one stands for both
  # (kind `:both`, without arrow heads, as UML draws an association that
  # both ends navigate).
  defp mutual(back, forward) do
    pairs = MapSet.new(forward, &{&1.from, &1.to})
    {mirrored, back} = Enum.split_with(back, &MapSet.member?(pairs, {&1.to, &1.from}))
    both = MapSet.new(mirrored, &{&1.to, &1.from})

    forward =
      Enum.map(forward, fn e ->
        if MapSet.member?(both, {e.from, e.to}), do: %{e | kind: :both}, else: e
      end)

    {back, forward}
  end

  # Layers that would make the diagram much wider than high are wrapped
  # into several rows, in the order reached, so that no row is wider than
  # about `aspect` times the height of the whole: the rows of a layer take
  # its place, the layers below move down.
  defp wrap(layer, order, nodes, aspect) do
    size = Map.new(order, &{&1, box_size(nodes[&1])})

    area =
      size |> Map.values() |> Enum.map(fn {w, h} -> (w + @gap) * (h + @gap) end) |> Enum.sum()

    widest = size |> Map.values() |> Enum.map(&elem(&1, 0)) |> Enum.max(fn -> 0.0 end)
    limit = max(widest, :math.sqrt(area * aspect))
    by_layer = Enum.group_by(order, &layer[&1])

    {wrapped, _shift} =
      by_layer
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce({%{}, 0}, fn l, {acc, shift} ->
        {rows, _, _} = Enum.reduce(by_layer[l], {%{}, 0, 0.0}, &fill_row(&1, &2, size, limit))
        extra = rows |> Map.values() |> Enum.max(fn -> 0 end)

        {Enum.reduce(rows, acc, fn {n, r}, acc -> Map.put(acc, n, l + shift + r) end),
         shift + extra}
      end)

    wrapped
  end

  # Puts a node into the current row of its layer, or starts a new row
  # when the node would make the row wider than the limit.
  defp fill_row(n, {rows, row, used}, size, limit) do
    w = elem(size[n], 0) + @gap

    if used > 0 and used + w > limit,
      do: {Map.put(rows, n, row + 1), row + 1, w},
      else: {Map.put(rows, n, row), row, used + w}
  end

  defp box_size(node) do
    lines =
      [node.name, "«#{node.stereotype}»"] ++
        Enum.map(node.members, &((&1.visibility || "") <> member_text(&1)))

    {Enum.max(Enum.map(lines, &String.length/1)) * @cw + 1.6 * @f,
     @head + @lh * max(length(node.members), 1) + 0.5 * @f}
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

  ## Output

  # The boxes where the layers put them, a gap between the layers that
  # grows with the lines that pass it, and the lines routed around the
  # boxes (see SdmapUml.Structure.Route).
  defp output(root, edges, back, rows, layer, size, pos) do
    layers = rows |> Map.keys() |> Enum.sort()
    back_ids = MapSet.new(back, & &1.i)

    passing = fn l ->
      Enum.count(edges, fn e ->
        {a, b} = {layer[e.from], layer[e.to]}
        min(a, b) <= l and max(a, b) > l
      end)
    end

    {top, _y} =
      Enum.reduce(layers, {%{}, 0.0}, fn l, {top, y} ->
        hmax = rows[l] |> Enum.map(&elem(size[&1], 1)) |> Enum.max()
        {Map.put(top, l, y), y + hmax + (3.2 + 0.6 * min(passing.(l), 12)) * @f}
      end)

    boxes =
      for l <- layers, n <- rows[l], not dummy?(n) do
        out_box(n, pos[n], top[l], root)
      end
      |> Enum.sort_by(&{&1.y, &1.x, &1.id})

    by_id = Map.new(boxes, &{&1.id, &1})
    requests = requests(edges, by_id)

    routes =
      Route.route(boxes, requests, clearance: @clearance, spacing: @spacing)

    lines =
      for e <- Enum.sort_by(edges, & &1.i) do
        kind = if MapSet.member?(back_ids, e.i), do: :back, else: e.kind
        points = routes[e.i]
        %{from: e.from, to: e.to, kind: kind, points: points, label: label(e.label, points)}
      end
      |> spread_labels()

    frame(boxes, lines)
  end

  # Each line's ports: out of the source's bottom towards a target below,
  # out of its side at the row of the line's field towards one beside or
  # above; into the target's top from above, its bottom from below, its
  # side from beside. Ports on one side of a box are spread along it in
  # the order of where their lines go.
  # The ports of each line. Each end of a line has an ideal place on its
  # side: where the line can run straight to the other box, clear of the
  # boxes between them, else as close to the other box as the side
  # allows. The ends on one side are then spread apart from their ideal
  # places; where the side is too short for that, they are spread evenly
  # along it, in the order of where they lead.
  defp requests(edges, by_id) do
    obstacles = Enum.map(Map.values(by_id), &grown/1)

    ends =
      for e <- edges do
        s = by_id[e.from]
        t = by_id[e.to]
        {sside, tside} = sides(s, t, e.row)
        {e.i, {s, sside, e.row}, {t, tside, nil}}
      end

    uses =
      ends
      |> Enum.flat_map(fn {i, a, b} -> [{i, :start, a, b}, {i, :finish, b, a}] end)
      |> Enum.group_by(fn {_i, _end, {box, side, _row}, _other} -> {box.id, side} end)

    first = place_ports(uses, obstacles, %{})

    # Where the other end of a line could not take its ideal place (the
    # ports on its side pushed it away), this end follows it if it can,
    # so that the line still runs straight. The end on the side with fewer
    # ports follows; of two alike, the finish.
    count = Map.new(uses, fn {key, list} -> {key, length(list)} end)

    hints =
      for {_key, list} <- uses,
          {i, which, {b, side, _}, {o, oside, _}} <- list,
          other = if(which == :start, do: :finish, else: :start),
          mine = count[{b.id, side}],
          theirs = count[{o.id, oside}],
          mine < theirs or (mine == theirs and which == :finish),
          into: %{},
          do: {{i, which}, along(first[{i, other}])}

    placed = place_ports(uses, obstacles, hints)

    for {i, _, _} <- ends do
      %{key: i, start: placed[{i, :start}], finish: placed[{i, :finish}]}
    end
  end

  defp grown(b),
    do: %{
      id: b.id,
      x: b.x - @clearance,
      y: b.y - @clearance,
      w: b.w + 2 * @clearance,
      h: b.h + 2 * @clearance
    }

  defp place_ports(uses, obstacles, hints) do
    for {_key, list} <- uses,
        {key, port} <- side_ports(list, obstacles, hints),
        into: %{},
        do: {key, port}
  end

  defp along({x, _y, side}) when side in [:up, :down], do: x
  defp along({_x, y, _side}), do: y

  # The ports of the ends of lines on one side of a box.
  defp side_ports([{_, _, {b, side, _}, _} | _] = list, obstacles, hints) do
    {lo, hi} = side_span(b, side)

    wanted =
      list
      |> Enum.map(fn {i, which, {_, _, row} = own, other} ->
        at = hinted(hints[{i, which}], own, other, obstacles) || ideal(own, other, obstacles)
        {at, row != nil, {i, which}, toward(side, elem(other, 0))}
      end)
      |> Enum.sort_by(fn {ideal, _fixed, {i, which}, toward} -> {ideal, toward, i, which} end)

    spread =
      case spread(wanted, lo, hi) do
        nil ->
          wanted
          |> Enum.sort_by(fn {_, _, {i, which}, toward} -> {toward, i, which} end)
          |> Enum.with_index()
          |> Enum.map(fn {{ideal, fixed, key, _}, k} ->
            {key, if(fixed, do: ideal, else: lo + div((hi - lo) * (k + 1), length(wanted) + 1))}
          end)

        places ->
          places
      end

    for {key, at} <- spread, do: {key, port_at(b, side, at)}
  end

  # The ideal places moved apart by at least the font size, within the
  # side; a port at a member's row stays where it is. Nil if they do not
  # fit.
  defp spread(wanted, lo, hi) do
    gap = round(@f)

    forward =
      Enum.map_reduce(wanted, lo - gap, fn {ideal, fixed, key, _}, prev ->
        at = if fixed, do: ideal, else: max(ideal, prev + gap)
        {{key, at, fixed}, at}
      end)
      |> elem(0)

    places =
      forward
      |> Enum.reverse()
      |> Enum.map_reduce(hi + gap, fn {key, at, fixed}, next ->
        at = if fixed, do: at, else: min(at, next - gap)
        {{key, at, fixed}, at}
      end)
      |> elem(0)
      |> Enum.reverse()

    ok =
      Enum.all?(places, fn {_, at, fixed} -> fixed or (at >= lo and at <= hi) end) and
        places
        |> Enum.map(&elem(&1, 1))
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.all?(fn [a, b] -> b - a >= gap end)

    if ok, do: Enum.map(places, fn {key, at, _} -> {key, at} end)
  end

  # Where on its side an end would best be: in line with the other end
  # where both sides face each other and the line can run straight, else
  # as close to the other box as the side allows.
  defp ideal({b, side, row}, _other, _obstacles) when row != nil and side in [:left, :right],
    do: b.y + round(row_y(row))

  defp ideal({b, side, _}, {o, oside, orow}, obstacles) do
    {lo, hi} = side_span(b, side)
    {olo, ohi} = side_span(o, oside)
    vertical = side in [:up, :down]
    facing = vertical == oside in [:up, :down]

    if facing and max(lo, olo) <= min(hi, ohi) and not (orow != nil and not vertical),
      do:
        straight(b, o, vertical, max(lo, olo), min(hi, ohi), obstacles) ||
          clamp(toward(side, o), lo, hi),
      else: clamp(other_end(o, oside, orow, side), lo, hi)
  end

  # The other end's place, if this end can take it and the line then
  # runs straight.
  defp hinted(nil, _own, _other, _obstacles), do: nil

  defp hinted(_at, {_b, side, row}, _other, _obstacles)
       when row != nil and side in [:left, :right], do: nil

  defp hinted(at, {b, side, _}, {o, oside, _}, obstacles) do
    {lo, hi} = side_span(b, side)
    vertical = side in [:up, :down]

    if vertical == oside in [:up, :down] and at >= lo and at <= hi,
      do: straight(b, o, vertical, at, at, obstacles)
  end

  # Where the other end of a line lies, along this end's side: at the
  # member's row, at the other box's side, or the other box's middle.
  defp other_end(o, oside, orow, side)
       when oside in [:left, :right] and orow != nil and side in [:left, :right],
       do: o.y + round(row_y(orow))

  defp other_end(o, :left, _orow, side) when side in [:up, :down], do: o.x
  defp other_end(o, :right, _orow, side) when side in [:up, :down], do: o.x + o.w
  defp other_end(o, _oside, _orow, side), do: toward(side, o)

  # The place in [lo, hi] nearest its middle where a straight line
  # between the boxes passes no other box, or nil.
  defp straight(b, o, vertical, lo, hi, obstacles) do
    {from, to} =
      if vertical,
        do: {min(b.y + b.h, o.y + o.h), max(b.y, o.y)},
        else: {min(b.x + b.w, o.x + o.w), max(b.x, o.x)}

    blocked =
      for g <- obstacles,
          g.id != b.id and g.id != o.id,
          {a1, a2, c1, c2} =
            if(vertical,
              do: {g.y, g.y + g.h, g.x, g.x + g.w},
              else: {g.x, g.x + g.w, g.y, g.y + g.h}
            ),
          a1 < max(from, to) and a2 > min(from, to),
          do: {c1, c2}

    mid = div(lo + hi, 2)

    [lo, hi | Enum.flat_map(blocked, fn {c1, c2} -> [c1, c2, clamp(mid, c1, c2)] end)]
    |> Enum.concat([mid])
    |> Enum.filter(&(&1 >= lo and &1 <= hi))
    |> Enum.reject(fn at -> Enum.any?(blocked, fn {c1, c2} -> at > c1 and at < c2 end) end)
    |> Enum.sort_by(&{abs(&1 - mid), &1})
    |> List.first()
  end

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  # The part of a side where ports may lie: clear of the corners by half the
  # font size, and below the head on the left and right.
  defp side_span(b, side) when side in [:up, :down],
    do: {b.x + round(0.5 * @f), b.x + b.w - round(0.5 * @f)}

  defp side_span(b, _side), do: {b.y + round(@head), b.y + b.h - round(0.5 * @f)}

  defp port_at(b, :up, x), do: {x, b.y, :up}
  defp port_at(b, :down, x), do: {x, b.y + b.h, :down}
  defp port_at(b, :left, y), do: {b.x, y, :left}
  defp port_at(b, :right, y), do: {b.x + b.w, y, :right}

  defp toward(side, o) when side in [:up, :down], do: o.x + div(o.w, 2)
  defp toward(_side, o), do: o.y + div(o.h, 2)

  defp sides(s, t, row) do
    cond do
      t.y >= s.y + s.h -> {:down, :up}
      t.y + t.h <= s.y and row != nil -> {facing(s, t), :down}
      t.y + t.h <= s.y -> {:up, :down}
      true -> {facing(s, t), facing(t, s)}
    end
  end

  defp facing(a, b), do: if(b.x + div(b.w, 2) >= a.x + div(a.w, 2), do: :right, else: :left)

  defp row_y(row), do: @head + @lh * (row + 1) - 0.45 * @f

  # A label stands at the end of its line, beside the last part.
  defp label(nil, _points), do: nil

  defp label(text, points) do
    [{x2, y2}, {x1, y1} | _] = Enum.reverse(points)

    cond do
      x1 == x2 and y1 < y2 -> %{text: text, x: x2 + round(0.5 * @f), y: y2 - round(0.45 * @f)}
      x1 == x2 -> %{text: text, x: x2 + round(0.5 * @f), y: y2 + round(1.1 * @f)}
      x1 < x2 -> %{text: text, x: x2 - round(label_width(text)), y: y2 - round(0.45 * @f)}
      true -> %{text: text, x: x2 + round(0.5 * @f), y: y2 - round(0.45 * @f)}
    end
  end

  # Labels that would overlap move up, one above the other.
  defp spread_labels(lines) do
    {lines, _} =
      lines
      |> Enum.map_reduce([], fn
        %{label: nil} = l, placed ->
          {l, placed}

        %{label: lab} = l, placed ->
          w = round(label_width(lab.text))
          y = free_y(lab.x, w, lab.y, placed)
          {%{l | label: %{lab | y: y}}, [{lab.x, w, y} | placed]}
      end)

    lines
  end

  defp free_y(x, w, y, placed) do
    h = round(@lh * @label_factor)

    if Enum.any?(placed, fn {px, pw, py} -> x < px + pw and px < x + w and abs(py - y) < h end),
      do: free_y(x, w, y - h, placed),
      else: y
  end

  # Everything moved to start at the margin; the size around it.
  defp frame(boxes, lines) do
    xs =
      Enum.flat_map(boxes, &[&1.x, &1.x + &1.w]) ++
        Enum.flat_map(lines, fn l -> Enum.map(l.points, &elem(&1, 0)) end)

    ys =
      Enum.flat_map(boxes, &[&1.y, &1.y + &1.h]) ++
        Enum.flat_map(lines, fn l -> Enum.map(l.points, &elem(&1, 1)) end) ++
        Enum.flat_map(lines, fn l -> if l.label, do: [l.label.y - round(@f)], else: [] end)

    dx = -Enum.min(xs)
    dy = -Enum.min(ys)

    label_right =
      Enum.flat_map(lines, fn l ->
        if l.label, do: [l.label.x + round(label_width(l.label.text))], else: []
      end)

    move = fn {x, y} -> {x + dx, y + dy} end

    %{
      width: Enum.max(xs ++ label_right) + dx,
      height: Enum.max(ys) + dy,
      boxes: Enum.map(boxes, &%{&1 | x: &1.x + dx, y: &1.y + dy}),
      edges:
        Enum.map(lines, fn l ->
          %{
            l
            | points: Enum.map(l.points, move),
              label: l.label && %{l.label | x: l.label.x + dx, y: l.label.y + dy}
          }
        end)
    }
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
end
