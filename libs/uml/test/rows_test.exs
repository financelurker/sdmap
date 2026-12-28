# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.RowsTest do
  use ExUnit.Case, async: true

  alias SdmapUml.Layout.Rows

  @opts [margin: 120, gap: 60, row_gap: 60, track: 26, side_spacing: 64, port_room: 64]

  test "straightens an edge between rows only where it stays a track apart from the lines beside it" do
    # The delegation leaves the bottom of "a" (a box lies right of it in its
    # row); the edge from "c" below would meet that bottom straight above
    # its own middle, close beside the delegation.
    rows = [[{"a", 224, 76}, {"b", 648, 438}], [{"c", 271, 50}]]
    arranged = Rows.arrange(rows, [{"c", "a"}], [{"a", :right, 256}], @opts)

    [%{points: [{x, _}, {x, _}]}] = arranged.edges
    [%{points: [{dx, _} | _], meets: :bottom}] = arranged.delegations
    assert abs(x - dx) >= @opts[:track]
  end

  test "keeps the outer lines of a fanned-out edge a track apart from a delegation" do
    # The edge from "c" enters the gap below "a" and "b" near where the
    # delegation leaves the bottom of "a"; "c" is too narrow for the edge's
    # lines, which fan out 40 to either side, to move aside, so the
    # delegation moves along the bottom of "a" instead.
    rows = [[{"a", 400, 76}, {"b", 648, 438}], [{"s", 100, 50}, {"c", 100, 50}]]
    fan = 40
    track = @opts[:track]
    arranged = Rows.arrange(rows, [{"c", "b", fan}], [{"a", :right, 256}], @opts)

    [%{points: [{x, _}, {_, y}, {_, y}, _]}] = arranged.edges
    [%{points: [{dx, _}, {dx, dy}, _], meets: :bottom}] = arranged.delegations
    {cx, _} = arranged.positions["c"]

    assert x - fan > cx and x + fan < cx + 100
    assert abs(x - dx) >= track + fan
    # The edge runs between two tracks of the gap, so its outer lines keep
    # a track from the delegation's.
    assert abs(y - dy) >= track + div(track, 2)
  end

  test "keeps the lines of a gap two tracks from the rows above and below" do
    rows = [[{"a", 200, 100}, {"x", 200, 100}], [{"y", 200, 100}, {"b", 200, 100}]]
    arranged = Rows.arrange(rows, [{"a", "b"}], [], @opts)

    [%{points: [_, {_, y}, {_, y}, _]}] = arranged.edges
    {_, a_top} = arranged.positions["a"]
    {_, b_top} = arranged.positions["b"]
    assert y - (a_top + 100) == 2 * @opts[:track]
    assert b_top - y == 2 * @opts[:track]
  end

  test "runs a line below the box it leaves, not below a higher box of the row" do
    rows = [
      [{"b", 200, 100}, {"e", 200, 100}, {"a", 200, 400}],
      [{"f", 200, 100}, {"c", 200, 100}]
    ]

    arranged = Rows.arrange(rows, [{"b", "c"}], [], @opts)

    [%{points: [_, {_, y}, {_, y}, _]}] = arranged.edges
    {_, top} = arranged.positions["b"]
    assert y == top + 100 + 2 * @opts[:track]
    assert y < top + 400
  end

  test "keeps a label that moves back from the margin clear of a higher box of the row" do
    # In the middle of its line, the label is clear of "tall", but reaches
    # into the margin on the right; moved back from there, it is not.
    rows = [[{"tall", 700, 400}, {"a", 200, 100}], [{"x", 910, 100}, {"b", 100, 100}]]
    opts = [label_width: 416, label_margin: 120] ++ @opts
    arranged = Rows.arrange(rows, [{"a", "b"}], [], opts)

    [%{label_at: {x, y}}] = arranged.edges
    {left, top} = arranged.positions["tall"]
    assert x - 208 > left + 700
    assert arranged.width - 120 - 416 < left + 700
    assert y >= top + 400 + 2 * @opts[:track]
  end

  test "routes edges that skip a row in lanes on the side nearer their boxes" do
    rows =
      for r <- 1..3, do: for(c <- ~w(l m r), do: {c <> Integer.to_string(r), 200, 100})

    arranged = Rows.arrange(rows, [{"l1", "l3"}, {"r1", "r3"}], [], @opts)
    [left, right] = Enum.map(arranged.edges, fn %{points: [_, _, {x, _} | _]} -> x end)

    {l, _} = arranged.positions["l2"]
    {r, _} = arranged.positions["r2"]
    assert l - left == 2 * @opts[:track]
    assert right - (r + 200) == 2 * @opts[:track]
  end

  test "keeps lanes on the left while their boxes lie left of the middle" do
    rows =
      for r <- 1..3, do: for(c <- ~w(l m r), do: {c <> Integer.to_string(r), 200, 100})

    arranged = Rows.arrange(rows, [{"l1", "l3"}, {"m1", "m3"}], [], @opts)
    {l, _} = arranged.positions["l2"]

    for %{points: [_, _, {x, _} | _]} <- arranged.edges, do: assert(x < l)
  end
end
