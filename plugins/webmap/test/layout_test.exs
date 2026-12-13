# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.LayoutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmWebmap.Layout

  defp tree_gen do
    leaf = map(string(:alphanumeric, min_length: 1, max_length: 6), &%{name: &1, children: []})

    tree(leaf, fn child ->
      map(
        {string(:alphanumeric, min_length: 1, max_length: 6),
         list_of(child, min_length: 1, max_length: 6)},
        fn {name, kids} ->
          %{name: name, children: kids}
        end
      )
    end)
  end

  # Gives every node a unique id along its path.
  defp with_ids(node, path) do
    id = path <> "/" <> node.name

    kids =
      node.children |> Enum.with_index() |> Enum.map(fn {k, i} -> with_ids(k, id <> "#{i}") end)

    %{id: id, name: node.name, children: kids}
  end

  defp all(nodes), do: Enum.flat_map(nodes, &[&1 | all(&1.children)])

  defp inside?([x, y, w, h], [px, py, pw, ph]),
    do: x >= px and y >= py and x + w <= px + pw and y + h <= py + ph

  defp overlap?([x1, y1, w1, h1], [x2, y2, w2, h2]),
    do: x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1

  property "children lie inside their parent and siblings do not overlap" do
    check all(roots <- list_of(tree_gen(), min_length: 1, max_length: 3), max_runs: 60) do
      roots = roots |> Enum.with_index() |> Enum.map(fn {r, i} -> with_ids(r, "#{i}") end)
      rects = Layout.layout(roots)
      {w, h} = Layout.world()

      for node <- all(roots) do
        assert inside?(rects[node.id], [0, 0, w, h])
        for kid <- node.children, do: assert(inside?(rects[kid.id], rects[node.id]))

        for [a, b] <- pairs(node.children),
            Enum.all?([rects[a.id], rects[b.id]], fn [_, _, rw, rh] -> rw > 0 and rh > 0 end) do
          refute overlap?(rects[a.id], rects[b.id]), "#{a.id} overlaps #{b.id}"
        end
      end
    end
  end

  property "the layout does not depend on the order of children" do
    check all(root <- tree_gen(), seed <- integer(), max_runs: 60) do
      root = with_ids(root, "r")
      assert Layout.layout([root]) == Layout.layout([shuffle(root, seed)])
    end
  end

  test "coordinates are integers and every node gets a rectangle" do
    roots = [
      with_ids(
        %{name: "a", children: [%{name: "b", children: []}, %{name: "c", children: []}]},
        ""
      )
    ]

    rects = Layout.layout(roots)
    assert map_size(rects) == 3
    assert Enum.all?(Map.values(rects), fn r -> Enum.all?(r, &is_integer/1) end)
  end

  defp shuffle(node, seed) do
    kids =
      node.children
      |> Enum.map(&shuffle(&1, seed))
      |> Enum.sort_by(&:erlang.phash2({&1.id, seed}))

    %{node | children: kids}
  end

  defp pairs(list), do: for(a <- list, b <- list, a.id < b.id, do: [a, b])
end
