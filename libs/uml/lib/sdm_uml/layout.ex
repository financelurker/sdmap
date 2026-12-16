# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Layout do
  @moduledoc """
  Nested layout of the UML diagrams, in integer units.

  Every node becomes a `SdmUml.Layout.Box`. A box with children holds the
  diagram of its children in its `inner` area, drawn at 1/4 of the
  size: zooming in by that factor shows the inner diagram at the size of
  the outer one, so each level of detail becomes readable in turn. The
  coordinates of the children and of the edges between them are in the
  units of the inner diagram, with its origin at the top left of the inner
  area.

  Text is measured in columns of a monospace font (see
  `SdmUml.Layout.Text`): a column is `char_width/0` units wide and a line
  `line_height/0` units high, at a font size of `font_size/0`. Text too
  wide for its box goes on in more lines (see `SdmUml.Layout.Text.wrap/3`)
  and the box grows in height; only text longer than 12 lines is shortened
  with "…" and keeps its full text. Every line has its position: `x` of
  its left end and `y` of its baseline.

  A bean (a node with levels) shows its state compartment and a box for
  each of its behaviours, the methods that offer an entry and its public
  operations, in which viewers draw the behaviour's flow (see
  `SdmUml.Layout.Box`). They lie one below the other, those that use the
  same contracts next to each other; more than six lie in one titled box.
  Beside the bean lie two regions (see `SdmUml.Layout.Box`): left the
  contracts that start its behaviours or that they read or require, right
  their effects, each contract once, as near the behaviours that use it
  as room allows, with a port on each behaviour for the line to it.

  A root «component» shows its interfaces on its border (see
  `SdmUml.Layout.Port`): provided ones as balls on the left, required ones
  as sockets on the right, each labelled with its name and count.

  The roots are placed in rows, with room for their ports. The layout is a
  pure function of the nodes, with integer coordinates only.
  """

  alias SdmUml.{Edge, Member, Node}
  alias SdmUml.Layout.{Box, Diagram, Line, Path, Port, Text}

  @scale 4
  @font_size 20
  @char_width 13
  @line_height 26
  @baseline 20
  @pad 12
  # Lines of height that a box with levels (see `with_levels/3`) has at least
  # below its header.
  @min_level_lines 4
  # Between the names of the levels of a box, in its header line of them.
  @level_separator " | "
  @max_columns 48
  # For a box whose lines are entries of a list (`wide: true` in `SdmUml.Node`).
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
  # `SdmUml.Node`): no edges or labels need room there.
  @packed_gap 40
  @packed_margin 60
  @layer_gap 4 * @line_height
  @port_stub 48
  @port_radius 16
  @port_gap 12
  @port_spacing 3 * @line_height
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
  @region_slot 3 * @line_height
  @port_gap_b @line_height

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

  @doc "The empty space around each diagram, in the diagram's units."
  @spec margin() :: pos_integer()
  def margin, do: @margin

  @doc "The space between a box's border and its text or inner diagram, in units."
  @spec padding() :: pos_integer()
  def padding, do: @pad

  @doc "Lays out the root nodes and everything inside them."
  @spec layout([Node.t()]) :: t()
  def layout(roots) do
    boxes = Enum.map(roots, &(&1 |> box() |> with_ports(&1)))
    extents = Map.new(boxes, &{&1.id, extent(&1)})

    arranged =
      Diagram.arrange(
        Enum.map(boxes, fn b ->
          {left, right} = extents[b.id]
          {b.id, left + b.w + right, b.h}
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
    lefts = for p <- ports, do: min(p.label.x, p.cx - p.r)
    rights = for p <- ports, do: max(p.label.x + p.label.width, p.cx + p.r)
    {max(0, -Enum.min(lefts, fn -> 0 end)), max(0, Enum.max(rights, fn -> w end) - w)}
  end

  defp place(boxes, positions) do
    Enum.map(boxes, fn b ->
      {x, y} = positions[b.id]
      %{b | x: x, y: y}
    end)
  end

  ## Boxes

  # A bean (a box with levels) shows its state, then a box for each of its
  # behaviours: its entries and its public operations.
  defp box(%Node{children: [], levels: [_ | _]} = node) do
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
    |> with_levels(node, header_lines)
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
    |> with_levels(node, header_lines)
  end

  defp box(%Node{} = node) do
    d = inner_diagram(node.children, node.edges, node.packed)
    inner_w = ceil_div(d.w, @scale)
    inner_h = ceil_div(d.h, @scale)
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
        scale: @scale
      },
      children: d.children,
      paths: d.paths,
      relations: d.relations
    }
  end

  # The levels of a box (see `SdmUml.Node`): each in the box's rectangle,
  # under the box's header, its diagram drawn as many times smaller as it
  # needs to fit, but at least `scale/0` times, as any inner diagram.
  defp with_levels(%Box{} = box, %Node{levels: []}, _header_lines), do: box

  defp with_levels(%Box{} = box, %Node{levels: levels} = node, header_lines) do
    top = (header_lines |> Enum.map(& &1.y) |> Enum.max()) + @line_height - @baseline + @pad
    # A box with levels is tall enough to show one: a bean with no
    # contracts or public operations would otherwise be its header alone.
    box = %{
      box
      | h: max(box.h, top + @min_level_lines * @line_height + @pad),
        level: own_level(node)
    }

    avail_w = box.w - 2 * @pad
    avail_h = box.h - top - @pad

    %{
      box
      | levels:
          for level <- levels do
            d = inner_diagram(level.children, level.edges, false)
            scale = Enum.max([@scale, ceil_div(d.w, avail_w), ceil_div(d.h, avail_h)])

            %{
              id: box.id <> "#level:" <> level.name,
              name: level.name,
              lines: header_lines,
              inner: %{
                x: div(box.w - ceil_div(d.w, scale), 2),
                y: top,
                w: d.w,
                h: d.h,
                scale: scale
              },
              children: d.children,
              paths: d.paths,
              relations: d.relations
            }
          end
    }
  end

  # The diagram of laid-out children and the edges between them, in its
  # own units, with a margin all around. A packed diagram (see
  # `SdmUml.Node`) has smaller gaps and margin: no edge runs between its
  # boxes.
  defp inner_diagram(nodes, edges, packed) do
    children = Enum.map(nodes, &box/1)

    children =
      if packed,
        do: Enum.zip_with(children, nodes, &without_empty_compartment/2),
        else: children

    margin = if packed, do: @packed_margin, else: @margin

    arranged =
      Diagram.arrange(
        Enum.map(children, &{&1.id, &1.w, &1.h}),
        Enum.map(edges, &{&1.from, &1.to}),
        if(packed, do: @packed_gap, else: @gap),
        @layer_gap,
        # Only a diagram of packages becomes a grid: class diagrams keep
        # their relationships drawn.
        grid: Enum.all?(nodes, &(&1.kind == :package)),
        pack: packed
      )

    {paths, relations} =
      if arranged.grid,
        do: {[], Enum.map(edges, &relation/1)},
        else:
          {edges
           |> Enum.zip(arranged.paths)
           |> Enum.map(fn {%Edge{} = e, p} -> path(e, p) end), []}

    # Labels may reach past the boxes: widen the diagram to hold them.
    labels = for %Path{label: %Line{} = l} <- paths, do: l
    left = labels |> Enum.map(& &1.x) |> Enum.min(fn -> 0 end) |> min(0)
    right = labels |> Enum.map(&(&1.x + &1.width)) |> Enum.max(fn -> 0 end) |> max(arranged.width)
    # A margin all around keeps boxes, edges and labels off the border.
    dx = margin - left
    diagram_w = right - left + 2 * margin
    diagram_h = arranged.height + 2 * margin

    children =
      children |> place(arranged.positions) |> Enum.map(&%{&1 | x: &1.x + dx, y: &1.y + margin})

    paths = Enum.map(paths, &shift_path(&1, dx, margin))
    %{w: diagram_w, h: diagram_h, children: children, paths: paths, relations: relations}
  end

  ## Regions

  # Beside a bean with behaviours that use contracts: on the left a region
  # of what starts them and what they read or require, on the right one of
  # their effects (see `SdmUml.Layout.Box`, `t:regions/0`). Each contract
  # once per region, in the order of the mean height of the behaviours
  # that use it, then by name and id, so that lines cross little. The
  # bean's own content moves right by the left region's width; the box
  # grows to hold both regions.
  defp with_regions(%Box{behaviours: %{items: items} = bs} = box, %Node{}) do
    left = region_items(items, bs, :in)
    right = region_items(items, bs, :out)

    if left == [] and right == [] do
      box
    else
      dx = @region_w + @region_gap
      box = shift(box, dx)
      top = box.behaviours.inner.y
      {left_r, left_h} = region(left, 0, top, "Triggers & sources")
      {right_r, right_h} = region(right, box.w + @region_gap, top, "Effects")
      frame = %{x: dx, w: box.w - dx}

      %{
        box
        | w: box.w + @region_gap + @region_w,
          h: Enum.max([box.h, top + left_h + @pad, top + right_h + @pad]),
          frame: frame,
          regions: %{left: left_r, right: right_r},
          behaviours: %{
            box.behaviours
            | items: Enum.map(box.behaviours.items, &ports(&1, left_r, right_r))
          }
      }
    end
  end

  defp with_regions(%Box{} = box, %Node{}), do: box

  # The contracts of one side, with the behaviours that use them, sorted.
  defp region_items(items, bs, side) do
    for {item, i} <- Enum.with_index(items),
        u <- item.uses,
        u.side == side do
      {u, i, bs.inner.y + div(2 * item.y + item.h, 2 * bs.inner.scale)}
    end
    |> Enum.group_by(fn {u, _, _} -> u.element end)
    |> Enum.map(fn {_element, [{u, _, _} | _] = list} ->
      ys = Enum.map(list, &elem(&1, 2))

      %{
        use: %{
          u
          | deep: Enum.all?(list, fn {v, _, _} -> v.deep end),
            start: Enum.any?(list, fn {v, _, _} -> v.start end)
        },
        users: list |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
        at: div(Enum.sum(ys), length(ys))
      }
    end)
    |> Enum.sort_by(&{&1.at, &1.use.name, &1.use.element})
  end

  # A region of `contracts` at `x` with its title, not above `top`: each
  # contract in a slot of @region_slot units, as near the middle of the
  # behaviours that use it as the slots above leave room for, so that its
  # lines run as flat as they can. Returns the region and how far below
  # `top` it ends.
  defp region([], _x, _top, _title), do: {nil, 0}

  defp region(contracts, x, top, title) do
    first = top + @line_height + @pad

    {ys, _} =
      Enum.map_reduce(contracts, first, fn c, free ->
        y = max(free, c.at - div(@region_slot, 2))
        {y, y + @region_slot}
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
          h: @region_slot - @pad
        })
      end)

    y0 = hd(ys) - @line_height - @pad
    bottom = List.last(ys) + @region_slot + @pad

    {%{x: x, y: y0, w: @region_w, h: bottom - y0, title: title, items: items}, bottom - top}
  end

  # The ports of a behaviour: where the line of each contract it uses
  # meets it, on its left (sources) or right (effects) side, spread around
  # its middle in the order of the contracts' places, in the behaviour's
  # units.
  defp ports(item, left, right) do
    place = fn list ->
      m = length(list)

      list
      |> Enum.with_index()
      |> Enum.map(fn {{c, index}, j} ->
        %{
          element: c.element,
          index: index,
          y: item.y + div(item.h, 2) + div((2 * j - (m - 1)) * @port_gap_b, 2)
        }
      end)
    end

    Map.put(item, :ports, %{
      in: place.(used_in(item, left, :in)),
      out: place.(used_in(item, right, :out))
    })
  end

  # The contracts of a region that a behaviour uses on that side, with
  # their indexes in the region.
  defp used_in(_item, nil, _side), do: []

  defp used_in(item, region, side) do
    els = for u <- item.uses, u.side == side, do: u.element
    for {c, i} <- Enum.with_index(region.items), c.element in els, do: {c, i}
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
        behaviours: bs,
        levels:
          Enum.map(box.levels, fn l ->
            %{l | lines: Enum.map(l.lines, move), inner: %{l.inner | x: l.inner.x + dx}}
          end)
    }
  end

  ## Behaviours

  # The behaviours of a bean (see `SdmUml.Node`), grouped by the contracts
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

  ## Ports

  # The provided interfaces of a component on its left border, the
  # required ones on its right, from below the header down, in the order
  # of the component's children. The box grows if they need more height.
  defp with_ports(%Box{} = box, %Node{kind: :component, children: children}) do
    baseline = box.lines |> Enum.map(& &1.y) |> Enum.max(fn -> 0 end)
    top = baseline + @line_height - @baseline + @pad

    place_side = fn kind ->
      children
      |> Enum.filter(&(&1.port == kind))
      |> Enum.with_index()
      |> Enum.map(fn {node, i} ->
        port(node, kind, box.w, top + @port_radius + i * @port_spacing)
      end)
    end

    ports = place_side.(:provided) ++ place_side.(:required)
    bottom = ports |> Enum.map(&(&1.cy + @port_radius + @pad)) |> Enum.max(fn -> 0 end)
    %{box | ports: ports, h: max(box.h, bottom)}
  end

  defp with_ports(%Box{} = box, %Node{}), do: box

  defp port(node, kind, w, y) do
    {text, full} = Text.fit(header_name(node), @label_columns)
    width = Text.columns(text) * @char_width

    {x, cx, label_x} =
      case kind do
        :provided ->
          cx = -(@port_stub + @port_radius)
          {0, cx, cx - @port_radius - @port_gap - width}

        :required ->
          cx = w + @port_stub + @port_radius
          {w, cx, cx + @port_radius + @port_gap}
      end

    %Port{
      node: node.id,
      kind: kind,
      x: x,
      y: y,
      cx: cx,
      cy: y,
      r: @port_radius,
      layers: node.layers,
      label: %Line{
        x: label_x,
        y: y + div(@baseline, 2),
        width: width,
        text: text,
        full: full,
        style: :label,
        element: nil
      }
    }
  end

  # A class of a packed diagram has no compartment of operations if it has
  # no operations: the compartment would stay empty below its attributes
  # (see `compartments/1`).
  defp without_empty_compartment(%Box{} = box, %Node{} = node) do
    if node.kind == :class and node.element != nil and node.contracts == [] and
         node.operations == [] and node.levels == [] and length(box.separators) == 2,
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
    stereotypes ++ [%{text: header_name(node), style: style, element: nil}] ++ level_names(node)
  end

  # A box with levels names them under its name, its own level first, so
  # that a viewer can offer to switch between them.
  defp level_names(%Node{levels: []}), do: []

  defp level_names(%Node{} = node) do
    text = Enum.join([own_level(node) | Enum.map(node.levels, & &1.name)], @level_separator)
    [%{text: text, style: :levels, element: nil}]
  end

  # The name of a node's own level: its first layer.
  defp own_level(node), do: Enum.min(node.layers, fn -> "abstraction" end)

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
  # A node that represents code with contracts, but without levels of its
  # own (such as a bean shown on a level of another one), shows its
  # contracts first, then its state (the properties of its code, from
  # plain getters and setters), then its operations, each only if there
  # are any. A bean with levels shows behaviour boxes instead (see
  # `behaviours/2`).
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
  # line of a member stands out. The names of the levels stay on one line,
  # as viewers draw them as switches.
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

  defp break_text(%{style: :levels, text: text}, max, _indent) do
    {text, full} = Text.fit(text, max)
    {[text], full}
  end

  defp break_text(%{text: text}, max, indent),
    do: Text.wrap(text, max, indent: indent, limit: @max_lines)

  defp line_x(:center, _i, w, width, _indent), do: div(w - width, 2)
  defp line_x(:left, 0, _w, _width, _indent), do: @pad
  defp line_x(:left, _i, _w, _width, indent), do: @pad + indent * @char_width

  ## Edges

  defp path(%Edge{} = e, %{points: points, label_at: {lx, ly}}) do
    label_text =
      case {e.kind, e.labels} do
        {:nesting, _} -> "nested in"
        {_, []} -> nil
        {_, labels} -> Enum.join(labels, ", ")
      end

    label =
      if label_text do
        {text, full} = Text.fit(label_text, @label_columns)
        width = Text.columns(text) * @char_width

        %Line{
          x: lx - div(width, 2),
          y: ly + div(@baseline, 2),
          width: width,
          text: text,
          full: full,
          style: :label,
          element: nil
        }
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
end
