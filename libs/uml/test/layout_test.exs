# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.LayoutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapSpec.CanonicalJson
  alias SdmapUml.{Edge, Layout, Member, Node}
  alias SdmapUml.Layout.{Box, Diagram, Line, Path, Port, Text}

  doctest SdmapUml.Layout.Text

  @golden Elixir.Path.expand("golden/sample-app.layout.jsonl", __DIR__)

  @pad Layout.padding()
  @cw Layout.char_width()
  @lh Layout.line_height()
  # The empty space around each diagram, in its units.
  @margin 120
  # Packed diagrams (see `SdmapUml.Node`) have a smaller margin: no edges.
  @min_margin 60

  ## Golden file

  # One box per line, depth first, with its children and paths left out.
  defp canonical(%Layout{} = layout) do
    head = %{"width" => layout.width, "height" => layout.height}

    Enum.map_join(
      [head | Enum.flat_map(layout.boxes, &flatten(&1, []))],
      &(CanonicalJson.encode!(&1) <> "\n")
    )
  end

  defp flatten(%Box{} = b, path) do
    path = path ++ [b.id]

    json = %{
      "path" => path,
      "kind" => Atom.to_string(b.kind),
      "rect" => [b.x, b.y, b.w, b.h],
      "lines" => Enum.map(b.lines, &line/1),
      "separators" => b.separators,
      "inner" => b.inner && [b.inner.x, b.inner.y, b.inner.w, b.inner.h, b.inner.scale],
      "paths" =>
        Enum.map(b.paths, fn p ->
          %{
            "from" => p.from,
            "to" => p.to,
            "kind" => Atom.to_string(p.kind),
            "points" => Enum.map(p.points, &Tuple.to_list/1),
            "label" => p.label && line(p.label)
          }
        end),
      "ports" =>
        Enum.map(b.ports, fn p ->
          %{
            "node" => p.node,
            "kind" => Atom.to_string(p.kind),
            "at" => [p.x, p.y],
            "circle" => [p.cx, p.cy, p.r],
            "label" => p.label && line(p.label),
            "layers" => p.layers,
            "inner" => p.inner
          }
        end)
    }

    json =
      if b.behaviours,
        do:
          json
          |> Map.put("state", b.state && [b.state.y, b.state.h])
          |> Map.put("behaviours", behaviours_json(b.behaviours)),
        else: json

    [json | Enum.flat_map(b.children, &flatten(&1, path))]
  end

  defp behaviours_json(bs) do
    %{
      "frame" =>
        bs.frame && [bs.frame.x, bs.frame.y, bs.frame.w, bs.frame.h, line(bs.frame.title)],
      "inner" => [bs.inner.x, bs.inner.y, bs.inner.scale],
      "items" => Enum.map(bs.items, &[&1.element, &1.x, &1.y, &1.w, &1.h, line(&1.line)])
    }
  end

  defp line(%Line{} = l), do: [l.x, l.y, l.width, l.text, Atom.to_string(l.style)]

  test "matches the golden file for the sample app" do
    {elements, links} = sample_app()
    actual = elements |> SdmapUml.diagrams(links) |> Layout.layout() |> canonical()

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  ## Invariants

  # Checks every rule a drawing must follow; returns the number of boxes.
  defp check_layout(%Layout{} = layout) do
    check_siblings(layout.boxes, layout.width, layout.height)
    Enum.each(layout.boxes, &check_ports/1)
    layout.boxes |> Enum.map(&check_box/1) |> Enum.sum()
  end

  defp check_port(%Port{} = p, %Box{} = b) do
    for v <- [p.x, p.y, p.cx, p.cy, p.r], do: assert(is_integer(v))
    assert p.y == p.cy and p.r > 0
    assert Enum.any?(b.children, &(&1.id == p.node)), "port of #{b.id} without its node"
    assert p.y - p.r > b.lines |> Enum.map(& &1.y) |> Enum.max(), "port over the header"
    assert p.y + p.r <= b.h - @pad, "port of #{b.id} below its box"
    l = p.label
    assert l.width == Text.columns(l.text) * @cw * p.scale and l.style == :label

    case p.kind do
      :provided ->
        assert p.x == 0 and p.cx + p.r < 0
        assert l.x + l.width < p.cx - p.r, "label on the ball"

      :required ->
        assert p.x == b.w and p.cx - p.r > b.w
        assert l.x > p.cx + p.r, "label on the socket"
    end
  end

  # Balls on the left border, sockets on the right, each with its stub,
  # circle and label in this order outwards, one below the other.
  defp check_ports(%Box{} = b) do
    Enum.each(b.ports, &check_port(&1, b))
    for p <- b.ports, do: refute(p.inner, "inner port on the root #{b.id}")

    for side <- [:provided, :required] do
      ys = for p <- b.ports, p.kind == side, do: p.y

      assert ys |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, c] -> c - a >= @lh end),
             "ports of #{b.id} overlap"
    end
  end

  # A bean has ports where a port of its part, or the end of a line
  # between parts, leads to it.
  defp check_bean_ports(%Box{} = b) do
    lines? = Enum.any?(b.feeds, &Map.get(&1, :line, false))

    for c <- b.children,
        do:
          assert(
            b.ports != [] or lines? or c.ports == [],
            "ports on #{c.id}, which is in no component"
          )
  end

  defp check_box(%Box{} = b) do
    for v <- [b.x, b.y, b.w, b.h], do: assert(is_integer(v))

    check_bean_ports(b)

    for p <- b.ports, do: assert(p.inner == b.ports |> hd() |> Map.get(:inner))
    assert b.w > 0 and b.h > 0

    check_lines(b)
    check_behaviours(b)
    Enum.each(b.feeds, &check_feed(b, &1))

    for s <- b.separators, do: assert(s > 0 and s < b.h, "separator outside #{b.id}")

    check_inner(b)
  end

  defp check_inner(%Box{inner: nil} = b) do
    assert b.children == [] and b.paths == []
    1
  end

  defp check_inner(%Box{inner: inner} = b) do
    drawn_w = div(inner.w + inner.scale - 1, inner.scale)
    drawn_h = div(inner.h + inner.scale - 1, inner.scale)
    last_line = b.lines |> Enum.map(& &1.y) |> Enum.max()

    assert inner.x >= @pad and inner.x + drawn_w <= b.w - @pad, "inner diagram outside #{b.id}"

    assert inner.y > last_line and inner.y + drawn_h <= b.h - @pad,
           "inner diagram outside #{b.id}"

    assert b.children != [], "empty inner diagram in #{b.id}"

    # The boxes of a component's interfaces lie outside it, beside their
    # ports (see `check_cards/2`).
    card_ids = MapSet.new(b.ports, & &1.node)
    {cards, parts} = Enum.split_with(b.children, &MapSet.member?(card_ids, &1.id))
    check_cards(b, cards)

    check_siblings(parts, inner.w, inner.h)
    {delegations, edges} = Enum.split_with(b.paths, &(&1.kind == :delegation))
    Enum.each(edges, &check_path(&1, parts, inner))
    Enum.each(delegations, &check_delegation(&1, b, parts))

    # A bean's own ports (`bean`) end the lines of its part instead.
    assert parts |> Enum.map(&Enum.count(&1.ports, fn p -> not p.bean end)) |> Enum.sum() ==
             length(delegations),
           "inner port without its delegation in #{b.id}"

    if b.ports != [], do: check_spacing(b, parts)

    1 + (b.children |> Enum.map(&check_box/1) |> Enum.sum())
  end

  # Each card lies outside the component's frame, beside its port, apart
  # from the others; the main port of its interface knows its
  # rectangle.
  defp check_cards(%Box{} = b, cards) do
    %{x: ix, y: iy, scale: s} = b.inner

    for c <- cards do
      [port] = for p <- b.ports, p.node == c.id, not p.secondary, do: p

      assert port.card == %{
               x: ix + div(c.x, s),
               y: iy + div(c.y, s),
               w: div(c.w + s - 1, s),
               h: div(c.h + s - 1, s)
             }

      case port.kind do
        :provided ->
          assert port.card.x + port.card.w < port.label.x, "card of #{c.id} on its port"

        :required ->
          assert port.card.x > port.label.x + port.label.width, "card of #{c.id} on its port"
      end
    end

    for {a, i} <- Enum.with_index(cards), {c, j} <- Enum.with_index(cards), i < j do
      refute overlap?(rect(a), rect(c)), "cards #{a.id} and #{c.id} overlap"
    end
  end

  # A delegation runs at right angles between a port of a part (inner)
  # and the component's border at the height of its port. The inner port
  # lies on the part's border, its stub away from the part; the
  # delegation ends at the ball's far side or in the socket's opening.
  defp check_delegation(%Path{} = p, %Box{inner: inner} = b, parts) do
    {part_id, outer, interface} =
      if Enum.any?(parts, &(&1.id == p.from)),
        do: {p.from, List.last(p.points), p.to},
        else: {p.to, hd(p.points), p.from}

    part = Enum.find(parts, &(&1.id == part_id))
    assert part, "delegation without its part"
    at_part = if part_id == p.from, do: hd(p.points), else: List.last(p.points)

    assert [port] = for(q <- part.ports, q.node == interface, do: q),
           "delegation to #{part_id} without its inner port"

    assert port.inner and port.label == nil and port.secondary == p.secondary
    {expected, across} = check_inner_port(port, part, parts)
    assert at_part == expected, "delegation does not end at the port of #{part_id}"

    # From a part's side, straight across to the component's port.
    if across, do: assert(length(p.points) == 2, "delegation to #{part_id} bends")

    check_outer_end(p, outer, b, inner)
  end

  # A delegation meets the component's border at the height of a port of
  # its own, at right angles all the way.
  defp check_outer_end(%Path{} = p, {ox, oy}, %Box{} = b, inner) do
    assert ox in [-inner.x * inner.scale, (b.w - inner.x) * inner.scale]

    assert Enum.any?(
             b.ports,
             &(&1.cy == inner.y + div(oy, inner.scale) and &1.secondary == p.secondary)
           ),
           "delegation without a port at its height"

    for [{x1, y1}, {x2, y2}] <- Enum.chunk_every(p.points, 2, 1, :discard),
        do: assert(x1 == x2 or y1 == y2, "delegation not at right angles")
  end

  # An inner port lies on its part's border, its stub straight away from
  # the part (left on its left side, right on its right side, down on its
  # bottom), on no other part. Returns where its delegation ends (the
  # ball's far side, the socket's opening) and whether the stub runs
  # across.
  defp check_inner_port(%Port{} = port, part, parts) do
    {ax, ay} = {part.x + port.x, part.y + port.y}
    {cx, cy} = {part.x + port.cx, part.y + port.cy}
    assert on_border?({ax, ay}, rect(part)), "inner port off the border of #{part.id}"

    {dx, dy} = {sign(cx - ax), sign(cy - ay)}
    assert {dx, dy} in [{-1, 0}, {1, 0}, {0, 1}], "inner port's stub not away from #{part.id}"

    for other <- parts do
      refute inside?({cx, cy}, rect(other)), "inner port of #{part.id} on #{other.id}"
    end

    if port.kind == :provided,
      do: {{cx + dx * port.r, cy + dy * port.r}, dy == 0},
      else: {{cx, cy}, dy == 0}
  end

  defp sign(0), do: 0
  defp sign(n) when n > 0, do: 1
  defp sign(_n), do: -1

  defp inside?({x, y}, {rx, ry, rw, rh}), do: x > rx and x < rx + rw and y > ry and y < ry + rh

  defp check_lines(%Box{} = b) do
    for %Line{} = l <- b.lines do
      assert l.width == Text.columns(l.text) * @cw

      assert l.x >= @pad and l.x + l.width <= b.w - @pad,
             "text #{inspect(l.text)} does not fit #{b.id}"

      assert l.y - Layout.font_size() >= 0 and l.y <= b.h - div(@pad, 2),
             "text #{inspect(l.text)} outside #{b.id}"

      assert l.text == Text.clean(l.text)

      if l.full do
        assert String.ends_with?(l.text, "…")
        assert Text.columns(l.full) > Text.columns(l.text) - 1
      end
    end

    ys = Enum.map(b.lines, & &1.y)
    assert ys == Enum.sort(ys)
    assert ys |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, c] -> c - a >= @lh end)
  end

  # Behaviour boxes lie below the box's text, inside the box (and inside
  # their frame, if they have one), apart from each other, each with its
  # name inside.
  defp check_behaviours(%Box{behaviours: nil}), do: :ok

  defp check_behaviours(%Box{behaviours: bs} = b) do
    last_line = b.lines |> Enum.map(& &1.y) |> Enum.max()
    {fx, fy, fw, fh} = area = behaviours_area(b, last_line)
    assert fx >= @pad and fx + fw <= b.w - @pad and fy > last_line and fy + fh <= b.h - @pad

    if bs.frame do
      t = bs.frame.title
      assert t.x >= @pad and t.x + t.width <= fw - @pad and t.y < bs.inner.y - fy
    end

    Enum.each(bs.items, &check_behaviour(&1, bs.inner, area, last_line, b.id))

    for {a, j} <- Enum.with_index(bs.items), {c, k} <- Enum.with_index(bs.items), j < k do
      refute overlap?({a.x, a.y, a.w, a.h}, {c.x, c.y, c.w, c.h}), "behaviours overlap in #{b.id}"
    end

    :ok
  end

  # The frame of a grid of behaviours, or the box below its text.
  defp behaviours_area(%Box{behaviours: %{frame: nil}} = b, last_line),
    do: {@pad, last_line + 1, b.w - 2 * @pad, b.h - @pad - last_line - 1}

  defp behaviours_area(%Box{behaviours: %{frame: f}}, _last_line), do: {f.x, f.y, f.w, f.h}

  defp check_behaviour(i, inner, {fx, fy, fw, fh}, last_line, id) do
    s = inner.scale

    assert inner.x + div(i.x, s) >= fx and inner.x + div(i.x + i.w + s - 1, s) <= fx + fw,
           "behaviour #{i.line.text} outside #{id}"

    assert inner.y + div(i.y, s) > last_line and inner.y + div(i.y + i.h + s - 1, s) <= fy + fh,
           "behaviour #{i.line.text} outside #{id}"

    l = i.line
    assert l.x >= @pad and l.x + l.width <= i.w - @pad and l.y + @lh <= i.h - @pad
  end

  # Boxes with their ports.
  defp check_siblings(boxes, w, h) do
    for b <- boxes do
      {x, y, bw, bh} = outer(b)

      assert x >= @min_margin and y >= @min_margin and x + bw <= w - @min_margin and
               y + bh <= h - @min_margin,
             "#{b.id} not inside the margin of its diagram"
    end

    for {a, i} <- Enum.with_index(boxes), {c, j} <- Enum.with_index(boxes), i < j do
      refute overlap?(outer(a), outer(c)), "#{a.id} overlaps #{c.id}"
    end
  end

  defp outer(%Box{} = b) do
    {left, right} = Layout.extent(b)
    {b.x - left, b.y, left + b.w + right, b.h}
  end

  defp check_path(%Path{} = p, siblings, inner) do
    from = Enum.find(siblings, &(&1.id == p.from))
    to = Enum.find(siblings, &(&1.id == p.to))
    assert from && to

    assert on_border?(hd(p.points), rect(from)), "path does not start at #{p.from}"
    assert on_border?(List.last(p.points), rect(to)), "path does not end at #{p.to}"

    for {x, y} <- p.points,
        do:
          assert(
            is_integer(x) and is_integer(y) and x in @margin..(inner.w - @margin) and
              y in @margin..(inner.h - @margin),
            "path #{p.from} -> #{p.to} reaches into the margin"
          )

    for [a, c] <- Enum.chunk_every(p.points, 2, 1, :discard), s <- siblings do
      refute crosses?(a, c, rect(s)), "path #{p.from} -> #{p.to} crosses #{s.id}"
    end

    check_label(p.label, siblings, inner)
  end

  defp check_label(nil, _siblings, _inner), do: :ok

  defp check_label(%Line{} = l, siblings, inner) do
    box = {l.x, l.y - Layout.font_size(), l.width, @lh}

    assert l.x >= @margin and l.x + l.width <= inner.w - @margin,
           "label in the margin of the diagram"

    for s <- siblings, do: refute(overlap?(box, rect(s)), "label #{inspect(l.text)} on #{s.id}")
  end

  defp rect(%Box{} = b), do: {b.x, b.y, b.w, b.h}

  defp overlap?({x1, y1, w1, h1}, {x2, y2, w2, h2}),
    do: x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1

  defp on_border?({x, y}, {bx, by, w, h}) do
    inside = x >= bx and x <= bx + w and y >= by and y <= by + h
    inside and (x == bx or x == bx + w or y == by or y == by + h)
  end

  # Whether the segment from a to c enters the open interior of the rect
  # (Liang-Barsky clipping).
  defp crosses?({x1, y1}, {x2, y2}, {bx, by, w, h}) do
    dx = x2 - x1
    dy = y2 - y1
    checks = [{-dx, x1 - bx}, {dx, bx + w - x1}, {-dy, y1 - by}, {dy, by + h - y1}]

    result =
      Enum.reduce_while(checks, {0.0, 1.0}, fn {p, q}, {t0, t1} ->
        cond do
          p == 0 and q <= 0 -> {:halt, :outside}
          p == 0 -> {:cont, {t0, t1}}
          p < 0 -> {:cont, {max(t0, q / p), t1}}
          true -> {:cont, {t0, min(t1, q / p)}}
        end
      end)

    case result do
      :outside ->
        false

      {t0, t1} ->
        t1 - t0 > 1.0e-9 and
          interior?(x1 + dx * (t0 + t1) / 2, y1 + dy * (t0 + t1) / 2, bx, by, w, h)
    end
  end

  defp interior?(x, y, bx, by, w, h), do: x > bx and x < bx + w and y > by and y < by + h

  test "the sample app follows the drawing rules" do
    {elements, links} = sample_app()
    assert check_layout(elements |> SdmapUml.diagrams(links) |> Layout.layout()) == 28
  end

  property "random maps with hostile names follow the drawing rules" do
    check all({elements, links} <- hostile_map(), max_runs: 50) do
      check_layout(elements |> SdmapUml.diagrams(links) |> Layout.layout())
    end
  end

  property "random diagrams with many boxes, long names and cycles follow the drawing rules" do
    check all(roots <- roots(), max_runs: 60) do
      check_layout(Layout.layout(roots))
    end
  end

  test "keeps a delegation that leaves the bottom of a narrow part a track from the events into it" do
    # Only a place between the track steps along the bottom of "s" keeps
    # the delegation clear of the fanned-out events from "w" below.
    component = %Node{
      id: "app",
      kind: :component,
      name: "app",
      children: [
        %Node{id: "in", kind: :class, name: "I", port: :provided},
        %Node{id: "p", kind: :package, name: "P"},
        %Node{id: "s", kind: :component, name: "S"},
        %Node{id: "w", kind: :component, name: String.duplicate("W", 26)},
        %Node{id: "t", kind: :component, name: "T"}
      ],
      edges: [
        %Edge{from: "w", to: "s", kind: :event, labels: ["Ea", "Eb", "Ec"]},
        %Edge{from: "p", to: "t", kind: :dependency, labels: []},
        %Edge{from: "in", to: "s", kind: :nesting, labels: []}
      ]
    }

    check_layout(Layout.layout([component]))
  end

  test "keeps the lines of many events on the border of a narrower part below" do
    part = fn id, name, row ->
      %Node{
        id: id,
        kind: :package,
        name: name,
        row: row,
        children: [%Node{id: id <> "/c", kind: :class, name: "C"}]
      }
    end

    events =
      for i <- 1..7,
          do: %Edge{from: "wide", to: "narrow", kind: :event, labels: ["Event#{i}"]}

    component = %Node{
      id: "app",
      kind: :component,
      name: "app",
      children: [
        part.("wide", String.duplicate("W", 48), :entry),
        part.("narrow", "N", :core)
      ],
      # An event with no name has no class to show beside its line.
      edges: [%Edge{from: "narrow", to: "wide", kind: :event, labels: []} | events]
    }

    check_layout(Layout.layout([component]))
  end

  property "the layout depends only on the map" do
    check all({elements, links} <- hostile_map(), seed <- StreamData.integer(), max_runs: 25) do
      expected = elements |> SdmapUml.diagrams(links) |> Layout.layout()
      :rand.seed(:exsss, seed)

      assert elements
             |> Enum.shuffle()
             |> SdmapUml.diagrams(Enum.shuffle(links))
             |> Layout.layout() ==
               expected
    end
  end

  test "breaks long text into lines and shortens only text longer than twelve lines" do
    long = String.duplicate("x", 200)

    node = %Node{
      id: "c",
      kind: :class,
      name: "com.example.veterinary.clinic.OwnerRegistrationAndAppointmentScheduling",
      element: "c",
      attributes: [
        %Member{name: "repository", type: "OwnerWithPetsAndVisitsJdbcRepositoryImpl"},
        %Member{name: long, type: "表" <> long <> long}
      ]
    }

    %Layout{boxes: [box]} = layout = Layout.layout([node])
    lines = Enum.group_by(box.lines, & &1.style)

    # The name breaks after a dot, centred, and keeps all its text.
    assert Enum.map(lines.name, & &1.text) == [
             "com.example.veterinary.clinic.",
             "OwnerRegistrationAndAppointmentScheduling"
           ]

    assert Enum.all?(lines.name, &(&1.full == nil))

    # A member breaks at a camelCase hump and goes on indented.
    [first, second | rest] = lines.member
    assert first.text == "repository: OwnerWithPetsAndVisitsJdbcRepository"
    assert second.text == "Impl"
    assert second.x == first.x + 2 * @cw

    # Text longer than twelve lines ends in "…" and keeps its full text.
    assert length(rest) == 12
    assert Enum.all?(Enum.drop(rest, -1), &(&1.full == nil))
    assert List.last(rest).full == long <> ": 表" <> long <> long
    assert String.ends_with?(List.last(rest).text, "…")
    check_layout(layout)
  end

  test "lets a wide box grow to 80 columns before its lines wrap, and shows member stereotypes" do
    entry = "spring.datasource.password {profiles default, prod; secret}"

    node = fn wide ->
      %Node{
        id: "c",
        kind: :class,
        name: "Configuration",
        wide: wide,
        attributes: [
          %Member{name: entry},
          %Member{name: "user.home", stereotypes: ["system property"]}
        ]
      }
    end

    %Layout{boxes: [narrow]} = Layout.layout([node.(false)])
    %Layout{boxes: [wide]} = layout = Layout.layout([node.(true)])

    assert length(narrow.lines) > length(wide.lines)

    assert Enum.map(Enum.filter(wide.lines, &(&1.style == :member)), & &1.text) == [
             entry,
             "«system property» user.home"
           ]

    check_layout(layout)
  end

  test "shows named compartments with their titles, and counts each member once" do
    orders = %Member{name: "orders", element: "o", stereotypes: ["kafka"]}

    node = %Node{
      id: "api",
      kind: :interface,
      name: "Emitted events",
      stereotypes: ["interface"],
      sections: [
        {"publish", [%Member{name: "audit", element: "a", stereotypes: ["kafka"]}, orders]},
        {"listen", [orders]}
      ]
    }

    %Layout{boxes: [box]} = layout = Layout.layout([node])

    assert Enum.map(box.lines, &{&1.style, &1.text}) == [
             {:stereotype, "«interface»"},
             {:name, "Emitted events (2)"},
             {:stereotype, "publish"},
             {:member, "«kafka» audit"},
             {:member, "«kafka» orders"},
             {:stereotype, "listen"},
             {:member, "«kafka» orders"}
           ]

    assert length(box.separators) == 2
    check_layout(layout)
  end

  test "makes all behaviour boxes of a bean as high as the longest name needs" do
    long = "importOwnersFromLegacyPracticeManagementSystem"

    bean = %Node{
      id: "b",
      kind: :class,
      name: "Bean",
      element: "b",
      layers: ["spring"],
      representer: true,
      behaviours: [%Member{name: long, element: "m1"}, %Member{name: "run", element: "m2"}]
    }

    %Layout{boxes: [box]} = Layout.layout([bean])
    [a, b] = box.behaviours.items
    assert [a.line.text | Enum.map(a.continued, & &1.text)] |> Enum.join() == long <> "()"
    assert a.continued != [] and b.continued == []
    assert a.h == b.h
  end

  property "breaks text into lines that fit and keep all of it" do
    check all(
            text <- string(:printable, max_length: 300),
            max <- integer(2..60),
            indent <- integer(0..3),
            limit <- integer(1..12)
          ) do
      {lines, full} = Text.wrap(text, max, indent: indent, limit: limit)
      clean = Text.clean(text)
      [first | rest] = lines

      assert Text.columns(first) <= max
      assert Enum.all?(rest, &(Text.columns(&1) <= max(max - indent, 2)))
      assert length(lines) <= limit

      if full do
        assert full == clean and length(lines) == limit
        assert String.ends_with?(List.last(lines), "…")
      else
        no_spaces = &String.replace(&1, " ", "")
        assert no_spaces.(Enum.join(lines)) == no_spaces.(clean)
      end
    end
  end

  test "draws the inner diagram smaller by the scale" do
    child = %Node{id: "a", kind: :class, name: "A", element: "a"}
    other = %Node{id: "b", kind: :class, name: "B", element: "b"}

    parent = %Node{
      id: "p",
      kind: :package,
      name: "p",
      children: [child, other],
      edges: [%Edge{from: "a", to: "b", kind: :dependency}]
    }

    %Layout{boxes: [box]} = Layout.layout([parent])
    assert box.inner.scale == Layout.scale()
    assert [%Path{from: "a", to: "b", label: nil}] = box.paths
    [a, b] = box.children
    assert a.y > b.y, "the target of an edge is above its source"
  end

  test "shows a bean's behaviours and the contracts beside it, not the code it stands for" do
    bean = %Node{
      id: "bean",
      kind: :class,
      name: "bean",
      element: "bean",
      contracts: [%Member{name: "GET /owners", element: "e"}],
      behaviours: [
        %Member{
          name: "list",
          parameters: [],
          element: "m",
          uses: [%SdmapUml.Use{element: "e", name: "GET /owners", side: :in, start: true}]
        }
      ],
      representer: true
    }

    %Layout{boxes: [box]} = layout = Layout.layout([bean])
    assert Enum.map(box.lines, & &1.style) == [:name]
    assert check_layout(layout) == 1

    # The method is a behaviour of the box, its contract beside the bean,
    # not a line.
    assert [%{element: "m", kind: :operation, line: %{text: "list()"}}] = box.behaviours.items
    assert [%{element: "e"}] = box.regions.left.items
    refute Enum.any?(box.lines, &(&1.element == "e"))
  end

  describe "behaviours of a bean" do
    defp contract_use(name, side),
      do: %SdmapUml.Use{element: "e:" <> name, name: name, side: side, start: side == :in}

    defp bean(contracts, operations, attributes \\ []) do
      %Node{
        id: "bean",
        kind: :class,
        name: "OwnerService",
        element: "bean",
        behaviours:
          for(
            o <- operations,
            do: %Member{
              name: o,
              parameters: ["long"],
              type: "Owner",
              element: "m:" <> o,
              uses: for({c, ^o, side} <- contracts, do: contract_use(c, side))
            }
          ),
        attributes: attributes,
        representer: true
      }
    end

    # The frames right of the bean: title, contracts and whether a line
    # leads into each.
    defp frames(%Box{regions: %{right: right}}) do
      {frames, []} =
        Enum.map_reduce(right.groups, right.items, fn g, items ->
          {held, rest} = Enum.split(items, g.items)

          # Each contract lies in its frame, below the title.
          for c <- held do
            assert c.x >= g.x + @pad and c.x + c.w <= g.x + g.w - @pad
            assert c.y >= g.y + @lh + @pad and c.y + c.h <= g.y + g.h - @pad
          end

          {{g.title, Enum.map(held, & &1.name), g.line != nil}, rest}
        end)

      # Frames and contracts overlap nowhere.
      for list <- [right.groups, right.items], a <- list, b <- list, a != b do
        assert a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y
      end

      frames
    end

    defp grouped(contracts, operations) do
      %Layout{boxes: [box]} = layout = Layout.layout([bean(contracts, operations)])
      check_layout(layout)
      box
    end

    test "what they use lies in a frame for each set of behaviours that use the same" do
      box =
        grouped(
          for {c, os} <- [
                {"env", ~w(create change cancel track)},
                {"topic", ~w(create change)},
                {"file", ~w(create change)},
                {"mail", ~w(track)}
              ],
              o <- os do
            {c, o, :out}
          end,
          ~w(create change cancel track)
        )

      assert frames(box) == [
               {"Used by all 4", ["env"], true},
               {"Used by change, create", ["file", "topic"], true},
               {"Used by track", ["mail"], true}
             ]

      # In as few columns as keep them no higher than the behaviours, from
      # their top on.
      assert hd(box.regions.right.groups).y == box.behaviours.inner.y
      assert box.regions.right.items |> Enum.map(& &1.x) |> Enum.uniq() |> length() == 1
      # One behaviour needs no name.
      assert [{"Uses & effects", ["a", "b"], true}] =
               frames(grouped([{"a", "find", :out}, {"b", "find", :out}], ["find"]))
    end

    test "many contracts lie in up to three columns, small frames beside each other" do
      many = for i <- 1..12, do: {"t#{i + 10}", "find", :out}

      box =
        grouped(
          many ++ [{"log", "save", :out}, {"mail", "find", :out}, {"mail", "save", :out}],
          ~w(find save)
        )

      assert [{"Used by both", ["mail"], _}, {"Used by save", ["log"], _}, {_, _, _}] =
               frames(box)

      %{groups: [both, save, find], items: items} = box.regions.right
      assert items |> Enum.map(& &1.x) |> Enum.uniq() |> length() >= 3
      assert both.y == save.y and both.x + both.w < save.x and both.y + both.h <= find.y
    end

    test "a line into a frame never continues the one that leaves a behaviour" do
      for n <- 1..40, columns <- [1, 5] do
        ops = for i <- 1..4, do: "op#{i}"

        box =
          grouped(
            for(i <- 1..n, j <- 1..columns, do: {"c#{i}_#{j}", "op#{rem(i, 4) + 1}", :out}),
            ops
          )

        %{items: behaviours, inner: inner} = box.behaviours
        ports = for b <- behaviours, do: inner.y + b.y + div(b.h, 2)

        for %{line: [{_, y} | _]} <- box.regions.right.groups,
            port <- ports,
            do: assert(abs(y - port) > div(@pad, 2))
      end
    end

    test "what only code in front of them causes stands in a frame of its own, without a line" do
      ahead = fn use -> %{use | ahead: use.name in ~w(users log)} end

      layout = fn contracts ->
        node = bean(contracts, ["find", "save"])
        bs = for b <- node.behaviours, do: %{b | uses: Enum.map(b.uses, ahead)}
        %Layout{boxes: [box]} = layout = Layout.layout([%{node | behaviours: bs}])
        check_layout(layout)
        box
      end

      box = layout.([{"orders", "find", :out}, {"users", "find", :out}, {"users", "save", :out}])

      assert frames(box) == [
               {"Effects of code in front", ["users"], false},
               {"Used by find", ["orders"], true}
             ]

      # Alone, it is the only frame there.
      assert frames(layout.([{"log", "find", :out}])) == [
               {"Effects of code in front", ["log"], false}
             ]
    end

    test "lie in the bean in one column, by name" do
      node = bean([], ["save", "find", "count"])
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      assert %{frame: nil, inner: %{scale: 1}, items: items} = box.behaviours

      assert Enum.map(items, & &1.line.text) == [
               "count(long): Owner",
               "find(long): Owner",
               "save(long): Owner"
             ]

      assert Enum.map(items, & &1.element) == ["m:count", "m:find", "m:save"]
      # One below the other.
      assert [a, b, c] = items
      assert a.x == b.x and b.x == c.x and a.y < b.y and b.y < c.y
      # Without contracts, there are no regions.
      assert box.regions == nil and box.frame == nil
      # Their lines are no longer lines of the bean.
      assert Enum.all?(box.lines, &is_nil(&1.element))
    end

    test "from 7 on lie in one titled box, one below the other, at full size" do
      node = bean([], Enum.map(1..23, &"op#{String.pad_leading(Integer.to_string(&1), 2, "0")}"))
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      assert %{frame: %{title: %{text: "Behaviour (23)", style: :behaviours}}, inner: inner} =
               box.behaviours

      assert inner.scale == 1
      assert length(box.behaviours.items) == 23
      assert length(box.behaviours.items |> Enum.map(& &1.y) |> Enum.uniq()) == 23
    end

    test "come after the state" do
      state = [
        %Member{name: "pageSize", type: "int", visibility: "-", properties: ["get", "set"]}
      ]

      %Layout{boxes: [box]} = layout = Layout.layout([bean([], ["find"], state)])
      check_layout(layout)

      assert %{y: y, h: h} = box.state
      assert [_, sep] = box.separators
      assert sep == y + h
      assert Enum.any?(box.lines, &(&1.text == "-pageSize: int {get; set}"))
      assert box.behaviours.inner.y > y + h
    end

    test "have their contracts beside the bean, each once, with ports" do
      contracts = [
        {"GET /owners", "find", :in},
        {"owners", "find", :in},
        {"owners", "save", :in},
        {"owners", "save", :out},
        {"audit", "save", :out}
      ]

      node = bean(contracts, ["save", "find"])
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      %{left: left, right: right} = box.regions
      # Left of the bean, right of it, and the bean between them.
      assert left.x + left.w < box.frame.x
      assert box.frame.x + box.frame.w < right.x
      assert right.x + right.w <= box.w
      assert Enum.all?(box.lines, &(&1.x >= box.frame.x))

      # Each contract once per side, with the behaviours that use it.
      assert Enum.map(left.items, &{&1.name, &1.users}) == [
               {"GET /owners", [0]},
               {"owners", [0, 1]}
             ]

      assert Enum.map(right.items, & &1.name) |> Enum.sort() == ["audit", "owners"]

      # Ports on the side of each contract, in the order of the contracts.
      [find, save] = box.behaviours.items
      assert Enum.map(find.ports, & &1.element) == ["e:GET /owners", "e:owners"]
      assert [%{y: y1}, %{y: y2}] = find.ports
      assert y1 < y2
      assert Enum.map(save.ports, & &1.element) == ["e:owners"]
      # What a behaviour uses has a frame instead of ports.
      assert [%{users: [1], items: 2}] = right.groups
    end

    test "take many contracts of one side in through one port, over a bus" do
      contracts = Enum.map(1..8, &{"topic#{&1}", "listen", :in})
      node = bean(contracts, ["listen"])
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      [listen] = box.behaviours.items
      # More than six on the left share one port in the middle, on a bus.
      assert length(listen.ports) == 8
      assert listen.ports |> Enum.map(& &1.y) |> Enum.uniq() |> length() == 1
      assert Enum.all?(listen.ports, & &1.bus)
      assert hd(listen.ports).y == listen.y + div(listen.h, 2)

      # Two keep a port each.
      node = bean(Enum.take(contracts, 2), ["listen"])
      %Layout{boxes: [%{behaviours: %{items: [listen]}}]} = Layout.layout([node])
      assert [%{y: y1, bus: false}, %{y: y2, bus: false}] = listen.ports
      assert y1 < y2
    end

    test "keep the ports of their contracts within their own height" do
      contracts = Enum.map(1..24, &{"topic#{&1}", "listen", :in})
      node = bean(contracts, ["listen", "replay"])
      %Layout{boxes: [box]} = Layout.layout([node])

      for item <- box.behaviours.items, port <- item.ports do
        assert port.y >= item.y and port.y <= item.y + item.h
      end
    end

    test "lie next to the others that use the same contracts, then by name" do
      contracts = [{"owners", "zap", :in}, {"audit", "bump", :out}, {"owners", "copy", :out}]
      node = bean(contracts, ["apply", "bump", "copy", "zap"])
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      names = Enum.map(box.behaviours.items, & &1.element)
      assert names == ["m:bump", "m:copy", "m:zap", "m:apply"]
    end

    test "have each contract beside the behaviours that use it, if there is room" do
      ops = Enum.map(1..8, &"op#{&1}")
      node = bean([{"first", "op1", :in}, {"last", "op8", :in}], ops)
      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)

      %{left: %{items: [first, last]}} = box.regions
      [one, eight] = Enum.filter(box.behaviours.items, &(&1.ports != []))
      [%{y: y1}] = one.ports
      [%{y: y8}] = eight.ports
      middle = fn c -> c.y + div(c.h, 2) end
      scale = box.behaviours.inner.scale
      top = box.behaviours.inner.y
      assert abs(middle.(first) - (top + div(y1, scale))) <= @lh
      assert abs(middle.(last) - (top + div(y8, scale))) <= @lh
    end

    test "have a title on each side" do
      node = bean([{"GET /owners", "find", :in}, {"owners", "find", :out}], ["find"])
      %Layout{boxes: [box]} = Layout.layout([node])
      assert {box.regions.left.title, box.regions.right.title} == {"Triggers", "Uses & effects"}
    end

    test "show the response of an operation right below its request, with its structure" do
      message = fn op, name, back, structure ->
        %SdmapUml.Use{
          element: "e:" <> name,
          name: name,
          side: :in,
          shape: "message",
          start: not back,
          back: back,
          operation: "op:" <> op,
          structure: structure
        }
      end

      uses = %{
        "find" => [
          message.("find", "AReply", true, "p.AReply"),
          message.("find", "FindRequest", false, "p.FindRequest")
        ],
        "save" => [
          message.("save", "SaveReply", true, nil),
          message.("save", "SaveRequest", false, "p.SaveRequest")
        ]
      }

      node = %{
        bean([], ["find", "save"])
        | behaviours:
            for(
              o <- ["find", "save"],
              do: %Member{name: o, parameters: [], element: "m:" <> o, uses: uses[o]}
            )
      }

      %Layout{boxes: [box]} = layout = Layout.layout([node])
      check_layout(layout)
      items = box.regions.left.items

      assert Enum.map(items, & &1.name) == ["FindRequest", "AReply", "SaveRequest", "SaveReply"]

      # Each response right below its request, higher by a body for its
      # structure.
      [find_q, find_r, save_q, save_r] = items
      assert find_r.y > find_q.y + find_q.h and save_r.y > save_q.y + save_q.h
      assert find_r.h - save_r.h == 2 * @lh + @pad
      assert find_q.h == save_q.h

      # Each behaviour has a port for each of its messages.
      [find, save] = box.behaviours.items
      assert Enum.map(find.ports, & &1.index) |> Enum.sort() == [0, 1]
      assert Enum.map(save.ports, & &1.index) |> Enum.sort() == [2, 3]
    end

    test "regions do not depend on the order of the uses" do
      contracts = [
        {"b", "find", :in},
        {"a", "find", :in},
        {"c", "save", :out},
        {"d", "save", :out}
      ]

      %Layout{boxes: [one]} = Layout.layout([bean(contracts, ["save", "find"])])
      %Layout{boxes: [two]} = Layout.layout([bean(Enum.reverse(contracts), ["find", "save"])])
      assert one == two
    end

    test "are left out of a bean without any" do
      %Layout{boxes: [box]} = Layout.layout([bean([], [])])
      assert box.behaviours == nil and box.state == nil
    end
  end

  describe "a component" do
    setup do
      part = fn id, row ->
        %Node{
          id: id,
          kind: :package,
          name: id,
          row: row,
          children: [%Node{id: id <> "/c", kind: :class, name: "C"}]
        }
      end

      interface = fn id, port ->
        %Node{id: id, kind: :interface, name: id, port: port, attributes: [%Member{name: "m"}]}
      end

      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [
          interface.("api", :provided),
          interface.("events", :provided),
          part.("web", :entry),
          part.("services", :core),
          part.("components", :core),
          part.("persistence", :data),
          part.("code", nil),
          interface.("db", :required),
          interface.("config", :required),
          interface.("env", :required)
        ],
        edges: [
          %Edge{from: "web", to: "api", kind: :realization},
          %Edge{from: "web", to: "services", kind: :dependency, labels: ["call"]},
          %Edge{from: "services", to: "persistence", kind: :dependency, labels: ["call"]},
          %Edge{from: "services", to: "components", kind: :event, labels: ["OrderPlaced"]},
          %Edge{from: "services", to: "events", kind: :dependency, labels: ["publishes"]},
          %Edge{from: "services", to: "config", kind: :dependency, labels: ["read", "requires"]},
          %Edge{from: "services", to: "env", kind: :dependency, labels: ["requires"]},
          %Edge{from: "services", to: "db", kind: :dependency, labels: ["reads"]},
          %Edge{from: "persistence", to: "db", kind: :dependency, labels: ["reads", "writes"]},
          %Edge{from: "persistence", to: "config", kind: :dependency, labels: ["read"]},
          %Edge{from: "web", to: "config", kind: :dependency, labels: ["read"]},
          %Edge{from: "code", to: "db", kind: :dependency, labels: ["maps"]},
          %Edge{from: "services", to: "code", kind: :dependency, labels: ["call"]},
          %Edge{from: "config", to: "env", kind: :dependency, labels: ["binds"]}
        ]
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      [box: box, layout: layout]
    end

    test "lays out its parts in rows and its interfaces as ports", %{box: box, layout: layout} do
      check_layout(layout)
      at = Map.new(box.children, &{&1.id, &1})

      assert at["web"].y < at["services"].y and at["services"].y == at["components"].y
      assert at["services"].y < at["persistence"].y and at["persistence"].y < at["code"].y
      # Each part is as wide as its content needs, not as its row's
      # neighbours: the rows are not stretched to one block.
      assert at["web"].w < at["services"].w + at["components"].w
      assert at["web"].w != at["persistence"].w

      # The interfaces lie outside the frame, as cards beside their ports.
      for id <- ~w(api events db config env), do: assert(at[id].x < 0 or at[id].x > box.inner.w)
    end

    test "keeps each part as high as its own content", %{box: box} do
      at = Map.new(box.children, &{&1.id, &1})
      # Services and components share a row; the lower one is not
      # stretched to the height of the other.
      assert at["services"].y == at["components"].y
      assert at["services"].h != at["components"].h
    end

    test "joins each port to the part that uses its interface most", %{box: box} do
      main = for p <- box.ports, not p.secondary, into: %{}, do: {p.node, p}
      delegations = for %Path{kind: :delegation} = p <- box.paths, do: p

      to = fn id, secondary ->
        for p <- delegations,
            p.secondary == secondary,
            p.from == id or p.to == id,
            do: {p.from, p.to}
      end

      assert to.("api", false) == [{"api", "web"}]
      assert to.("events", false) == [{"events", "services"}]
      assert to.("db", false) == [{"persistence", "db"}]
      # A supporting part has its delegation as the parts in the rows do.
      assert Enum.sort(to.("db", true)) == [{"code", "db"}, {"services", "db"}]
      assert to.("config", false) == [{"services", "config"}]
      assert Enum.sort(to.("config", true)) == [{"persistence", "config"}, {"web", "config"}]

      assert main["config"].note.text == "+2 more"
      assert main["db"].note.text == "+2 more"
      assert main["env"].note == nil
      assert length(for p <- box.ports, p.node == "config", do: p) == 3
    end

    test "draws edges between parts, those between interfaces are relations", %{box: box} do
      drawn =
        for %Path{kind: kind} = p <- box.paths, kind != :delegation, do: {p.from, p.to, kind}

      assert Enum.sort(drawn) == [
               {"services", "code", :dependency},
               {"services", "components", :event},
               {"services", "persistence", :dependency},
               {"web", "services", :dependency}
             ]

      assert Enum.sort(for r <- box.relations, do: {r.from, r.to}) == [{"config", "env"}]
    end

    test "nests its lines instead of crossing them", %{box: box} do
      segments =
        for p <- box.paths, [a, b] <- Enum.chunk_every(p.points, 2, 1, :discard), do: {p, a, b}

      crossings =
        for {p, a, b} <- segments,
            {q, c, d} <- segments,
            p != q,
            proper_cross?(a, b, c, d),
            do: {p.from, p.to, q.from, q.to}

      assert crossings == []
    end
  end

  describe "a large, densely packed component" do
    setup do
      part = fn id, row ->
        %Node{
          id: id,
          kind: :package,
          name: id,
          row: row,
          children: [%Node{id: id <> "/c", kind: :class, name: "C"}]
        }
      end

      interface = fn id, port ->
        %Node{id: id, kind: :interface, name: id, port: port, attributes: [%Member{name: "m"}]}
      end

      parts =
        for {row, ids} <- [
              entry: ~w(web grpc jobs),
              core: ~w(orders billing shipping),
              data: ~w(repos caches),
              nil: ~w(setup code files)
            ],
            id <- ids,
            do: part.(id, row)

      provided = for i <- 1..5, do: interface.("in#{i}", :provided)
      required = for i <- 1..6, do: interface.("out#{i}", :required)

      # Every part uses some interfaces on each side, so that delegations
      # leave sides and bottoms of parts in every row.
      uses =
        for {p, k} <- Enum.with_index(parts),
            {i, j} <- Enum.with_index(provided ++ required),
            rem(k + j, 3) == 0,
            do: %Edge{from: p.id, to: i.id, kind: :dependency, labels: ["use"]}

      calls =
        for [a, b] <- Enum.chunk_every(Enum.filter(parts, & &1.row), 2, 1, :discard),
            do: %Edge{from: a.id, to: b.id, kind: :dependency, labels: ["call"]}

      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: provided ++ parts ++ required,
        edges: uses ++ calls
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      [box: box, layout: layout]
    end

    test "follows the drawing rules", %{layout: layout} do
      check_layout(layout)
    end

    test "keeps parallel lines a track apart", %{box: box} do
      assert for({p, q} <- close_lines(box), do: {p.from, p.to, q.from, q.to}) == []
    end

    test "gives each inner port room of its own", %{box: box} do
      parts =
        Enum.reject(box.children, &(&1.inner == nil and &1.ports == [] and &1.kind == :interface))

      parts = Enum.filter(parts, &(&1.x >= 0 and &1.x < box.inner.w))

      circles =
        for part <- parts, p <- part.ports, do: {part.id, part.x + p.cx, part.y + p.cy, p.r}

      for {id, cx, cy, r} <- circles, other <- parts, other.id != id do
        {x, y, w, h} = rect(other)

        refute cx + r > x and cx - r < x + w and cy + r > y and cy - r < y + h,
               "inner port of #{id} on #{other.id}"
      end

      for {a, i} <- Enum.with_index(circles), {b, j} <- Enum.with_index(circles), i < j do
        {_, ax, ay, r} = a
        {_, bx, by, _} = b

        assert abs(ax - bx) >= 2 * r + @pad or abs(ay - by) >= 2 * r + @pad,
               "inner ports #{elem(a, 0)} and #{elem(b, 0)} too close"
      end
    end

    test "runs no delegation through a part", %{box: box} do
      parts = Enum.filter(box.children, &(&1.x >= 0 and &1.x < box.inner.w))

      for %Path{kind: :delegation} = p <- box.paths,
          [{x1, y1}, {x2, y2}] <- Enum.chunk_every(p.points, 2, 1, :discard),
          part <- parts do
        {x, y, w, h} = rect(part)

        through =
          min(x1, x2) < x + w and max(x1, x2) > x and min(y1, y2) < y + h and max(y1, y2) > y

        refute through, "delegation #{p.from} → #{p.to} through #{part.id}"
      end
    end
  end

  # In a component, a delegation keeps a track apart from parallel lines
  # (up to its rounding to the component's units) and runs through no
  # part.
  defp check_spacing(%Box{} = b, parts) do
    b
    |> close_lines()
    |> Enum.filter(fn {p, q} -> :delegation in [p.kind, q.kind] end)
    |> Enum.each(fn {p, q} -> flunk("#{p.from} → #{p.to} close beside #{q.from} → #{q.to}") end)

    for %Path{kind: :delegation} = p <- b.paths,
        [{x1, y1}, {x2, y2}] <- Enum.chunk_every(p.points, 2, 1, :discard),
        part <- parts do
      {x, y, w, h} = rect(part)

      through =
        min(x1, x2) < x + w and max(x1, x2) > x and min(y1, y2) < y + h and max(y1, y2) > y

      refute through, "delegation #{p.from} → #{p.to} through #{part.id}"
    end
  end

  # The pairs of lines of a box with parallel segments closer than a track
  # (up to the rounding of a delegation to the component's units) where
  # they run side by side. Horizontal segments by their y, vertical ones
  # by their x: only neighbours in that order can be close.
  defp close_lines(%Box{} = b) do
    track = Layout.line_height() + @pad - Layout.scale() + 1

    segments =
      for {p, n} <- Enum.with_index(b.paths),
          [{x1, y1}, {x2, y2}] <- Enum.chunk_every(p.points, 2, 1, :discard),
          do: {n, p, x1, y1, x2, y2}

    horizontal =
      for {n, p, x1, y, x2, y} <- segments, x1 != x2, do: {y, min(x1, x2), max(x1, x2), n, p}

    vertical =
      for {n, p, x, y1, x, y2} <- segments, y1 != y2, do: {x, min(y1, y2), max(y1, y2), n, p}

    Enum.flat_map([horizontal, vertical], fn list ->
      list
      |> Enum.sort_by(&{elem(&1, 0), elem(&1, 3), elem(&1, 1)})
      |> close_pairs(track)
    end)
  end

  defp close_pairs([], _track), do: []

  defp close_pairs([{at, a, b, n, p} | rest], track) do
    found =
      rest
      |> Enum.take_while(fn {at2, _, _, _, _} -> at2 - at < track end)
      |> Enum.filter(fn {at2, a2, b2, n2, _} ->
        n2 != n and at2 != at and min(b, b2) > max(a, a2)
      end)
      |> Enum.map(fn {_, _, _, _, q} -> {p, q} end)

    found ++ close_pairs(rest, track)
  end

  describe "the ports of an interface that several rows use" do
    setup do
      part = fn id, row, uses ->
        %Node{
          id: id,
          kind: :package,
          name: id,
          row: row,
          children: [
            %Node{
              id: id <> "/c",
              kind: :class,
              name: "C",
              element: id <> "-class",
              operations: [%Member{name: "run", element: id <> "-run"}]
            }
          ],
          behaviours: Enum.map(uses, &%Member{name: &1, element: &1})
        }
      end

      keys = for k <- ~w(k1 k2 k3 k4), do: %Member{name: k, element: k}

      config = %Node{
        id: "config",
        kind: :interface,
        name: "Configuration",
        port: :required,
        attributes: keys,
        users: %{"k1" => ["services-run"], "k2" => ["services-class"], "k3" => ["jobs-run"]}
      }

      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [
          part.("jobs", :entry, []),
          part.("services", :core, []),
          part.("persistence", :data, []),
          config
        ],
        edges: [
          %Edge{from: "jobs", to: "config", kind: :dependency, labels: ["read"]},
          %Edge{from: "services", to: "config", kind: :dependency, labels: ["read"]},
          %Edge{from: "persistence", to: "config", kind: :dependency, labels: ["read"]}
        ]
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      [box: box, layout: layout]
    end

    test "give each row its share of the entries, the main port to the row that uses most",
         %{box: box, layout: layout} do
      check_layout(layout)
      ports = for p <- box.ports, p.node == "config", do: p
      [main] = Enum.reject(ports, & &1.secondary)

      main_part =
        Enum.find_value(box.paths, fn p ->
          p.kind == :delegation and not p.secondary and p.from
        end)

      assert main_part == "services"
      assert main.share.text == "2 of 4"
      assert main.note.text == "+2 more"
      # Persistence uses none of the entries: no share to show.
      assert ports
             |> Enum.filter(& &1.secondary)
             |> Enum.map(&(&1.share && &1.share.text))
             |> Enum.sort() == [nil, "1 of 4"]
    end
  end

  describe "the lines between two parts" do
    # Services emits the events A and B and calls Components, which emits
    # C back to Services; Web calls Services.
    setup do
      part = fn id, row ->
        %Node{
          id: id,
          kind: :package,
          name: id,
          row: row,
          children: [%Node{id: id <> "/c", kind: :class, name: "C"}]
        }
      end

      edges = [
        %Edge{from: "web", to: "services", kind: :dependency, labels: ["call"]},
        %Edge{from: "services", to: "components", kind: :event, labels: ["A", "B"]},
        %Edge{from: "components", to: "services", kind: :event, labels: ["C"]},
        %Edge{from: "services", to: "components", kind: :dependency, labels: ["call"]}
      ]

      component = fn edges ->
        %Node{
          id: "app",
          kind: :component,
          name: "app",
          element: "app",
          children: [part.("web", :entry), part.("services", :core), part.("components", :core)],
          edges: edges
        }
      end

      %Layout{boxes: [box]} = layout = Layout.layout([component.(edges)])
      [box: box, layout: layout, edges: edges, component: component]
    end

    defp between(box, a, b) do
      for p <- box.paths, Enum.sort([p.from, p.to]) == Enum.sort([a, b]), do: p
    end

    defp shown_at(paths, level),
      do: for(%Path{levels: {lo, hi}} = p <- paths, lo <= level, level <= hi, do: p)

    test "are one line from afar, one per kind nearer and one per event nearest", %{
      box: box,
      layout: layout
    } do
      check_layout(layout)
      paths = between(box, "services", "components")

      assert paths |> Enum.map(&{&1.from, &1.kind, &1.levels, &1.single}) |> Enum.sort() == [
               {"components", :bundle, {0, 0}, false},
               {"components", :event, {1, 2}, true},
               {"services", :dependency, {1, 2}, false},
               {"services", :event, {1, 1}, false},
               {"services", :event, {2, 2}, true},
               {"services", :event, {2, 2}, true}
             ]

      [bundle] = for %Path{kind: :bundle} = p <- paths, do: p
      assert bundle.label.full == "C, call, 2 events"

      # On each level the lines stand for every link between the parts.
      assert length(shown_at(paths, 0)) == 1
      assert length(shown_at(paths, 1)) == 3
      assert length(shown_at(paths, 2)) == 4

      # A line between parts without others between them is drawn on all
      # levels.
      assert [%Path{levels: {0, 2}, single: false}] = between(box, "web", "services")
    end

    test "run side by side in one corridor, a track apart on each level", %{box: box} do
      paths = between(box, "services", "components")

      for level <- 0..2 do
        assert close_lines(%{box | paths: shown_at(paths, level)}) == []
      end

      # Their corridor is one route, and they split where the lines are
      # at least that far apart.
      assert paths |> Enum.map(& &1.split) |> Enum.uniq() |> length() == 1
    end

    test "for one event carry its class beside them, smaller, between the parts", %{
      edges: edges,
      component: component
    } do
      class = %Node{
        id: "A-class",
        kind: :class,
        name: "A",
        element: "A-class",
        attributes: [%Member{name: "orderId", type: "long"}]
      }

      edges =
        Enum.map(edges, fn
          %Edge{labels: ["A", "B"]} = e -> %{e | types: %{"A" => class}}
          e -> e
        end)

      %Layout{boxes: [box]} = layout = Layout.layout([component.(edges)])
      check_layout(layout)
      at = Map.new(box.children, &{&1.id, &1})

      assert [%Path{card: card} = path] = for(p <- box.paths, p.card, do: p)
      assert path.single and path.levels == {2, 2}
      assert card.box.id == "A-class#event:services>components"
      assert card.scale >= 2
      assert card.w == ceil(card.box.w / card.scale) and card.h == ceil(card.box.h / card.scale)

      # Above its line, in the gap between the two parts.
      [{_, y} | _] = path.points
      assert card.y + card.h < y
      assert card.x >= at["services"].x + at["services"].w
      assert card.x + card.w <= at["components"].x
    end

    test "do not depend on the order of the edges", %{edges: edges, component: component} do
      layouts =
        for order <- [edges, Enum.reverse(edges), Enum.sort_by(edges, & &1.labels)] do
          Layout.layout([component.(order)])
        end

      assert layouts |> Enum.uniq() |> length() == 1
    end

    test "end in ports that lead on to the beans with the event's contracts" do
      use = fn name, side ->
        %SdmapUml.Use{element: name, name: name, side: side, start: side == :in, shape: "channel"}
      end

      bean = fn id, uses ->
        %Node{
          id: id,
          kind: :class,
          name: id,
          element: id,
          behaviours: [%Member{name: "run", parameters: [], element: id <> "-run", uses: uses}],
          representer: true
        }
      end

      web = %Node{
        id: "web",
        kind: :package,
        name: "Web",
        row: :entry,
        children: [bean.("ctrl", [use.("Placed", :out)])]
      }

      services = %Node{
        id: "services",
        kind: :package,
        name: "Services",
        row: :core,
        children: [bean.("shop", [use.("Placed", :in)]), bean.("other", [use.("x", :in)])]
      }

      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [web, services],
        edges: [%Edge{from: "web", to: "services", kind: :event, labels: ["Placed"]}]
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      check_layout(layout)
      assert [%Path{kind: :event, single: true}] = box.paths
      parts = Map.new(box.children, &{&1.id, &1})

      # The emitting part leads from its socket to the bean that emits the
      # event, the consuming part from its ball to the bean that consumes
      # it; viewers show these lines only once the beans can be read.
      assert [%{kind: :required, element: "ctrl", line: true} = out] = parts["web"].feeds
      assert [%{kind: :provided, element: "shop", line: true} = into] = parts["services"].feeds

      # Each starts where the line between the parts ends.
      [path] = box.paths

      at = fn %Box{inner: i} = part, {x, y} ->
        {(x - part.x - i.x) * i.scale, (y - part.y - i.y) * i.scale}
      end

      assert hd(out.points) == at.(parts["web"], hd(path.points))
      assert hd(into.points) == at.(parts["services"], List.last(path.points))
    end

    test "that end on the side of a part away from its beans' ports cross over within it" do
      use = fn name, side ->
        %SdmapUml.Use{element: name, name: name, side: side, start: side == :in, shape: "channel"}
      end

      bean = fn id, uses ->
        %Node{
          id: id,
          kind: :class,
          name: id,
          element: id,
          behaviours: [%Member{name: "run", parameters: [], element: id <> "-run", uses: uses}],
          representer: true
        }
      end

      events = for i <- 1..6, do: "E#{i}"

      # The third bean calls the other two, which lie side by side.
      part = fn id, [one, two, three] = beans ->
        calls = for b <- [one, two], do: %Edge{from: three.id, to: b.id, kind: :call}
        %Node{id: id, kind: :package, name: id, row: :core, children: beans, edges: calls}
      end

      # B emits six events to A, both in one row: whichever lies left, one
      # of them meets the line on the side away from its trunk. Other beans
      # in each part lie in the way of some of the lines.
      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [
          part.("a", [
            bean.("in", Enum.map(events, &use.(&1, :in))),
            bean.("a2", [use.("x", :in)]),
            bean.("a3", [use.("y", :in)])
          ]),
          part.("b", [
            bean.("out", Enum.map(events, &use.(&1, :out))),
            bean.("b2", [use.("x", :out)]),
            bean.("b3", [use.("y", :out)])
          ])
        ],
        edges: [%Edge{from: "b", to: "a", kind: :event, labels: events}]
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      check_layout(layout)
      parts = Map.new(box.children, &{&1.id, &1})
      assert length(parts["a"].feeds) == 6 and length(parts["b"].feeds) == 6

      # Each line takes a lane of its own up the side it meets the part on.
      for id <- ["a", "b"] do
        lanes = for f <- parts[id].feeds, {x, _} = Enum.at(f.points, 1), do: x
        assert lanes |> Enum.uniq() |> length() == 6
      end

      # Some go around the bean beside theirs, a lane each in the gaps and
      # well clear of the beans.
      around =
        for id <- ["a", "b"], f <- parts[id].feeds, length(f.points) > 6, do: {parts[id], f}

      assert length(around) >= 2

      for {part, f} <- around,
          [a, b] <- Enum.chunk_every(f.points, 2, 1, :discard),
          other <- part.children,
          other.element != f.element do
        clear = 2 * @pad

        near = %{
          x: other.x - clear,
          y: other.y - clear,
          w: other.w + 2 * clear,
          h: other.h + 2 * clear
        }

        refute through?(a, b, near), "the line to #{f.element} runs close by #{other.id}"
      end

      corners = for {_, f} <- around, do: Enum.at(f.points, -3)
      assert corners |> Enum.uniq() |> length() == length(around)
    end
  end

  describe "the lines from a part's ports into it" do
    # Web serves GET /a and POST /a; in Services, Shop listens on orders
    # and Repo writes the table orders, which Shop also reaches through
    # calls (deep). Audit and Shop lie side by side above Repo, so the line
    # to Audit goes round Shop. Each line ends at a port of the bean, which
    # leads on to the contracts.
    setup do
      use = fn element, side, opts ->
        struct(
          %SdmapUml.Use{element: element, name: element, side: side, start: side == :in},
          opts
        )
      end

      bean = fn id, uses ->
        %Node{
          id: id,
          kind: :class,
          name: id,
          element: id,
          behaviours: [%Member{name: "run", parameters: [], element: id <> "-run", uses: uses}],
          representer: true
        }
      end

      web = %Node{
        id: "web",
        kind: :package,
        name: "Web",
        row: :entry,
        children: [
          bean.("ctrl", [
            use.("GET /a", :in, []),
            use.("POST /a", :in, []),
            use.("other", :in, [])
          ])
        ]
      }

      services = %Node{
        id: "services",
        kind: :package,
        name: "Services",
        row: :core,
        children: [
          bean.("audit", [use.("audit", :in, [])]),
          bean.("shop", [
            use.("orders", :in, []),
            use.("t:orders", :out, shape: "table", deep: true)
          ]),
          bean.("repo", [use.("t:orders", :out, shape: "table")])
        ],
        edges: [
          %Edge{from: "shop", to: "repo", kind: :dependency, labels: ["call"]},
          %Edge{from: "audit", to: "repo", kind: :dependency, labels: ["call"]}
        ]
      }

      api = %Node{
        id: "api",
        kind: :interface,
        name: "HTTP API",
        port: :provided,
        operations: [
          %Member{name: "GET /a", element: "GET /a"},
          %Member{name: "POST /a", element: "POST /a"}
        ]
      }

      events = %Node{
        id: "events",
        kind: :interface,
        name: "Consumed events",
        port: :provided,
        contracts: [
          %Member{name: "orders", element: "orders"},
          %Member{name: "audit", element: "audit"}
        ]
      }

      table = %Node{id: "t", kind: :table, name: "orders", element: "t:orders"}
      db = %Node{id: "db", kind: :package, name: "Database", port: :required, children: [table]}

      component = %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [api, events, web, services, db],
        edges: [
          %Edge{from: "web", to: "api", kind: :realization},
          %Edge{from: "services", to: "events", kind: :dependency, labels: ["listens"]},
          %Edge{from: "services", to: "db", kind: :dependency, labels: ["writes"]},
          %Edge{from: "web", to: "services", kind: :dependency, labels: ["call"]}
        ]
      }

      %Layout{boxes: [box]} = layout = Layout.layout([component])
      [box: box, layout: layout]
    end

    test "lead from each inner port to a port of each bean behind it, and on to its contracts",
         %{box: box, layout: layout} do
      check_layout(layout)
      parts = Map.new(box.children, &{&1.id, &1})

      targets = fn part ->
        for f <- parts[part].feeds, do: {f.node, f.kind, f.element}
      end

      assert Enum.sort(targets.("web")) == [{"api", :provided, "ctrl"}]

      # Shop reaches the table only through calls: Repo has the line.
      assert Enum.sort(targets.("services")) == [
               {"db", :required, "repo"},
               {"events", :provided, "audit"},
               {"events", :provided, "shop"}
             ]

      beans = for part <- Map.values(parts), b <- part.children, into: %{}, do: {b.id, b}

      contracts = fn bean ->
        for f <- beans[bean].feeds, do: {f.node, f.kind, f.element}
      end

      assert Enum.sort(contracts.("ctrl")) == [
               {"api", :provided, "GET /a"},
               {"api", :provided, "POST /a"}
             ]

      assert contracts.("repo") == [{"db", :required, "t:orders"}]
      assert contracts.("shop") == [{"events", :provided, "orders"}]

      # A bean's port lies on the side of its kind, sized like any port in
      # its own units.
      [port] = beans["repo"].ports
      assert port.bean and port.inner and port.kind == :required
      assert port.x == beans["repo"].w and port.cx > port.x
      [port] = beans["shop"].ports
      assert port.kind == :provided and port.x == 0 and port.cx < 0
    end

    test "run beside the inner diagram on a trunk per port, and round beans in the way", %{
      box: box
    } do
      services = Enum.find(box.children, &(&1.id == "services"))
      at = Map.new(services.children, &{&1.id, &1})
      # Audit and Shop share a layer: one of them lies in the way of the
      # other's line, which turns into the gap above them.
      assert at["audit"].y == at["shop"].y
      [left, right] = Enum.sort_by([at["audit"], at["shop"]], & &1.x)

      feed = Enum.find(services.feeds, &(&1.element == right.id))

      assert length(feed.points) > 4
      assert Enum.any?(feed.points, fn {_, y} -> y < left.y end)

      # Trunks of the two sides lie outside the inner diagram.
      xs = fn kind ->
        for f <- services.feeds,
            f.kind == kind,
            [{x, y1}, {x, y2}] <- Enum.chunk_every(f.points, 2, 1, :discard),
            y1 != y2,
            do: x
      end

      assert Enum.any?(xs.(:provided), &(&1 < 0))
      assert Enum.any?(xs.(:required), &(&1 > services.inner.w))
    end
  end

  # Where contracts lie right of its own, a line comes from above, between
  # two rows; else from the right.
  defp check_right_end({x, y}, item, items) do
    if Enum.any?(items, &(&1.y == item.y and &1.x > item.x)),
      do: assert(y == item.y and x > item.x and x < item.x + item.w),
      else: assert(x == item.x + item.w and y > item.y and y < item.y + item.h)
  end

  # A line from an inner port of a part: it starts where the port meets
  # the part's border, runs in horizontal and vertical segments through no
  # box but, at its end, its own bean, and ends where the bean's port for
  # its interface meets the bean; its glyph end lies at that port's ball or
  # socket. A line in a bean runs from the bean's port inside the bean to
  # its contract, through no other one.
  defp check_feed(%Box{inner: nil} = bean, feed) do
    port = Enum.find(bean.ports, &(&1.bean and &1.node == feed.node))
    assert hd(feed.points) == {port.x, port.y}
    assert feed.glyph == nil
    side = if feed.kind == :provided, do: :left, else: :right
    item = Enum.find(bean.regions[side].items, &(&1.element == feed.element and not &1.deep))
    {ex, ey} = List.last(feed.points)

    if side == :left do
      assert ex == item.x and ey > item.y and ey < item.y + item.h
    else
      check_right_end({ex, ey}, item, bean.regions.right.items)
    end

    for [p, q] <- Enum.chunk_every(feed.points, 2, 1, :discard), c <- bean.regions[side].items do
      refute through?(p, q, c), "the line of #{item.name} runs through #{c.name}"
    end

    check_within(feed.points, bean)
  end

  defp check_feed(%Box{inner: inner} = part, feed) do
    # A line from the end of a line between parts starts where that line
    # ends (see the tests of those lines), any other at the part's port.
    if not Map.get(feed, :line, false) do
      port = Enum.find(part.ports, &(&1.node == feed.node))

      assert hd(feed.points) ==
               {(port.x - inner.x) * inner.scale, (port.y - inner.y) * inner.scale}
    end

    bean = Enum.find(part.children, &(&1.element == feed.element))
    bean_port = Enum.find(bean.ports, &(&1.bean and &1.node == feed.node))
    {ex, ey} = List.last(feed.points)
    assert {ex, ey} == {bean.x + bean_port.x, bean.y + bean_port.y}

    assert feed.glyph ==
             {bean.x + bean_port.cx + if(feed.kind == :provided, do: -bean_port.r, else: 0), ey}

    segments = Enum.chunk_every(feed.points, 2, 1, :discard)
    assert Enum.all?(segments, fn [{x1, y1}, {x2, y2}] -> x1 == x2 or y1 == y2 end)
    others = Enum.reject(part.children, &(&1.id == bean.id))

    check_in_part(feed, part)

    # It keeps clear of the other beans: a padding away from them.
    for [a, b] <- segments, other <- others do
      near = %{x: other.x - @pad, y: other.y - @pad, w: other.w + 2 * @pad, h: other.h + 2 * @pad}
      refute through?(a, b, near), "the line to #{feed.element} runs through or by #{other.id}"
    end
  end

  # A line from a part's port to a bean stays inside the part.
  defp check_in_part(feed, %Box{inner: inner} = part) do
    {left, top} = {-inner.x * inner.scale, -inner.y * inner.scale}
    {right, bottom} = {(part.w - inner.x) * inner.scale, (part.h - inner.y) * inner.scale}

    for {x, y} <- feed.points do
      assert x >= left and x <= right and y >= top and y <= bottom,
             "the line to #{feed.element} leaves #{part.id}"
    end
  end

  # A line in a bean stays inside the bean, in horizontal and vertical
  # segments.
  defp check_within(points, bean) do
    for {x, y} <- points, do: assert(x >= 0 and x <= bean.w and y >= 0 and y <= bean.h)
    segments = Enum.chunk_every(points, 2, 1, :discard)
    assert Enum.all?(segments, fn [{x1, y1}, {x2, y2}] -> x1 == x2 or y1 == y2 end)
  end

  # Whether a horizontal or vertical segment runs through a box.
  defp through?({x1, y1}, {x2, y2}, b) do
    {lx, hx} = Enum.min_max([x1, x2])
    {ly, hy} = Enum.min_max([y1, y2])
    not (hx <= b.x or lx >= b.x + b.w or hy <= b.y or ly >= b.y + b.h)
  end

  # Whether a horizontal and a vertical segment cross inside both.
  defp proper_cross?({x1, y1}, {x2, y2}, {x3, y3}, {x4, y4}) do
    cond do
      y1 == y2 and x3 == x4 ->
        x3 > min(x1, x2) and x3 < max(x1, x2) and y1 > min(y3, y4) and y1 < max(y3, y4)

      x1 == x2 and y3 == y4 ->
        proper_cross?({x3, y3}, {x4, y4}, {x1, y1}, {x2, y2})

      true ->
        false
    end
  end

  test "grows the spacing and the ports of a component with its parts" do
    component = fn classes ->
      part = fn id, row ->
        %Node{
          id: id,
          kind: :package,
          name: id,
          row: row,
          children: for(i <- 1..classes, do: %Node{id: "#{id}/#{i}", kind: :class, name: "C#{i}"})
        }
      end

      interface = fn id, port ->
        %Node{id: id, kind: :interface, name: id, port: port, attributes: [%Member{name: "m"}]}
      end

      %Node{
        id: "app",
        kind: :component,
        name: "app",
        element: "app",
        children: [
          interface.("api", :provided),
          part.("web", :entry),
          part.("services", :core),
          interface.("db", :required)
        ],
        edges: [
          %Edge{from: "web", to: "api", kind: :realization},
          %Edge{from: "web", to: "services", kind: :dependency, labels: ["call"]},
          %Edge{from: "services", to: "db", kind: :dependency, labels: ["reads"]}
        ]
      }
    end

    gap = fn box ->
      at = Map.new(box.children, &{&1.id, &1})
      at["services"].y - (at["web"].y + at["web"].h)
    end

    %Layout{boxes: [small]} = Layout.layout([component.(1)])
    %Layout{boxes: [large]} = layout = Layout.layout([component.(400)])
    check_layout(layout)

    assert Enum.all?(small.ports, &(&1.scale == 1))
    small_r = hd(small.ports).r
    assert Enum.all?(large.ports, &(&1.scale == 2 and &1.r == 2 * small_r))
    assert gap.(large) == 2 * gap.(small)

    [small_label, large_label] =
      for box <- [small, large], do: Enum.find(box.ports, &(&1.node == "api")).label

    assert large_label.width == 2 * small_label.width
  end

  test "draws the interfaces of a root component on its border" do
    api = %Node{
      id: "api",
      kind: :interface,
      name: "HTTP API",
      port: :provided,
      operations: [%Member{name: "GET /a"}, %Member{name: "GET /b"}]
    }

    table = %Node{id: "t", kind: :table, name: "t", element: "t"}
    db = %Node{id: "db", kind: :package, name: "Database", port: :required, children: [table]}

    config = %Node{
      id: "config",
      kind: :class,
      name: "Configuration",
      port: :required,
      attributes: [%Member{name: "a"}]
    }

    code = %Node{id: "code", kind: :package, name: "Code", children: [%{table | id: "c"}]}

    component = %Node{
      id: "app",
      kind: :component,
      name: "app",
      element: "app",
      children: [api, code, db, config]
    }

    %Layout{boxes: [box]} = layout = Layout.layout([component])

    assert [
             %Port{node: "api", kind: :provided, label: %Line{text: "HTTP API (2)"}} = ball,
             %Port{node: "db", kind: :required, label: %Line{text: "Database (1)"}} = s1,
             %Port{node: "config", kind: :required, label: %Line{text: "Configuration (1)"}} = s2
           ] = box.ports

    assert ball.x == 0 and s1.x == box.w and s2.y > s1.y
    assert ball.layers == []
    assert %Port{layers: ["spring"]} = port_of(%{api | layers: ["spring"]})
    {left, right} = Layout.extent(box)
    assert left == -min(ball.card.x, ball.label.x)

    assert right ==
             Enum.max(for s <- [s1, s2], do: max(s.card.x + s.card.w, s.label.x + s.label.width)) -
               box.w

    assert box.x - left == @margin
    check_layout(layout)

    # The same nodes in a package, or below the root, have no ports.
    %Layout{boxes: [package]} = Layout.layout([%{component | kind: :package}])
    assert package.ports == []
    %Layout{boxes: [outer]} = Layout.layout([%{code | children: [component]}])
    assert [%Box{ports: []}] = outer.children
  end

  defp port_of(api) do
    component = %Node{id: "app", kind: :component, name: "app", element: "app", children: [api]}
    %Layout{boxes: [%Box{ports: [port]}]} = Layout.layout([component])
    port
  end

  test "lays out a diagram of many boxes as a grid without routed edges" do
    n = Diagram.grid_threshold() + 60

    children =
      for i <- 1..n, do: %Node{id: "c#{i}", kind: :package, name: "p#{i}", element: "c#{i}"}

    # Package i uses i/2 and i/3, as in a large code base; 7 and 11 use each
    # other, a cycle.
    edges =
      for i <- 2..n, j <- Enum.uniq([div(i, 2), div(i, 3)]), j >= 1, j != i do
        %Edge{from: "c#{i}", to: "c#{j}", kind: :dependency}
      end ++
        [
          %Edge{from: "c7", to: "c11", kind: :dependency},
          %Edge{from: "c11", to: "c7", kind: :dependency}
        ]

    parent = %Node{id: "code", kind: :package, name: "Code", children: children, edges: edges}
    %Layout{boxes: [box]} = layout = Layout.layout([parent])

    assert box.paths == []
    assert length(box.relations) == length(edges)
    assert Enum.all?(box.relations, &(&1.points == [] and &1.label == nil))
    assert Enum.map(box.relations, &{&1.from, &1.to}) == Enum.map(edges, &{&1.from, &1.to})

    # Nearly square, and what a box uses comes before it: above, or earlier
    # in the same row (except along the cycle).
    assert box.inner.w * 10 <= box.inner.h * 30 and box.inner.h * 10 <= box.inner.w * 30
    at = Map.new(box.children, &{&1.id, {&1.y, &1.x}})

    for %Path{from: from, to: to} <- box.relations, Enum.sort([from, to]) != ["c11", "c7"] do
      assert at[to] < at[from], "#{to} comes before #{from}"
    end

    check_layout(layout)
  end

  test "puts boxes of about the same height in a row, without much empty space" do
    # One tall box among many flat ones, in an order that mixes them: in
    # that order, rows would be as tall as the tall box with empty space
    # below the flat ones.
    boxes =
      for i <- 1..30 do
        if i == 4,
          do: {"b#{i}", 300, 900},
          else: {"b#{i}", 200 + rem(i * 37, 5) * 40, 80 + rem(i, 3) * 20}
      end

    result = Diagram.arrange(boxes, [], 60, 104)
    used = boxes |> Enum.map(fn {_, w, h} -> w * h end) |> Enum.sum()

    # The tall box starts the first row; at least a third of the area is boxes.
    assert result.positions["b4"] == {0, 0}
    assert used * 3 >= result.width * result.height

    # Flat boxes of equal height keep their given order.
    flat = for {id, _, 80} <- boxes, do: id
    at = Map.new(result.positions, fn {id, {x, y}} -> {id, {y, x}} end)
    assert flat == Enum.sort_by(flat, &at[&1])
  end

  property "rows of boxes never overlap and hold every box" do
    check all(
            sizes <-
              StreamData.list_of({StreamData.integer(10..400), StreamData.integer(10..400)},
                min_length: 1,
                max_length: 60
              ),
            max_runs: 50
          ) do
      boxes = sizes |> Enum.with_index() |> Enum.map(fn {{w, h}, i} -> {i, w, h} end)
      %{positions: positions, width: width, height: height} = Diagram.arrange(boxes, [], 60, 104)
      assert map_size(positions) == length(boxes)
      rects = for {id, w, h} <- boxes, {x, y} = positions[id], do: {x, y, w, h}

      for {x, y, w, h} <- rects,
          do: assert(x >= 0 and y >= 0 and x + w <= width and y + h <= height)

      for {a, i} <- Enum.with_index(rects), {b, j} <- Enum.with_index(rects), i < j do
        {ax, ay, aw, ah} = a
        {bx, by, bw, bh} = b
        refute ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
      end
    end
  end

  test "keeps routing the edges of a large class diagram" do
    n = Diagram.grid_threshold() + 10

    children =
      for i <- 1..n, do: %Node{id: "c#{i}", kind: :class, name: "C#{i}", element: "c#{i}"}

    edges = for i <- 2..n, do: %Edge{from: "c#{i}", to: "c#{div(i, 2)}", kind: :dependency}
    parent = %Node{id: "p", kind: :package, name: "p", children: children, edges: edges}
    %Layout{boxes: [box]} = Layout.layout([parent])
    assert length(box.paths) == length(edges)
    assert box.relations == []
  end

  test "keeps routing edges up to the grid threshold" do
    n = Diagram.grid_threshold()

    children =
      for i <- 1..n, do: %Node{id: "c#{i}", kind: :package, name: "p#{i}", element: "c#{i}"}

    edges = for i <- 2..n, do: %Edge{from: "c#{i}", to: "c1", kind: :dependency}
    parent = %Node{id: "code", kind: :package, name: "Code", children: children, edges: edges}
    %Layout{boxes: [box]} = Layout.layout([parent])
    assert length(box.paths) == length(edges)
    assert box.relations == []
  end

  test "packs a diagram of data types tightly, without routed edges or empty compartments" do
    # One message of 40 fields among small ones, which use each other, as
    # the code generated for gRPC messages does.
    message = fn id, n ->
      %Node{
        id: id,
        kind: :class,
        name: id,
        element: id,
        stereotypes: ["message"],
        attributes: for(i <- 1..n, do: %Member{name: "f#{i}", type: "string"})
      }
    end

    children = [message.("Big", 40) | for(i <- 1..12, do: message.("M#{i}", rem(i, 3) + 1))]
    edges = for i <- 2..12, do: %Edge{from: "M#{i}", to: "M#{i - 1}", kind: :dependency}

    parent = %Node{
      id: "messages",
      kind: :package,
      name: "gRPC messages",
      children: children,
      edges: edges,
      packed: true
    }

    %Layout{boxes: [box]} = layout = Layout.layout([parent])
    check_layout(layout)

    assert box.paths == []
    assert Enum.map(box.relations, &{&1.from, &1.to}) == Enum.map(edges, &{&1.from, &1.to})

    # The first box at the top left; small boxes beside the big one; at
    # least two fifths of the area is boxes, and the whole needs at most four
    # fifths of the area of the same diagram unpacked.
    at = Map.new(box.children, &{&1.id, &1})
    assert {at["Big"].x, at["Big"].y} == {60, 60}
    assert Enum.count(box.children, &(&1.y < at["Big"].y + at["Big"].h and &1.id != "Big")) >= 6
    used = box.children |> Enum.map(&(&1.w * &1.h)) |> Enum.sum()
    assert used * 5 >= box.inner.w * box.inner.h * 2

    # No empty compartment of operations below the fields.
    assert Enum.all?(box.children, &(length(&1.separators) == 1))
    %Layout{boxes: [unpacked]} = Layout.layout([%{parent | packed: false}])
    plain = Enum.find(unpacked.children, &(&1.id == "M1"))
    assert length(plain.separators) == 2 and plain.h == at["M1"].h + Layout.padding()
    assert box.inner.w * box.inner.h * 5 <= unpacked.inner.w * unpacked.inner.h * 4
  end

  property "packed boxes never overlap, keep their gap and hold every box" do
    check all(
            sizes <-
              StreamData.list_of({StreamData.integer(10..700), StreamData.integer(10..1200)},
                min_length: 1,
                max_length: 80
              ),
            max_runs: 50
          ) do
      boxes = sizes |> Enum.with_index() |> Enum.map(fn {{w, h}, i} -> {i, w, h} end)
      edges = for {{a, _, _}, {b, _, _}} <- Enum.zip(boxes, Enum.drop(boxes, 1)), do: {b, a}
      result = Diagram.arrange(boxes, edges, 40, 104, pack: true)
      assert result == Diagram.arrange(boxes, [], 40, 104, pack: true)
      %{positions: positions, width: width, height: height, paths: []} = result
      assert map_size(positions) == length(boxes)
      rects = for {id, w, h} <- boxes, {x, y} = positions[id], do: {x, y, w, h}

      for {x, y, w, h} <- rects,
          do: assert(x >= 0 and y >= 0 and x + w <= width and y + h <= height)

      for {a, i} <- Enum.with_index(rects), {b, j} <- Enum.with_index(rects), i < j do
        {ax, ay, aw, ah} = a
        {bx, by, bw, bh} = b
        refute ax < bx + bw + 40 and bx < ax + aw + 40 and ay < by + bh + 40 and by < ay + ah + 40
      end
    end
  end

  ## Random diagrams

  # The generation size stays at most 30: nested lists of trees with many
  # edges and long names grow with it, and in the late runs of a property
  # one tree could take more memory and time than the run allows.
  defp roots do
    tree(3)
    |> StreamData.list_of(min_length: 1, max_length: 3)
    |> StreamData.map(&number_ids(&1, "r"))
    |> StreamData.scale(&min(&1, 30))
  end

  defp tree(0), do: leaf()

  defp tree(depth) do
    StreamData.frequency([
      {2, leaf()},
      {3,
       gen all(
             name <- name(),
             kind <- StreamData.member_of([:package, :component]),
             children <- StreamData.list_of(tree(depth - 1), min_length: 1, max_length: 12),
             edges <- StreamData.list_of(edge_spec(), max_length: 30)
           ) do
         %Node{id: "", kind: kind, name: name, children: children, edges: edges}
       end}
    ])
  end

  defp leaf do
    gen all(
          name <- name(),
          kind <-
            StreamData.member_of([:class, :interface, :table, :artifact, :library, :package]),
          element? <- StreamData.boolean(),
          attributes <- StreamData.list_of(member(), max_length: 6),
          operations <- StreamData.list_of(member(), max_length: 6),
          stereotypes <- StreamData.list_of(name(), max_length: 2),
          abstract <- StreamData.boolean(),
          port <- StreamData.member_of([nil, nil, :provided, :required]),
          row <- StreamData.member_of([nil, :entry, :core, :core, :data])
        ) do
      %Node{
        id: "",
        kind: kind,
        name: name,
        element: if(element?, do: "e", else: nil),
        attributes: attributes,
        operations: operations,
        stereotypes: stereotypes,
        abstract: abstract,
        port: port,
        row: row
      }
    end
  end

  defp member do
    gen all(
          name <- name(),
          type <- StreamData.one_of([StreamData.constant(nil), name()]),
          static <- StreamData.boolean(),
          parameters <-
            StreamData.one_of([
              StreamData.constant(nil),
              StreamData.list_of(name(), max_length: 3)
            ])
        ) do
      %Member{
        name: name,
        type: type,
        static: static,
        parameters: parameters,
        visibility: "+",
        properties: ["PK"]
      }
    end
  end

  defp name do
    StreamData.one_of([
      StreamData.string(:alphanumeric, min_length: 1, max_length: 12),
      StreamData.string(:printable, max_length: 80),
      StreamData.string([?表, ?😀, ?a, ?\n, ?́], max_length: 30)
    ])
  end

  # Indexes into the children, resolved by number_ids/2.
  defp edge_spec do
    gen all(
          a <- StreamData.integer(0..20),
          b <- StreamData.integer(0..20),
          kind <-
            StreamData.member_of([:generalization, :realization, :dependency, :nesting, :event]),
          labels <- StreamData.list_of(name(), max_length: 3),
          heuristic <- StreamData.boolean()
        ) do
      %Edge{from: a, to: b, kind: kind, labels: labels, heuristic: heuristic}
    end
  end

  defp number_ids(nodes, prefix) do
    nodes
    |> Enum.with_index()
    |> Enum.map(fn {node, i} ->
      id = "#{prefix}/#{i}"
      children = number_ids(node.children, id)
      n = length(children)

      edges =
        for %Edge{from: a, to: b} = e <- node.edges, n > 1, rem(a, n) != rem(b, n) do
          %{e | from: Enum.at(children, rem(a, n)).id, to: Enum.at(children, rem(b, n)).id}
        end
        |> Enum.uniq_by(&{&1.from, &1.to, &1.kind})

      %{node | id: id, element: node.element && id, children: children, edges: edges}
    end)
  end
end
