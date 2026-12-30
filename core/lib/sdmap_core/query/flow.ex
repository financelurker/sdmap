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
  any call in the region is another. A node that such an exception skips
  (`SdmapReach.Skipped`) runs unless it is thrown.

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

  alias SdmapReach.{Dominators, Order, Skipped, Words}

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

  @doc """
  The call nodes that a use of a contract stands for, in the order of the
  code: each of its `nodes` by itself, or else the calls on each of its
  `lines`.
  """
  @spec uses(t(), SdmapSdk.Link.t()) :: [[non_neg_integer()]]
  def uses(_read, %{attributes: %{"nodes" => nodes}}), do: Enum.map(nodes, &[&1])

  def uses(read, %{attributes: %{"lines" => lines}}) when is_list(lines),
    do: Enum.map(lines, &Map.get(read.lines, &1, []))

  def uses(_read, _link), do: []

  @doc """
  When any of `nodes` runs: `:always` if one of them always runs, else the
  conditions of the first one that has them; `nil` if unknown. A decision of
  which each way comes to one of them counts as one of them, as in
  `if (paid) save(order); else save(draft);`.
  """
  @spec condition(t(), [non_neg_integer()]) :: condition()
  def condition(%{graph: nil}, _nodes), do: nil
  def condition(_read, []), do: nil

  def condition(%{graph: g}, nodes) do
    nodes = either_way(g, nodes)
    conditions = Enum.map(nodes, &node_condition(g, &1, nodes))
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
  `{:catch, exception}` for a node of an exception handler, and
  `{:unless, node, exceptions}` where one of these, thrown at the node or
  behind it, skips the rest; `nil` if unknown.
  """
  @type dependence ::
          [
            {non_neg_integer(), String.t()}
            | {:catch, String.t()}
            | {:unless, non_neg_integer(), [String.t()]}
          ]
          | nil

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
    read(flow, g && g |> Map.put(:loops, loops(g)) |> Map.merge(ends(g)))
  end

  # What `branch_end/4` asks for each decision: which nodes a way `leads` to a
  # return or a throw from, and of a node that may be in a loop its `region`.
  defp ends(g) do
    before = g.ways |> ways() |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    leads = Map.new(["throw", "return"], &{&1, reach(before, kind(g, &1))})
    %{leads: leads, region: regions(g)}
  end

  defp ways(next), do: for({from, tos} <- next, to <- tos, do: {from, to})
  defp kind(g, kind), do: for(i <- 0..(g.n - 1), elem(g.nodes, i)["kind"] == kind, do: i)

  # By node, the numbers `{first, last}` round it that ways back from a later
  # to an earlier node span together: what comes back to a node is among these.
  defp regions(g) do
    for({from, to} <- ways(g.ways), to <= from, do: {to, from})
    |> Enum.sort()
    |> Enum.reduce([], fn
      {first, last}, [{f, l} | rest] when first <= l -> [{f, max(l, last)} | rest]
      span, regions -> [span | regions]
    end)
    |> Enum.flat_map(fn {first, last} = region -> for i <- first..last, do: {i, region} end)
    |> Map.new()
  end

  @doc """
  What any of `nodes` depends on: `[]` if one of them always runs, else
  the dependence of the first one that has one; `nil` if unknown. Decisions
  count as in `condition/2`.
  """
  @spec dependence(t(), [non_neg_integer()]) :: dependence()
  def dependence(%{graph: nil}, _nodes), do: nil
  def dependence(_read, []), do: nil

  def dependence(%{graph: a}, nodes) do
    nodes = either_way(a, nodes)
    deps = Enum.map(nodes, &node_dependence(a, &1, nodes))
    if [] in deps, do: [], else: Enum.find(deps, &is_list/1)
  end

  @doc "The decision at node `d`, or `nil` if `d` is no decision."
  @spec decision(t(), non_neg_integer()) :: decision() | nil
  def decision(%{graph: a}, d) do
    case elem(a.nodes, d) do
      %{"kind" => "decision"} = node ->
        out = guarded(a, d)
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

  # The guards of the edges from a decision, each with where it leads.
  defp guarded(a, d), do: Map.get(a.guarded, d, [])

  defp succs(out, guard), do: for({^guard, s} <- out, do: s)
  defp others(out, guard), do: for({g, s} <- out, g != guard, do: s)

  # `true` before `false`, cases in the order of the code, `default` last.
  defp guard_rank("true"), do: 0
  defp guard_rank("false"), do: 1
  defp guard_rank("default"), do: 3
  defp guard_rank(_case), do: 2

  defp node_dependence(a, t, nodes) do
    cond do
      t not in 0..(a.n - 1)//1 ->
        nil

      not Dominators.reached?(a.dominators, t) ->
        case handler_condition(a, t) do
          nil -> nil
          _ -> skipped(a, t, nodes, [{:catch, handler_exception(a, t)}])
        end

      postdominates?(a, t, 0) ->
        skipped(a, t, nodes, [])

      true ->
        case dependence_path(a, t, MapSet.new([t]), []) do
          [] -> nil
          path -> skipped(a, t, nodes, path)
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
  #
  # Nothing comes back to `d` from outside of its region, so the search ends
  # there: what follows is known for all decisions at once (`leads`).
  defp branch_end(a, d, succs, others) do
    seen = within(a.ways, succs, d, a.region[d])

    cond do
      leads?(a, seen, d, "throw") and not leads?(a, seen, d, "return") -> :throw
      leaves_loop?(a, d, succs, others, seen) -> :return
      true -> nil
    end
  end

  # Inside, a way on may lead through `d`: only the nodes themselves count.
  defp leads?(a, seen, d, kind) do
    Enum.any?(seen, fn x ->
      if inside?(x, a.region[d]),
        do: elem(a.nodes, x)["kind"] == kind,
        else: x in a.leads[kind]
    end)
  end

  defp leaves_loop?(a, d, succs, others, seen) do
    region = a.region[d]
    back? = &(d in within(a.succ, &1, nil, region))

    if region != nil and not back?.(succs) and back?.(others) do
      rest = within(a.succ, others, d, region)
      out = List.delete(outside(rest, region), a.final)

      apart?(a, seen, rest) and
        (out == [] or apart?(a, reach(a.ways, outside(seen, region)), reach(a.succ, out)))
    end
  end

  defp apart?(a, some, others),
    do: some |> MapSet.intersection(others) |> MapSet.subset?(MapSet.new([a.final]))

  # What a branch reaches without going on from `avoid` or outside of the region.
  defp within(next, starts, avoid, region) do
    starts = Enum.reject(starts, &(&1 == avoid))

    next
    |> reach(starts, MapSet.new([avoid | starts]), &inside?(&1, region))
    |> MapSet.delete(avoid)
  end

  defp outside(nodes, region), do: Enum.reject(nodes, &inside?(&1, region))

  defp inside?(_node, nil), do: false
  defp inside?(node, {first, last}), do: node >= first and node <= last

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
        out = guarded(a, d)
        stay = for {g, s} <- out, s in body, do: g
        all = Enum.map(out, &elem(&1, 0))

        if stay == [] or Enum.uniq(stay) == Enum.uniq(all),
          do: acc,
          else: Map.update(acc, d, Enum.uniq(stay), &Enum.uniq(&1 ++ stay))
    end
  end

  # A way that the initial node does not reach counts as a loop, too.
  defp back_edge?(a, t, h),
    do: not Dominators.reached?(a.dominators, t) or Dominators.dominates?(a.dominators, h, t)

  defp loop_body(pred, t, h), do: reach(pred, [t], MapSet.new([h, t]))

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
    |> with_skipped(flow, edges, exits != :throw_exits)
  end

  defp graph(_flow, _exits), do: nil

  # Where a throw leaves the method, what comes after a check that throws depends
  # on the check already.
  defp with_skipped(nil, _flow, _edges, _checks?), do: nil

  defp with_skipped(g, flow, edges, checks?) do
    edges = for {from, to, _guard} <- edges, do: {from, to}
    Map.put(g, :skipped, Skipped.read(flow, edges, checks?))
  end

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
      |> Enum.reduce({[], reach(pred, [final])}, fn loop, {added, seen} ->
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
        guarded:
          for({d, s, guard} when guard != nil <- edges, do: {d, {guard, s}})
          |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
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

  defp reach(next, starts), do: reach(next, starts, MapSet.new(starts))

  # `on?`: whether to go on from a node.
  defp reach(next, starts, seen, on? \\ fn _node -> true end)
  defp reach(_next, [], seen, _on?), do: seen

  defp reach(next, [x | rest], seen, on?) do
    {rest, seen} =
      if(on?.(x), do: Map.get(next, x, []), else: [])
      |> Enum.reduce({rest, seen}, fn y, {rest, seen} = known ->
        if y in seen, do: known, else: {[y | rest], MapSet.put(seen, y)}
      end)

    reach(next, rest, seen, on?)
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

  defp node_condition(g, t, nodes) do
    cond do
      t not in 0..(g.n - 1) ->
        nil

      not Dominators.reached?(g.dominators, t) ->
        with [text] <- handler_condition(g, t), do: said(g, t, nodes, [{:catch, text}])

      postdominates?(side(g, t), t, 0) ->
        said(g, t, nodes, [])

      true ->
        case guards(g, t, MapSet.new([t]), 0) do
          [] -> nil
          list -> said(g, t, nodes, list)
        end
    end
  end

  # The condition of `t` with these `guards`, each `{where, text}`.
  defp said(g, t, nodes, guards) do
    texts =
      Enum.map(skipped(g, t, nodes, guards), fn
        {:unless, _node, exceptions} -> "unless #{Enum.join(exceptions, " or ")} is thrown"
        {_where, text} -> text
      end)

    if texts == [], do: :always, else: texts |> Enum.uniq() |> innermost()
  end

  # What `t` depends on, `on`, with the exceptions that skip it: each behind
  # the decisions that come before it in the code. Those with nothing between
  # them are one.
  defp skipped(g, t, nodes, on) do
    g.skipped
    |> Skipped.of(t, nodes)
    |> Enum.uniq_by(fn {_from, _handler, exception} -> exception end)
    |> Enum.reduce(Enum.reverse(on), fn {from, _handler, exception}, on ->
      exception = exception || "an exception"

      {inner, outer} =
        Enum.split_while(on, fn on -> is_integer(elem(on, 0)) and elem(on, 0) > from end)

      case outer do
        [{:unless, node, exceptions} | outer] ->
          inner ++ [{:unless, node, exceptions ++ [exception]} | outer]

        _ ->
          inner ++ [{:unless, from, [exception]} | outer]
      end
    end)
    |> Enum.reverse()
  end

  # With the decisions of which each way comes to one of `nodes`: no way leads
  # from them to the end. Only the decisions round the nodes are asked, so a way goes
  # on at the first of them or of the nodes that it surely comes to (`met/3`).
  defp either_way(_g, [_] = nodes), do: nodes

  defp either_way(g, nodes) do
    decisions =
      Enum.reduce(nodes, MapSet.new(), &around(g, &1, &2)) |> MapSet.reject(&(&1 in nodes))

    ways = for d <- decisions, s <- g.succ[d], leaves?(g, s), do: {s, d}
    past = g |> met(Enum.concat(decisions, nodes), ways) |> reach([:end])
    decisions |> Enum.reject(&(&1 in past)) |> Enum.concat(nodes) |> Enum.sort()
  end

  defp around(g, node, seen) do
    case g.control[node] do
      {d, _guard} -> if d in seen, do: seen, else: around(g, d, MapSet.put(seen, d))
      nil -> seen
    end
  end

  # For the first of `marks` that each way `{node, from}` surely comes to, or
  # else the `:end`, from where: the innermost span round that of the node.
  defp met(g, marks, ways) do
    marks =
      for m <- marks,
          {first, last} <- [Dominators.span(g.postdominators, m)],
          do: {first, -last, 0, m}

    ways =
      for {s, d} <- ways,
          {first, last} = Dominators.span(g.postdominators, s),
          do: {first, -last, 1, d}

    (marks ++ ways)
    |> Enum.sort()
    |> Enum.reduce({%{}, []}, fn {first, last, kind, node}, {met, round} ->
      round = Enum.drop_while(round, fn {_mark, last} -> last < first end)

      if kind == 0,
        do: {met, [{node, -last} | round]},
        else: {Map.update(met, mark(round), [node], &[node | &1]), round}
    end)
    |> elem(0)
  end

  defp mark([{mark, _last} | _]), do: mark
  defp mark([]), do: :end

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
        outer ++ [{d, guard_text(elem(g.nodes, d), guard)}]
    end
  end

  defp guard_text(node, guard) do
    case {Words.guard(node, guard), node["line"]} do
      {nil, line} when is_integer(line) -> "under a condition (line #{line})"
      {nil, _line} -> "under a condition"
      {text, _line} -> "if #{text}"
    end
  end

  defp handler_condition(g, t) do
    with %{} = region <- g.handlers[t],
         do: ["if #{region["exception"] || "an exception"} is thrown"]
  end
end
