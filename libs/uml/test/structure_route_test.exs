# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Structure.RouteTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapUml.Structure.Route

  # Boxes in a grid of cells, some cells empty, each box smaller than its
  # cell, so that no two overlap.
  defp boxes_gen do
    gen all(
          cells <- uniq_list_of({integer(0..4), integer(0..4)}, min_length: 2, max_length: 10),
          sizes <- list_of({integer(60..200), integer(40..160)}, length: length(cells))
        ) do
      cells
      |> Enum.zip(sizes)
      |> Enum.with_index()
      |> Enum.map(fn {{{cx, cy}, {w, h}}, i} ->
        %{id: i, x: cx * 320, y: cy * 260, w: w, h: h}
      end)
    end
  end

  defp requests_gen(boxes) do
    n = length(boxes)
    side = member_of([:up, :down, :left, :right])

    gen all(
          pairs <-
            list_of({integer(0..(n - 1)), integer(0..(n - 1)), side, side}, max_length: 12)
        ) do
      pairs
      |> Enum.reject(fn {a, b, _, _} -> a == b end)
      |> Enum.with_index()
      |> Enum.map(fn {{a, b, sa, sb}, k} ->
        %{key: k, start: port(Enum.at(boxes, a), sa), finish: port(Enum.at(boxes, b), sb)}
      end)
    end
  end

  # The middle of a side of a box, facing out.
  defp port(b, :up), do: {b.x + div(b.w, 2), b.y, :up}
  defp port(b, :down), do: {b.x + div(b.w, 2), b.y + b.h, :down}
  defp port(b, :left), do: {b.x, b.y + div(b.h, 2), :left}
  defp port(b, :right), do: {b.x + b.w, b.y + div(b.h, 2), :right}

  defp inside?(b, {x1, y1}, {x2, y2}) do
    cond do
      x1 == x2 ->
        x1 > b.x and x1 < b.x + b.w and max(y1, y2) > b.y and min(y1, y2) < b.y + b.h

      y1 == y2 ->
        y1 > b.y and y1 < b.y + b.h and max(x1, x2) > b.x and min(x1, x2) < b.x + b.w
    end
  end

  property "lines are orthogonal, join their ports and keep clear of the boxes" do
    check all(
            boxes <- boxes_gen(),
            requests <- requests_gen(boxes),
            max_runs: 60
          ) do
      routes = Route.route(boxes, requests)

      for r <- requests do
        points = routes[r.key]
        {sx, sy, _} = r.start
        {fx, fy, _} = r.finish
        assert hd(points) == {sx, sy}
        assert List.last(points) == {fx, fy}

        for [{x1, y1}, {x2, y2}] = [p, q] <- Enum.chunk_every(points, 2, 1, :discard) do
          assert x1 == x2 or y1 == y2, inspect(points)

          for b <- boxes,
              do: refute(inside?(b, p, q), "#{inspect(points)} runs through #{inspect(b)}")
        end

        # Between the stubs, the clearance (20) away from every box.
        for [p, q] <- points |> Enum.chunk_every(2, 1, :discard) |> Enum.slice(1..-2//1),
            b <- boxes do
          grown = %{x: b.x - 19, y: b.y - 19, w: b.w + 38, h: b.h + 38}
          refute inside?(grown, p, q), "#{inspect(points)} runs close by #{inspect(b)}"
        end
      end
    end
  end

  property "the order of boxes and requests does not change the lines" do
    check all(
            boxes <- boxes_gen(),
            requests <- requests_gen(boxes),
            seed <- integer(),
            max_runs: 30
          ) do
      :rand.seed(:exsss, {seed, 1, 2})

      assert Route.route(boxes, requests) ==
               Route.route(Enum.shuffle(boxes), Enum.shuffle(requests))
    end
  end

  test "a line goes around a box in its way, with room to it" do
    boxes = [
      %{id: :a, x: 0, y: 0, w: 100, h: 60},
      %{id: :b, x: 0, y: 140, w: 100, h: 60},
      %{id: :c, x: 0, y: 280, w: 100, h: 60}
    ]

    routes =
      Route.route(boxes, [%{key: 1, start: {50, 60, :down}, finish: {50, 280, :up}}],
        clearance: 20
      )

    points = routes[1]
    xs = Enum.map(points, &elem(&1, 0))
    assert Enum.min(xs) <= -20 or Enum.max(xs) >= 120
  end

  test "a line keeps twice the clearance to the boxes it passes" do
    boxes = [
      %{id: :a, x: 0, y: 0, w: 100, h: 60},
      %{id: :b, x: 0, y: 200, w: 100, h: 60},
      %{id: :c, x: 0, y: 400, w: 100, h: 60}
    ]

    request = %{key: 1, start: {50, 60, :down}, finish: {50, 400, :up}}

    assert Route.route(boxes, [request], clearance: 20)[1] ==
             [{50, 60}, {50, 160}, {-40, 160}, {-40, 300}, {50, 300}, {50, 400}]
  end

  test "a line runs down the middle of a narrow gap" do
    boxes = [
      %{id: :a, x: 60, y: 0, w: 100, h: 60},
      %{id: :b, x: -200, y: 200, w: 270, h: 60},
      %{id: :c, x: 130, y: 200, w: 270, h: 60},
      %{id: :d, x: 40, y: 400, w: 100, h: 60}
    ]

    request = %{key: 1, start: {80, 60, :down}, finish: {80, 400, :up}}
    assert {100, 160} in Route.route(boxes, [request], clearance: 20)[1]
  end
end
