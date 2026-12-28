# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.ShelvesTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapTest.CallCount
  alias SdmapUml.Layout.{Diagram, Shelves}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  # Rows of boxes of any size, or boxes packed without rows.
  defp boxes do
    size = tuple({integer(1..60), integer(1..60)})

    gen all(sizes <- list_of(size, min_length: 1, max_length: 40), pack <- boolean()) do
      boxes = for {{w, h}, i} <- Enum.with_index(sizes), do: {i, w, h}
      %{positions: at} = Diagram.arrange(boxes, [], 5, 9, pack: pack)
      for {i, w, h} <- boxes, {x, y} = at[i], do: %{x: x, y: y, w: w, h: h}
    end
  end

  defp range, do: map({integer(-20..500), integer(0..300)}, fn {low, n} -> {low, low + n} end)

  property "answers as a look at every box does" do
    check all(boxes <- boxes(), {l, r} = across <- range(), {t, b} = down <- range()) do
      shelves = Shelves.new(boxes)
      beside = for %{x: x, w: w} = box <- boxes, x < r, x + w > l, do: box
      level = for %{y: y, h: h} = box <- boxes, y < b, y + h > t, do: box

      highest = for(box <- beside, box in level, do: box.y) |> Enum.min(fn -> :none end)
      assert Shelves.highest_start(shelves, across, down) == highest
      assert Shelves.clear?(shelves, [{l, t}, {r, t}, {r, b}]) == clear?(boxes, {l, r}, {t, b})

      lowest =
        for(%{y: y, h: h} <- beside, y + h <= max(t, 0), do: y + h) |> Enum.max(fn -> 0 end)

      assert Shelves.lowest_end(shelves, across, max(t, 0)) == lowest

      right = for(%{x: x} <- level, x >= l, do: x) |> Enum.min(fn -> nil end)
      left = for(%{x: x, w: w} <- level, x + w <= l, do: x + w) |> Enum.max(fn -> nil end)
      assert Shelves.next(shelves, :right, l, down) == right
      assert Shelves.next(shelves, :left, l, down) == left
    end
  end

  # A line across at `t` and then down at `r`.
  defp clear?(boxes, {l, r}, {t, b}) do
    not Enum.any?(boxes, fn %{x: x, y: y, w: w, h: h} ->
      (r > x and l < x + w and t > y and t < y + h) or
        (r > x and r < x + w and b > y and t < y + h)
    end)
  end

  test "a line past a wide row costs as much as one past a narrow row" do
    count = fn n ->
      boxes = for i <- 1..n, row <- 0..2, do: %{x: i * 70, y: row * 90, w: 50, h: 40 + rem(i, 9)}

      CallCount.total(Shelves, fn ->
        shelves = Shelves.new(boxes)

        for i <- 1..n do
          Shelves.clear?(shelves, [{0, 100}, {i * 70, 100}])
          Shelves.lowest_end(shelves, {0, i * 70}, 90)
          Shelves.next(shelves, :left, i * 70, {80, 120})
        end
      end)
    end

    assert count.(400) <= 2.1 * count.(200)
  end
end
