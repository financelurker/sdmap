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
  in the order of the code. The body of a lambda (a node with
  `lambda: true`) counts where the lambda is used, not where it is
  written: at the first node that is called on it or is given it as an
  argument, if there is one. A node that hands the method to code outside
  the map (as one of its `handed`) counts as a call of it.
  """
  @spec calls_to(map() | nil, String.t()) :: [non_neg_integer()]
  def calls_to(%{"nodes" => nodes}, key) when is_list(nodes) do
    calls =
      for {%{"kind" => "call", "method" => ^key} = node, i} <- Enum.with_index(nodes),
          do: {node, i}

    used = used(nodes, calls)
    handed = for {at, ^key, _line} <- handed(nodes), do: at
    calls |> Enum.map(fn {node, i} -> at(node, i, used) end) |> Kernel.++(handed) |> Enum.sort()
  end

  def calls_to(_flow, _key), do: []

  # The node at which the result of each node is first used: the first
  # call made on it or given it as an argument. Read only for a lambda
  # among `calls`, so empty without one.
  defp used(nodes, calls) do
    if Enum.any?(calls, &match?({%{"lambda" => true}, _i}, &1)) do
      for {node, j} <- Enum.with_index(nodes),
          value <- [node["on"] | List.wrap(node["from"])],
          %{"node" => i} <- one_of(value),
          reduce: %{} do
        used -> Map.put_new(used, i, j)
      end
    else
      %{}
    end
  end

  # The methods that nodes hand to code outside the map, as calls.
  defp handed(nodes) do
    for {%{"handed" => keys} = node, i} <- Enum.with_index(nodes),
        key <- keys,
        do: {i, key, node["line"]}
  end

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  defp at(%{"lambda" => true}, i, used), do: Map.get(used, i, i)
  defp at(_node, i, _used), do: i

  @doc """
  The steps out of a method in the order of its code, so that every
  reader lists them alike. A step is a tuple that starts with its link;
  `key` gives the key of an element by its id.

    * A call stands at the first node that makes it (as `calls_to/2`
      counts them). A call that no node makes stands at its `lines`, as
      a view gives them to a call made through a function it hides, or
      else stays behind the call before it.
    * Any other link stands at its `lines`; one without stands at the
      end, such as a message sent with the value the method returns.
    * A step at its `lines` stands at the first place they give. On a
      line, that is the first call node that is no step of its own: the
      call that does it, not one in its arguments. A call is not placed
      before the call before it where the line has a later such node. If
      each node of the line is a step of its own, it is the first.
    * Code that the compiler repeats on several ways out, such as the
      body of a `finally`, stands at its last copy, where the source has
      it: the last node on the same line that calls the same method.

  Steps at the same place keep their order, and so do all steps of a
  method whose `control_flow` has no nodes.
  """
  @spec in_order([step], map() | nil, (String.t() -> String.t() | nil)) :: [step]
        when step: tuple()
  def in_order([_, _ | _] = steps, %{"nodes" => nodes}, key) when is_list(nodes) do
    calls = for {%{"kind" => "call"} = node, i} <- Enum.with_index(nodes), do: {node, i}
    used = used(nodes, calls)

    calls =
      calls
      |> Enum.map(fn {node, i} -> {at(node, i, used), node["method"], node["line"]} end)
      |> Enum.sort_by(&elem(&1, 0))

    # What a node hands over runs behind what the node does itself.
    handed = for {at, method, line} <- handed(nodes), do: {at + 0.5, method, line}

    by_method =
      Enum.reduce(calls ++ handed, %{}, fn {at, method, line}, places ->
        placed(places, method, line, at)
      end)

    links = Enum.map(steps, &elem(&1, 0))

    by_line =
      if Enum.any?(links, &match?(%{attributes: %{"lines" => [_ | _]}}, &1)),
        do: on_lines(calls, links, key),
        else: %{}

    steps
    |> Enum.map_reduce(-1, fn step, last ->
      case {elem(step, 0), place(elem(step, 0), by_method, by_line, key, last)} do
        {%{type: "calls"}, nil} -> {{last, step}, last}
        {%{type: "calls"}, at} -> {{at, step}, at}
        {_link, at} -> {{at || :end, step}, last}
      end
    end)
    |> elem(0)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  def in_order(steps, _flow, _key), do: steps

  # The first node of `key` with what marks its copies, moved to a later
  # copy.
  defp placed(places, nil, _mark, _at), do: places

  defp placed(places, key, mark, at) do
    case places do
      %{^key => {^mark, _first}} when mark != nil -> %{places | key => {mark, at}}
      %{^key => _} -> places
      _ -> Map.put(places, key, {mark, at})
    end
  end

  # The call nodes of each line in the order of the code, each with
  # whether it is a step of its own (the node of a call among `links`); a
  # call that a line repeats counts at its last copy.
  defp on_lines(calls, links, key) do
    own = for %{type: "calls", to: to} <- links, into: MapSet.new(), do: key.(to)
    copies = for {at, method, line} <- calls, into: %{}, do: {{line, method}, at}

    calls
    |> Enum.map(fn {_at, method, line} -> {line, method} end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), fn {_line, method} = copy ->
      {copies[copy], MapSet.member?(own, method)}
    end)
  end

  defp place(%{type: "calls", to: to} = link, by_method, by_line, key, last),
    do: node_of(by_method[key.(to)]) || at_lines(link, by_line, last)

  defp place(link, _by_method, by_line, _key, _last), do: at_lines(link, by_line, -1)

  defp at_lines(%{attributes: %{"lines" => lines}}, by_line, from) when is_list(lines) do
    lines
    |> Enum.flat_map(&List.wrap(on_line(Map.get(by_line, &1, []), from)))
    |> Enum.min(fn -> nil end)
  end

  defp at_lines(_link, _by_line, _from), do: nil

  # Where a step stands on a line: at the first call node that is no step
  # of its own, not before `from` if the line has such a node later, or
  # else at its first call node.
  defp on_line([], _from), do: nil

  defp on_line([{first, _own?} | _] = nodes, from) do
    free = for {at, false} <- nodes, do: at
    Enum.find(free, &(&1 >= from)) || List.first(free) || first
  end

  defp node_of({_mark, at}), do: at
  defp node_of(nil), do: nil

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

  ## Decisions, for trees of decisions

  @typedoc """
  The control flow of one method, analyzed once for `dependence/2`,
  `decision/2` and `decisions/1`. Unlike `condition/2`, it treats a `throw`
  as a way out of the method, so that a step after a check that throws
  depends on the check.
  """
  @opaque analysis :: map()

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

  @doc "Analyzes `control_flow`; `nil` if it is missing, truncated or inconsistent."
  @spec analyze(map() | nil) :: analysis() | nil
  def analyze(flow) do
    case graph(flow, :throw_exits) do
      nil -> nil
      g -> g |> Map.put(:dom, dominators(g)) |> then(&Map.put(&1, :loops, loops(&1)))
    end
  end

  @doc """
  What any of `nodes` depends on: `[]` if one of them always runs, else
  the dependence of the first one that has one; `nil` if unknown.
  """
  @spec dependence(analysis() | nil, [non_neg_integer()]) :: dependence()
  def dependence(nil, _nodes), do: nil
  def dependence(_a, []), do: nil

  def dependence(a, nodes) do
    deps = Enum.map(nodes, &node_dependence(a, &1))
    if [] in deps, do: [], else: Enum.find(deps, &is_list/1)
  end

  @doc "The decision at node `d`, or `nil` if `d` is no decision."
  @spec decision(analysis(), non_neg_integer()) :: decision() | nil
  def decision(a, d) do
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

      not MapSet.member?(a.reach_from_initial, t) ->
        case handler_condition(a, t) do
          nil -> nil
          _ -> [{:catch, handler_exception(a, t)}]
        end

      postdominates?(a, t, 0) ->
        []

      true ->
        case dependence_path(a, t, MapSet.new([t]), 0) do
          [] -> nil
          path -> path
        end
    end
  end

  # The decision edges `t` depends on, outermost first: as `guards/4`.
  defp dependence_path(_a, _t, _seen, depth) when depth > 16, do: []

  defp dependence_path(a, t, seen, depth) do
    case controlling(a, t) do
      [] ->
        []

      [{d, guard} | _] ->
        if MapSet.member?(seen, d),
          do: [{d, guard}],
          else: dependence_path(a, d, MapSet.put(seen, d), depth + 1) ++ [{d, guard}]
    end
  end

  defp handler_exception(a, t) do
    case Enum.find(a.regions, &handles?(a, &1, t)) do
      %{"exception" => e} when is_binary(e) -> e
      _ -> "any"
    end
  end

  # Whether node `t` belongs to the exception handler of region `r`.
  defp handles?(g, r, t) do
    h = r["handler"]
    is_integer(h) and (h == t or MapSet.member?(reach(g.succ, [h], MapSet.new([h])), t))
  end

  # How a branch from decision `d` through `succs` ends: in an exception
  # if it reaches no return; leaving the method early if, inside a loop, it
  # does not come back to `d` while another branch does, and the two share
  # no node but the final one.
  defp branch_end(a, d, succs, others) do
    seen = reach_from(a, succs, d)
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

  # Dominator sets: dom(initial) = {initial}; dom(x) = {x} ∪ ∩ dom(p) over
  # the predecessors p of x. Nodes not reached from the initial node keep
  # all nodes.
  defp dominators(a) do
    pred = Enum.group_by(a.edges, &elem(&1, 1), &elem(&1, 0))
    all = MapSet.new(0..(a.n - 1))
    init = Map.new(0..(a.n - 1), &{&1, if(&1 == 0, do: MapSet.new([0]), else: all)})
    dominate(init, a.n, pred, all)
  end

  defp dominate(dom, n, pred, all) do
    next =
      Enum.reduce(1..(n - 1)//1, dom, fn x, dom ->
        meet =
          case Map.get(pred, x, []) do
            [] -> all
            ps -> ps |> Enum.map(&dom[&1]) |> Enum.reduce(&MapSet.intersection/2)
          end

        Map.put(dom, x, MapSet.put(meet, x))
      end)

    if next == dom, do: dom, else: dominate(next, n, pred, all)
  end

  # The decisions of loops, each with the guards that stay in the loop. A
  # back edge t → h (h dominates t) closes a loop; its decision is t if t
  # decides, else the first decision after h on a straight way.
  defp loops(a) do
    pred = Enum.group_by(a.edges, &elem(&1, 1), &elem(&1, 0))

    for {t, h, _} <- a.edges,
        MapSet.member?(a.dom[t], h),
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

  defp graph(flow, exits \\ :plain)

  defp graph(%{"nodes" => nodes, "edges" => edges} = flow, exits)
       when is_list(nodes) and is_list(edges) and nodes != [] do
    edges = edges(edges, length(nodes))

    cond do
      Map.get(flow, "truncated") == true -> nil
      exits == :throw_exits -> build(nodes, edges ++ throw_exits(nodes, edges), flow)
      true -> build(nodes, edges, flow)
    end
  end

  defp graph(_flow, _exits), do: nil

  defp edges(edges, n) do
    for %{"from" => f, "to" => t} = e <- edges,
        is_integer(f) and is_integer(t) and f in 0..(n - 1) and t in 0..(n - 1),
        do: {f, t, e["guard"]}
  end

  # An edge from each `throw` without one to the final node, so that a
  # throw leaves the method like a return.
  defp throw_exits(nodes, edges) do
    from = MapSet.new(edges, &elem(&1, 0))

    case Enum.find_index(nodes, &(is_map(&1) and &1["kind"] == "final")) do
      nil ->
        []

      final ->
        for {%{"kind" => "throw"}, i} <- Enum.with_index(nodes),
            not MapSet.member?(from, i),
            do: {i, final, nil}
    end
  end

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
      if handles?(g, r, t), do: ["if #{r["exception"] || "an exception"} is thrown"]
    end)
  end
end
