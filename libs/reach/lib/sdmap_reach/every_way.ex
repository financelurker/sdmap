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

  alias SdmapSdk.Element

  @quiet ~w(initial merge return final)

  @doc """
  Whether every way of the flow to its end passes one of `nodes`. `false`
  if there are no nodes, no flow, or if it was cut.
  """
  @spec passes?(map() | nil, [non_neg_integer()]) :: boolean()
  def passes?(%{"nodes" => nodes, "truncated" => false} = flow, [_ | _] = on_way) do
    seen = before(flow, on_way)
    not Enum.any?(Enum.with_index(nodes), fn {n, i} -> n["kind"] == "final" and i in seen end)
  end

  def passes?(_flow, _nodes), do: false

  @doc """
  Those of `nodes` that a way reaches which passes none of the others before
  it, such as the calls that load what the later ones only use. All of them
  in a flow that was cut.
  """
  @spec first(map(), [non_neg_integer()]) :: [non_neg_integer()]
  def first(%{"truncated" => false} = flow, [_, _ | _] = nodes) do
    seen = before(flow, nodes)
    Enum.filter(nodes, &(&1 in seen))
  end

  def first(_flow, nodes), do: nodes

  # The nodes that a way reaches without going on from one of those `on_way`.
  defp before(%{"nodes" => nodes} = flow, on_way) do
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

    reach([0], next, MapSet.new([0]))
  end

  @doc """
  The attributes `joined` of a link that stands for the `found` ones, those of
  links of one `method` (`SdmapSdk.Link.join_places/2`), with what they say of
  its `runs`.

  A link says one thing of all its places: that they may run, if this holds
  for one of them where no other one surely happens. Of links that tell no
  object (`operations`), one that surely happens on every way is enough. One
  with only some of its texts is possible unless the joined choices say that
  each text at the call leads to it.
  """
  @spec put_runs(map(), [map()], Element.t()) :: map()
  def put_runs(joined, found, method) do
    attributes = Map.delete(joined, "runs")

    if possible?(joined, found, method),
      do: Map.put(attributes, "runs", "possible"),
      else: attributes
  end

  @doc """
  The attributes of a link that possibly does what it says, also with the texts that a
  caller gives (`given` of its `choices`).
  """
  @spec possible(map()) :: map()
  def possible(attributes) do
    attributes = Map.put(attributes, "runs", "possible")

    if is_map_key(attributes, "choices"),
      do:
        Map.update!(attributes, "choices", fn all -> Enum.map(all, &Map.delete(&1, "given")) end),
      else: attributes
  end

  @doc """
  The attributes `joined` of a link that stands for the `found` ones, as in
  `put_runs/3`, with `runs: possible` for each of its `operations` that they may
  leave out: the link surely happens, but this one is only possible there, or not
  on every way. Those left without it surely happen: each, or one of them. A link of
  `found` may stand for several accesses itself.
  """
  @spec put_operations(map(), [map()], Element.t()) :: map()
  def put_operations(%{"operations" => [_, _ | _] = operations} = joined, found, method) do
    operations = operations |> Enum.map(&Map.delete(&1, "runs")) |> Enum.uniq() |> Enum.sort()
    joined = %{joined | "operations" => operations}
    if is_map_key(joined, "runs"), do: joined, else: mark_operations(joined, found, method)
  end

  def put_operations(joined, _found, _method), do: joined

  defp mark_operations(joined, found, method) do
    places = for a <- found, node <- a["nodes"] || [nil], into: MapSet.new(), do: node

    sure =
      for %{"operations" => done} = a <- found,
          a["runs"] != "possible",
          operation <- done,
          not is_map_key(operation, "runs"),
          node <- a["nodes"] || [nil],
          do: {operation, node}

    sure = Enum.group_by(sure, &elem(&1, 0), &elem(&1, 1))

    always =
      for {operation, nodes} <- sure,
          MapSet.equal?(MapSet.new(nodes), places) or
            passes?(method.attributes["control_flow"], nodes),
          do: operation

    # Where none is on every way, one of those that a place surely has is.
    always = if always == [], do: Map.keys(sure), else: always
    mark = &if(&1 in always, do: &1, else: Map.put(&1, "runs", "possible"))
    %{joined | "operations" => Enum.map(joined["operations"], mark)}
  end

  defp possible?(joined, found, method) do
    {chosen, others} = Enum.split_with(found, &is_map_key(&1, "choices"))
    open = for %{"node" => node} <- joined["choices"] || [], do: node
    nodes = Enum.flat_map(chosen, & &1["nodes"])

    {possible, sure} =
      others
      |> Enum.map(&{&1["runs"], &1["nodes"] || [nil]})
      |> Kernel.++([{"possible", open}, {nil, Enum.reject(nodes, &(&1 in open))}])
      |> Enum.split_with(&match?({"possible", _}, &1))

    places = fn found -> for {_, nodes} <- found, node <- nodes, into: MapSet.new(), do: node end
    sure = places.(sure)

    not MapSet.subset?(places.(possible), sure) and
      (Enum.any?(found, &is_map_key(&1, "operations")) or
         not passes?(method.attributes["control_flow"], MapSet.to_list(sure)))
  end

  defp reach([], _next, seen), do: seen

  defp reach([i | rest], next, seen) do
    {rest, seen} =
      Enum.reduce(Map.get(next, i, []), {rest, seen}, fn j, {rest, seen} ->
        if j in seen, do: {rest, seen}, else: {[j | rest], MapSet.put(seen, j)}
      end)

    reach(rest, next, seen)
  end
end
