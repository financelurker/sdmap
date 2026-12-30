# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Origins do
  @moduledoc """
  From which entries a method is set off, and by which steps
  (`SdmapReach.Chains`): every entry, nearest first, each by a shortest
  chain that serves it.

  The search goes up from the method. It visits each method that leads there
  once, which keeps only the next step down, so that the chains share what
  they have in common.
  """

  alias SdmapReach.Chains

  @typedoc """
  The entries (`found`), nearest first, each with its `chain` from the
  entry's method down: the ids of the methods and of the contracts between,
  each with whether the step to it is only possible
  (`SdmapReach.Chains.possible?/3`). `cut` says whether an entry is left out.
  """
  @type origins :: %{
          found: [%{entry: String.t(), chain: [{String.t(), boolean()}]}],
          cut: boolean()
        }

  @doc "The entries that lead to a node, at most `limit`."
  @spec find(Chains.t(), Chains.node_id(), pos_integer()) :: origins()
  def find(chains, node, limit) do
    {level, next} =
      if Chains.key?(node),
        do: up([{node, nil}], chains, [], %{}),
        else: {[node], %{node => nil}}

    {found, _count, next} = levels(level, next, chains, limit + 1, {[], 0, MapSet.new()})
    {found, more} = found |> Enum.reverse() |> Enum.split(limit)

    {found, _tails} =
      Enum.map_reduce(found, %{}, fn {node, {_method, entry}}, tails ->
        tails = tails(node, next, chains, tails)
        {%{entry: entry, chain: [{Chains.id(node), false} | tails[node]]}, tails}
      end)

    %{found: found, cut: more != []}
  end

  @doc """
  The nodes `ids` and all that `steps` lead to from them, as the keys of a map, with
  those `seen` before, which are not followed again.
  """
  @spec leading([node], %{node => [node]}, seen) :: seen
        when node: term(), seen: %{node => true}
  def leading(ids, steps, seen \\ %{})
  def leading([], _steps, seen), do: seen

  def leading([id | rest], steps, seen) do
    if is_map_key(seen, id),
      do: leading(rest, steps, seen),
      else: leading(Map.get(steps, id, []) ++ rest, steps, Map.put(seen, id, true))
  end

  # Up from the nodes of a level, until none is left or enough entries are
  # found. `next` has for each node the next one down.
  defp levels([], next, _chains, _most, {found, count, _seen}), do: {found, count, next}

  defp levels(_level, next, _chains, most, {found, count, _seen}) when count >= most,
    do: {found, count, next}

  defp levels(level, next, chains, most, state) do
    state =
      for node <- level, entry <- Map.get(chains.entries, node, []), reduce: state do
        {found, count, seen} ->
          if MapSet.member?(seen, entry),
            do: {found, count, seen},
            else: {[{node, entry} | found], count + 1, MapSet.put(seen, entry)}
      end

    {level, next} = level |> Enum.map(&{&1, &1}) |> up(chains, [], next)
    levels(level, next, chains, most, state)
  end

  # The methods that lead to nodes, each given with the next node down for
  # them. A key that leads on is no step of its own.
  defp up([], _chains, level, next), do: {Enum.reverse(level), next}

  defp up([{node, below} | rest], chains, level, next) do
    callers = for c <- Map.get(chains.callers, node, []), not is_map_key(next, c), do: c
    next = Enum.reduce(callers, next, &Map.put(&2, &1, below))
    {keys, methods} = Enum.split_with(callers, &Chains.key?/1)
    up(Enum.map(keys, &{&1, below}) ++ rest, chains, Enum.reverse(methods, level), next)
  end

  # The chain below each node, which the chains of all above it share.
  defp tails(node, next, chains, tails) do
    case {tails, next[node]} do
      {%{^node => _}, _} ->
        tails

      {_, nil} ->
        Map.put(tails, node, [])

      {_, below} ->
        tails = tails(below, next, chains, tails)
        step = {Chains.id(below), Chains.possible?(chains, node, below)}
        Map.put(tails, node, [step | tails[below]])
    end
  end
end
