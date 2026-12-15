# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query.Flow do
  @moduledoc """
  When a step of a method runs, read from the method's `control_flow`
  attribute (see the specification's data model).

  A node runs `:always` if every path from the initial node to the final
  node passes through it. Otherwise it runs under the conditions of the
  decisions it depends on: the decision edges it is control dependent on
  (it post-dominates the edge's target but not the decision), nearest
  last, each followed up to the decisions that decision depends on. A node
  reached only from an exception handler runs when that exception is
  thrown.

  Everything here is a pure function of the graph. Graphs are bounded by
  the specification (500 nodes), so the quadratic post-dominator sets stay
  small. A missing, truncated or inconsistent graph gives `nil`: unknown.
  """

  @typedoc "When a node runs: always, under these conditions (outermost first), or unknown."
  @type condition :: :always | [String.t()] | nil

  @max_conditions 4

  @doc """
  The nodes of `control_flow` that call the method with key `key`,
  in the order of the code.
  """
  @spec calls_to(map() | nil, String.t()) :: [non_neg_integer()]
  def calls_to(%{"nodes" => nodes}, key) when is_list(nodes) do
    for {%{"kind" => "call", "method" => ^key}, i} <- Enum.with_index(nodes), do: i
  end

  def calls_to(_flow, _key), do: []

  @doc "The call nodes of `control_flow` on source line `line`, in the order of the code."
  @spec calls_at(map() | nil, integer()) :: [non_neg_integer()]
  def calls_at(%{"nodes" => nodes}, line) when is_list(nodes) and is_integer(line) do
    for {%{"kind" => "call", "line" => ^line}, i} <- Enum.with_index(nodes), do: i
  end

  def calls_at(_flow, _line), do: []

  @doc """
  When any of `nodes` runs: `:always` if one of them always runs, else the
  conditions of the first one that has them; `nil` if unknown.
  """
  @spec condition(map() | nil, [non_neg_integer()]) :: condition()
  def condition(_flow, []), do: nil

  def condition(flow, nodes) do
    case graph(flow) do
      nil ->
        nil

      g ->
        conditions = Enum.map(nodes, &node_condition(g, &1))
        if :always in conditions, do: :always, else: Enum.find(conditions, &is_list/1)
    end
  end

  @doc """
  Whether node `a` runs before node `b` on every path to `b` (`a`
  dominates `b`), so that `b` comes only after `a`.
  """
  @spec before?(map() | nil, non_neg_integer(), non_neg_integer()) :: boolean()
  def before?(flow, a, b) do
    case graph(flow) do
      nil -> false
      g -> a != b and b in g.reach_from_initial and not reachable?(g.succ, 0, b, a)
    end
  end

  @doc "The text of a condition for people, such as `if order.express()`."
  @spec text(condition()) :: String.t() | nil
  def text(:always), do: "always"
  def text(nil), do: nil
  def text(conditions), do: Enum.join(conditions, ", ")

  ## The graph

  defp graph(%{"nodes" => nodes, "edges" => edges} = flow)
       when is_list(nodes) and is_list(edges) and nodes != [] do
    n = length(nodes)

    edges =
      for %{"from" => f, "to" => t} = e <- edges,
          is_integer(f) and is_integer(t) and f in 0..(n - 1) and t in 0..(n - 1),
          do: {f, t, e["guard"]}

    if Map.get(flow, "truncated") == true, do: nil, else: build(nodes, edges, flow)
  end

  defp graph(_flow), do: nil

  defp build(nodes, edges, flow) do
    n = length(nodes)
    nodes = List.to_tuple(nodes)
    succ = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
    final = Enum.find(0..(n - 1), &(elem(nodes, &1)["kind"] == "final"))

    if final == nil do
      nil
    else
      %{
        nodes: nodes,
        n: n,
        edges: edges,
        succ: succ,
        final: final,
        regions: Map.get(flow, "regions", []),
        reach_from_initial: reach(succ, [0], MapSet.new([0])),
        postdom: postdominators(n, succ, final)
      }
    end
  end

  defp reach(_succ, [], seen), do: seen

  defp reach(succ, [x | rest], seen) do
    new = succ |> Map.get(x, []) |> Enum.reject(&MapSet.member?(seen, &1))
    reach(succ, new ++ rest, Enum.into(new, seen))
  end

  # Whether `to` is reachable from `from` without passing `avoid`.
  defp reachable?(_succ, from, _to, from), do: false

  defp reachable?(succ, from, to, avoid) do
    seen = reach_avoiding(succ, [from], MapSet.new([from]), avoid)
    MapSet.member?(seen, to)
  end

  defp reach_avoiding(_succ, [], seen, _avoid), do: seen

  defp reach_avoiding(succ, [x | rest], seen, avoid) do
    new = succ |> Map.get(x, []) |> Enum.reject(&(&1 == avoid or MapSet.member?(seen, &1)))
    reach_avoiding(succ, new ++ rest, Enum.into(new, seen), avoid)
  end

  # Post-dominator sets: pdom(final) = {final}; pdom(x) = {x} ∪ ∩ pdom(s)
  # over the successors s of x. Nodes without a path to final (a throw)
  # keep all nodes, so they do not narrow the intersection.
  defp postdominators(n, succ, final) do
    all = MapSet.new(0..(n - 1))
    init = Map.new(0..(n - 1), &{&1, if(&1 == final, do: MapSet.new([final]), else: all)})
    iterate(init, n, succ, final, all)
  end

  defp iterate(pdom, n, succ, final, all) do
    next = Enum.reduce((n - 1)..0//-1, pdom, &meet(&1, &2, succ, final, all))
    if next == pdom, do: pdom, else: iterate(next, n, succ, final, all)
  end

  defp meet(final, pdom, _succ, final, _all), do: pdom

  defp meet(x, pdom, succ, _final, all) do
    meet =
      case Map.get(succ, x, []) do
        [] -> all
        succs -> succs |> Enum.map(&pdom[&1]) |> Enum.reduce(&MapSet.intersection/2)
      end

    Map.put(pdom, x, MapSet.put(meet, x))
  end

  defp postdominates?(g, a, b), do: MapSet.member?(g.postdom[b], a)

  ## Conditions

  defp node_condition(g, t) do
    cond do
      t not in 0..(g.n - 1) ->
        nil

      not MapSet.member?(g.reach_from_initial, t) ->
        handler_condition(g, t)

      postdominates?(g, t, 0) ->
        :always

      true ->
        case guards(g, t, MapSet.new([t]), 0) do
          [] -> nil
          list -> list |> Enum.uniq() |> Enum.take(-@max_conditions)
        end
    end
  end

  # The guards of the decision edges `t` depends on, outermost first. With
  # several (a node reached after a merge of branches), the first in the
  # order of the code.
  defp guards(_g, _t, _seen, depth) when depth > 16, do: []

  defp guards(g, t, seen, depth) do
    case controlling(g, t) do
      [] ->
        []

      [{d, guard} | _] ->
        if MapSet.member?(seen, d),
          do: [guard_text(elem(g.nodes, d), guard)],
          else:
            guards(g, d, MapSet.put(seen, d), depth + 1) ++ [guard_text(elem(g.nodes, d), guard)]
    end
  end

  # The decision edges (d → s, guard) where t post-dominates s but does not
  # strictly post-dominate d, sorted by d.
  defp controlling(g, t) do
    for {d, s, guard} <- g.edges,
        guard != nil,
        d != t,
        postdominates?(g, t, s),
        not postdominates?(g, t, d),
        MapSet.member?(g.reach_from_initial, d) do
      {d, guard}
    end
    |> Enum.sort()
  end

  # A condition the analyzer could not name: still told apart by its line
  # and its branch, since the guard "true" is the `then` part.
  defp guard_text(%{"computed" => true, "line" => line}, "true"),
    do: "if the condition on line #{line} holds"

  defp guard_text(%{"computed" => true, "line" => line}, "false"),
    do: "if the condition on line #{line} fails"

  defp guard_text(%{"computed" => true, "line" => line}, "default"),
    do: "if the value on line #{line} is none of the cases"

  defp guard_text(%{"computed" => true, "line" => line}, "case " <> values),
    do: "if the value on line #{line} is #{values}"

  defp guard_text(%{"condition" => c}, "true") when is_binary(c), do: "if #{c}"
  defp guard_text(%{"condition" => c}, "false") when is_binary(c), do: "if not (#{c})"

  defp guard_text(%{"condition" => c}, "default") when is_binary(c),
    do: "if #{c} is none of the cases"

  defp guard_text(%{"condition" => c}, "case " <> values) when is_binary(c),
    do: "if #{c} is #{values}"

  defp guard_text(%{"line" => line}, _guard) when is_integer(line),
    do: "under a condition (line #{line})"

  defp guard_text(_node, _guard), do: "under a condition"

  defp handler_condition(g, t) do
    Enum.find_value(g.regions, fn r ->
      h = r["handler"]

      if is_integer(h) and (h == t or MapSet.member?(reach(g.succ, [h], MapSet.new([h])), t)),
        do: ["if #{r["exception"] || "an exception"} is thrown"]
    end)
  end
end
