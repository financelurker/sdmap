# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Dominators do
  @moduledoc """
  Which nodes of a directed graph lie on every way to a node, such as the
  steps of a method that always run before another one. A node `a`
  dominates `b` if every way from the root to `b` passes `a`; on the graph
  with its edges turned round, from the final node, it lies on every way
  on from `b` (it post-dominates `b`).

  `tree/2` finds the closest dominator of every node with the algorithm of
  Lengauer and Tarjan (1979) with path compression, in O(m log n) for n
  nodes and m edges, whatever the shape of the graph. After that,
  `dominates?/3` is a lookup: the nodes are numbered so that a node
  dominates those within its `span/2`.

  Everything here is a pure function of the graph. The order of the
  successors changes the numbers, but not which node dominates which.
  """

  @type graph_node :: non_neg_integer()

  @typedoc "The closest dominator (`parents`) and the `spans` of the nodes that the root reaches."
  @opaque t :: %{
            parents: %{graph_node() => graph_node() | nil},
            spans: %{graph_node() => {non_neg_integer(), non_neg_integer()}}
          }

  @doc "The dominators of the graph with the successors `next` of each node, from `root`."
  @spec tree(%{graph_node() => [graph_node()]}, graph_node()) :: t()
  def tree(next, root) do
    {nodes, from} = visit([{nil, root}], next, [], %{})
    numbers = nodes |> Enum.reverse() |> Enum.with_index() |> Map.new()
    before = for v <- nodes, w <- Map.get(next, v, []), do: {w, v}

    state = %{
      # The number of the semidominator of each node, at first its own.
      semi: numbers,
      nodes: Map.new(numbers, fn {v, i} -> {i, v} end),
      before: Enum.group_by(before, &elem(&1, 0), &elem(&1, 1)),
      # The forest of the nodes that are done, with the paths compressed.
      up: %{},
      best: %{},
      waiting: %{},
      parents: %{}
    }

    # `nodes` starts with the node visited last.
    state = Enum.reduce(nodes, state, &semidominator(&1, from[&1], &2))
    parents = nodes |> Enum.reverse() |> Enum.reduce(%{}, &closest(&1, &2, state))
    children = for {v, p} <- parents, p != nil, do: {p, v}
    children = Enum.group_by(children, &elem(&1, 0), &elem(&1, 1))
    %{parents: parents, spans: spans([root], children, 0, %{})}
  end

  @doc "Whether the root reaches `node`."
  @spec reached?(t(), graph_node()) :: boolean()
  def reached?(tree, node), do: is_map_key(tree.spans, node)

  @doc """
  Whether every way from the root to `b` passes `a`, as `b` itself does;
  `false` if the root does not reach both.
  """
  @spec dominates?(t(), graph_node(), graph_node()) :: boolean()
  def dominates?(%{spans: spans}, a, b) do
    case spans do
      %{^a => {first, last}, ^b => {at, _}} -> at in first..last
      _ -> false
    end
  end

  @doc "The closest other node that dominates `node`; `nil` for the root and what it does not reach."
  @spec parent(t(), graph_node()) :: graph_node() | nil
  def parent(tree, node), do: tree.parents[node]

  @doc """
  The number of `node` and the last number among the nodes that it
  dominates, which have the numbers between; `nil` if the root does not
  reach it. The numbers are smaller than the number of nodes.
  """
  @spec span(t(), graph_node()) :: {non_neg_integer(), non_neg_integer()} | nil
  def span(tree, node), do: tree.spans[node]

  # The nodes depth first, the last one first, and from where each was found.
  defp visit([], _next, nodes, from), do: {nodes, from}

  defp visit([{_, v} | rest], next, nodes, from) when is_map_key(from, v),
    do: visit(rest, next, nodes, from)

  defp visit([{p, v} | rest], next, nodes, from) do
    found = next |> Map.get(v, []) |> List.foldr(rest, &[{v, &1} | &2])
    visit(found, next, [v | nodes], Map.put(from, v, p))
  end

  defp semidominator(_root, nil, state), do: state

  # The only way to `w` is from the node before: that is the closest.
  defp semidominator(w, from, %{before: before, waiting: waiting} = state)
       when :erlang.map_get(w, before) == [from] and not is_map_key(waiting, from) do
    %{
      state
      | semi: Map.put(state.semi, w, state.semi[from]),
        up: Map.put(state.up, w, from),
        parents: Map.put(state.parents, w, from)
    }
  end

  defp semidominator(w, from, state) do
    state =
      Enum.reduce(state.before[w], state, fn v, state ->
        {u, state} = best(v, state)
        %{state | semi: Map.update!(state.semi, w, &min(&1, state.semi[u]))}
      end)

    at = state.nodes[state.semi[w]]
    waiting = Map.update(state.waiting, at, [w], &[w | &1])
    {ready, waiting} = Map.pop(waiting, from, [])
    state = %{state | up: Map.put(state.up, w, from), waiting: waiting}

    Enum.reduce(ready, state, fn v, state ->
      {u, state} = best(v, state)
      parent = if state.semi[u] < state.semi[v], do: u, else: from
      %{state | parents: Map.put(state.parents, v, parent)}
    end)
  end

  # The closest dominator is the semidominator, or else that of the node
  # found in its place.
  defp closest(v, parents, state) do
    p = state.parents[v]
    semi? = p == nil or p == state.nodes[state.semi[v]]
    Map.put(parents, v, if(semi?, do: p, else: parents[p]))
  end

  # The node with the smallest semidominator from `v` up to below the root
  # of its tree in the forest.
  defp best(v, state) when not is_map_key(state.up, v), do: {v, state}

  defp best(v, state) do
    state = v |> path(state.up, []) |> Enum.reduce(state, &compress/2)
    {Map.get(state.best, v, v), state}
  end

  # The nodes from `v` up whose parent in the forest is no root, the top first.
  defp path(v, up, path) do
    parent = up[v]
    if is_map_key(up, parent), do: path(parent, up, [v | path]), else: path
  end

  defp compress(v, state) do
    parent = state.up[v]
    best = Enum.min_by([v, parent], &state.semi[Map.get(state.best, &1, &1)])

    %{
      state
      | best: Map.put(state.best, v, Map.get(state.best, best, best)),
        up: Map.put(state.up, v, state.up[parent])
    }
  end

  # The numbers of the tree depth first: each node before what it dominates.
  defp spans([], _children, _n, spans), do: spans

  defp spans([{:end, v, first} | rest], children, n, spans),
    do: spans(rest, children, n, Map.put(spans, v, {first, n - 1}))

  defp spans([v | rest], children, n, spans),
    do: spans(Map.get(children, v, []) ++ [{:end, v, n} | rest], children, n + 1, spans)
end
