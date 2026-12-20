# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Closure do
  import Bitwise

  @moduledoc """
  What each node of a directed graph reaches: the union of the sets of
  the nodes it reaches, itself included. A set is a bit set: a
  non-negative integer, so that a union is one `bor`.

  The graph may have cycles. Each strongly connected component is found
  once by Tarjan's algorithm, which finds a component only after all
  components it reaches; its set is then the union of its members' sets
  and of the sets of the components they lead to. That takes one pass
  over the edges.
  """

  @doc """
  The union of the sets in `sets` over the nodes that each node reaches
  by the edges `succ` (node => successors), itself included. Nodes whose
  union is empty are left out.
  """
  @spec closure(%{term() => [term()]}, %{term() => non_neg_integer()}) ::
          %{term() => pos_integer()}
  def closure(succ, sets) do
    nodes = (Map.keys(succ) ++ Map.keys(sets)) |> Enum.uniq() |> Enum.sort()
    state = %{index: 0, idx: %{}, low: %{}, stack: [], on: %{}, out: %{}}

    nodes
    |> Enum.reduce(state, fn v, st ->
      if Map.has_key?(st.idx, v), do: st, else: strong(v, succ, sets, st)
    end)
    |> Map.fetch!(:out)
  end

  defp strong(v, succ, sets, st) do
    st = %{
      st
      | idx: Map.put(st.idx, v, st.index),
        low: Map.put(st.low, v, st.index),
        index: st.index + 1,
        stack: [v | st.stack],
        on: Map.put(st.on, v, true)
    }

    st = Enum.reduce(Map.get(succ, v, []), st, &visit(v, &1, succ, sets, &2))

    if st.low[v] == st.idx[v], do: component(v, succ, sets, st), else: st
  end

  defp visit(v, w, succ, sets, st) do
    cond do
      not Map.has_key?(st.idx, w) ->
        st = strong(w, succ, sets, st)
        %{st | low: Map.put(st.low, v, min(st.low[v], st.low[w]))}

      Map.has_key?(st.on, w) ->
        %{st | low: Map.put(st.low, v, min(st.low[v], st.idx[w]))}

      true ->
        st
    end
  end

  # Pops the component of root `v` and gives each member its set.
  defp component(v, succ, sets, st) do
    {members, rest} = pop(st.stack, v, [])
    inside = MapSet.new(members)

    set =
      Enum.reduce(members, 0, fn m, acc ->
        acc ||| Map.get(sets, m, 0) ||| beyond(Map.get(succ, m, []), inside, st.out)
      end)

    out =
      if set == 0,
        do: st.out,
        else: Enum.reduce(members, st.out, &Map.put(&2, &1, set))

    %{st | stack: rest, on: Map.drop(st.on, members), out: out}
  end

  # The union of the sets of the successors outside the component.
  defp beyond(successors, inside, out) do
    Enum.reduce(successors, 0, fn w, acc ->
      if MapSet.member?(inside, w), do: acc, else: acc ||| Map.get(out, w, 0)
    end)
  end

  defp pop([v | rest], v, acc), do: {[v | acc], rest}
  defp pop([w | rest], v, acc), do: pop(rest, v, [w | acc])
end
