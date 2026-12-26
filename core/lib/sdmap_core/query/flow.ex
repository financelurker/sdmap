# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Flow do
  @moduledoc """
  When a step of a method runs, read from the method's `control_flow`
  attribute (see the specification's data model).

  A node runs `:always` if every path from the initial node to the final
  node passes through it. Otherwise it runs under the conditions of the
  decisions it depends on: the decision edges it is control dependent on
  (it post-dominates the edge's target but not the decision), nearest
  last, each followed up to the decisions that decision depends on. A node
  reached only from an exception handler runs when that exception is
  thrown: the edge from a `throw` to its handler shows one way there, but
  any call in the region is another.

  A way that ends in an exception or ends the program does not count, so a
  check that only throws is no condition of what comes after it. A node
  with no other way on, such as a log before the `throw`, has its
  conditions among the ways that end so. A loop without an end counts as
  left where it begins again.

  Everything here is a pure function of the graph. `read/1` and `analyze/1`
  read it once, in time that grows nearly linearly with its nodes and edges
  (but for the loops of `analyze/1`); after that, a condition and an order
  are lookups. A missing, truncated or inconsistent graph gives `nil`: unknown.
  """

  alias SdmapReach.{Dominators, Order}

  @typedoc """
  When a node runs: always, under these conditions (outermost first), or
  unknown. Of more than four conditions, the innermost four follow `"…"`.
  """
  @type condition :: :always | [String.t()] | nil

  @max_conditions 4

  @typedoc """
  The control flow of one method, read once for all questions about it. A
  reader that asks more than once keeps it.
  """
  @opaque t :: %{calls: map(), lines: map(), graph: map() | nil}

  @doc "Reads `control_flow` for the other functions."
  @spec read(map() | nil) :: t()
  def read(flow), do: read(flow, graph(flow, :plain))

  defp read(flow, graph), do: %{calls: Order.calls(flow), lines: lines(flow), graph: graph}

  defp lines(%{"nodes" => nodes}) when is_list(nodes) do
    calls = for {%{"kind" => "call", "line" => line}, i} <- Enum.with_index(nodes), do: {line, i}
    Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1))
  end

  defp lines(_flow), do: %{}

  @doc """
  The nodes that call the method with key `key`, in the order of the code
  (see `SdmapReach.Order.calls_to/2`).
  """
  @spec calls_to(t(), String.t()) :: [non_neg_integer()]
  def calls_to(read, key), do: Map.get(read.calls, key, [])

  @doc """
  The steps out of a method in the order of its code, so that every
  reader lists them alike (see `SdmapReach.Order.in_order/3`).
  """
  @spec in_order([step], map() | nil, (String.t() -> String.t() | nil)) :: [step]
        when step: tuple()
  defdelegate in_order(steps, flow, key), to: Order

  @doc "The call nodes on source line `line`, in the order of the code."
  @spec calls_at(t(), integer()) :: [non_neg_integer()]
  def calls_at(read, line), do: Map.get(read.lines, line, [])

  @doc """
  When any of `nodes` runs: `:always` if one of them always runs, else the
  conditions of the first one that has them; `nil` if unknown.
  """
  @spec condition(t(), [non_neg_integer()]) :: condition()
  def condition(%{graph: nil}, _nodes), do: nil
  def condition(_read, []), do: nil

  def condition(%{graph: g}, nodes) do
    conditions = Enum.map(nodes, &node_condition(g, &1))
    if :always in conditions, do: :always, else: Enum.find(conditions, &is_list/1)
  end

  @doc """
  Whether node `a` runs before node `b` on every path to `b` (`a`
  dominates `b`), so that `b` comes only after `a`.
  """
  @spec before?(t(), non_neg_integer(), non_neg_integer()) :: boolean()
  def before?(%{graph: nil}, _a, _b), do: false
  def before?(%{graph: g}, a, b), do: a != b and Dominators.dominates?(g.dominators, a, b)

  @doc """
  Where node `i` stands in the tree of what runs before what: its number,
  and the last one of the nodes that come only after it, which have the
  numbers between (`SdmapReach.Dominators.span/2`); `nil` if unknown.
  """
  @spec span(t(), non_neg_integer()) :: {non_neg_integer(), non_neg_integer()} | nil
  def span(%{graph: nil}, _i), do: nil
  def span(%{graph: g}, i), do: Dominators.span(g.dominators, i)

  @doc "The text of a condition for people, such as `if order.express()`."
  @spec text(condition()) :: String.t() | nil
  def text(:always), do: "always"
  def text(nil), do: nil
  def text(conditions), do: Enum.join(conditions, ", ")

  @doc "How many nodes the control flow has; 0 if unknown."
  @spec size(t()) :: non_neg_integer()
  def size(%{graph: nil}), do: 0
  def size(%{graph: g}), do: g.n

  ## Decisions, for trees of decisions

  @typedoc """
  What a node depends on: `[]` if it always runs, the decision edges
  `{decision node, guard}` on the way to it (outermost first), with
  `{:catch, exception}` for a node of an exception handler; `nil` if
  unknown.
  """
  @type dependence :: [{non_neg_integer(), String.t()} | {:catch, String.t()}] | nil

  @typedoc """
  A decision node: its `condition` (or `nil` where the code computes it,
  then `computed: true`), its `line`, its `guards` in the order of its
  edges, how each branch `ends` (`:throw` if every way from it ends in an
  exception, `:return` if it leaves the method before the flows of the
  decision join again, `nil` otherwise), and for the decision of a loop
  the guards that stay in the loop (`loop`).
  """
  @type decision :: %{
          node: non_neg_integer(),
          condition: String.t() | nil,
          computed: boolean(),
          line: pos_integer() | nil,
          guards: [String.t()],
          ends: %{String.t() => :throw | :return | nil},
          loop: [String.t()] | nil
        }

  @doc """
  Reads `control_flow` for `dependence/2` and `decision/2`. Unlike `read/1`,
  it treats a `throw` as a way out of the method, so that a step after a
  check that throws depends on the check.
  """
  @spec analyze(map() | nil) :: t()
  def analyze(flow) do
    g = graph(flow, :throw_exits)
    read(flow, g && Map.put(g, :loops, loops(g)))
  end

  @doc """
  What any of `nodes` depends on: `[]` if one of them always runs, else
  the dependence of the first one that has one; `nil` if unknown.
  """
  @spec dependence(t(), [non_neg_integer()]) :: dependence()
  def dependence(%{graph: nil}, _nodes), do: nil
  def dependence(_read, []), do: nil

  def dependence(%{graph: a}, nodes) do
    deps = Enum.map(nodes, &node_dependence(a, &1))
    if [] in deps, do: [], else: Enum.find(deps, &is_list/1)
  end

  @doc "The decision at node `d`, or `nil` if `d` is no decision."
  @spec decision(t(), non_neg_integer()) :: decision() | nil
  def decision(%{graph: a}, d) do
    case elem(a.nodes, d) do
      %{"kind" => "decision"} = node ->
        out = for {^d, s, guard} <- a.edges, guard != nil, do: {guard, s}
        guards = out |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort_by(&guard_rank/1)

        %{
          node: d,
          condition: if(is_binary(node["condition"]), do: node["condition"]),
          computed: node["computed"] == true or not is_binary(node["condition"]),
          line: if(is_integer(node["line"]), do: node["line"]),
          guards: guards,
          ends: Map.new(guards, &{&1, branch_end(a, d, succs(out, &1), others(out, &1))}),
          loop: Map.get(a.loops, d)
        }

      _ ->
        nil
    end
  end

  @doc "The text of a guard for people: `yes`, `no`, or the cases of a switch."
  @spec guard_text(String.t()) :: String.t()
  def guard_text("true"), do: "yes"
  def guard_text("false"), do: "no"
  def guard_text(guard), do: guard

  defp succs(out, guard), do: for({^guard, s} <- out, do: s)
  defp others(out, guard), do: for({g, s} <- out, g != guard, do: s)

  # `true` before `false`, cases in the order of the code, `default` last.
  defp guard_rank("true"), do: 0
  defp guard_rank("false"), do: 1
  defp guard_rank("default"), do: 3
  defp guard_rank(_case), do: 2

  defp node_dependence(a, t) do
    cond do
      t not in 0..(a.n - 1)//1 ->
        nil

      not Dominators.reached?(a.dominators, t) ->
        case handler_condition(a, t) do
          nil -> nil
          _ -> [{:catch, handler_exception(a, t)}]
        end

      postdominates?(a, t, 0) ->
        []

      true ->
        case dependence_path(a, t, MapSet.new([t]), []) do
          [] -> nil
          path -> path
        end
    end
  end

  # The decision edges `t` depends on, outermost first, before `inner`.
  defp dependence_path(a, t, seen, inner) do
    case a.control[t] do
      nil ->
        inner

      {d, _guard} = edge ->
        if d in seen,
          do: [edge | inner],
          else: dependence_path(a, d, MapSet.put(seen, d), [edge | inner])
    end
  end

  defp handler_exception(a, t) do
    case a.handlers[t] do
      %{"exception" => e} when is_binary(e) -> e
      _ -> "any"
    end
  end

  # How a branch from decision `d` through `succs` ends: in an exception
  # if it reaches no return; leaving the method early if, inside a loop, it
  # does not come back to `d` while another branch does, and the two share
  # no node but the final one.
  defp branch_end(a, d, succs, others) do
    seen = reach_from(%{a | succ: a.ways}, succs, d)
    returns? = Enum.any?(seen, &(elem(a.nodes, &1)["kind"] == "return"))
    rest = reach_from(a, others, d)

    cond do
      not returns? and Enum.any?(seen, &(elem(a.nodes, &1)["kind"] == "throw")) ->
        :throw

      not back?(a, succs, d) and back?(a, others, d) and
          MapSet.subset?(MapSet.intersection(seen, rest), MapSet.new([a.final])) ->
        :return

      true ->
        nil
    end
  end

  defp back?(a, starts, d), do: MapSet.member?(reach(a.succ, starts, MapSet.new(starts)), d)

  defp reach_from(a, starts, avoid) do
    starts = Enum.reject(starts, &(&1 == avoid))
    reach_avoiding(a.succ, starts, MapSet.new(starts), avoid)
  end

  # The decisions of loops, each with the guards that stay in the loop. A
  # back edge t → h (h dominates t) closes a loop; its decision is t if t
  # decides, else the first decision after h on a straight way.
  defp loops(a) do
    pred = Enum.group_by(a.edges, &elem(&1, 1), &elem(&1, 0))

    for {t, h, _} <- a.edges,
        back_edge?(a, t, h),
        body = loop_body(pred, t, h),
        d = loop_decision(a, t, h, body),
        d != nil,
        reduce: %{} do
      acc ->
        stay = for {^d, s, g} <- a.edges, g != nil, MapSet.member?(body, s), do: g
        all = for {^d, _s, g} <- a.edges, g != nil, do: g

        if stay == [] or Enum.uniq(stay) == Enum.uniq(all),
          do: acc,
          else: Map.update(acc, d, Enum.uniq(stay), &Enum.uniq(&1 ++ stay))
    end
  end

  # A way that the initial node does not reach counts as a loop, too.
  defp back_edge?(a, t, h),
    do: not Dominators.reached?(a.dominators, t) or Dominators.dominates?(a.dominators, h, t)

  defp loop_body(pred, t, h),
    do: back(pred, [t], MapSet.new([h, t]))

  defp back(_pred, [], seen), do: seen

  defp back(pred, [x | rest], seen) do
    new = pred |> Map.get(x, []) |> Enum.reject(&MapSet.member?(seen, &1))
    back(pred, new ++ rest, Enum.into(new, seen))
  end

  defp loop_decision(a, t, h, body) do
    if elem(a.nodes, t)["kind"] == "decision", do: t, else: straight_decision(a, h, body, a.n)
  end

  defp straight_decision(_a, _x, _body, 0), do: nil

  defp straight_decision(a, x, body, budget) do
    cond do
      not MapSet.member?(body, x) ->
        nil

      elem(a.nodes, x)["kind"] == "decision" ->
        x

      true ->
        case Map.get(a.succ, x, []) do
          [s] -> straight_decision(a, s, body, budget - 1)
          _ -> nil
        end
    end
  end

  ## The graph

  defp graph(%{"nodes" => nodes, "edges" => edges} = flow, exits)
       when is_list(nodes) and is_list(edges) and nodes != [] do
    all = edges(edges, length(nodes))
    edges = all |> going_on(nodes) |> endless(nodes)

    cond do
      Map.get(flow, "truncated") == true -> nil
      exits == :throw_exits -> build(nodes, edges ++ exits(nodes, edges), flow, all)
      true -> with_ends(build(nodes, edges, flow, all), nodes, edges, flow, all)
    end
  end

  defp graph(_flow, _exits), do: nil

  # A node that does not lead to the final one, as before a throw, has its
  # conditions in the graph where a throw leads there, too (`ends`).
  defp with_ends(nil, _nodes, _edges, _flow, _all), do: nil

  defp with_ends(g, nodes, edges, flow, all) do
    if Enum.all?(0..(g.n - 1), &leaves?(g, &1)),
      do: g,
      else: Map.put(g, :ends, build(nodes, edges ++ exits(nodes, edges), flow, all))
  end

  # A loop without an end is left where it begins again: each of its edges
  # back also leads to the final node, those of outer loops first.
  defp endless(edges, nodes) do
    case Enum.find_index(nodes, &(&1["kind"] == "final")) do
      nil -> edges
      final -> endless(edges, final, for({f, t, guard} <- edges, t <= f, do: {t, f, guard}))
    end
  end

  defp endless(edges, final, back) do
    pred = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))

    {added, _seen} =
      back
      |> Enum.sort()
      |> Enum.chunk_by(&elem(&1, 0))
      |> Enum.reduce({[], reach(pred, [final], MapSet.new([final]))}, fn loop, {added, seen} ->
        out = for {_t, f, guard} <- loop, f not in seen, do: {f, final, guard}
        from = Enum.map(out, &elem(&1, 0))
        {out ++ added, reach(pred, from, MapSet.union(seen, MapSet.new(from)))}
      end)

    edges ++ added
  end

  defp edges(edges, n) do
    for %{"from" => f, "to" => t} = e <- edges,
        is_integer(f) and is_integer(t) and f in 0..(n - 1) and t in 0..(n - 1),
        do: {f, t, e["guard"]}
  end

  # The edges where the flow goes on. The others leave a `throw` for a
  # handler, or a call that ends the program for the final node, to which
  # else only returns lead.
  defp going_on(edges, nodes) do
    kinds = nodes |> Enum.map(& &1["kind"]) |> List.to_tuple()
    returns? = Enum.any?(edges, fn {from, _to, _guard} -> elem(kinds, from) == "return" end)

    Enum.reject(edges, fn {from, to, _guard} ->
      elem(kinds, from) == "throw" or
        (returns? and elem(kinds, from) == "call" and elem(kinds, to) == "final")
    end)
  end

  # An edge from each node where the flow does not go on to the final node,
  # so that a throw leaves the method like a return.
  defp exits(nodes, edges) do
    from = MapSet.new(edges, &elem(&1, 0))

    case Enum.find_index(nodes, &(is_map(&1) and &1["kind"] == "final")) do
      nil ->
        []

      final ->
        for {%{"kind" => kind}, i} <- Enum.with_index(nodes),
            kind in ["throw", "call"],
            not MapSet.member?(from, i),
            do: {i, final, nil}
    end
  end

  # `ways` has the successors by all edges (see `going_on/2`).
  defp build(nodes, edges, flow, all) do
    n = length(nodes)
    nodes = List.to_tuple(nodes)
    succ = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
    final = Enum.find(0..(n - 1), &(elem(nodes, &1)["kind"] == "final"))

    if final == nil do
      nil
    else
      pred = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))

      g = %{
        nodes: nodes,
        n: n,
        edges: edges,
        succ: succ,
        ways: Enum.group_by(all, &elem(&1, 0), &elem(&1, 1)),
        final: final,
        handlers: handlers(Map.get(flow, "regions", []), succ),
        dominators: Dominators.tree(succ, 0),
        postdominators: Dominators.tree(pred, final)
      }

      Map.put(g, :control, control(g))
    end
  end

  # The first region whose handler leads to each node.
  defp handlers(regions, succ) do
    for %{"handler" => h} = region when is_integer(h) <- regions,
        reduce: %{},
        do: (seen -> handled([h], region, succ, seen))
  end

  defp handled([], _region, _succ, seen), do: seen

  defp handled([x | rest], region, succ, seen) when is_map_key(seen, x),
    do: handled(rest, region, succ, seen)

  defp handled([x | rest], region, succ, seen),
    do: handled(Map.get(succ, x, []) ++ rest, region, succ, Map.put(seen, x, region))

  defp reach(_succ, [], seen), do: seen

  defp reach(succ, [x | rest], seen) do
    new = succ |> Map.get(x, []) |> Enum.reject(&MapSet.member?(seen, &1))
    reach(succ, new ++ rest, Enum.into(new, seen))
  end

  defp reach_avoiding(_succ, [], seen, _avoid), do: seen

  defp reach_avoiding(succ, [x | rest], seen, avoid) do
    new = succ |> Map.get(x, []) |> Enum.reject(&(&1 == avoid or MapSet.member?(seen, &1)))
    reach_avoiding(succ, new ++ rest, Enum.into(new, seen), avoid)
  end

  # Whether every way on from `b` passes `a`.
  defp postdominates?(g, a, b), do: Dominators.dominates?(g.postdominators, a, b)

  defp leaves?(g, x), do: Dominators.reached?(g.postdominators, x)

  # The graph to read the conditions of `t` in (see `with_ends/5`).
  defp side(g, t), do: if(leaves?(g, t), do: g, else: Map.get(g, :ends, g))

  # The decision edge `{d, guard}` that each node depends on, the first in
  # the order of the code: an edge d → s where the node post-dominates s,
  # but not d. These are the nodes from s up to below what post-dominates d.
  # Going through the edges in order, each node keeps the first, and later
  # edges skip it (`next`). An s that does not lead to the final node, such
  # as a throw, decides nothing: the flow does not come back from there.
  defp control(g) do
    edges =
      for {d, s, guard} when guard != nil <- g.edges,
          Dominators.reached?(g.dominators, d) and leaves?(g, s),
          do: {d, guard, s}

    {up, _next} = edges |> Enum.sort() |> Enum.reduce({%{}, %{}}, &climb(g, &1, &2))
    up
  end

  defp climb(g, {d, guard, s}, {up, next}) do
    {nodes, end_at} = free(g, s, d, next, [])
    up = for x <- nodes, not is_map_key(up, x), into: up, do: {x, {d, guard}}
    {up, Enum.reduce(nodes, next, &Map.put(&2, &1, end_at))}
  end

  # The nodes from `x` up to below what post-dominates `d`, without those
  # between that `next` skips, and the node behind them.
  defp free(g, x, d, next, nodes) do
    if postdominates?(g, x, d),
      do: {nodes, x},
      else: free(g, next[x] || Dominators.parent(g.postdominators, x), d, next, [x | nodes])
  end

  ## Conditions

  defp node_condition(g, t) do
    cond do
      t not in 0..(g.n - 1) ->
        nil

      not Dominators.reached?(g.dominators, t) ->
        handler_condition(g, t)

      postdominates?(side(g, t), t, 0) ->
        :always

      true ->
        case guards(g, t, MapSet.new([t]), 0) do
          [] -> nil
          list -> list |> Enum.uniq() |> innermost()
        end
    end
  end

  # "…" stands for the outer conditions that are left out.
  defp innermost(list) when length(list) > @max_conditions,
    do: ["…" | Enum.take(list, -@max_conditions)]

  defp innermost(list), do: list

  # The guards of the decision edges `t` depends on, outermost first. With
  # several (a node reached after a merge of branches), the first in the
  # order of the code.
  defp guards(_g, _t, _seen, depth) when depth > 16, do: []

  defp guards(g, t, seen, depth) do
    case side(g, t).control[t] do
      nil ->
        []

      {d, guard} ->
        outer = if d in seen, do: [], else: guards(g, d, MapSet.put(seen, d), depth + 1)
        outer ++ [guard_text(elem(g.nodes, d), guard)]
    end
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
    with %{} = region <- g.handlers[t],
         do: ["if #{region["exception"] || "an exception"} is thrown"]
  end
end
