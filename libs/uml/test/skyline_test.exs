# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.SkylineTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapTest.CallCount
  alias SdmapUml.Layout.Skyline

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  property "packs each box at the highest free place, then the leftmost" do
    size = tuple({integer(1..90), integer(1..60)})

    check all(
            sizes <- list_of(size, min_length: 1, max_length: 40),
            width <- integer(90..400),
            gap <- integer(0..9)
          ) do
      boxes = for {{w, h}, i} <- Enum.with_index(sizes), do: {i, w, h}
      placed = Skyline.pack(boxes, width, gap)
      assert Enum.map(placed, &elem(&1, 0)) == Enum.map(boxes, &elem(&1, 0))

      # A look at every place beside a box before it.
      Enum.reduce(Enum.zip(boxes, placed), [], fn {{_, w, h}, {_, {x, y}}}, before ->
        starts = [0 | for({_, to, _} <- before, to + w <= width, do: to)]

        places =
          for start <- starts do
            ends = for {from, to, y} <- before, from < start + w + gap, to > start, do: y
            {Enum.max([0 | ends]), start}
          end

        assert {y, x} == Enum.min(places)
        [{x, x + w + gap, y + h + gap} | before]
      end)
    end
  end

  test "the work for a box does not grow with their number" do
    for sort <- [& &1, fn boxes -> Enum.sort_by(boxes, &elem(&1, 2)) end] do
      count = fn n ->
        boxes = sort.(for i <- 1..n, do: {i, 80 + rem(i * 37, 300), 40 + rem(i * 53, 240)})
        CallCount.total(Skyline, fn -> Skyline.pack(boxes, isqrt(n) * 250, 24) end)
      end

      assert count.(1600) <= 2.2 * count.(800)
    end
  end

  defp isqrt(n), do: n |> :math.sqrt() |> round()
end
