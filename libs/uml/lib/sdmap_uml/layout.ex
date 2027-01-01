# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout do
  @moduledoc """
  Nested layout of the UML diagrams, in integer units.

  Every node becomes a `SdmapUml.Layout.Box`. A box with children holds the
  diagram of its children in its `inner` area, drawn at 1/4 of the
  size: zooming in by that factor shows the inner diagram at the size of
  the outer one, so each level of detail becomes readable in turn. The
  coordinates of the children and of the edges between them are in the
  units of the inner diagram, with its origin at the top left of the inner
  area.

  Text is measured in columns of a monospace font (see
  `SdmapUml.Layout.Text`): a column is `char_width/0` units wide and a line
  `line_height/0` units high, at a font size of `font_size/0`. Text too
  wide for its box goes on in more lines (see `SdmapUml.Layout.Text.wrap/3`)
  and the box grows in height; only text longer than 12 lines is shortened
  with "…" and keeps its full text. Every line has its position: `x` of
  its left end and `y` of its baseline.

  A bean (a node that represents code) shows its state compartment and a box for
  each of its behaviours, the methods that offer an entry and its public
  operations, in which viewers draw the behaviour's flow (see
  `SdmapUml.Layout.Box`). They lie one below the other, those that use the
  same contracts next to each other; more than six lie in one titled box.
  Beside the bean lie two regions (see `SdmapUml.Layout.Box`): left the
  contracts that start its behaviours ("Triggers"), right everything else
  they use or bring about ("Uses & effects"), each contract once. A trigger
  lies as near the behaviours that it starts as room allows, with a port
  on each behaviour for the line to it; the others lie in a frame for each
  set of behaviours that use the same ones (see `SdmapUml.Layout.Groups`).
  An operation that carries messages (such
  as a gRPC method) shows as its request and, right below, its response,
  each with a line per field.

  A root «component» with children lays out its parts in rows (see
  `SdmapUml.Layout.Rows`): entry, core and data, after the `row` of each
  part, and below them the parts without a row as supporting tiles. Within
  a row, parts used by provided interfaces lie to the left and parts that
  use required ones to the right. Edges between parts, supporting tiles
  included, are drawn with right angles in the gaps between the rows,
  nested rather than crossed, with a socket and a ball at their ends.

  Its interfaces are ports on its border (see `SdmapUml.Layout.Port`):
  provided ones as balls on the left, required ones as sockets on the
  right, each labelled with its name and count. A delegation path joins
  each port to the part that uses it most; parts that use it as well get
  secondary ports and paths, which viewers show only when zoomed in, and
  the main port notes how many more there are ("+2 more"). There is one
  port per row, at the part of that row that uses the interface most, and
  the main port is the one of the row that uses most of its entries; each
  port of an interface with several carries its row's share of the
  entries ("15 of 23"). Where a delegation meets a part, the part has a
  port of its own (`inner` in `SdmapUml.Layout.Port`) of the same kind, and
  the delegation ends at it; the diagram keeps room for these ports beside
  the parts. From each such port, lines lead into the part to the beans
  whose contracts beside them the interface lists (`feeds` in
  `SdmapUml.Layout.Box`): along a trunk per port beside the part's inner
  diagram, a track apart, then across to each bean, round a bean that
  lies in the way; a contract a bean only reaches through calls has none.
  Each such bean has a port of its own for the interface, one level
  smaller, and lines from it to its contracts: each level of structure
  repeats the one above it. The parts of a row are as wide as their
  content needs. The spacing grows with the parts: once the parts are
  mostly over ten gaps long, the margin, the gaps between parts and rows,
  the tracks of the lines and the component's ports with their labels
  are a whole multiple of their usual size, so that they stay visible
  when the diagram is zoomed out to show it whole. The interface itself lies outside the frame as a card
  beside its main port.

  Each label lies beside its line, where it covers no box, line or other
  label (see `SdmapUml.Layout.Labels`). The layers of a diagram keep room
  for this; in a very dense one, a line may still run through a label.

  The roots are placed in rows, with room for their ports. The layout is a
  pure function of the nodes, with integer coordinates only.
  """

  alias SdmapUml.{Edge, Member, Node}

  alias SdmapUml.Layout.{
    Arranged,
    Box,
    Diagram,
    Groups,
    Labels,
    Line,
    Path,
    Port,
    Rows,
    Shelves,
    Text
  }

  @scale 4
  @font_size 20
  @char_width 13
  @line_height 26
  @baseline 20
  @pad 12
  @max_columns 48
  # For a box whose lines are entries of a list (`wide: true` in `SdmapUml.Node`).
  @max_wide_columns 80
  @min_columns 6
  @label_columns 32
  # A text too wide for its box goes on in at most this many lines; those
  # after the first line of a member are indented by this many columns.
  @max_lines 12
  @wrap_indent 2
  @gap 60
  @margin 2 * @gap
  # Between the boxes of a packed diagram and around them (see
  # `SdmapUml.Node`): no edges or labels need room there.
  @packed_gap 40
  @packed_margin 60
  @layer_gap 4 * @line_height
  @port_stub 48
  @port_radius 16
  @port_gap 12
  # The ports on one side of a component are at least this far apart.
  @port_min_spacing 2 * @port_radius + 2 * @pad
  # The room an inner port takes beside its part, with some line before it.
  @inner_port_room @port_stub + 2 * @port_radius + 2 * @pad
  # The rows of a component's diagram (see `SdmapUml.Node`), top to bottom;
  # a child without a row lies in the support row below them.
  @rows [:entry, :core, :data]
  # Between the tracks of the lines in a gap between rows.
  @track @line_height + @pad
  # A behaviour box (see `behaviours/2`): this many columns of text wide,
  # with room for this many lines of its flow below its name. Up to
  # @inline_behaviours lie in the bean, one below the other; more lie in
  # one titled box of their own, also one below the other.
  @behaviour_columns 20
  @flow_lines 4
  @inline_behaviours 6
  # The regions beside a bean (see `with_regions/2`): this wide, this far
  # from it, a slot of this height for each contract; the ports of a
  # behaviour this far apart.
  @region_w 30 * @char_width + 2 * @pad
  @region_gap 4 * @pad
  # Room in a bean between its border and the regions beside it, for the
  # lanes of the lines from the bean's ports to its contracts and the
  # arrows at their ends.
  @feed_room 4 * @pad
  # At least this far from the boxes it passes, a line from a part's port
  # runs around them where it can.
  @clearance 2 * @pad
  @region_slot 3 * @line_height
  @structure_rows 2
  @port_gap_b @line_height
  # A behaviour with more contracts on one side than this, or than its
  # height holds ports for, takes them in through one port on that side,
  # where a bus gathers their lines (`bus` in its ports).
  @bus_min 6

  # With more nodes inside it than this, a node is laid out beside the others.
  @large 100

  @enforce_keys [:width, :height, :boxes]
  defstruct [:width, :height, :boxes]

  @type t :: %__MODULE__{width: non_neg_integer(), height: non_neg_integer(), boxes: [Box.t()]}

  @doc "How much smaller an inner diagram is drawn than the box around it."
  @spec scale() :: pos_integer()
  def scale, do: @scale

  @doc "The font size of all text, in units."
  @spec font_size() :: pos_integer()
  def font_size, do: @font_size

  @doc "The width of one column of text, in units."
  @spec char_width() :: pos_integer()
  def char_width, do: @char_width

  @doc "The height of one line of text, in units."
  @spec line_height() :: pos_integer()
  def line_height, do: @line_height

  @doc "The space between a box's border and its text or inner diagram, in units."
  @spec padding() :: pos_integer()
  def padding, do: @pad

  @doc """
  Lays out the root nodes and everything inside them. Within
  `SdmapUml.Layout.Arranged.keeping/3`, diagrams that are known are not arranged again.
  """
  @spec layout([Node.t()]) :: t()
  def layout(roots) do
    boxes = Arranged.each(roots, &root_box/1, &large?/1)
    extents = Map.new(boxes, &{&1.id, extent(&1)})

    arranged =
      Diagram.arrange(
        Enum.map(boxes, fn b ->
          {left, right} = extents[b.id]
          {b.id, left + b.w + right, max(b.h, card_bottom(b))}
        end),
        [],
        @gap,
        @layer_gap
      )

    %__MODULE__{
      width: arranged.width + 2 * @margin,
      height: arranged.height + 2 * @margin,
      boxes:
        boxes
        |> place(arranged.positions)
        |> Enum.map(fn b ->
          {left, _right} = extents[b.id]
          %{b | x: b.x + left + @margin, y: b.y + @margin}
        end)
    }
  end

  @doc """
  How far the ports of a box reach past its left and right border, in
  units: `{left, right}`.
  """
  @spec extent(Box.t()) :: {non_neg_integer(), non_neg_integer()}
  def extent(%Box{ports: ports, w: w}) do
    lefts = for p <- ports, do: Enum.min([p.cx - p.r | label_x(p) ++ card_x(p)])
    rights = for p <- ports, do: Enum.max([p.cx + p.r | label_right(p) ++ card_right(p)])
    {max(0, -Enum.min(lefts, fn -> 0 end)), max(0, Enum.max(rights, fn -> w end) - w)}
  end

  defp label_x(%Port{label: nil}), do: []
  defp label_x(%Port{label: l}), do: [l.x]
  defp label_right(%Port{label: nil}), do: []
  defp label_right(%Port{label: l}), do: [l.x + l.width]
  defp card_x(%Port{card: nil}), do: []
  defp card_x(%Port{card: %{x: x}}), do: [x]
  defp card_right(%Port{card: nil}), do: []
  defp card_right(%Port{card: %{x: x, w: w}}), do: [x + w]

  # How far down the cards of a box's ports reach, in the box's units.
  defp card_bottom(%Box{ports: ports}) do
    ports
    |> Enum.flat_map(&if(&1.card, do: [&1.card.y + &1.card.h], else: []))
    |> Enum.max(fn -> 0 end)
  end

  # Only a root «component» has ports (see `component_box/1`).
  defp root_box(%Node{kind: :component, children: [_ | _]} = node), do: component_box(node)
  defp root_box(%Node{} = node), do: box(node)

  # Whether a node holds so much that laying it out takes longer than to hand it over.
  defp large?(node), do: room(node.children, @large) < 0

  defp room(_nodes, room) when room < 0, do: room
  defp room([], room), do: room
  defp room([node | rest], room), do: room(rest, room(node.children, room - 1))

  defp place(boxes, positions) do
    Enum.map(boxes, fn b ->
      {x, y} = positions[b.id]
      %{b | x: x, y: y}
    end)
  end

  ## Boxes

  # A bean (a node that represents code) shows its state, then a box for
  # each of its behaviours: its entries and its public operations.
  defp box(%Node{children: [], representer: true} = node) do
    header = header(node)
    state = Enum.map(node.attributes, &attribute/1)
    items = behaviour_items(node)
    beh_w = @behaviour_columns * @char_width + 2 * @pad

    # More than @inline_behaviours lie in a titled frame, with room
    # around them.
    inline_w =
      cond do
        items == [] -> 0
        length(items) <= @inline_behaviours -> beh_w
        true -> beh_w + 2 * @gap + 2 * @pad
      end

    columns =
      (header ++ state) |> Enum.map(&Text.columns(Text.clean(&1.text))) |> Enum.max(fn -> 0 end)

    w = max(clamp(columns) * @char_width, inline_w) + 2 * @pad
    {header_lines, y} = lines(header, @pad, w, :center)

    {state_lines, separators, state_band, y} =
      case state do
        [] ->
          {[], [], nil, y + @pad}

        _ ->
          top = y + @pad
          {ls, bottom} = lines(state, top + div(@pad, 2), w, :left)
          bottom = bottom + div(@pad, 2)
          {ls, [top], %{y: top, h: bottom - top}, bottom}
      end

    {behaviours, separators, y} =
      case items do
        [] ->
          {nil, separators, y}

        _ ->
          b = behaviours(items, %{x: @pad, y: y + @pad, w: w - 2 * @pad, item_w: beh_w})
          {b, separators ++ [y], y + @pad + b.h + @pad}
      end

    %Box{
      id: node.id,
      element: node.element,
      kind: node.kind,
      layers: node.layers,
      w: w,
      h: y,
      lines: header_lines ++ state_lines,
      separators: separators,
      state: state_band,
      behaviours: behaviours
    }
    |> with_regions(node)
  end

  defp box(%Node{children: []} = node) do
    header = header(node)
    compartments = compartments(node)

    columns =
      (header ++ Enum.concat(compartments))
      |> Enum.map(&Text.columns(Text.clean(&1.text)))
      |> Enum.max(fn -> 0 end)

    w = clamp(columns, node.wide) * @char_width + 2 * @pad

    {header_lines, y} = lines(header, @pad, w, :center)

    {compartment_lines, separators, y} =
      Enum.reduce(compartments, {[], [], y + @pad}, fn members, {acc, seps, y} ->
        {ls, bottom} = lines(members, y + div(@pad, 2), w, :left)
        bottom = if members == [], do: y + @pad, else: bottom + div(@pad, 2)
        {acc ++ ls, seps ++ [y], bottom}
      end)

    %Box{
      id: node.id,
      element: node.element,
      kind: node.kind,
      layers: node.layers,
      w: w,
      h: y,
      lines: header_lines ++ compartment_lines,
      separators: separators
    }
  end

  defp box(%Node{} = node), do: box_of_diagram(node, node.packed, @scale)

  # A box with children: its header above its inner diagram, drawn `scale`
  # times smaller.
  defp box_of_diagram(%Node{} = node, packed, scale) do
    d = inner_diagram(node.children, node.edges, packed)
    inner_w = ceil_div(d.w, scale)
    inner_h = ceil_div(d.h, scale)
    header = header(node)
    columns = header |> Enum.map(&Text.columns(Text.clean(&1.text))) |> Enum.max()
    w = max(clamp(columns) * @char_width, inner_w) + 2 * @pad
    {header_lines, y} = lines(header, @pad, w, :center)

    %Box{
      id: node.id,
      element: node.element,
      kind: node.kind,
      layers: node.layers,
      w: w,
      h: y + @pad + inner_h + @pad,
      lines: header_lines,
      inner: %{
        x: div(w - inner_w, 2),
        y: y + @pad,
        w: d.w,
        h: d.h,
        scale: scale
      },
      children: d.children,
      paths: d.paths,
      relations: d.relations
    }
  end

  # The box of an interface beside its port (its card). An interface with
  # children, such as the tables of a database, is a class diagram of
  # them, packed and at full size, so that it reads as soon as the card
  # does; any other is its box.
  defp card_box(%Node{children: [_ | _]} = node), do: box_of_diagram(node, true, 1)
  defp card_box(%Node{} = node), do: box(node)

  # The diagram of laid-out children and the edges between them, in its
  # own units, with a margin all around. A packed diagram (see
  # `SdmapUml.Node`) has smaller gaps and margin: no edge runs between its
  # boxes.
  defp inner_diagram(nodes, edges, packed) do
    children = Arranged.each(nodes, &box/1, &large?/1)

    children =
      if packed,
        do: Enum.zip_with(children, nodes, &without_empty_compartment/2),
        else: children

    {margin, gap} = spacing(children, packed)
    lines = Enum.map(edges, &path/1)

    index = children |> Enum.with_index() |> Map.new(fn {c, i} -> {c.id, i} end)

    arranged =
      Arranged.once(%{
        boxes: Enum.map(children, &{&1.w, &1.h}),
        edges: Enum.map(edges, &{index[&1.from], index[&1.to]}),
        labels: Enum.map(lines, &(&1.label && &1.label.width)),
        gaps: {gap, @layer_gap},
        # Only a diagram of packages becomes a grid: class diagrams keep
        # their relationships drawn.
        opts: [grid: Enum.all?(nodes, &(&1.kind == :package)), pack: packed]
      })

    children = Enum.zip_with(children, arranged.places, fn b, {x, y} -> %{b | x: x, y: y} end)

    {paths, relations} =
      if arranged.grid,
        do: {[], Enum.map(edges, &relation/1)},
        else:
          {Enum.zip_with([edges, lines, arranged.lines], fn [e, p, {points, label}] ->
             with_event_card(e, %{p | points: points, label: at(p.label, label)})
           end), []}

    # Labels may reach past the boxes: widen the diagram to hold them.
    labels = for %Path{label: %Line{} = l} <- paths, do: l
    left = labels |> Enum.map(& &1.x) |> Enum.min(fn -> 0 end) |> min(0)
    right = labels |> Enum.map(&(&1.x + &1.width)) |> Enum.max(fn -> 0 end) |> max(arranged.width)
    # A margin all around keeps boxes, edges and labels off the border.
    dx = margin - left
    diagram_w = right - left + 2 * margin
    diagram_h = arranged.height + 2 * margin

    children = Enum.map(children, &%{&1 | x: &1.x + dx, y: &1.y + margin})

    paths = Enum.map(paths, &shift_path(&1, dx, margin))
    %{w: diagram_w, h: diagram_h, children: children, paths: paths, relations: relations}
  end

  # The margin of a diagram of `children` and the gap between them.
  defp spacing(_children, true), do: {@packed_margin, @packed_gap}

  defp spacing(children, false) do
    # Beans with contracts beside them may get ports of their own (see
    # `with_feeds/2`): two of them face each other in a gap, and the
    # margin holds one beside the border.
    if Enum.any?(children, &(&1.regions != nil)),
      do: {@margin + @inner_port_room, max(@gap, 2 * @inner_port_room)},
      else: {@margin, @gap}
  end

  defp at(nil, _place), do: nil
  defp at(%Line{} = label, {x, y}), do: %{label | x: x, y: y}

  ## Regions

  # Beside a bean with behaviours that use contracts: on the left a region
  # of what starts them ("Triggers"), on the right one of everything else
  # they use or bring about ("Uses & effects"; see `SdmapUml.Layout.Box`,
  # `t:regions/0`, and `SdmapUml.Layout.Groups`). Each contract once per
  # region, in the order of the mean height of the behaviours that use it,
  # then by name and id, so that lines cross little; the response of an
  # operation right below its request (see `SdmapUml.Use`). The
  # bean's own content moves right by the left region's width; the box
  # grows to hold both regions.
  defp with_regions(%Box{behaviours: %{items: items} = bs} = box, %Node{}) do
    left = region_items(items, bs, :in)
    right = region_items(items, bs, :out)

    if left == [] and right == [] do
      box
    else
      # Room for the lines from the bean's ports only on a side with
      # contracts.
      {room_l, room_r} =
        {if(left == [], do: 0, else: @feed_room), if(right == [], do: 0, else: @feed_room)}

      dx = room_l + @region_w + @region_gap
      box = shift(box, dx)
      top = box.behaviours.inner.y
      {left_r, left_h} = region(left, room_l, top, "Triggers")
      right_r = groups(right, box)
      {right_w, right_h} = if right_r, do: {right_r.w, right_r.h}, else: {@region_w, 0}
      right_x = if right_r, do: right_r.x, else: box.w + @region_gap
      frame = %{x: dx, w: box.w - dx}

      %{
        box
        | w: right_x + right_w + room_r,
          h: Enum.max([box.h, top + left_h + @pad, top + right_h + @pad]),
          frame: frame,
          regions: %{left: left_r, right: right_r},
          behaviours: %{
            box.behaviours
            | items: Enum.map(box.behaviours.items, &Map.put(&1, :ports, ports(&1, left_r)))
          }
      }
    end
  end

  defp with_regions(%Box{} = box, %Node{}), do: box

  # The contracts of one side, with the behaviours that use them, sorted:
  # the messages of an operation together, its request first, at the
  # place of the request.
  defp region_items(items, bs, side) do
    for {item, i} <- Enum.with_index(items),
        u <- item.uses,
        u.side == side do
      {u, i, bs.inner.y + div(2 * item.y + item.h, 2 * bs.inner.scale)}
    end
    |> Enum.group_by(fn {u, _, _} -> {u.element, u.back} end)
    |> Enum.map(fn {_key, [{u, _, _} | _] = list} ->
      ys = Enum.map(list, &elem(&1, 2))

      %{
        use: %{
          u
          | deep: Enum.all?(list, fn {v, _, _} -> v.deep end),
            happens:
              list |> Enum.map(fn {v, _, _} -> v.happens end) |> SdmapReach.Effects.surest(),
            ahead: Enum.all?(list, fn {v, _, _} -> v.ahead end),
            start: Enum.any?(list, fn {v, _, _} -> v.start end)
        },
        users: list |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
        at: div(Enum.sum(ys), length(ys))
      }
    end)
    |> Enum.sort_by(&{&1.at, &1.use.operation || "", &1.use.back, &1.use.name, &1.use.element})
    |> keep_pairs()
  end

  # Moves the response of each operation right below its request, where
  # the region has both.
  defp keep_pairs(contracts) do
    requests =
      for %{use: %{operation: op, back: false}} <- contracts,
          op != nil,
          into: MapSet.new(),
          do: op

    {responses, rest} =
      Enum.split_with(contracts, &(&1.use.back and MapSet.member?(requests, &1.use.operation)))

    Enum.flat_map(rest, fn c ->
      [
        c
        | for(
            r <- responses,
            not c.use.back and c.use.operation != nil and r.use.operation == c.use.operation,
            do: r
          )
      ]
    end)
  end

  # The contracts right of the bean (see `SdmapUml.Layout.Groups`).
  defp groups([], _box), do: nil

  defp groups(contracts, box) do
    %{inner: inner, items: items} = box.behaviours

    Groups.place(for(c <- contracts, do: Map.put(c, :slot, slot(c.use))), %{
      x: box.w,
      top: inner.y,
      room: box.h - @pad - inner.y,
      names: Enum.map(items, &short_name/1),
      ports: for(i <- items, do: inner.y + div(2 * i.y + i.h, 2 * inner.scale)),
      many: @inline_behaviours,
      contract_w: @region_w - 2 * @pad,
      pad: @pad,
      line_height: @line_height
    })
  end

  # A behaviour's name without its parameters.
  defp short_name(item) do
    [item.line | item.continued]
    |> Enum.map_join(& &1.text)
    |> String.split("(", parts: 2)
    |> hd()
  end

  # A region of `contracts` at `x` with its title, not above `top`: each
  # contract in a slot of its own height (@region_slot units, and a body
  # for the structure of a message), as near the middle of the behaviours
  # that use it as the slots above leave room for, so that its lines run
  # as flat as they can. Returns the region and how far below `top` it
  # ends.
  defp region([], _x, _top, _title), do: {nil, 0}

  defp region(contracts, x, top, title) do
    first = top + @line_height + @pad

    {ys, _} =
      Enum.map_reduce(contracts, first, fn c, free ->
        y = max(free, c.at - div(slot(c.use), 2))
        {y, y + slot(c.use)}
      end)

    items =
      contracts
      |> Enum.zip(ys)
      |> Enum.map(fn {c, y} ->
        Map.merge(Map.from_struct(c.use), %{
          users: c.users,
          x: x + @pad,
          y: y,
          w: @region_w - 2 * @pad,
          h: slot(c.use) - @pad
        })
      end)

    y0 = hd(ys) - @line_height - @pad
    last = List.last(contracts)
    bottom = List.last(ys) + slot(last.use) + @pad

    {%{x: x, y: y0, w: @region_w, h: bottom - y0, title: title, items: items}, bottom - top}
  end

  # The height of a contract's slot in a region: a message, or an event
  # whose class the map knows, has a body for its structure below its
  # name, @structure_rows lines high.
  defp slot(%{structure: s}) when is_binary(s),
    do: @region_slot + @structure_rows * @line_height + @pad

  defp slot(_use), do: @region_slot

  # The ports of a behaviour: where the line of each contract that starts
  # it meets it, on its left side, spread around its middle in the order of
  # the contracts' places, in the behaviour's units. More contracts than
  # `@bus_min`, or than fit the behaviour's height, share one port in its
  # middle (`bus: true`): their lines meet on a bus beside it, which leads
  # into that port. The lines to what it uses start in the middle of its
  # right side (see `SdmapUml.Layout.Groups`).
  defp ports(_item, nil), do: []

  defp ports(item, left) do
    keys = for u <- item.uses, u.side == :in, into: MapSet.new(), do: {u.element, u.back}

    place_ports(
      item,
      for({c, i} <- Enum.with_index(left.items), {c.element, c.back} in keys, do: {c, i})
    )
  end

  defp place_ports(item, list) do
    m = length(list)
    bus = m > 1 and m > min(@bus_min, max(1, div(item.h, @port_gap_b)))

    for {{c, index}, j} <- Enum.with_index(list) do
      offset = if bus, do: 0, else: div((2 * j - (m - 1)) * @port_gap_b, 2)
      %{element: c.element, index: index, y: item.y + div(item.h, 2) + offset, bus: bus}
    end
  end

  # Moves a box's own content right by `dx`.
  defp shift(%Box{} = box, dx) do
    move = fn l -> %{l | x: l.x + dx} end
    bs = box.behaviours

    bs = %{
      bs
      | inner: %{bs.inner | x: bs.inner.x + dx},
        frame: bs.frame && %{bs.frame | x: bs.frame.x + dx}
    }

    %{
      box
      | w: box.w + dx,
        lines: Enum.map(box.lines, move),
        behaviours: bs
    }
  end

  ## Behaviours

  # The behaviours of a bean (see `SdmapUml.Node`), grouped by the contracts
  # they use, then by name.
  defp behaviour_items(%Node{} = node) do
    node.behaviours
    |> Enum.map(
      &%{
        text: behaviour_name(&1),
        element: &1.element,
        kind: :operation,
        uses: Enum.sort_by(&1.uses, fn u -> {u.side, u.name, u.element} end)
      }
    )
    |> Enum.sort_by(&{&1.uses == [], contract_key(&1.uses), &1.text, &1.element})
  end

  # Behaviours that use the same contracts lie next to each other, so that
  # the lines from the regions beside the bean stay short and cross less;
  # those that use none come last.
  defp contract_key(uses),
    do: uses |> Enum.map(&{&1.name, &1.element}) |> Enum.uniq() |> Enum.sort()

  defp behaviour_name(%Member{} = m),
    do: m.name <> "(" <> Enum.join(m.parameters || [], ", ") <> ")" <> type(m)

  # The behaviour boxes of a bean in the area `at` (its left, top and width
  # in the bean's units, and the width of one behaviour box). Up to
  # @inline_behaviours lie in the bean itself, one below the other,
  # centred. More lie in one box, titled with their count, also one below
  # the other and as large: the bean grows as high as they need.
  defp behaviours(items, at) do
    # All behaviour boxes of a bean are as high as the one with the most
    # lines of name, so that they line up.
    name_lines =
      items
      |> Enum.map(fn item ->
        {texts, _} =
          Text.wrap(item.text, div(at.item_w - 2 * @pad, @char_width), limit: @max_lines)

        length(texts)
      end)
      |> Enum.max(fn -> 1 end)

    item_h =
      @pad + name_lines * @line_height + div(@pad, 2) + @flow_lines * @line_height + @pad

    n = length(items)

    if n <= @inline_behaviours do
      cols = 1
      inline_w = cols * at.item_w + (cols - 1) * @pad
      x0 = at.x + div(at.w - inline_w, 2)
      rows = n

      %{
        frame: nil,
        inner: %{x: x0, y: at.y, scale: 1},
        items: grid_items(items, cols, at.item_w, item_h, 0),
        h: rows * item_h + (rows - 1) * @pad
      }
    else
      # One column, so that the lines from the regions beside the bean run
      # straight to each behaviour (see `with_regions/2`); the bean is wide
      # enough for it at full size.
      cols = 1
      rows = div(n + cols - 1, cols)
      grid_w = cols * at.item_w + (cols + 1) * @gap
      grid_h = rows * item_h + (rows + 1) * @gap
      avail_w = at.w - 2 * @pad
      scale = max(1, ceil_div(grid_w, avail_w))
      {[title], top} = lines([behaviours_title(items)], @pad, at.w, :center)
      inner_y = top + div(@pad, 2)
      h = inner_y + ceil_div(grid_h, scale) + @pad

      %{
        frame: %{x: at.x, y: at.y, w: at.w, h: h, title: title},
        inner: %{
          x: at.x + div(at.w - ceil_div(grid_w, scale), 2),
          y: at.y + inner_y,
          scale: scale
        },
        items: grid_items(items, cols, at.item_w, item_h, @gap),
        h: h
      }
    end
  end

  defp behaviours_title(items),
    do: %{text: "Behaviour (#{length(items)})", style: :behaviours, element: nil}

  # Places behaviour boxes in rows of `cols`, `gap` apart and from the
  # border (the inline ones `@pad` apart).
  defp grid_items(items, cols, w, h, gap) do
    space = if gap == 0, do: @pad, else: gap

    items
    |> Enum.with_index()
    |> Enum.map(fn {item, i} ->
      x = gap + rem(i, cols) * (w + space)
      y = gap + div(i, cols) * (h + space)

      {[line | continued], _} =
        lines([%{text: item.text, style: :behaviour, element: item.element}], @pad, w, :center)

      %{
        element: item.element,
        kind: item.kind,
        uses: item.uses,
        x: x,
        y: y,
        w: w,
        h: h,
        line: line,
        continued: continued
      }
    end)
  end

  ## Components

  # A root «component»: its parts (the children that are no interface) in
  # rows (see `SdmapUml.Node`, `SdmapUml.Layout.Rows`), its interfaces as ports
  # on its border, each joined by a delegation to the part that realizes
  # or uses it. An interface used by parts in several rows has a port at
  # each of them; the one of the part that uses it most is its main port,
  # and the others are `secondary` (viewers show them from nearer). Each
  # part a delegation reaches has a port of its own there, where the
  # delegation ends. Beside the main port lies the interface's own box (its
  # card), drawn at the scale of the inner diagram. Edges between parts
  # are drawn, those of the support row too; edges between interfaces are
  # relations.
  defp component_box(%Node{} = node) do
    {interfaces, parts} = Enum.split_with(node.children, &(&1.port != nil))
    rows = component_rows(parts, interfaces, node.edges)
    part_ids = MapSet.new(parts, & &1.id)
    sides = Map.new(interfaces, &{&1.id, if(&1.port == :provided, do: :left, else: :right)})

    {drawn, uses, relations} = classify_edges(node.edges, part_ids, sides)

    roles = line_roles(drawn)

    # All lines between two parts run in one corridor, which
    # the rows route as one line (its carrier): side by side in it, and
    # fanned out along the parts' borders where they end.
    carriers = roles |> Enum.map(fn {e, _, _} -> pair_of(e) end) |> Enum.uniq()

    carrier_dir =
      Map.new(Enum.reverse(roles), fn {e, _, _} -> {pair_of(e), {e.from, e.to}} end)

    rows_users = users(uses, parts)

    shares = shares(interfaces, parts, rows_users)

    # The main port is the one of the row that uses most entries, if the
    # interface knows who uses them.
    users =
      Map.new(rows_users, fn {i, list} ->
        {i, Enum.sort_by(list, &(-elem(Map.get(shares, {i, &1}, {0, 0}), 0)))}
      end)

    part_boxes = parts |> Arranged.each(&box/1, &large?/1) |> Map.new(&{&1.id, &1})

    delegations =
      for i <- interfaces,
          {part, n} <- Enum.with_index(Map.get(users, i.id, [])),
          do: {i, part, n > 0}

    # The contracts beside the beans of each part that a delegation reaches
    # and that the interface lists, and room beside the part's inner
    # diagram for a trunk of lines to them per interface.
    entries = Map.new(interfaces, &{&1.id, MapSet.new(Node.entry_elements(&1))})
    fed = fed_contracts(delegations, part_boxes, entries)
    # An event line between parts leads on to the beans that
    # emit or consume the event, as a delegation leads to its beans.
    fed = Map.merge(fed, line_fed(roles, part_boxes))

    ctx = %{
      rows: rows,
      roles: roles,
      carriers: {carriers, carrier_dir},
      delegations: delegations,
      users: users,
      sides: sides
    }

    # A line between parts may end on the side of a part away from the
    # trunk of its lines to the beans (an event emitted to a part on its
    # left); the part then has lanes on that side too, so that those
    # lines cross over within it. Where the lines end is known once the
    # parts are arranged: arranged once more with that room.
    first = arrange_parts(room_for_feeds(part_boxes, fed, %{}), ctx)

    {_rows, part_boxes, k, arranged, edge_paths} =
      case away_lanes(roles, first, fed) do
        none when none == %{} -> first
        away -> arrange_parts(room_for_feeds(part_boxes, fed, away), ctx)
      end

    header = header(node)
    columns = header |> Enum.map(&Text.columns(Text.clean(&1.text))) |> Enum.max()
    inner_w = ceil_div(arranged.width, @scale)
    w = max(clamp(columns) * @char_width, inner_w) + 2 * @pad
    {header_lines, y} = lines(header, @pad, w, :center)

    inner = %{
      x: div(w - inner_w, 2),
      y: y + @pad,
      w: arranged.width,
      h: arranged.height,
      scale: @scale
    }

    # Each delegation meets the border at a height the component's units
    # can hold, so that it runs straight on to its port.
    arranged = %{arranged | delegations: Enum.map(arranged.delegations, &snap/1)}
    {inner_ports, arranged_delegations} = inner_ports(delegations, arranged)

    line_ports = line_ports(roles, edge_paths, arranged.positions)

    children =
      for p <- parts do
        {x, y} = arranged.positions[p.id]
        ports = Map.get(inner_ports, p.id, [])
        b = widen_box(part_boxes[p.id], arranged.widths[p.id] - part_boxes[p.id].w)
        b = %{b | x: x, y: y, h: arranged.heights[p.id], ports: ports}
        # The ports at the ends of event lines lead the lines on to the
        # beans; the page draws them with the lines.
        fed_b = with_feeds(%{b | ports: ports ++ Map.get(line_ports, p.id, [])}, fed)
        %{fed_b | ports: ports}
      end

    {ports, delegation_paths} =
      delegations
      |> Enum.zip(arranged_delegations)
      |> component_ports(interfaces, {users, shares}, sides, %{
        inner: inner,
        w: w,
        top: y + @pad,
        k: k
      })

    # A label keeps the place its line gave it, unless it covers something there.
    paths = edge_paths ++ delegation_paths

    paths =
      place_labels(
        paths,
        children,
        for(p <- paths, do: {div(length(p.points) - 1, 2), p.label && {p.label.x, p.label.y}}),
        {@margin, arranged.width - @margin}
      )

    {ports, cards} = with_cards(ports, interfaces, inner)

    bottom = ports |> Enum.map(&(&1.cy + &1.r + @pad)) |> Enum.max(fn -> 0 end)

    %Box{
      id: node.id,
      element: node.element,
      kind: node.kind,
      layers: node.layers,
      w: w,
      h: max(y + @pad + ceil_div(arranged.height, @scale) + @pad, bottom),
      lines: header_lines,
      inner: inner,
      children: children ++ cards,
      paths: paths,
      relations: Enum.map(relations, &relation/1),
      ports: ports
    }
  end

  # The parts of a component in their rows and how they lie: the rows
  # wrapped, the parts widened and made taller for their lines, the
  # spacing factor, the arrangement and the lines between the parts.
  defp arrange_parts(part_boxes, ctx) do
    %{rows: rows, roles: roles, delegations: delegations, users: users, sides: sides} = ctx
    {carriers, carrier_dir} = ctx.carriers

    # The support row breaks where it would be wider than the widest other
    # row, or than half its own width if that is more.
    widths = Enum.map(rows, &{hd(&1).row, row_width(&1, part_boxes)})

    support_w =
      widths
      |> Enum.map(fn
        {nil, w} -> div(w, 2)
        {_, w} -> w
      end)
      |> Enum.max(fn -> 0 end)

    part_boxes = wide_for_bottoms(part_boxes, rows, level_lines(roles), delegations, sides)
    rows = Enum.flat_map(rows, &wrap(&1, part_boxes, support_w))
    part_boxes = tall_for_sides(part_boxes, rows, roles)

    k = spacing_factor(part_boxes)
    fans = carrier_fans(roles)

    arranged =
      Rows.arrange(
        Enum.map(rows, fn row ->
          Enum.map(row, &{&1.id, part_boxes[&1.id].w, part_boxes[&1.id].h})
        end),
        Enum.map(carriers, fn pair ->
          {from, to} = carrier_dir[pair]
          {from, to, Map.get(fans, pair, 0)}
        end),
        Enum.map(delegations, fn {i, part, _} ->
          note = if length(users[i.id]) > 1, do: @line_height, else: 0
          {part, sides[i.id], (@port_min_spacing + note) * k * @scale}
        end),
        margin: @margin * k,
        gap: @gap * k,
        row_gap: @layer_gap * k,
        track: @track * k,
        side_spacing: @port_min_spacing * k * @scale,
        port_room: @inner_port_room,
        edge_port_room: @inner_port_room,
        label_width: @label_columns * @char_width,
        label_margin: @margin,
        pair_gaps: pair_gaps(roles, k)
      )

    edge_paths = corridor_paths(roles, ctx.carriers, arranged, k)
    {rows, part_boxes, k, arranged, edge_paths}
  end

  # The number of lines between parts, by part, that end on its left and
  # on its right border away from the trunk of their lines to the beans:
  # `%{part => {left, right}}`, only parts with such lines.
  defp away_lanes(roles, {_, _, _, arranged, edge_paths}, fed) do
    for {part, ports} <- line_ports(roles, edge_paths, arranged.positions),
        %Port{} = p <- ports,
        Map.get(fed, {part, p.node}, []) != [],
        side = away_side(p),
        side != nil,
        reduce: %{} do
      acc ->
        i = if side == :left, do: 0, else: 1
        Map.update(acc, part, put_elem({0, 0}, i, 1), &put_elem(&1, i, elem(&1, i) + 1))
    end
  end

  # The side of a port that lies away from its trunk: a required one (its
  # trunk on the right) on the left border, a provided one on the right.
  defp away_side(%Port{kind: :required, cx: cx, x: x, cy: cy, y: y}) when cx < x and cy == y,
    do: :left

  defp away_side(%Port{kind: :provided, cx: cx, x: x, cy: cy, y: y}) when cx > x and cy == y,
    do: :right

  defp away_side(_), do: nil

  # All lines from one part to another are one line from afar (level 0),
  # a line per kind nearer (level 1, such as calls and events), and a line
  # per event nearest (level 2). Each line has the levels it shows on, and
  # whether it stands for one contract.
  defp line_roles(drawn) do
    drawn
    |> Enum.group_by(&Enum.min_max([&1.from, &1.to]))
    |> Enum.sort_by(fn {pair, _} -> pair end)
    |> Enum.flat_map(fn {_, edges} ->
      pair_roles(Enum.sort_by(edges, &{&1.from, &1.to, &1.kind, &1.labels}))
    end)
  end

  defp pair_roles([e]), do: edge_roles(e, 0)

  # Both directions between two parts are one line from afar.
  defp pair_roles([%Edge{from: from, to: to} | _] = edges) do
    bundle = %Edge{from: from, to: to, kind: :bundle, labels: [summary(edges)]}
    [{bundle, {0, 0}, false} | Enum.flat_map(edges, &edge_roles(&1, 1))]
  end

  defp edge_roles(%Edge{kind: :event, labels: [_, _ | _] = labels} = e, first),
    do: [
      {%{e | labels: [summary([e])]}, {first, 1}, false}
      | for(l <- labels, do: {%{e | labels: [l]}, {2, 2}, true})
    ]

  defp edge_roles(%Edge{kind: :event} = e, first), do: [{e, {first, 2}, true}]
  defp edge_roles(e, first), do: [{e, {first, 2}, false}]

  # A part is as wide as the lines that meet it on one zoom level ask for,
  # not as all lines of every level together: their number by level and
  # part.
  defp level_lines(roles) do
    for level <- 0..2, {e, {lo, hi}, _} <- roles, level >= lo and level <= hi, reduce: %{} do
      acc ->
        acc
        |> Map.update({level, e.from}, 1, &(&1 + 1))
        |> Map.update({level, e.to}, 1, &(&1 + 1))
    end
  end

  # Room between neighbours joined by lines for the socket and ball at
  # both ends of each line and the line between them.
  defp pair_gaps(roles, k) do
    for {%Edge{kind: kind} = e, _, _} <- roles,
        kind != :bundle,
        pair <- [{e.from, e.to}, {e.to, e.from}],
        into: %{},
        do: {pair, (2 * (@port_stub + 2 * @port_radius) + 4 * @track) * k}
  end

  # The paths of the lines between parts: each carrier as the rows routed
  # it, straightened where its parts face each other, and its lines side
  # by side in it.
  defp corridor_paths(roles, {carriers, carrier_dir}, arranged, k) do
    fans = carrier_fans(roles)

    # The vertical pieces of the delegations, which a straightened line
    # keeps clear of.
    drops =
      for %{points: points} <- arranged.delegations,
          [{x, y1}, {x, y2}] <- Enum.chunk_every(points, 2, 1, :discard),
          y1 != y2,
          do: {x, min(y1, y2), max(y1, y2)}

    bottoms = for {id, {_, y}} <- arranged.positions, do: y + arranged.heights[id]

    carrier_paths =
      carriers
      |> Enum.zip(arranged.edges)
      |> Map.new(fn {pair, p} ->
        {from, to} = carrier_dir[pair]

        {pair,
         straighten(
           p,
           span(arranged, from),
           span(arranged, to),
           {Map.get(fans, pair, 0), drops, bottoms}
         )}
      end)

    across = for {pair, %{vertical: :across}} <- carrier_paths, into: MapSet.new(), do: pair
    slots = corridor_slots(roles, @track * k, across)

    roles
    |> Enum.with_index()
    |> Enum.map(fn {{e, levels, single}, i} ->
      {inner, ends, split} = slots[i]
      p = carrier_paths[pair_of(e)]
      p = in_corridor(p, inner, ends, carrier_dir[pair_of(e)] != {e.from, e.to})
      path = component_path(e, p, arranged.width)
      # Between neighbours a single event's name does not fit.
      path = if single and p.vertical == :across, do: %{path | label: nil}, else: path
      path = %{path | levels: levels, single: single, split: split}
      if single, do: %{path | card: event_card(e, path)}, else: path
    end)
  end

  # A line between boxes for one event carries the event's class.
  defp with_event_card(%Edge{kind: :event, labels: [_]} = e, %Path{} = p),
    do: %{p | card: event_card(e, p)}

  defp with_event_card(_e, p), do: p

  # The class of the event a line stands for (its data structure), as a
  # box beside the line's longest segment, drawn smaller by `scale` so
  # that it fits between the line and the next one: it reads once one
  # zooms in on the line. Its box has an id of its own, apart from the
  # class's box in the code.
  defp event_card(%Edge{labels: [label], types: types} = e, %Path{points: points, split: split}) do
    case types[label] do
      nil ->
        nil

      node ->
        b = box(%{node | id: node.id <> "#event:" <> e.from <> ">" <> e.to})

        room =
          (max(elem(split || {@port_min_spacing, @port_min_spacing}, 1), @track) * 3) |> div(5)

        [{x1, y1}, {x2, y2}] =
          points
          |> Enum.chunk_every(2, 1, :discard)
          |> Enum.max_by(fn [{ax, ay}, {bx, by}] -> abs(bx - ax) + abs(by - ay) end)

        length = abs(x2 - x1) + abs(y2 - y1)
        {across, along} = if y1 == y2, do: {b.h, b.w}, else: {b.w, b.h}
        scale = Enum.max([2, ceil_div(across, room), ceil_div(along * 2, max(length, 1))])
        {w, h} = {ceil_div(b.w, scale), ceil_div(b.h, scale)}
        {mx, my} = {div(x1 + x2, 2), div(y1 + y2, 2)}
        gap = div(@pad, 2)

        # Above a horizontal segment, right of a vertical one.
        {x, y} =
          if y1 == y2, do: {mx - div(w, 2), my - gap - h}, else: {mx + gap, my - div(h, 2)}

        %{box: %{b | x: 0, y: 0}, x: x, y: y, w: w, h: h, scale: scale}
    end
  end

  # An event with no name has no class to show.
  defp event_card(%Edge{}, %Path{}), do: nil

  # For each end of an event line that stands for one event,
  # the contracts of that event in the beans of its part: where the part
  # consumes it, the triggers (left regions); where it emits it, the
  # effects (right regions). Keyed like `fed_contracts/3`.
  defp line_fed(roles, part_boxes) do
    ends =
      for {%Edge{kind: :event, labels: [label]} = e, {_, 2}, true} <- roles,
          one <- [
            {e.to, :left, label, line_node(e, :in)},
            {e.from, :right, label, line_node(e, :out)}
          ],
          do: one

    items =
      for part <- ends |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
          %Box{regions: %{} = regions} = bean <- part_boxes[part].children,
          side <- [:left, :right],
          region = regions[side],
          region != nil,
          item <- region.items,
          not item.deep,
          do: {{part, side, item.name}, {bean.id, item}}

    items = Enum.group_by(items, &elem(&1, 0), &elem(&1, 1))

    Map.new(ends, fn {part, side, label, node} ->
      {{part, node}, items[{part, side, label}] || []}
    end)
  end

  defp line_node(%Edge{from: f, to: t, labels: [l]}, which), do: "line:#{f}>#{t}:#{l}:#{which}"

  # The ports at both ends of those event lines, by part, in
  # the units of each part's box: required where the line starts,
  # provided where it ends.
  defp line_ports(roles, edge_paths, positions) do
    roles
    |> Enum.zip(edge_paths)
    |> Enum.flat_map(fn
      {{%Edge{kind: :event, labels: [_]} = e, {_, 2}, true}, %{points: [first, second | _] = pts}} ->
        [last, before | _] = Enum.reverse(pts)

        [
          line_port(e.from, line_node(e, :out), :required, first, second, positions),
          line_port(e.to, line_node(e, :in), :provided, last, before, positions)
        ]

      _ ->
        []
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp line_port(part, node, kind, {ax, ay}, {nx, ny}, positions) do
    {bx, by} = positions[part]
    reach = @port_stub + @port_radius
    cx = ax + sign(nx - ax) * reach
    cy = ay + sign(ny - ay) * reach

    {part,
     %Port{
       node: node,
       kind: kind,
       x: ax - bx,
       y: ay - by,
       cx: cx - bx,
       cy: cy - by,
       r: @port_radius,
       label: nil,
       inner: true,
       line: true
     }}
  end

  # The left and right x of a part in its component's diagram.
  defp span(arranged, id) do
    {x, _} = arranged.positions[id]
    {x, x + arranged.widths[id]}
  end

  # A line that steps aside between two parts above each other runs
  # straight down instead where the parts overlap far enough for it. It
  # keeps its fanned-out lines (`fan` to either side) on both parts'
  # borders and a track clear of the delegations (`drops`) beside it.
  defp straighten(
         %{points: [{x0, y0}, {x0, _}, {_, _}, {_, y3}]} = p,
         {a0, a1},
         {b0, b1},
         {fan, drops, bottoms}
       ) do
    room = @port_min_spacing + fan
    {top, bottom} = {min(y0, y3), max(y0, y3)}

    clear? = fn x ->
      Enum.all?(drops, fn {dx, d1, d2} ->
        abs(dx - x) >= @track + fan or d2 <= top or d1 >= bottom
      end)
    end

    case straight_x(x0, {max(a0, b0) + room, min(a1, b1) - room}, clear?) do
      nil ->
        p

      x ->
        label_at = {x, label_y(p.label_at, bottoms, bottom)}
        %{p | points: [{x, y0}, {x, y3}], label_at: label_at, vertical: true}
    end
  end

  # A line the rows routed straight keeps them there too.
  defp straighten(%{points: [{x0, y0}, {x0, y3}]} = p, a, b, fan) do
    ym = div(y0 + y3, 2)

    case straighten(%{p | points: [{x0, y0}, {x0, ym}, {x0, ym}, {x0, y3}]}, a, b, fan) do
      %{points: [_, _]} = straight -> straight
      _ -> p
    end
  end

  defp straighten(p, _, _, _), do: p

  # The x nearest to `x0` between `lo` and `hi`, a pad at a time, where a
  # straight line is `clear?`; nil if there is none.
  defp straight_x(_x0, {lo, hi}, _clear?) when lo > hi, do: nil

  defp straight_x(x0, {lo, hi}, clear?) do
    start = x0 |> max(lo) |> min(hi)
    steps = for k <- 1..div(hi - lo, @pad + 1)//1, d <- [k, -k], do: start + d * @pad
    Enum.find([start | steps], &(&1 >= lo and &1 <= hi and clear?.(&1)))
  end

  # The label of a straight line stays in the gap below all boxes of the
  # upper row, not beside a taller one: at the height the rows gave it if
  # it lies there.
  defp label_y({_, y}, bottoms, bottom) do
    gap_top = bottoms |> Enum.filter(&(&1 < bottom)) |> Enum.max()
    if y > gap_top and y < bottom, do: y, else: div(gap_top + bottom, 2)
  end

  # The two parts a line joins, in a fixed order.
  defp pair_of(%Edge{from: a, to: b}), do: if(a <= b, do: {a, b}, else: {b, a})

  # Where each line lies in its corridor, by its index in `roles`: its
  # offset from the carrier in the corridor and at its ends (in port
  # spacings), and how far apart the lines of its pair lie on the middle
  # and the nearest zoom level (`split`), so that the page splits a
  # corridor only once they lie far enough apart on the screen.
  defp corridor_slots(roles, track, across) do
    width = div(track * 3, 5)
    indexed = Enum.with_index(roles)

    indexed
    |> Enum.group_by(fn {{e, _, _}, _} -> pair_of(e) end)
    |> Enum.sort()
    |> Enum.flat_map(fn {pair, members} ->
      pair_slots(members, width, MapSet.member?(across, pair))
    end)
    |> Map.new()
  end

  # How far the lines of each carrier fan out to either side of it where
  # they meet a part: the largest offset of their ends.
  defp carrier_fans(roles) do
    roles
    |> corridor_slots(0, MapSet.new())
    |> Enum.group_by(fn {i, _} -> pair_of(elem(Enum.at(roles, i), 0)) end, fn {_, {_, ends, _}} ->
      abs(ends)
    end)
    |> Map.new(fn {pair, ends} -> {pair, Enum.max(ends)} end)
  end

  defp pair_slots(members, width, across?) do
    on = fn level -> for {{_, {lo, hi}, _}, i} <- members, level >= lo and level <= hi, do: i end
    split = {slot_spacing(on.(1), width, across?), slot_spacing(on.(2), width, across?)}

    split = if match?([_, _ | _], members), do: split

    slots =
      for hi <- members |> Enum.map(fn {{_, {_, hi}, _}, _i} -> hi end) |> Enum.uniq(),
          into: %{},
          do: {hi, slot_offsets(on.(hi), width)}

    for {{_, {_, hi}, _}, i} <- members do
      {inner, ends} = slots[hi][i]
      {i, {inner, ends, split}}
    end
  end

  # The offset of each of the lines `ids` that are shown together from the
  # middle of their corridor, inside and at the ends.
  defp slot_offsets(ids, width) do
    n = length(ids)

    for {i, slot} <- Enum.with_index(ids), into: %{} do
      # Twice the offset from the middle, in whole steps.
      twice = 2 * slot - (n - 1)
      inner = if n > 1, do: div(twice * width, 2 * (n - 1)), else: 0
      {i, {inner, div(twice * @port_min_spacing, 2)}}
    end
  end

  # How far apart the lines of a corridor lie: between neighbours a port
  # apart all the way, else spread over its width.
  defp slot_spacing(_ids, _width, true), do: @port_min_spacing
  defp slot_spacing([_, _ | _] = ids, width, false), do: div(width, length(ids) - 1)
  defp slot_spacing(_ids, width, false), do: width

  # A carrier's path moved sideways by `inner`, and its first and last
  # segment by `ends`, which run into the parts' borders, so they meet
  # the borders side by side; reversed for a line the other way.
  defp in_corridor(p, 0, 0, false), do: p

  defp in_corridor(%{points: points, label_at: label_at} = p, inner, ends, reverse?) do
    segments = Enum.chunk_every(points, 2, 1, :discard)
    m = length(segments)

    shifts =
      segments
      |> Enum.with_index()
      |> Enum.map(fn {[{x1, y1}, {x2, y2}], j} ->
        o = if j == 0 or j == m - 1, do: ends, else: inner
        {-sign(y2 - y1) * o, sign(x2 - x1) * o}
      end)

    moved =
      points
      |> Enum.with_index()
      |> Enum.map(fn {{x, y}, j} ->
        {ax, ay} = if j > 0, do: Enum.at(shifts, j - 1), else: {0, 0}
        {bx, by} = if j < m, do: Enum.at(shifts, j), else: {0, 0}
        # A corner moves with both its segments; an end with its own.
        {x + ax + bx, y + ay + by}
      end)

    {lx, ly} = label_at

    {sx, sy} =
      segments
      |> Enum.zip(shifts)
      |> Enum.find({nil, {0, 0}}, fn {[{x1, y1}, {x2, y2}], _} ->
        lx >= min(x1, x2) and lx <= max(x1, x2) and ly >= min(y1, y2) and ly <= max(y1, y2)
      end)
      |> elem(1)

    moved = if reverse?, do: Enum.reverse(moved), else: moved
    %{p | points: moved, label_at: {lx + sx, ly + sy}}
  end

  defp sign(0), do: 0
  defp sign(n) when n > 0, do: 1
  defp sign(_), do: -1

  defp summary(edges) do
    Enum.map_join(edges, ", ", fn
      %Edge{kind: :event, labels: [l]} -> l
      %Edge{kind: :event, labels: ls} -> "#{length(ls)} events"
      %Edge{labels: []} = e -> Atom.to_string(e.kind)
      %Edge{labels: ls} -> Enum.join(ls, ", ")
    end)
  end

  # How much the spacing of a component diagram grows with its parts, so
  # that gaps, lines and ports stay visible beside parts that hold many
  # beans: the median longer side of its parts over ten gaps, at least 1.
  # The margin, the gaps between parts and rows, the tracks of the lines
  # and the component's ports with their labels grow by it.
  defp spacing_factor(part_boxes) do
    sides = part_boxes |> Map.values() |> Enum.map(&max(&1.w, &1.h)) |> Enum.sort()

    case sides do
      [] -> 1
      _ -> max(1, div(Enum.at(sides, div(length(sides), 2)), 10 * @gap))
    end
  end

  ## Feeds

  # For each part a delegation reaches and its interface: the contracts
  # beside the part's beans that the interface lists, on the side of its
  # kind (provided ones left of a bean, required ones right of it), by the
  # contract's element or, for a message, its operation. A contract that a
  # bean only uses through calls is left out: the part that uses it itself
  # has the line. In the order of the beans and of the contracts.
  defp fed_contracts(delegations, part_boxes, entries) do
    for {i, part, _} <- delegations, into: %{} do
      listed = entries[i.id]
      side = if i.port == :provided, do: :left, else: :right

      targets =
        for %Box{regions: %{} = regions} = bean <- part_boxes[part].children,
            region = regions[side],
            region != nil,
            item <- region.items,
            not item.deep,
            MapSet.member?(listed, item.element) or MapSet.member?(listed, item.operation),
            do: {bean.id, item}

      {{part, i.id}, targets}
    end
  end

  # A part with lines to the contracts of its beans has room beside its
  # inner diagram, on each side with lines, for a trunk per interface on
  # that side, a track apart, a track more and a margin, so that the trunks
  # keep clear of the part's border. A side without lines keeps its own
  # margin. Lines that end on the side away from their trunk
  # (`away`, by part) have a lane each beyond the trunks on that side.
  defp room_for_feeds(part_boxes, fed, away) do
    counts =
      for {{part, _}, [{_, item} | _]} <- fed, reduce: %{} do
        acc ->
          side = if item.side == :in, do: 0, else: 1

          Map.update(
            acc,
            part,
            put_elem({0, 0}, side, 1),
            &put_elem(&1, side, elem(&1, side) + 1)
          )
      end

    Map.new(part_boxes, fn {id, b} ->
      case counts[id] do
        nil ->
          {id, b}

        {left, right} ->
          {away_left, away_right} = Map.get(away, id, {0, 0})
          {id, widen_for_trunks(b, left + away_left, right + away_right)}
      end
    end)
  end

  # A part widened on each side for `left` and `right` trunks.
  defp widen_for_trunks(%Box{} = b, left, right) do
    extra_left = max(0, trunk_room(left) - b.inner.x)
    right_room = b.w - b.inner.x - ceil_div(b.inner.w, @scale)
    extra_right = max(0, trunk_room(right) - right_room)
    widened = widen_box(b, extra_left + extra_right)
    %{widened | inner: %{b.inner | x: b.inner.x + extra_left}}
  end

  defp trunk_room(0), do: 0
  defp trunk_room(n), do: ceil_div((n + 1) * @track + @margin, @scale)

  # A part with its lines from its inner ports to the beans behind them,
  # and those beans with a port of their own for each such interface and
  # their lines from it to the contracts beside them (see
  # `t:SdmapUml.Layout.Box.feed/0`).
  defp with_feeds(%Box{} = b, fed) do
    lines = part_feeds(b, fed)
    by_bean = Enum.group_by(lines, & &1.bean)
    items = fed_items(b, fed)

    children =
      Enum.map(b.children, fn bean ->
        case by_bean[bean.id] do
          nil -> bean
          list -> bean_feeds(bean, list, Map.get(items, bean.id, %{}))
        end
      end)

    %{
      b
      | feeds:
          Enum.map(lines, &Map.take(&1, [:node, :kind, :element, :back, :points, :glyph, :line])),
        children: children
    }
  end

  # The contracts that each interface of the part leads to, by bean and
  # interface, in their order.
  defp fed_items(%Box{ports: ports} = b, fed) do
    for(p <- ports, {bean, item} <- Map.get(fed, {b.id, p.node}, []), do: {bean, p.node, item})
    |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})
    |> Map.new(fn {bean, items} ->
      {bean, Enum.group_by(items, &elem(&1, 0), &elem(&1, 1))}
    end)
  end

  # The lines from the inner ports of a part to its beans, in the units of
  # its inner diagram. The ports on one side have their trunks a track
  # apart beside the inner diagram, the longest trunk nearest to it: the
  # line from the border to a trunk crosses only the trunks further out,
  # and short ones cross it less often. A line ends where the bean's port
  # for the interface meets the bean, at the height of the first contract
  # of the bean that the interface lists. A port on the side away from its
  # trunk has a lane beyond the trunks on its own side (see
  # `away_lanes/3`).
  defp part_feeds(%Box{ports: ports} = b, fed) do
    with_targets =
      for p <- ports, targets = Map.get(fed, {b.id, p.node}, []), targets != [], do: {p, targets}

    {provided, required} = Enum.split_with(with_targets, fn {p, _} -> p.kind == :provided end)
    beans = Map.new(b.children, &{&1.id, &1})
    boxes = Shelves.new(b.children)

    lanes =
      Map.merge(away_x(b, required, length(provided)), away_x(b, provided, length(required)))

    lines =
      for {group, side} <- [{provided, :left}, {required, :right}],
          n = length(group),
          {{p, targets}, k} <-
            group
            |> Enum.sort_by(fn {p, t} -> {-trunk_span(b, p, t, beans), p.y, p.x, p.node} end)
            |> Enum.with_index(),
          {bean_id, item} <- first_per_bean(targets) do
        bean = beans[bean_id]
        y = contract_middle(item) + item.y
        trunk = if side == :left, do: -(k + 1) * @track, else: b.inner.w + (k + 1) * @track
        entry = feed_entry(b, p, {trunk, lanes[p.node]}, {k, n})
        ax = if side == :left, do: bean.x, else: bean.x + bean.w

        %{
          p: p,
          k: k,
          bean: bean,
          y: y,
          side: side,
          trunk: trunk,
          entry: entry,
          boxes: boxes,
          straight: Shelves.clear?(boxes, [{trunk, bean.y + y}, {ax, bean.y + y}])
        }
      end

    # The lines that go around boxes in the way share the gaps above and
    # beside their bean: a lane each, in the order of their trunks.
    around =
      lines
      |> Enum.reject(& &1.straight)
      |> Enum.group_by(&{&1.bean.id, &1.side})
      |> Enum.flat_map(fn {_, list} ->
        m = length(list)

        list
        |> Enum.sort_by(& &1.k)
        |> Enum.with_index(fn l, j -> {{l.p.node, l.bean.id}, {j, m}} end)
      end)
      |> Map.new()

    for l <- lines do
      %{p: p, bean: bean, y: y, side: side} = l
      branch = feed_branch(l, around[{p.node, bean.id}])

      glyph =
        if side == :left,
          do: {bean.x - @port_stub - 2 * @port_radius, bean.y + y},
          else: {bean.x + bean.w + @port_stub + @port_radius, bean.y + y}

      %{
        node: p.node,
        kind: p.kind,
        element: bean.element,
        back: false,
        points: straight(l.entry ++ branch),
        # Viewers show the delegations from line ends only once the beans
        # can be read.
        line: p.line,
        glyph: glyph,
        bean: bean.id,
        y: y,
        layers: p.layers
      }
    end
  end

  # The first contract of each bean, in the order of the beans.
  defp first_per_bean(targets), do: Enum.uniq_by(targets, &elem(&1, 0))

  # A bean with a port for each interface that a part's line leads to it
  # (`lines`, with the height of the port in the bean) and the lines from
  # those ports to its contracts that the interfaces list (`items`), in
  # its own units: from the border along a lane in the room beside its
  # regions, a lane per port on that side, and across to the contract, or
  # above the contracts right of it and down to it.
  defp bean_feeds(%Box{} = bean, lines, items) do
    {left, right} = Enum.split_with(lines, &(&1.kind == :provided))
    # Where the last contract of each row on the right ends.
    ends =
      for c <- (bean.regions.right || %{items: []}).items, reduce: %{} do
        acc -> Map.update(acc, c.y, c.x + c.w, &max(&1, c.x + c.w))
      end

    ports =
      for line <- lines do
        left? = line.kind == :provided
        x = if left?, do: 0, else: bean.w
        cx = if left?, do: -(@port_stub + @port_radius), else: bean.w + @port_stub + @port_radius

        %Port{
          node: line.node,
          kind: line.kind,
          x: x,
          y: line.y,
          cx: cx,
          cy: line.y,
          r: @port_radius,
          label: nil,
          layers: line.layers,
          inner: true,
          bean: true
        }
      end

    feeds =
      for {group, side} <- [{left, :left}, {right, :right}],
          n = length(group),
          {line, k} <- Enum.with_index(group),
          item <- Map.get(items, line.node, []) do
        points =
          if side == :left,
            do: feed_left(line.y, item, {k, n}),
            else: feed_right(line.y, item, {k, n}, {bean.w, ends[item.y]})

        %{
          node: line.node,
          kind: line.kind,
          element: item.element,
          back: item.back,
          points: straight(points),
          glyph: nil
        }
      end

    %{bean | ports: bean.ports ++ ports, feeds: feeds}
  end

  # The points of the line from the `k`-th of `n` ports of a bean, at `y`, to
  # a contract.
  defp feed_left(y, item, {k, n}) do
    lane = div(@feed_room * (k + 1), 2 * (n + 1))
    ay = item.y + contract_middle(item)
    [{0, y}, {lane, y}, {lane, ay}, {item.x, ay}]
  end

  # On the right from the bean's border, at `w`; into the side of the last
  # contract of a row, which ends at `row_end`, from above into any other,
  # between two rows.
  defp feed_right(y, item, {k, n}, {w, row_end}) do
    lane = w - div(@feed_room * (k + 1), 2 * (n + 1))
    right = item.x + item.w

    if right == row_end do
      ay = item.y + contract_middle(item)
      [{w, y}, {lane, y}, {lane, ay}, {right, ay}]
    else
      over = item.y - div(@pad * (k + 1), n + 1)
      down = right - @pad * (k + 1)
      [{w, y}, {lane, y}, {lane, over}, {down, over}, {down, item.y}]
    end
  end

  # How far the lines of a port reach up and down in the inner diagram.
  defp trunk_span(%Box{inner: inner}, %Port{} = p, targets, beans) do
    ys =
      for {bean_id, item} <- first_per_bean(targets),
          do: beans[bean_id].y + item.y + contract_middle(item)

    {low, high} = Enum.min_max([(p.y - inner.y) * inner.scale | ys])
    high - low
  end

  # From where a port meets the part's border to its trunk: straight
  # across from the left or right border; from the bottom border up into
  # the inner diagram's margin below the beans and across to the trunk.
  defp feed_entry(%Box{inner: inner}, %Port{} = p, {trunk, lane}, {k, n}) do
    ex = (p.x - inner.x) * inner.scale
    ey = (p.y - inner.y) * inner.scale

    top = div(@margin * (k + 1), n + 1)

    cond do
      p.cy > p.y ->
        below = inner.h - div(@margin * (k + 1), n + 1)
        [{ex, ey}, {ex, below}, {trunk, below}]

      # A port on the top border (the end of a line between
      # parts) comes down into the margin above the beans.
      p.cy < p.y ->
        [{ex, ey}, {ex, top}, {trunk, top}]

      # One on the side away from its trunk runs up its lane and along
      # that margin too.
      lane != nil ->
        [{ex, ey}, {lane, ey}, {lane, top}, {trunk, top}]

      true ->
        [{ex, ey}, {trunk, ey}]
    end
  end

  # The lanes of the ports of `group` on the side away from their trunks,
  # by port, beyond the `trunks` on that side: the upper a port, the
  # further out its lane, so that the lines do not cross on their way up.
  defp away_x(%Box{inner: inner}, group, trunks) do
    away = for {p, _} <- group, away_side(p) != nil, do: p
    a = length(away)

    away
    |> Enum.sort_by(&{&1.y, &1.node})
    |> Enum.with_index()
    |> Map.new(fn {p, j} ->
      out = (trunks + a - j) * @track
      {p.node, if(away_side(p) == :left, do: -out, else: inner.w + out)}
    end)
  end

  # From the trunk to the side of a bean, at `y` in the bean: straight
  # across where no other box lies in the way; else along the gap above the
  # bean and down the gap beside it, the `j`th of `m` lanes in each, spread
  # over the room the gaps leave: below what lies above and above what the
  # line passes over, and between the ball of the bean's port and the next
  # box beside it. A line with a trunk further out comes down nearer to the
  # bean and runs higher above it, so that the lines do not cross there.
  defp feed_branch(%{straight: true, bean: bean, y: y, side: side, trunk: trunk}, _) do
    ax = if side == :left, do: bean.x, else: bean.x + bean.w
    [{trunk, bean.y + y}, {ax, bean.y + y}]
  end

  defp feed_branch(%{bean: bean, y: y, side: side, trunk: trunk, boxes: boxes}, {j, m}) do
    ay = bean.y + y
    ax = if side == :left, do: bean.x, else: bean.x + bean.w
    {top, bottom} = gap_above(bean, ax, trunk, boxes)
    {near, far} = gap_beside(bean, ax, ay, side, trunk, boxes)
    gy = bottom - div((bottom - top) * (j + 1), m + 1)
    gx = far + div((near - far) * (j + 1), m + 1)
    around = [{trunk, gy}, {gx, gy}, {gx, ay}, {ax, ay}]

    if Shelves.clear?(boxes, around), do: around, else: [{trunk, ay}, {ax, ay}]
  end

  # The room above a bean for lines from `ax` to a trunk: below the boxes
  # above it there (or the margin of the inner diagram, where lines from
  # the top run) and above the bean and the boxes beside it there.
  defp gap_above(bean, ax, trunk, boxes) do
    between = Enum.min_max([ax, trunk])
    top = max(@margin, Shelves.lowest_end(boxes, between, bean.y)) + @pad
    beside = Shelves.highest_start(boxes, between, {bean.y, bean.y + bean.h})
    {top, max(top, min(bean.y, beside) - @clearance)}
  end

  # The room beside a bean on `side` for a line down to `ay`: from beyond
  # the ball of its port (`near`) to before the next box there or the
  # trunk (`far`).
  defp gap_beside(bean, ax, ay, side, trunk, boxes) do
    ball = @port_stub + 2 * @port_radius + @pad
    next = Shelves.next(boxes, side, ax, {bean.y - @pad, ay})

    case side do
      :right -> {ax + ball, max(ax + ball, min(trunk, next || trunk) - @clearance)}
      :left -> {ax - ball, min(ax - ball, max(trunk, next || trunk) + @clearance)}
    end
  end

  # Where a line meets a contract in a region: one with a structure at its
  # name, any other in its middle.
  defp contract_middle(%{structure: s}) when is_binary(s), do: div(3 * @line_height, 4)
  defp contract_middle(item), do: div(item.h, 2)

  # A line without repeated points and without points that lie on the
  # straight segment through their neighbours.
  defp straight(points) do
    points
    |> Enum.dedup()
    |> then(fn
      [first | _] = ps when length(ps) > 2 ->
        middle =
          ps
          |> Enum.chunk_every(3, 1, :discard)
          |> Enum.reject(fn [{x1, y1}, {x2, y2}, {x3, y3}] ->
            (x1 == x2 and x2 == x3) or (y1 == y2 and y2 == y3)
          end)
          |> Enum.map(fn [_, p, _] -> p end)

        [first | middle] ++ [List.last(ps)]

      ps ->
        ps
    end)
  end

  # The parts in their rows, then the support row: in each row those that
  # use more interfaces on the left border before those that use more on
  # the right one, else in their order.
  defp component_rows(parts, interfaces, edges) do
    side = Map.new(interfaces, &{&1.id, if(&1.port == :provided, do: -1, else: 1)})

    score = fn part ->
      edges
      |> Enum.flat_map(fn e ->
        cond do
          e.from == part.id -> [Map.get(side, e.to, 0)]
          e.to == part.id -> [Map.get(side, e.from, 0)]
          true -> []
        end
      end)
      |> Enum.sum()
    end

    order = parts |> Enum.with_index() |> Map.new(fn {p, i} -> {p.id, i} end)

    for row <- @rows ++ [nil] do
      parts
      |> Enum.filter(&(&1.row == row))
      |> Enum.sort_by(&if(row, do: {score.(&1), order[&1.id]}, else: {0, order[&1.id]}))
    end
    |> Enum.reject(&(&1 == []))
  end

  # A part is wide enough for the lines that may meet its bottom (its
  # edges, and its delegations if a part of its row lies between it and
  # the border) to be as far apart as the ports on it need.
  defp wide_for_bottoms(boxes, rows, level_lines, delegations, sides) do
    spacing = 2 * @port_radius + 2 * @pad

    below =
      for row <- rows,
          {n, k} <- Enum.with_index(row),
          {i, part, _} <- delegations,
          part == n.id,
          (sides[i.id] == :left and k > 0) or (sides[i.id] == :right and k < length(row) - 1),
          do: part

    on_level =
      Enum.reduce(level_lines, %{}, fn {{_, id}, n}, acc ->
        Map.update(acc, id, n, &max(&1, n))
      end)

    lines = Map.merge(Enum.frequencies(below), on_level, fn _, a, b -> a + b end)

    Map.new(boxes, fn {id, b} ->
      {id, widen_box(b, max(0, (Map.get(lines, id, 0) + 1) * spacing - b.w))}
    end)
  end

  # Parts of one row that lines join meet them side by side, a port apart
  # (see `corridor_slots/3`): each is as high as the most lines between
  # the two on one zoom level need, with a port's room above and below.
  defp tall_for_sides(boxes, rows, roles) do
    row_of = for {row, i} <- Enum.with_index(rows), n <- row, into: %{}, do: {n.id, i}

    needs =
      for level <- 0..2,
          {e, {lo, hi}, _} <- roles,
          level >= lo and level <= hi,
          row_of[e.from] != nil and row_of[e.from] == row_of[e.to],
          reduce: %{} do
        acc -> Map.update(acc, {level, pair_of(e)}, 1, &(&1 + 1))
      end

    heights =
      Enum.reduce(needs, %{}, fn {{_, {a, b}}, n}, acc ->
        h = (n + 1) * @port_min_spacing

        acc
        |> Map.update(a, h, &max(&1, h))
        |> Map.update(b, h, &max(&1, h))
      end)

    Map.new(boxes, fn {id, b} -> {id, %{b | h: max(b.h, Map.get(heights, id, 0))}} end)
  end

  # A box made wider: its centred header and its inner diagram stay in the
  # middle.
  defp widen_box(%Box{} = b, 0), do: b

  defp widen_box(%Box{} = b, extra) do
    dx = div(extra, 2)
    centred = [:stereotype, :name, :abstract_name]

    %{
      b
      | w: b.w + extra,
        lines: Enum.map(b.lines, &if(&1.style in centred, do: %{&1 | x: &1.x + dx}, else: &1)),
        inner: b.inner && %{b.inner | x: b.inner.x + dx}
    }
  end

  defp row_width(row, boxes),
    do: (row |> Enum.map(&boxes[&1.id].w) |> Enum.sum()) + (length(row) - 1) * @gap

  # The support row breaks into rows no wider than the widest other row.
  defp wrap([%Node{row: nil} | _] = row, boxes, max_w) when max_w > 0 do
    row
    |> Enum.chunk_while(
      {[], 0},
      fn n, {acc, used} ->
        w = boxes[n.id].w
        next = if acc == [], do: w, else: used + @gap + w

        if next > max_w and acc != [],
          do: {:cont, Enum.reverse(acc), {[n], w}},
          else: {:cont, {[n | acc], next}}
      end,
      fn {acc, _} -> {:cont, Enum.reverse(acc), nil} end
    )
  end

  defp wrap(row, _boxes, _max_w), do: [row]

  # Edges between parts are drawn; an edge between a part and an
  # interface is a use of the interface by the part, as many times
  # as it has kinds of links (at least once), unless the part only
  # requests what the component itself provides; every other edge is a
  # relation.
  defp classify_edges(edges, parts, sides) do
    Enum.reduce(Enum.reverse(edges), {[], [], []}, fn e, {drawn, uses, rel} ->
      use = edge_use(e, parts, sides)

      cond do
        MapSet.member?(parts, e.from) and MapSet.member?(parts, e.to) ->
          {[e | drawn], uses, rel}

        use ->
          {drawn, [use | uses], rel}

        true ->
          {drawn, uses, [e | rel]}
      end
    end)
  end

  # `{interface, part, weight}` if the edge is a use of an interface by a
  # part, else nil.
  defp edge_use(e, parts, sides) do
    cond do
      MapSet.member?(parts, e.from) and Map.has_key?(sides, e.to) ->
        use_of(e.from, e.to, e, sides)

      MapSet.member?(parts, e.to) and Map.has_key?(sides, e.from) ->
        use_of(e.to, e.from, e, sides)

      true ->
        nil
    end
  end

  defp use_of(part, interface, e, sides) do
    if sides[interface] == :left and e.labels == ["requests"],
      do: nil,
      else: {interface, part, max(1, length(e.labels))}
  end

  # The parts that use each interface, one per row (the one that uses it
  # most there), the one that uses it most of all first, then in the order
  # of the rows.
  defp users(uses, parts) do
    order =
      parts
      |> Enum.with_index()
      |> Map.new(fn {p, i} -> {p.id, {Enum.find_index(@rows, &(&1 == p.row)), i}} end)

    uses
    |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})
    |> Map.new(fn {i, list} ->
      parts =
        list
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Enum.map(fn {part, ws} -> {part, Enum.sum(ws)} end)
        |> Enum.sort_by(fn {part, weight} -> {-weight, order[part]} end)
        |> Enum.map(&elem(&1, 0))

      {i, parts}
    end)
  end

  # The share of each interface's entries that the parts of each row use,
  # by interface and the part its port in that row delegates to: `{15,
  # 23}`, shown as "15 of 23".
  defp shares(interfaces, parts, users) do
    elements = Map.new(parts, &{&1.id, MapSet.new(elements_below(&1))})

    for i <- interfaces,
        part <- Map.get(users, i.id, []),
        used = row_used(i, [part], elements),
        used > 0,
        into: %{} do
      {{i.id, part}, {used, length(Node.entry_elements(i))}}
    end
  end

  defp row_used(interface, row_parts, elements) do
    Enum.count(interface.users, fn {_entry, by} ->
      Enum.any?(row_parts, fn part -> Enum.any?(by, &MapSet.member?(elements[part], &1)) end)
    end)
  end

  # The elements a node shows: its own, its members' and its
  # behaviours', and those of the nodes inside it.
  defp elements_below(%Node{} = node) do
    members = node.contracts ++ node.attributes ++ node.operations ++ node.behaviours

    [node.element | Enum.map(members, & &1.element)]
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(Enum.flat_map(node.children, &elements_below/1))
  end

  defp snap(%{y: y, points: points} = d) do
    snapped = y - rem(y, @scale)

    %{
      d
      | y: snapped,
        points: Enum.map(points, fn {px, py} -> {px, if(py == y, do: snapped, else: py)} end)
    }
  end

  # The port of each part where a delegation meets it, by part, in the
  # part's units, and the delegations shortened to end at them. A port on
  # the left or right side of a part has a horizontal stub, one on its
  # bottom a vertical one.
  defp inner_ports(delegations, arranged) do
    {ports, paths} =
      delegations
      |> Enum.zip(arranged.delegations)
      |> Enum.map(fn {{i, part, secondary}, d} ->
        {x, y} = arranged.positions[part]
        {port, points} = inner_port(i, d, {x, y})
        {{part, %{port | secondary: secondary}}, %{d | points: points}}
      end)
      |> Enum.unzip()

    by_part = Enum.group_by(ports, &elem(&1, 0), &elem(&1, 1))
    {by_part, paths}
  end

  defp inner_port(i, %{meets: meets, points: points}, {bx, by}) do
    reach = @port_stub + @port_radius

    # The end of the delegation at the part, where its last segment (or,
    # towards the right border, its first) meets the part's border.
    {at, trim} =
      case {meets, i.port} do
        {:left, _} ->
          {{ax, ay}, rest} = List.pop_at(points, -1)
          {{ax, ay}, rest ++ [{ax - reach - @port_radius, ay}]}

        {:right, _} ->
          [{ax, ay} | rest] = points
          {{ax, ay}, [{ax + reach, ay} | rest]}

        {:bottom, :provided} ->
          {{ax, ay}, rest} = List.pop_at(points, -1)
          {{ax, ay}, rest ++ [{ax, ay + reach + @port_radius}]}

        {:bottom, :required} ->
          [{ax, ay} | rest] = points
          {{ax, ay}, [{ax, ay + reach} | rest]}
      end

    {ax, ay} = at

    {cx, cy} =
      case meets do
        :left -> {ax - reach, ay}
        :right -> {ax + reach, ay}
        :bottom -> {ax, ay + reach}
      end

    port = %Port{
      node: i.id,
      kind: i.port,
      x: ax - bx,
      y: ay - by,
      cx: cx - bx,
      cy: cy - by,
      r: @port_radius,
      label: nil,
      layers: i.layers,
      inner: true
    }

    {port, trim}
  end

  # The ports of a component and the paths of their delegations, in the
  # box's units: each port at the height where its delegation meets the
  # border, moved down where it would come too close to the one above it
  # (its delegation then turns at the edge of the inner diagram), then
  # the interfaces that no part in the rows uses, below them.
  defp component_ports(pairs, interfaces, {users, shares}, sides, frame) do
    %{inner: inner, w: w, k: k} = frame
    left_border = -inner.x * @scale
    right_border = (w - inner.x) * @scale

    wanted =
      for {{i, part, secondary}, d} <- pairs do
        n = length(users[i.id])
        %{i: i, part: part, secondary: secondary, d: d, y: inner.y + div(d.y, @scale), users: n}
      end

    unused =
      for i <- interfaces,
          not Map.has_key?(users, i.id),
          do: %{i: i, part: nil, secondary: false, d: nil, y: nil, users: 0}

    placed =
      (wanted ++ unused)
      |> Enum.group_by(&sides[&1.i.id])
      |> Enum.flat_map(fn {_side, list} -> spread(list, frame.top + @port_radius * k, k) end)

    ports =
      for p <- placed do
        share =
          case shares[{p.i.id, p.part}] do
            {used, total} when p.users > 1 -> "#{used} of #{total}"
            _ -> nil
          end

        port(
          p.i,
          p.i.port,
          {w, k},
          p.y,
          p.secondary,
          if(p.secondary, do: 0, else: p.users),
          share
        )
      end

    paths =
      for %{d: d} = p <- placed, d != nil do
        y_in = (p.y - inner.y) * @scale
        points = to_border(d.points, sides[p.i.id], y_in, {left_border, right_border}, inner.w)

        {from, to} = if p.i.port == :provided, do: {p.i.id, p.part}, else: {p.part, p.i.id}
        %Path{from: from, to: to, kind: :delegation, points: points, secondary: p.secondary}
      end

    {ports, paths}
  end

  # Ports of one side top to bottom, each at least @port_min_spacing (times
  # the component's spacing factor `k`) below the one before (and a line
  # more below one with a note, see `port/7`); those without a wanted
  # height after the others.
  defp spread(list, top, k) do
    {with_y, without} = Enum.split_with(list, &(&1.y != nil))

    (Enum.sort_by(with_y, &{&1.y, &1.i.id, &1.part}) ++ without)
    |> Enum.map_reduce(top, fn p, next ->
      y = max(p.y || 0, next)
      note = if p.users > 1, do: @line_height, else: 0
      {%{p | y: y}, y + (@port_min_spacing + note) * k}
    end)
    |> elem(0)
  end

  # A delegation's points from the inner diagram's edge out to the box's
  # border, turning at the edge if its port moved.
  defp to_border(points, :left, y, {border, _}, _w) do
    [{0, y0} | rest] = points
    if y0 == y, do: [{border, y} | rest], else: [{border, y}, {0, y}, {0, y0} | rest]
  end

  defp to_border(points, :right, y, {_, border}, w) do
    {rest, [{^w, y0}]} = Enum.split(points, -1)
    if y0 == y, do: rest ++ [{border, y}], else: rest ++ [{w, y0}, {w, y}, {border, y}]
  end

  # A port of a component, `k` times its usual size with its label (see
  # `spacing_factor/1`).
  defp port(node, kind, {w, k}, y, secondary, users, share) do
    {text, full} = Text.fit(header_name(node), @label_columns)
    width = Text.columns(text) * @char_width * k
    {stub, r, gap} = {@port_stub * k, @port_radius * k, @port_gap * k}

    {x, cx, label_x} =
      case kind do
        :provided ->
          cx = -(stub + r)
          {0, cx, cx - r - gap - width}

        :required ->
          cx = w + stub + r
          {w, cx, cx + r + gap}
      end

    note_line = fn
      nil ->
        nil

      text ->
        nw = Text.columns(text) * @char_width * k
        nx = if kind == :provided, do: label_x + width - nw, else: label_x

        %Line{
          x: nx,
          y: y + div(@baseline * k, 2) + @line_height * k,
          width: nw,
          text: text,
          style: :label
        }
    end

    note = if users > 1, do: note_line.("+#{users - 1} more")

    %Port{
      node: node.id,
      kind: kind,
      x: x,
      y: y,
      cx: cx,
      cy: y,
      r: r,
      scale: k,
      layers: node.layers,
      secondary: secondary,
      note: note,
      share: note_line.(share),
      label: %Line{
        x: label_x,
        y: y + div(@baseline * k, 2),
        width: width,
        text: text,
        full: full,
        style: :label,
        element: nil
      }
    }
  end

  # The box of each interface (its card) beside its main port, past the
  # labels of its side, one below the other; in the inner diagram's units
  # and, on the port, in the box's.
  defp with_cards(ports, interfaces, inner) do
    boxes = Map.new(interfaces, &{&1.id, card_box(&1)})
    main = Enum.reject(ports, & &1.secondary)

    placed =
      main
      |> Enum.group_by(& &1.kind)
      |> Enum.flat_map(&place_cards(&1, boxes))
      |> Map.new()

    ports = Enum.map(ports, &if(&1.secondary, do: &1, else: %{&1 | card: placed[&1.node]}))

    cards =
      for i <- interfaces, c = placed[i.id], c != nil do
        %{boxes[i.id] | x: (c.x - inner.x) * @scale, y: (c.y - inner.y) * @scale}
      end

    {ports, cards}
  end

  # The cards of the interfaces on one side, beside their main ports past
  # the labels of that side, one below the other.
  defp place_cards({kind, side}, boxes) do
    edge =
      case kind do
        :provided -> side |> Enum.map(& &1.label.x) |> Enum.min()
        :required -> side |> Enum.map(&(&1.label.x + &1.label.width)) |> Enum.max()
      end

    side
    |> Enum.sort_by(&{&1.cy, &1.node})
    |> Enum.map_reduce(nil, fn p, prev ->
      b = boxes[p.node]
      {cw, ch} = {ceil_div(b.w, @scale), ceil_div(b.h, @scale)}
      y = p.cy - div(ch, 2)
      y = if prev, do: max(y, prev + @pad), else: y
      x = if kind == :provided, do: edge - 2 * @port_gap - cw, else: edge + 2 * @port_gap
      {{p.node, %{x: x, y: y, w: cw, h: ch}}, y + ch}
    end)
    |> elem(0)
  end

  # An edge between parts: its label beside a vertical line, else above
  # its horizontal segment, inside the margin of a diagram `w` wide.
  defp component_path(%Edge{} = e, %{points: points, label_at: {lx, ly}, vertical: vertical}, w) do
    label =
      case label_text(e) do
        nil ->
          nil

        label_text when vertical == :across ->
          # Between neighbours only the number of kinds or events fits.
          text = Integer.to_string(max(1, length(e.labels)))
          width = Text.columns(text) * @char_width

          %Line{
            x: lx - div(width, 2),
            y: ly - div(@pad, 2),
            width: width,
            text: text,
            full: label_text,
            style: :label
          }

        label_text ->
          room = div(w - 2 * @margin, @char_width)
          {text, full} = Text.fit(label_text, min(@label_columns, room))
          width = Text.columns(text) * @char_width

          {x, y} =
            if vertical,
              do: {lx + @pad, ly + div(@baseline, 2)},
              else: {lx - div(width, 2), ly - div(@pad, 2)}

          x = x |> min(w - @margin - width) |> max(@margin)

          %Line{x: x, y: y, width: width, text: text, full: full, style: :label}
      end

    %Path{
      from: e.from,
      to: e.to,
      kind: e.kind,
      heuristic: e.heuristic,
      points: points,
      label: label
    }
  end

  # A class of a packed diagram has no compartment of operations if it has
  # no operations: the compartment would stay empty below its attributes
  # (see `compartments/1`).
  defp without_empty_compartment(%Box{} = box, %Node{} = node) do
    if node.kind == :class and node.element != nil and node.contracts == [] and
         node.operations == [] and not node.representer and length(box.separators) == 2,
       do: %{box | h: box.h - @pad, separators: Enum.drop(box.separators, -1)},
       else: box
  end

  defp relation(%Edge{} = e),
    do: %Path{from: e.from, to: e.to, kind: e.kind, heuristic: e.heuristic, points: []}

  defp shift_path(%Path{} = p, dx, dy) do
    %{
      p
      | points: Enum.map(p.points, fn {x, y} -> {x + dx, y + dy} end),
        label: p.label && %{p.label | x: p.label.x + dx, y: p.label.y + dy}
    }
  end

  defp clamp(columns), do: clamp(columns, false)

  defp clamp(columns, false), do: columns |> max(@min_columns) |> min(@max_columns)
  defp clamp(columns, true), do: columns |> max(@min_columns) |> min(@max_wide_columns)

  defp ceil_div(a, b), do: div(a + b - 1, b)

  ## Text

  # {text, style, element} before placing.
  defp header(node) do
    stereotypes =
      case stereotypes(node) do
        [] -> []
        list -> [%{text: "«" <> Enum.join(list, ", ") <> "»", style: :stereotype, element: nil}]
      end

    style = if node.abstract, do: :abstract_name, else: :name
    stereotypes ++ [%{text: header_name(node), style: style, element: nil}]
  end

  defp header_name(node),
    do: if(count(node), do: "#{node.name} (#{count(node)})", else: node.name)

  defp stereotypes(%Node{kind: :component, stereotypes: []}), do: ["component"]
  defp stereotypes(%Node{stereotypes: list}), do: list

  # Grouping nodes show how much they hold.
  defp count(%Node{element: nil, children: [_ | _] = children}), do: length(children)

  defp count(%Node{element: nil, sections: [_ | _]} = node),
    do: length(Node.section_members(node))

  defp count(%Node{element: nil, attributes: a, operations: o}) when a != [] or o != [],
    do: length(a) + length(o)

  defp count(_node), do: nil

  # Classes, interfaces and tables show their compartments even when empty,
  # as UML does; grouping nodes (such as the HTTP API) only those with
  # content.
  # A node with contracts that does not represent code shows its contracts
  # first, then its state (the properties of its code, from plain getters
  # and setters), then its operations, each only if there are any. A bean
  # shows behaviour boxes instead (see `behaviours/2`).
  defp compartments(%Node{} = node) when node.contracts != [] do
    [
      Enum.map(node.contracts, &%{text: &1.name, style: :member, element: &1.element}),
      Enum.map(node.attributes, &attribute/1),
      Enum.map(node.operations, &operation/1)
    ]
    |> Enum.reject(&(&1 == []))
  end

  # Named compartments (UML): the title in the style of a stereotype, then
  # the members.
  defp compartments(%Node{sections: [_ | _] = sections}) do
    for {title, members} <- sections do
      [%{text: title, style: :stereotype, element: nil} | Enum.map(members, &attribute/1)]
    end
  end

  defp compartments(%Node{kind: kind} = node) when kind in [:class, :interface, :table] do
    list =
      if kind == :table and node.operations == [],
        do: [Enum.map(node.attributes, &attribute/1)],
        else: [Enum.map(node.attributes, &attribute/1), Enum.map(node.operations, &operation/1)]

    if node.element, do: list, else: Enum.reject(list, &(&1 == []))
  end

  defp compartments(_node), do: []

  defp attribute(%Member{} = m) do
    text = (m.visibility || "") <> member_stereotypes(m) <> m.name <> type(m) <> properties(m)
    %{text: text, style: if(m.static, do: :static_member, else: :member), element: m.element}
  end

  defp operation(%Member{} = m) do
    params = "(" <> Enum.join(m.parameters || [], ", ") <> ")"

    text =
      (m.visibility || "") <>
        member_stereotypes(m) <> m.name <> params <> type(m) <> properties(m)

    %{text: text, style: if(m.static, do: :static_member, else: :member), element: m.element}
  end

  defp member_stereotypes(%Member{stereotypes: []}), do: ""
  defp member_stereotypes(%Member{stereotypes: list}), do: "«" <> Enum.join(list, ", ") <> "» "

  defp type(%Member{type: nil}), do: ""
  defp type(%Member{type: t}), do: ": " <> t

  defp properties(%Member{properties: []}), do: ""
  defp properties(%Member{properties: list}), do: " {" <> Enum.join(list, "; ") <> "}"

  # Places lines from `top` down; returns them and the y below the last.
  # A text too wide for the box goes on in more lines (see `Text.wrap/3`),
  # left-aligned ones indented by @wrap_indent columns, so that the first
  # line of a member stands out.
  defp lines(specs, top, w, align) do
    max = div(w - 2 * @pad, @char_width)
    indent = if align == :left, do: @wrap_indent, else: 0

    Enum.flat_map_reduce(specs, top, fn spec, y ->
      {texts, full} = break_text(spec, max, indent)
      last = length(texts) - 1

      texts
      |> Enum.with_index()
      |> Enum.map_reduce(y, fn {text, i}, y ->
        width = Text.columns(text) * @char_width

        line = %Line{
          x: line_x(align, i, w, width, indent),
          y: y + @baseline,
          width: width,
          text: text,
          full: if(i == last, do: full),
          style: spec.style,
          element: spec.element
        }

        {line, y + @line_height}
      end)
    end)
  end

  defp break_text(%{text: text}, max, indent),
    do: Text.wrap(text, max, indent: indent, limit: @max_lines)

  defp line_x(:center, _i, w, width, _indent), do: div(w - width, 2)
  defp line_x(:left, 0, _w, _width, _indent), do: @pad
  defp line_x(:left, _i, _w, _width, indent), do: @pad + indent * @char_width

  ## Edges

  defp label_text(%Edge{kind: :nesting}), do: "nested in"
  defp label_text(%Edge{labels: []}), do: nil
  defp label_text(%Edge{labels: labels}), do: Enum.join(labels, ", ")

  # The line of an edge with its label, which have no place yet.
  defp path(%Edge{} = e) do
    label =
      with label_text when label_text != nil <- label_text(e) do
        {text, full} = Text.fit(label_text, @label_columns)
        width = Text.columns(text) * @char_width
        %Line{x: 0, y: 0, width: width, text: text, full: full, style: :label}
      end

    %Path{
      from: e.from,
      to: e.to,
      kind: e.kind,
      heuristic: e.heuristic,
      points: [],
      label: label
    }
  end

  # The labels of lines among `boxes`, where they cover nothing (see
  # `SdmapUml.Layout.Labels`); `first` gives for each line the segment its label
  # belongs at and the place to try first, if any.
  defp place_labels(paths, boxes, first, bounds) do
    lines =
      Enum.zip_with(paths, first, fn %Path{} = p, {on, at} ->
        width = p.label && p.label.width
        %{points: p.points, levels: p.levels, width: width, on: on, at: at}
      end)

    paths
    |> Enum.zip(Labels.place(lines, for(b <- boxes, do: {b.x, b.y, b.w, b.h}), bounds))
    |> Enum.map(fn
      {%Path{} = p, nil} -> p
      {%Path{} = p, {x, y}} -> %{p | label: %{p.label | x: x, y: y}}
    end)
  end
end
