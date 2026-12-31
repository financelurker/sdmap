# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.Layout.LabelsTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapTest.CallCount
  alias SdmapUml.Layout.Labels

  defp line(points, width, opts \\ []),
    do: Map.merge(%{points: points, levels: nil, width: width, on: 0, at: nil}, Map.new(opts))

  test "a label lies beside its line, right of a steep one and above a flat one" do
    assert [{112, 57}] = Labels.place([line([{100, 0}, {100, 100}], 39)], [])
    assert [{31, 92}] = Labels.place([line([{0, 100}, {100, 100}], 39)], [])

    # A sloped line reaches along the label: it keeps off by that much more.
    assert [{x, y}] = Labels.place([line([{0, 0}, {100, 100}], 39)], [])
    assert x == 50 + 12 + 13 and y == 50 - 13 + 20
  end

  test "a label takes the first place that is clear of boxes, lines and labels" do
    points = [{100, 0}, {100, 400}]
    assert [{112, y}] = Labels.place([line(points, 39)], [])

    # A box on the right, then a line on the left as well.
    assert [{49, ^y}] = Labels.place([line(points, 39)], [{110, 150, 90, 100}])

    assert [{112, other}, nil] =
             Labels.place(
               [line(points, 39), line([{60, 0}, {60, 400}], nil)],
               [{110, 150, 90, 100}]
             )

    assert other + 6 <= 150 or other - 20 >= 250

    # Two lines on top of each other: the second label goes elsewhere.
    assert [{112, ^y}, {49, ^y}] = Labels.place([line(points, 39), line(points, 39)], [])
  end

  test "a line that runs straight on through several points is one segment" do
    bend = [{0, 0}, {100, 0}]
    whole = bend ++ [{100, 800}, {300, 800}]
    parts = bend ++ [{100, 50}, {100, 50}, {100, 700}, {100, 800}, {300, 800}]
    [at] = Labels.place([line(whole, 39, on: 1)], [])
    assert at == {112, 407}

    # Whichever of its parts the label belongs at.
    for on <- 1..4, do: assert([^at] = Labels.place([line(parts, 39, on: on)], []))

    # The segment after it stays the next, and a line that turns back is not one.
    assert Labels.place([line(whole, 39, on: 2)], [{101, 0, 90, 790}, {0, 1, 99, 800}]) ==
             Labels.place([line(parts, 39, on: 5)], [{101, 0, 90, 790}, {0, 1, 99, 800}])

    assert [{112, 57}] =
             Labels.place([line([{100, 0}, {100, 100}, {100, 40}], 39)], [])
  end

  test "a label takes a clear place near the end of a long line" do
    points = [{100, 0}, {100, 1600}]
    assert [{112, y}] = Labels.place([line(points, 39)], [{40, 0, 160, 1500}])
    assert y - 20 >= 1500 and y + 6 <= 1600
  end

  test "lines and labels of other zoom levels do not count" do
    points = [{100, 0}, {100, 400}]
    beside = [{120, 0}, {120, 400}]
    alone = Labels.place([line(points, 39)], [])

    assert [at, nil] =
             Labels.place(
               [line(points, 39, levels: {0, 0}), line(beside, nil, levels: {1, 2})],
               []
             )

    assert [at] == alone

    assert [other, nil] =
             Labels.place(
               [line(points, 39, levels: {0, 1}), line(beside, nil, levels: {1, 2})],
               []
             )

    assert [other] != alone
  end

  test "a place that is given comes first, and all lie within the bounds" do
    points = [{100, 0}, {100, 400}]
    assert [{300, 7}] = Labels.place([line(points, 39, at: {300, 7})], [])
    assert [{49, _}] = Labels.place([line(points, 39)], [], {0, 140})
  end

  test "without a clear place, a label covers a line rather than a box" do
    # Lines close to each other on the left, boxes on the right.
    lines = for x <- 40..90//10, do: line([{x, 0}, {x, 400}], nil)

    assert [{49, _} | _] =
             Labels.place([line([{100, 0}, {100, 400}], 39) | lines], [{110, 0, 90, 400}])
  end

  property "a label covers something only where no place beside its line is clear" do
    check all(
            lines <-
              list_of({integer(0..40), integer(0..40), integer(1..12)},
                min_length: 1,
                max_length: 8
              )
          ) do
      # Lines far apart, each with room of its own.
      items =
        for {{a, b, w}, i} <- Enum.with_index(lines),
            do: line([{i * 1000 + a, 0}, {i * 1000 + b, 104}], w * 13)

      for {{x, y}, item} <- Enum.zip(Labels.place(items, []), items) do
        [{ax, _}, {bx, _}] = item.points
        # The line at the heights of the label.
        at = fn height -> ax + (bx - ax) * height / 104 end
        {from, to} = Enum.min_max([at.(y - 20), at.(y + 6)])
        assert x >= to or x + item.width <= from
      end
    end
  end

  test "twice the lines take about twice the work, however many cross each other" do
    work = fn n ->
      lines = for i <- 1..n, do: line([{i * 60, 0}, {rem(i * 7919, n) * 60, 312}], 117)
      CallCount.total(Labels, fn -> Labels.place(lines, []) end)
    end

    {small, large} = {work.(200), work.(400)}
    assert large < 2.5 * small, "#{small} calls for 200 lines, #{large} for 400"
  end
end
