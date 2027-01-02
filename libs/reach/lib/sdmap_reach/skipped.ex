# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Skipped do
  @moduledoc """
  Which exceptions make a method go on past a node of its `control_flow`
  without running it:

      try { check(order); save(order); } catch (IllegalStateException e) { log(e); }

  If `check` throws, the method ends normally, but `save` has not run. The flow
  has no edge from `check` to the handler, only the `regions` say so.

  An exception counts for a node if a call, a `new` or a `throw` before it in a
  protected range may throw it, and if the method then goes on to its end
  without having to pass the node. Any call may throw that does not say `throws: false`,
  which `settled/3` takes from those that other code intercepts. What the node itself
  throws does not count, nor does a handler that only throws again.
  """

  alias SdmapReach.Dominators
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @typedoc """
  `from`: the node after which the way leaves the one to the skipped node (that
  throws, or the decision before a `throw`), the `handler`, and the exception,
  `nil` for any.
  """
  @type skip :: {from :: non_neg_integer(), handler :: non_neg_integer(), String.t() | nil}

  @typedoc "The skips by node, and what `passes?/3` asks."
  @opaque t :: %{skips: %{non_neg_integer() => [skip()]}, postdominators: Dominators.t() | nil}

  # More open exceptions than that at one node are not told apart.
  @max 8

  @doc """
  The skips of the nodes of a `flow`. `edges` are those `{from, to}` on which it
  goes on without an exception; `checks?`: whether what a check before a `throw`
  keeps from running counts, too. The work
  grows with the nodes, edges and the nodes in protected ranges, for each loop
  within another once more.
  """
  @spec read(map(), [{non_neg_integer(), non_neg_integer()}], boolean()) :: t()
  def read(%{"regions" => [_ | _], "nodes" => nodes} = flow, edges, checks?) do
    nodes = List.to_tuple(nodes)
    caught = caught(flow)
    thrown = for {i, h, _e} <- caught, throw?(nodes, i), do: {i, h}
    final = Enum.find(0..(tuple_size(nodes) - 1), &(elem(nodes, &1)["kind"] == "final"))

    g = %{
      nodes: nodes,
      dominators: Dominators.tree(next(edges ++ for({i, h, _} <- caught, do: {i, h})), 0),
      ends: Dominators.tree(back(edges), final),
      postdominators: Dominators.tree(back(edges ++ thrown), final)
    }

    # Where a throw leaves the way, and what else may throw.
    out =
      for {i, h, e} <- caught,
          Dominators.reached?(g.dominators, i),
          Dominators.reached?(g.postdominators, h),
          at = leaves(g, i),
          checks? or at == i,
          do: {at, {at, i, h, e}}

    before =
      for({from, to} <- edges, do: {to, {:past, from}})
      |> Enum.concat(for {i, h, _e} <- caught, do: {h, {:at, i}})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()

    out = Enum.group_by(out, &elem(&1, 0), &elem(&1, 1))
    %{skips: g |> settle(before, out, %{}) |> skips(g), postdominators: g.postdominators}
  end

  def read(_flow, _edges, _checks?), do: %{skips: %{}, postdominators: nil}

  @doc """
  What skips `node`, in the order of the code. One of which the way passes one of
  `others` anyway does not count: they stand for the same as the node.
  """
  @spec of(t(), non_neg_integer(), [non_neg_integer()]) :: [skip()]
  def of(read, node, others) do
    for {_from, handler, _exception} = skip <- Map.get(read.skips, node, []),
        handler == :more or
          not Enum.any?(others, &Dominators.dominates?(read.postdominators, &1, handler)),
        do: skip
  end

  @doc "The nodes of a flow that may throw, each with a handler and what that catches (`nil` for any)."
  @spec caught(map()) :: [{non_neg_integer(), non_neg_integer(), String.t() | nil}]
  def caught(%{"regions" => [_ | _] = regions, "nodes" => nodes} = flow) do
    nodes = List.to_tuple(nodes)

    ways =
      for %{"from" => i, "to" => h} <- flow["edges"],
          throw?(nodes, i),
          into: MapSet.new(),
          do: {i, h}

    for %{"handler" => h, "nodes" => at} = region when is_integer(h) <- regions,
        i <- at,
        node = elem(nodes, i),
        node["lambda"] != true,
        (node["kind"] in ["call", "create"] and node["throws"] != false) or {i, h} in ways,
        uniq: true,
        do: {i, h, region["exception"]}
  end

  def caught(_flow), do: []

  @doc """
  The methods whose `throws: false` changes, by id: without it at each call of a method that
  other code intercepts, or of one above that in a super class or an interface, and at each
  step that it intercepts itself. It tells of the code that the call runs, and what goes round
  that, such as the commit of a transaction, may throw.
  """
  @spec settled([Element.t()], [Link.t()], %{String.t() => Element.t()}) ::
          %{String.t() => Element.t()}
  def settled(elements, links, by_id) do
    case Enum.filter(links, &(&1.type == "intercepts")) do
      [] ->
        %{}

      intercepts ->
        index = Index.new(by_id, links)
        ids = for l <- intercepts, id <- Index.places(index, l), uniq: true, do: id

        above =
          for(%{type: "implements"} = l <- links, do: l) |> Enum.group_by(& &1.from, & &1.to)

        keys =
          for id <- up(ids, above, MapSet.new(ids)),
              e = by_id[id],
              into: MapSet.new(),
              do: e.key

        steps =
          for(%{to: id} = l <- intercepts, Index.at_steps?(l), do: {id, l})
          |> Enum.group_by(&elem(&1, 0), &elem(&1, 1).attributes["scope"]["nodes"])

        for e <- elements,
            new = may_throw(e, keys, List.flatten(Map.get(steps, e.id, []))),
            into: %{},
            do: {e.id, new}
    end
  end

  defp up([], _above, seen), do: seen

  defp up([id | rest], above, seen) do
    new = Enum.reject(Map.get(above, id, []), &(&1 in seen))
    up(new ++ rest, above, MapSet.union(seen, MapSet.new(new)))
  end

  defp may_throw(%{attributes: %{"control_flow" => %{"nodes" => nodes}}} = e, keys, steps) do
    throws? = fn {node, i} ->
      node["throws"] == false and (node["method"] in keys or i in steps)
    end

    nodes = Enum.with_index(nodes)

    if Enum.any?(nodes, throws?) do
      nodes =
        Enum.map(
          nodes,
          &if(throws?.(&1), do: Map.delete(elem(&1, 0), "throws"), else: elem(&1, 0))
        )

      put_in(e.attributes["control_flow"]["nodes"], nodes)
    end
  end

  defp may_throw(_element, _keys, _steps), do: nil

  defp throw?(nodes, i), do: elem(nodes, i)["kind"] == "throw"

  defp next(edges), do: Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
  defp back(edges), do: Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))

  # The last node before `i`, or `i` itself, from which a way without an exception
  # leads to the end.
  defp leaves(_g, nil), do: nil

  defp leaves(g, i) do
    if Dominators.reached?(g.ends, i), do: i, else: leaves(g, Dominators.parent(g.dominators, i))
  end

  # What was skipped when a node is reached, from what is before it, until loops
  # add nothing more.
  defp settle(g, before, out, found) do
    now =
      Enum.reduce(before, found, fn {node, ways}, found ->
        skips =
          ways
          |> Enum.flat_map(fn
            {:past, from} -> Map.get(found, from, []) ++ Map.get(out, from, [])
            {:at, from} -> Map.get(found, from, [])
          end)
          |> Enum.reject(fn {_, _, h, _} ->
            h != :more and Dominators.dominates?(g.postdominators, node, h)
          end)
          |> Enum.concat(Map.get(found, node, []))
          |> Enum.sort()
          |> Enum.group_by(fn {_, _, h, e} -> {h, e} end)
          |> Enum.map(fn {_, same} -> Enum.reduce(same, &together(g, &2, &1)) end)
          |> Enum.sort()
          |> cut()

        if skips == [], do: found, else: Map.put(found, node, skips)
      end)

    if now == found, do: found, else: settle(g, before, out, now)
  end

  # Of the same exception, the first place, and the last node before all that
  # throw it: a node before that one has run whichever throws.
  defp together(g, {from, i, h, e}, {_from, j, h, e}), do: {from, before(g, i, j), h, e}

  defp before(g, i, j) do
    if Dominators.dominates?(g.dominators, i, j),
      do: i,
      else: before(g, Dominators.parent(g.dominators, i), j)
  end

  defp cut(skips) do
    case Enum.split(skips, @max) do
      {skips, []} -> skips
      {skips, [{from, i, _, _} | _]} -> skips ++ [{from, i, :more, "…"}]
    end
  end

  # What throws only after the node has run does not skip it.
  defp skips(found, g) do
    for {node, skips} <- found,
        skips =
          for(
            {from, i, h, e} <- skips,
            not Dominators.dominates?(g.dominators, node, i),
            do: {from, h, e}
          ),
        skips != [],
        into: %{},
        do: {node, skips}
  end
end
