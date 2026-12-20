# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Assignment do
  @moduledoc """
  The best one-to-one assignment between the rows and the columns of a
  matrix of integer scores (the Hungarian algorithm, in the O(n³) form with
  potentials): each row and each column is used at most once, and the sum
  of the scores of the chosen cells is the largest possible.

  Scores are integers, so the result does not depend on floating point.
  Ties are broken by the lowest column index, so equal input gives the
  same assignment.
  """

  @doc """
  The chosen cells as `{row, column}` pairs (from 0), sorted by row; only
  cells with a score above 0.

      iex> SdmapSimilarity.Assignment.best([[90, 10], [80, 70]])
      [{0, 0}, {1, 1}]
      iex> SdmapSimilarity.Assignment.best([[10, 90, 0]])
      [{0, 1}]
  """
  @spec best([[non_neg_integer()]]) :: [{non_neg_integer(), non_neg_integer()}]
  def best([]), do: []
  def best([[] | _]), do: []

  def best(rows) do
    n = length(rows)
    m = length(hd(rows))
    size = max(n, m)
    top = rows |> List.flatten() |> Enum.max()

    # Costs to minimize, 1-indexed; padding rows and columns score 0.
    scores =
      for {row, i} <- Enum.with_index(rows, 1),
          {score, j} <- Enum.with_index(row, 1),
          into: %{} do
        {{i, j}, score}
      end

    cost = fn i, j -> top - Map.get(scores, {i, j}, 0) end

    state = %{u: zeros(size), v: zeros(size), p: zeros(size), way: zeros(size)}
    %{p: p} = Enum.reduce(1..size, state, &add_row(&1, &2, size, cost))

    for j <- 1..size,
        i = p[j],
        i in 1..n and j <= m,
        Map.get(scores, {i, j}, 0) > 0,
        do: {i - 1, j - 1}
  end

  defp zeros(size), do: Map.new(0..size, &{&1, 0})

  defp add_row(i, state, size, cost) do
    state = %{state | p: Map.put(state.p, 0, i)}
    minv = Map.new(1..size, &{&1, :infinity})
    {state, j0} = augment(state, 0, minv, %{}, size, cost)
    unwind(state, j0)
  end

  # Grows the alternating tree from column j0 until it reaches a free
  # column; returns that column. `used` holds the columns in the tree.
  defp augment(state, j0, minv, used, size, cost) do
    used = Map.put(used, j0, true)
    i0 = state.p[j0]

    {minv, way, delta, j1} =
      Enum.reduce(1..size, {minv, state.way, :infinity, 0}, fn j, acc ->
        if Map.has_key?(used, j), do: acc, else: relax(acc, j, j0, i0, state, cost)
      end)

    {u, v, minv} =
      Enum.reduce(0..size, {state.u, state.v, minv}, fn j, acc ->
        shift(acc, j, delta, used, state.p)
      end)

    state = %{state | u: u, v: v, way: way}

    if state.p[j1] == 0,
      do: {state, j1},
      else: augment(state, j1, minv, used, size, cost)
  end

  # Lowers the reduced cost of column j through row i0, and keeps the
  # column with the lowest one.
  defp relax({minv, way, delta, j1}, j, j0, i0, state, cost) do
    cur = cost.(i0, j) - state.u[i0] - state.v[j]

    {minv, way} =
      if less?(cur, minv[j]),
        do: {Map.put(minv, j, cur), Map.put(way, j, j0)},
        else: {minv, way}

    if less?(minv[j], delta), do: {minv, way, minv[j], j}, else: {minv, way, delta, j1}
  end

  # Moves the potentials of the tree by delta.
  defp shift({u, v, minv}, j, delta, used, p) do
    if Map.has_key?(used, j),
      do: {Map.update!(u, p[j], &(&1 + delta)), Map.update!(v, j, &(&1 - delta)), minv},
      else: {u, v, Map.update!(minv, j, &(&1 - delta))}
  end

  # Flips the assignment along the path that `way` records.
  defp unwind(state, 0), do: state

  defp unwind(state, j0) do
    j1 = state.way[j0]
    unwind(%{state | p: Map.put(state.p, j0, state.p[j1])}, j1)
  end

  defp less?(_a, :infinity), do: true
  defp less?(:infinity, _b), do: false
  defp less?(a, b), do: a < b
end
