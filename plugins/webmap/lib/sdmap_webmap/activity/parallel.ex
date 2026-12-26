# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Parallel do
  @moduledoc """
  Code that runs in parallel in the activity of a method (see "Code that
  runs in parallel" in the specification and `SdmapReach.Concurrent`), as
  UML draws it.

    * Where the method starts code that runs beside it, the flow forks: a
      branch for each task, and one for what the method does meanwhile.
    * Where it waits for tasks, their branches join its own. The step that
      only waits (`f.get()`) is the name of the join.
    * A task that follows others (`f.thenAccept(…)`) goes on in their
      branch, behind a join if there are several.
    * A branch that nobody waits for ends in a flow final.
    * A call that starts several tasks and waits for them itself forks and
      joins. One task that the method waits for at once is a step like any
      other, since nothing happens beside it.

  A graph can show this only where every way from the start leads to the
  wait, and nothing leads into the middle. Elsewhere (a loop starts the
  tasks and another one waits, a wait under a condition) the step stays in
  the flow and says that its code runs `(in parallel)`. A loop that starts
  code again before it has waited says `several at once`.

  Each fork walks the graph, so there are at most 12 in an activity; further
  starts stay steps that say so.
  """

  alias SdmapReach.{Concurrent, Order}

  @max_forks 12
  @several " · several at once"

  @typedoc "The nodes and edges of an activity while it is built, by number."
  @type graph :: %{
          :nodes => %{number() => tuple()},
          :edges => [{number(), number(), String.t() | nil}],
          :ins => %{number() => [String.t()]},
          optional(atom()) => term()
        }

  @doc """
  The graph with its forks and joins. `flow` is the method's `control_flow`
  that the numbers of the nodes stand for, `async` the calls among them that
  a framework runs beside the method. New nodes get numbers between those
  round them, so that they keep the order of the code.
  """
  @spec draw(graph(), map(), [non_neg_integer()]) :: graph()
  def draw(graph, flow, async) do
    concurrent = Concurrent.read(flow)

    if async == [] and Concurrent.none?(concurrent),
      do: graph,
      else: draw(graph, flow, async, concurrent)
  end

  defp draw(graph, flow, async, concurrent) do
    raw = List.to_tuple(flow["nodes"])
    tasks = tasks(graph.nodes, flow, async, raw)
    ends = for {i, _} <- tasks, at = Concurrent.ends(concurrent, i), into: %{}, do: {i, at}
    repeats = Concurrent.repeats(flow["edges"], Map.keys(tasks), ends)
    heads = heads(graph.nodes, flow["edges"])
    ctx = %{raw: raw, tasks: tasks, ends: ends, repeats: repeats, heads: heads}

    {drawn, others} = tasks |> Map.keys() |> Enum.sort() |> split(graph, ctx)
    ctx = Map.put(ctx, :drawn, drawn)

    graph = Enum.reduce(others, graph, &mark(&2, &1, ctx))
    {graph, last} = Enum.reduce(drawn, {graph, %{}}, &start(&1, &2, ctx))
    graph = waits(graph, last, ctx)
    graph |> join_forks() |> join_joins() |> straight() |> plain() |> lone() |> ended()
  end

  @doc "The head of a loop whose rounds run in parallel."
  @spec several(String.t()) :: String.t()
  def several(text), do: String.replace_suffix(text, @several, "") <> @several

  # ---- Tasks ----

  # What each node starts, as nodes of their own, with the numbers of the
  # nodes they stood at: the lambda or method that its step opens, one of
  # each if it gets several, or a lambda that stands before it.
  defp tasks(nodes, flow, async, raw) do
    placed =
      for {key, {at, :code}} <- Order.places(flow),
          elem(raw, at)["parallel"] == true,
          do: {key, at}

    made =
      for {%{"lambda" => true, "method" => key}, i} <- Enum.with_index(flow["nodes"]),
          do: {key, i}

    made = Map.new(made)
    given = given(flow["nodes"], nodes)

    apart =
      for {key, at} <- Enum.sort(placed),
          i = made[key],
          i != nil and i != at,
          task = if(open?(nodes[i]), do: {nodes[i], i}, else: given[i]),
          task != nil and elem(task, 1) != at,
          reduce: %{},
          do: (apart -> Map.update(apart, at, [{i, task}], &[{i, task} | &1]))

    starts = placed |> Enum.map(&elem(&1, 1)) |> Kernel.++(async) |> Enum.uniq()

    for i <- starts, list = started(nodes[i], apart[i], i, nodes), list != [], into: %{} do
      {i, list}
    end
  end

  # The lambdas that a call gets with others (`List.of(λ, λ)`), each as the
  # step of its own that it is there, with the number of the call.
  defp given(raw, nodes) do
    for {at, lambdas} <-
          raw |> SdmapUml.Lambdas.receivers() |> Enum.group_by(&elem(&1, 1), &elem(&1, 0)),
        {:fold, line, _, _, [_call | [_, _ | _] = steps], []} <- [nodes[at]],
        {i, {label, _, _, _} = step} <- Enum.zip(Enum.sort(lambdas), steps),
        into: %{},
        do: {i, {{:fold, line, [label], [], [step], []}, at}}
  end

  defp started(_node, [_ | _] = apart, _i, _nodes),
    do: apart |> Enum.sort() |> Enum.map(&elem(&1, 1))

  defp started({:fold, line, _, _, [_call, _ | _] = steps, []}, nil, i, _nodes),
    do: for({label, h, e, ends} <- tl(steps), do: {certain(line, label, {h, e, ends}), i})

  defp started({:fold, _, _, _, [_], []} = node, nil, i, _nodes), do: [{node, i}]
  defp started(node, nil, i, _nodes), do: if(open?(node), do: [{node, i}], else: [])

  # What an executor is handed, it runs.
  defp certain(line, label, {helper, effects, ends}) do
    label = String.replace_suffix(label, " (possible)", "")
    {:fold, line, [label], [], [{label, helper, effects, ends}], []}
  end

  defp open?(node), do: is_tuple(node) and elem(node, 0) in [:lambda, :action, :request]

  # ---- Which of them the graph can show ----

  defp split(starts, graph, ctx) do
    succs = Enum.group_by(graph.edges, &elem(&1, 0), &elem(&1, 1))
    preds = Enum.group_by(graph.edges, &elem(&1, 1), &elem(&1, 0))

    {possible, others} = Enum.split_with(starts, &branches?(&1, ctx))
    {possible, more} = Enum.split(possible, @max_forks)

    drawn =
      Enum.reduce(possible, [], fn i, drawn ->
        if shown?(i, drawn, {succs, preds}, ctx), do: [i | drawn], else: drawn
      end)

    {Enum.reverse(drawn), (possible -- drawn) ++ more ++ others}
  end

  # Not a task that its start waits for, or that a loop starts again.
  defp branches?(i, ctx),
    do: not is_map_key(ctx.repeats, i) and (ctx.ends[i] != i or match?([_, _ | _], ctx.tasks[i]))

  defp shown?(i, drawn, edges, ctx) do
    Enum.all?(follows(i, ctx), &(&1 in drawn and between?(&1, i, edges))) and
      (ctx.ends[i] in [nil, i] or between?(i, ctx.ends[i], edges))
  end

  # Whether all ways from node `from` lead to node `to`, or end, and none
  # comes from elsewhere.
  defp between?(from, to, {succs, preds}) do
    inside = inside(Map.get(succs, from, []), to, succs, %{})

    not is_map_key(inside, from) and
      Enum.all?([to | Map.keys(inside)], fn i ->
        Enum.all?(Map.get(preds, i, []), &(&1 == from or is_map_key(inside, &1)))
      end)
  end

  defp inside([], _to, _succs, seen), do: seen

  defp inside([i | rest], to, succs, seen) do
    if i == to or is_map_key(seen, i),
      do: inside(rest, to, succs, seen),
      else: inside(Map.get(succs, i, []) ++ rest, to, succs, Map.put(seen, i, true))
  end

  # The nodes that started what node `i` waits for before its code runs.
  defp follows(i, ctx), do: started_by(i, ctx, MapSet.new([i]))

  # A node that starts nothing the activity shows stands for those that it
  # waits for itself (`CompletableFuture.allOf(a, b)`).
  defp started_by(i, ctx, seen) do
    for j <- elem(ctx.raw, i)["waits_for"] || [],
        j not in seen,
        k <- if(is_map_key(ctx.tasks, j), do: [j], else: started_by(j, ctx, MapSet.put(seen, j))),
        uniq: true,
        do: k
  end

  # A start that stays a step says that its code runs beside the method, or
  # its loop says so.
  defp mark(graph, i, ctx) do
    cond do
      ctx.ends[i] == i ->
        graph

      head = ctx.heads[ctx.repeats[i]] ->
        update_in(graph.nodes[head], fn {:loop, line, text} ->
          {:loop, line, several(text)}
        end)

      true ->
        several = if is_map_key(ctx.repeats, i), do: ", several at once", else: ""
        update_in(graph.nodes[i], &named(&1, " (in parallel#{several})"))
    end
  end

  # The heads of loops over elements, by the node where their loop begins.
  defp heads(nodes, edges) do
    begins = for %{"from" => from, "to" => to} <- edges, to <= from, do: {to, 0}
    loops = for {i, {:loop, _, _}} <- nodes, do: {i, 1}

    {heads, _} =
      (begins ++ loops)
      |> Enum.sort()
      |> Enum.reduce({%{}, nil}, fn
        {to, 0}, {heads, _} -> {heads, to}
        {i, 1}, {heads, to} -> {Map.put_new(heads, to, i), to}
      end)

    heads
  end

  defp named({:fold, line, names, reaches, [{label, h, e, ends} | steps], prepared}, text) do
    names = Enum.map(names, &if(&1 == label, do: &1 <> text, else: &1))
    {:fold, line, names, reaches, [{label <> text, h, e, ends} | steps], prepared}
  end

  defp named({:action, line, label, n, effects}, text),
    do: {:action, line, label <> text, n, effects}

  defp named({:action, line, label, n, effects, helper}, text),
    do: {:action, line, label <> text, n, effects, helper}

  defp named(node, _text), do: node

  # ---- Forks ----

  # Puts the tasks of node `i` into branches; `last` has the nodes that the
  # tasks of a start end with.
  defp start(i, {graph, last}, ctx) do
    tasks = ctx.tasks[i]
    numbered = for {{node, _at}, k} <- Enum.with_index(tasks, 1), do: {i + k / 1024, node}

    graph =
      Enum.reduce(tasks, graph, fn {task, at}, g ->
        if at == i, do: g, else: taken(g, task, at)
      end)

    {first, _} = hd(numbered)
    {given, ins} = Map.pop(graph.ins, i, [])

    graph = %{
      graph
      | nodes: Map.merge(graph.nodes, Map.new(numbered)),
        ins: if(given == [], do: ins, else: Map.put(ins, first, given))
    }

    ids = Enum.map(numbered, &elem(&1, 0))
    ends = Enum.flat_map(follows(i, ctx), &last[&1])
    {entered(graph, i, ids, ends, ctx), Map.put(last, i, ids)}
  end

  # The graph without a task at the place where the code makes it.
  defp taken(graph, {:fold, _, _, _, [step], []}, at) do
    update_in(graph.nodes[at], fn {:fold, line, names, reaches, steps, prepared} ->
      {:fold, line, names, reaches, List.delete(steps, step), prepared}
    end)
  end

  defp taken(graph, _node, at), do: bypass(graph, at)

  # A call that waits for its tasks itself: the way on leaves their join.
  defp entered(graph, i, ids, [], %{ends: ends}) when :erlang.map_get(i, ends) == i do
    join = i + 0.5
    edges = for {f, t, g} <- graph.edges, do: {if(f == i, do: join, else: f), t, g}
    edges = Enum.flat_map(ids, &[{i, &1, nil}, {&1, join, nil}]) ++ edges
    join = %{join => {:join, nil, called(graph.nodes[i]), nil}}
    %{graph | nodes: graph.nodes |> Map.put(i, {:fork}) |> Map.merge(join), edges: edges}
  end

  defp entered(graph, i, ids, [], _ctx) do
    edges = Enum.map(ids, &{i, &1, nil}) ++ graph.edges
    %{graph | nodes: Map.put(graph.nodes, i, {:fork}), edges: edges}
  end

  defp entered(graph, i, ids, [last], _ctx) do
    graph = bypass(graph, i)
    %{graph | edges: Enum.map(ids, &{last, &1, nil}) ++ graph.edges}
  end

  defp entered(graph, i, ids, several, _ctx) do
    graph = bypass(graph, i)
    edges = Enum.map(several, &{&1, i, nil}) ++ Enum.map(ids, &{i, &1, nil}) ++ graph.edges
    %{graph | nodes: Map.put(graph.nodes, i, join(nil)), edges: edges}
  end

  # ---- Joins ----

  # A join holds the name of the step that waits, and the node it stands
  # for.
  defp join(nil), do: {:join, nil, nil, nil}
  defp join({:fold, line, [label | _], _, _, _} = node), do: {:join, line, label, node}

  defp waits(graph, last, ctx) do
    waiting = for i <- ctx.drawn, at = ctx.ends[i], at != i, uniq: true, do: at

    Enum.reduce(waiting, graph, fn at, graph ->
      ends =
        for i <- started_by(at, ctx, MapSet.new([at])),
            ctx.ends[i] == at,
            end_ <- last[i] || [],
            do: end_

      if ends == [], do: graph, else: joined(graph, at, ends)
    end)
  end

  defp joined(graph, at, ends) do
    node = graph.nodes[at]
    only? = waits_only?(node)
    join = if only?, do: at, else: at - 0.25

    edges =
      for {f, t, g} <- graph.edges, do: {f, if(t == at, do: join, else: t), g}

    edges = Enum.map(ends, &{&1, join, nil}) ++ edges

    %{
      graph
      | nodes: Map.put(graph.nodes, join, join(if(only?, do: node))),
        edges: if(only?, do: edges, else: [{join, at, nil} | edges])
    }
  end

  defp called({:fold, _, [label | _], _, _, _}), do: label
  defp called(_node), do: nil

  # A step that opens nothing and has no effects.
  defp waits_only?({:fold, _, _, [], [{_, nil, {0, 0}, nil}], []}), do: true
  defp waits_only?(_node), do: false

  # ---- Forks and joins one behind the other ----

  # A fork that only leads from another one is part of that.
  defp join_forks(graph) do
    forks = for {i, {:fork}} <- graph.nodes, do: i
    forks |> Enum.sort(:desc) |> Enum.reduce(graph, &join_fork/2)
  end

  defp join_fork(i, graph) do
    case for {f, ^i, _} <- graph.edges, do: {f, graph.nodes[f]} do
      [{f, {:fork}}] -> merged(graph, i, f)
      _ -> graph
    end
  end

  # A join that follows another one, with at most steps between them that
  # open nothing, is part of that.
  defp join_joins(graph) do
    joins = for {i, {:join, _, _, _}} <- graph.nodes, do: i
    succs = Enum.group_by(graph.edges, &elem(&1, 0), &elem(&1, 1))

    joins
    |> Enum.sort(:desc)
    |> Enum.reduce(graph, fn i, graph ->
      case next_join(succs[i], graph.nodes, succs) do
        nil -> graph
        j -> graph |> labelled(i, j) |> moved(j, i)
      end
    end)
  end

  defp next_join([i], nodes, succs) do
    case nodes[i] do
      {:join, _, _, _} -> i
      node -> if waits_only?(node), do: next_join(succs[i], nodes, succs)
    end
  end

  defp next_join(_succs, _nodes, _all), do: nil

  defp labelled(graph, i, j) do
    {:join, line, a, node} = graph.nodes[i]
    {:join, _, b, _} = graph.nodes[j]
    label = [a, b] |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.join(", ")
    put_in(graph.nodes[i], {:join, line, if(label != "", do: label), node})
  end

  # The branches into join `j` lead to join `i` instead.
  defp moved(graph, j, i) do
    into = for {f, ^j, _} <- graph.edges, do: f
    way = way(i, j, graph, [])
    edges = for {f, t, _} = e <- graph.edges, not (t == j and f not in way), do: e
    bypass(%{graph | edges: for(f <- into, f not in way, do: {f, i, nil}) ++ edges}, j)
  end

  # The nodes from join `i` to join `j`.
  defp way(j, j, _graph, way), do: way

  defp way(i, j, graph, way) do
    [next] = for {^i, t, _} <- graph.edges, do: t
    way(next, j, graph, [i | way])
  end

  # Node `i` goes, and what it leads to leaves `f`.
  defp merged(graph, i, f) do
    edges =
      for {from, t, g} <- graph.edges, t != i, do: {if(from == i, do: f, else: from), t, g}

    %{graph | nodes: Map.delete(graph.nodes, i), edges: edges}
  end

  # A merge that only one way from a fork reaches joins nothing: where a
  # `close()` waits, the other ways into its merge are those of exceptions.
  defp straight(graph) do
    into = Enum.frequencies_by(graph.edges, &elem(&1, 1))

    for {f, t, _} <- graph.edges,
        graph.nodes[f] == {:fork} and graph.nodes[t] == {:merge} and into[t] == 1,
        reduce: graph,
        do: (graph -> bypass(graph, t))
  end

  # A method that does nothing meanwhile has no branch of its own; if it
  # started only one task, it runs that and goes on.
  defp plain(graph) do
    direct =
      for {f, t, _} <- graph.edges,
          graph.nodes[f] == {:fork} and match?({:join, _, _, _}, graph.nodes[t]),
          do: {f, t}

    graph = %{graph | edges: for({f, t, _} = e <- graph.edges, {f, t} not in direct, do: e)}
    ways = Enum.frequencies_by(graph.edges, &elem(&1, 0))
    for {f, _} <- direct, ways[f] == 1, reduce: graph, do: (graph -> bypass(graph, f))
  end

  # A join of a single branch is the step it stands for.
  defp lone(graph) do
    into = Enum.frequencies_by(graph.edges, &elem(&1, 1))

    for {i, {:join, _, _, node}} <- graph.nodes, into[i] == 1, reduce: graph do
      graph -> if node, do: put_in(graph.nodes[i], node), else: bypass(graph, i)
    end
  end

  # A task that leads nowhere ends its branch.
  defp ended(graph) do
    from = MapSet.new(graph.edges, &elem(&1, 0))

    for i <- Map.keys(graph.nodes), is_float(i), i not in from, reduce: graph do
      graph ->
        %{
          graph
          | nodes: Map.put(graph.nodes, i + 1 / 4096, {:flow_final}),
            edges: [{i, i + 1 / 4096, nil} | graph.edges]
        }
    end
  end

  @doc "The graph without node `i`: what leads to it leads to what it leads to."
  @spec bypass(graph(), number()) :: graph()
  def bypass(graph, i) do
    ins = for {f, ^i, g} <- graph.edges, f != i, do: {f, g}
    outs = for {^i, t, _} <- graph.edges, t != i, do: t
    rest = for {f, t, _} = e <- graph.edges, f != i and t != i, do: e
    added = for {f, g} <- ins, t <- outs, f != t, do: {f, t, g}
    %{graph | nodes: Map.delete(graph.nodes, i), edges: Enum.uniq(rest ++ added)}
  end
end
