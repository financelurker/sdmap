# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.CalleesFirst do
  @moduledoc """
  The nodes that a graph leads to from some of them, each after all that it
  leads to. Nodes that lead to each other come together (the strongly
  connected components, found as Tarjan does, 1972). The work grows with
  the nodes and steps.
  """

  @doc "The groups, each with whether its nodes lead back to themselves."
  @spec order([node], %{node => [node]}) :: [{[node], boolean()}] when node: term()
  def order(from, steps) do
    state = %{steps: steps, number: %{}, low: %{}, stack: [], closed: %{}, groups: []}
    from |> Enum.reduce(state, &visit/2) |> Map.fetch!(:groups) |> Enum.reverse()
  end

  @doc """
  The same groups in waves: those of one wave lead only to groups of earlier
  waves, so that they can be worked on at the same time.

      iex> SdmapReach.CalleesFirst.waves(["a", "b"], %{"a" => ["c"], "b" => ["a", "c"]})
      [[{["c"], false}], [{["a"], false}], [{["b"], false}]]
  """
  @spec waves([node], %{node => [node]}) :: [[{[node], boolean()}]] when node: term()
  def waves(from, steps) do
    {waves, _} =
      Enum.reduce(order(from, steps), {%{}, %{}}, fn {nodes, _} = group, {waves, wave_of} ->
        below = for node <- nodes, to <- Map.get(steps, node, []), n = wave_of[to], do: n + 1
        wave = Enum.max(below, fn -> 0 end)
        {Map.update(waves, wave, [group], &[group | &1]), into(nodes, wave, wave_of)}
      end)

    for n <- 0..(map_size(waves) - 1)//1, do: Enum.reverse(waves[n])
  end

  defp into(nodes, wave, wave_of), do: Enum.reduce(nodes, wave_of, &Map.put(&2, &1, wave))

  defp visit(node, %{number: number} = s) when is_map_key(number, node), do: s

  defp visit(node, s) do
    n = map_size(s.number)
    next = Map.get(s.steps, node, [])

    s = %{
      s
      | number: Map.put(s.number, node, n),
        low: Map.put(s.low, node, n),
        stack: [node | s.stack]
    }

    s =
      Enum.reduce(next, s, fn to, s ->
        s = visit(to, s)
        if is_map_key(s.closed, to), do: s, else: lower(s, node, s.low[to])
      end)

    if s.low[node] == n, do: close(s, node, node in next), else: s
  end

  defp lower(s, node, low), do: %{s | low: Map.update!(s.low, node, &min(&1, low))}

  defp close(s, node, self?) do
    {inside, [^node | stack]} = Enum.split_while(s.stack, &(&1 != node))
    group = Enum.sort([node | inside])
    closed = Enum.reduce(group, s.closed, &Map.put(&2, &1, true))
    %{s | stack: stack, closed: closed, groups: [{group, self? or inside != []} | s.groups]}
  end
end
