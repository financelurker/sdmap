# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.EveryWay do
  @moduledoc """
  Whether a method that ends normally has surely run one of some nodes of
  its `control_flow`, such as the calls that save an object.

  Ways that end with an exception do not count: after `if (order == null)
  throw …; save(order);` the object is saved. A node in a protected range
  (`regions`) may throw instead of doing what it does, and the code goes on
  in the handler, to which the flow has no edge: after `try { save(order); }
  catch (…) { log(…); }` the object may not be saved. Nor
  does a lambda or method reference count, which may not run where it is made.
  """

  @quiet ~w(initial merge return final)

  @doc """
  Whether every way of the flow to its end passes one of `nodes`. `false`
  if there are no nodes, no flow, or if it was cut.
  """
  @spec passes?(map() | nil, [non_neg_integer()]) :: boolean()
  def passes?(%{"nodes" => nodes, "truncated" => false} = flow, [_ | _] = on_way) do
    next = Enum.group_by(flow["edges"], & &1["from"], & &1["to"])
    lambda? = for {%{"lambda" => true}, i} <- Enum.with_index(nodes), into: MapSet.new(), do: i
    on_way = MapSet.difference(MapSet.new(on_way), lambda?)

    caught =
      for(r <- flow["regions"], i <- r["nodes"], do: {i, r["handler"]})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    # From a node on the way only its exceptions lead on. The edges of a
    # throw say what catches it.
    next =
      for {%{"kind" => kind}, i} <- Enum.with_index(nodes), into: %{} do
        caught = if kind in ["throw" | @quiet], do: [], else: Map.get(caught, i, [])
        {i, if(i in on_way, do: caught, else: caught ++ Map.get(next, i, []))}
      end

    seen = reach([0], next, MapSet.new([0]))
    not Enum.any?(Enum.with_index(nodes), fn {n, i} -> n["kind"] == "final" and i in seen end)
  end

  def passes?(_flow, _nodes), do: false

  defp reach([], _next, seen), do: seen

  defp reach([i | rest], next, seen) do
    {rest, seen} =
      Enum.reduce(Map.get(next, i, []), {rest, seen}, fn j, {rest, seen} ->
        if j in seen, do: {rest, seen}, else: {[j | rest], MapSet.put(seen, j)}
      end)

    reach(rest, next, seen)
  end
end
