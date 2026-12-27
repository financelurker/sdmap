# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ControlFlow do
  @moduledoc """
  What the attribute `control_flow` of a `function` says about its nodes
  (see the specification's "Control flow").
  """

  @doc """
  The numbers of the nodes that never run: nothing reaches them behind a
  call that never returns, so they have no edges. In a truncated flow, the
  nodes that only nodes left out lead to have none either.

      iex> nodes = [%{"kind" => "initial"}, %{"kind" => "call"}, %{"kind" => "call"}, %{"kind" => "final"}]
      iex> edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 3}]
      iex> SdmapSdk.ControlFlow.unreached(%{"nodes" => nodes, "edges" => edges, "regions" => []})
      MapSet.new([2])
  """
  @spec unreached(map()) :: MapSet.t(non_neg_integer())
  def unreached(%{"nodes" => [_, _ | _] = nodes, "edges" => edges} = flow) do
    # Nearly every node has a way out, so only a few are left to look at.
    from = edges |> Enum.map(& &1["from"]) |> Enum.sort()
    ends = from |> without_way_out(0, length(nodes)) |> MapSet.new() |> MapSet.delete(0)
    ends = Enum.reduce(edges, ends, &MapSet.delete(&2, &1["to"]))
    Enum.reduce(flow["regions"] || [], ends, &MapSet.delete(&2, &1["handler"]))
  end

  def unreached(_flow), do: MapSet.new()

  defp without_way_out(_from, count, count), do: []
  defp without_way_out([n | rest], i, count) when n < i, do: without_way_out(rest, i, count)
  defp without_way_out([i | rest], i, count), do: without_way_out(rest, i + 1, count)
  defp without_way_out(from, i, count), do: [i | without_way_out(from, i + 1, count)]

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
  a truncated flow, and none without a flow.
  """
  @spec nodes(map() | nil) :: [map()]
  def nodes(%{"nodes" => nodes} = flow) when is_list(nodes) do
    never = never(flow)

    if Enum.empty?(never),
      do: nodes,
      else: for({node, i} <- Enum.with_index(nodes), i not in never, do: node)
  end

  def nodes(_flow), do: []
end
