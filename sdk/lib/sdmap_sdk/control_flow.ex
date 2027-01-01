# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ControlFlow do
  @moduledoc """
  What the attribute `control_flow` of a `function` says about its nodes
  (see the specification's "Control flow").
  """

  @doc """
  The numbers of the nodes that never run: no way leads to them from the
  first node, along the edges and from the nodes of a region to its handler.
  The handler of a region without nodes counts as reached, as the code in
  the region may throw though it is no node. In a truncated flow, only the
  nodes without edges never run: others may follow on nodes left out.

      iex> nodes = [%{"kind" => "initial"}, %{"kind" => "call"}, %{"kind" => "call"}, %{"kind" => "final"}]
      iex> edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 3}, %{"from" => 2, "to" => 3}]
      iex> SdmapSdk.ControlFlow.unreached(%{"nodes" => nodes, "edges" => edges, "regions" => []})
      MapSet.new([2])
  """
  @spec unreached(map()) :: MapSet.t(non_neg_integer())
  def unreached(%{"nodes" => [_, _ | _] = nodes, "edges" => edges} = flow) do
    if forward?(edges, length(nodes)), do: MapSet.new(), else: searched(flow)
  end

  def unreached(_flow), do: MapSet.new()

  # Whether an edge from a node before it leads to each node but the first:
  # then all are reached, as most often, and nothing has to be searched.
  defp forward?(edges, count) do
    led =
      for %{"from" => from, "to" => to} when from in 0..(to - 1)//1 and to < count <- edges,
          do: to

    length(:lists.usort(led)) == count - 1
  end

  defp searched(%{"nodes" => nodes, "edges" => edges} = flow) do
    regions = flow["regions"] || []
    starts = for %{"nodes" => [], "handler" => h} <- regions, do: h
    more = if flow["truncated"] == true, do: Enum.map(edges, & &1["from"]), else: []

    ways =
      Enum.reduce(edges, %{}, fn %{"from" => from, "to" => to}, ways -> way(ways, from, to) end)

    ways =
      for %{"nodes" => in_it, "handler" => h} <- regions,
          i <- in_it,
          reduce: ways,
          do: (ways -> way(ways, i, h))

    reached = reach([0 | starts ++ more], ways, %{})
    for i <- 0..(length(nodes) - 1), not is_map_key(reached, i), into: MapSet.new(), do: i
  end

  defp way(ways, from, to), do: Map.update(ways, from, [to], &[to | &1])

  defp reach([], _ways, reached), do: reached

  defp reach([i | rest], ways, reached) when is_map_key(reached, i),
    do: reach(rest, ways, reached)

  defp reach([i | rest], ways, reached),
    do:
      ways
      |> Map.get(i, [])
      |> Enum.reduce(rest, &[&1 | &2])
      |> reach(ways, Map.put(reached, i, true))

  @doc """
  The numbers of the nodes that run under no circumstances. An aspect
  around a method that always throws may catch its exception, so that its
  caller goes on. Where a call never returns, this gives no node, as it
  gives none for a flow that is truncated or has no edges.

      iex> nodes = [%{"kind" => "initial"}, %{"kind" => "throw"}, %{"kind" => "call"}]
      iex> flow = %{"nodes" => nodes, "edges" => [%{"from" => 0, "to" => 1}], "regions" => []}
      iex> SdmapSdk.ControlFlow.never(flow)
      MapSet.new([2])
      iex> nodes = List.replace_at(nodes, 0, %{"kind" => "call"})
      iex> SdmapSdk.ControlFlow.never(%{flow | "nodes" => nodes})
      MapSet.new([])
  """
  @spec never(map() | nil) :: MapSet.t(non_neg_integer())
  def never(%{"truncated" => true}), do: MapSet.new()
  def never(%{"edges" => []}), do: MapSet.new()

  def never(flow) do
    unreached = unreached(flow)

    if MapSet.size(unreached) == 0 or ending_call?(flow),
      do: MapSet.new(),
      else: unreached
  end

  # A call that never returns leads to a `throw` or to the `final` node.
  defp ending_call?(%{"nodes" => nodes, "edges" => edges}) do
    nodes = List.to_tuple(nodes)

    Enum.any?(edges, fn %{"from" => from, "to" => to} ->
      elem(nodes, from)["kind"] == "call" and elem(nodes, to)["kind"] in ["throw", "final"]
    end)
  end

  @doc """
  The nodes that may run (see `never/1`), in the order of the code: all in
  a truncated flow, and none without a flow. The place in this list is not
  the number of the node where the flow has nodes that never run: see
  `numbered/1`.
  """
  @spec nodes(map() | nil) :: [map()]
  def nodes(flow), do: for({node, _number} <- numbered(flow), do: node)

  @doc """
  The nodes that may run as `nodes/1` gives them, each with its number: the
  one that edges, regions and values (`%{"node" => 2}`) name it by.

      iex> nodes = [%{"kind" => "initial"}, %{"kind" => "call"}, %{"kind" => "final"}]
      iex> flow = %{"nodes" => nodes, "edges" => [%{"from" => 0, "to" => 2}], "regions" => []}
      iex> SdmapSdk.ControlFlow.numbered(flow)
      [{%{"kind" => "initial"}, 0}, {%{"kind" => "final"}, 2}]
  """
  @spec numbered(map() | nil) :: [{map(), non_neg_integer()}]
  def numbered(%{"nodes" => nodes} = flow) when is_list(nodes) do
    never = never(flow)
    for {_node, i} = numbered <- Enum.with_index(nodes), i not in never, do: numbered
  end

  def numbered(_flow), do: []
end
