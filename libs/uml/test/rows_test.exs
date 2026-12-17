# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Layout.RowsTest do
  use ExUnit.Case, async: true

  alias SdmUml.Layout.Rows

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
end
