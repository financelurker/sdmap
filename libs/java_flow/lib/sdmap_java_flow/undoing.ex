# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Undoing do
  @moduledoc """
  Where a method runs in a transaction that its code begins or rolls back itself, and
  whether what it writes there may be lost:

      begin(); save(a); if (bad) rollback(); else commit(); save(b);

  `a` may be lost, `b` not. The ways of the code are followed forward and backward, each
  node once, so the work is linear in the nodes and edges.
  """

  alias SdmapJavaArchive.Transactions
  alias SdmapReach.Origins
  alias SdmapSdk.{ControlFlow, Link}

  @typedoc """
  What a node does (`t:SdmapJavaArchive.Transactions.step/0`), or `:throws` if it may end the
  method with an exception.
  """
  @type step :: Transactions.step() | :throws

  @typedoc """
  What becomes of a write in an open transaction: it is `:lost`, as the whole transaction is
  rolled back on every way, it may be `:undone` though the method returns, or only where an
  exception or an error answer follows (`:unless_error`), or neither (`:open`).
  """
  @type place :: :lost | :undone | :unless_error | :open
  @type places :: %{non_neg_integer() => place()}

  @doc "What the code of a method does with a transaction itself, by the node."
  @spec steps(map() | nil) :: %{non_neg_integer() => Transactions.step()}
  def steps(%{"nodes" => nodes} = flow) do
    steps =
      for {n, i} <- Enum.with_index(nodes), step = Transactions.step(n), into: %{}, do: {i, step}

    # Which nodes never run is asked only of the few flows with such a call.
    if steps == %{}, do: steps, else: Map.drop(steps, Enum.to_list(ControlFlow.unreached(flow)))
  end

  def steps(_flow), do: %{}

  @doc "The `persists` of what a method writes at these nodes, or at any (`nil`), or nil if it is stored."
  @spec persists(places(), [non_neg_integer()] | nil) :: String.t() | nil
  def persists(places, nodes) do
    found = Map.values(if nodes, do: Map.take(places, nodes), else: places)

    cond do
      :lost in found or :undone in found -> "possible"
      :unless_error in found -> "unless_error"
      true -> nil
    end
  end

  @doc "The link with this `persists`."
  @spec put(Link.t(), String.t() | nil) :: Link.t()
  def put(link, nil), do: link
  def put(link, how), do: %{link | attributes: Map.put(link.attributes, "persists", how)}

  @doc """
  The nodes that run in such a transaction. `steps` has what the nodes do, by number. In
  a method that begins none, the one that it rolls back is open from the start.
  """
  @spec places(map(), %{non_neg_integer() => step()}) :: places()
  def places(%{"nodes" => nodes, "edges" => edges} = flow, steps) do
    nodes = Enum.with_index(nodes, &{&2, &1})
    edges = for %{"from" => from, "to" => to} <- edges, do: {from, to}

    within =
      Enum.reject(edges, &(steps[elem(&1, 0)] in [:begins, :ends, :undoes])) ++ thrown(flow)

    {forward, back} = {ways(within), turned(within)}
    begun = after_steps(edges, steps, :begins)
    started = if :begins in Map.values(steps), do: begun, else: [0]

    # A rollback counts where the method returns after it.
    returning = returning(nodes, edges)
    rolled = for {i, step} <- steps, step in [:undoes, :marks], is_map_key(returning, i), do: i
    marked = after_steps(edges, Map.take(steps, rolled), :marks)
    undone = rolled |> before(back) |> Map.merge(Origins.leading(marked, forward))
    kept = if undone == %{}, do: %{}, else: kept(nodes, steps, back, Map.new(thrown(flow)))
    failed = before(for({i, n} <- nodes, fails?(n, steps[i]), do: i), back)

    for {i, true} <- Origins.leading(started, forward),
        into: %{},
        do: {i, place(is_map_key(undone, i), is_map_key(kept, i), is_map_key(failed, i))}
  end

  defp place(true = _undone?, false = _kept?, _failed?), do: :lost
  defp place(true, true, _failed?), do: :undone
  defp place(false, _kept?, true), do: :unless_error
  defp place(false, _kept?, false), do: :open

  # The nodes from which the code may get to the end of the transaction without rolling all of
  # it back. An exception that the code neither throws itself nor catches does that as well.
  defp kept(nodes, steps, back, caught) do
    at = Map.new(nodes)
    dooms? = &(steps[&1] == :undoes or (steps[&1] == :marks and Transactions.whole?(at[&1])))
    leaves? = &(&2["kind"] == "return" or (&2["kind"] == "throw" and not is_map_key(caught, &1)))
    ends = for {i, n} <- nodes, steps[i] == :ends or leaves?.(i, n), do: i
    back = Map.new(back, fn {to, from} -> {to, Enum.reject(from, dooms?)} end)
    Origins.leading(ends, back)
  end

  # An exception leaves the transaction as it was before the node.
  defp thrown(flow), do: for(r <- flow["regions"] || [], i <- r["nodes"], do: {i, r["handler"]})

  @doc "Whether a method may still return, and without an error, after it was at a node."
  @spec returns?(map(), non_neg_integer()) :: boolean()
  def returns?(%{"nodes" => nodes, "edges" => edges} = flow, i) do
    edges = for(%{"from" => from, "to" => to} <- edges, do: {from, to}) ++ thrown(flow)
    nodes |> Enum.with_index(&{&2, &1}) |> returning(edges) |> is_map_key(i)
  end

  # The nodes from which the code gets to a normal return.
  defp returning(nodes, edges) do
    failed = for {i, %{"outcome" => "error"}} <- nodes, into: %{}, do: {i, true}
    ended = for {i, %{"kind" => "return"}} <- nodes, not is_map_key(failed, i), do: i
    Origins.leading(ended, edges |> Enum.reject(&is_map_key(failed, elem(&1, 0))) |> turned())
  end

  # Whether the method may end at a node without what it wrote in the transaction.
  defp fails?(_node, step) when step in [:undoes, :marks, :throws], do: true
  defp fails?(%{"kind" => kind}, _step) when kind in ["throw", "return"], do: true
  defp fails?(node, _step), do: node["outcome"] == "error" or is_map_key(node, "throws_if")

  # The nodes that follow on those which do this.
  defp after_steps(edges, steps, step), do: for({from, to} <- edges, steps[from] == step, do: to)

  defp ways(edges), do: Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
  defp turned(edges), do: Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))

  # The nodes from which the code gets to others in the same transaction.
  defp before(nodes, back),
    do: nodes |> Enum.flat_map(&Map.get(back, &1, [])) |> Origins.leading(back)
end
