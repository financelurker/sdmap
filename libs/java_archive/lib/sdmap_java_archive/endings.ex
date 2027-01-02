# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Endings do
  @moduledoc """
  Where the control flow of a method goes on after an exception, and
  where it ends: what the code of one method alone does not tell.

    * A `throw` leads to each handler around it that may catch what it
      throws, the innermost first, up to the first that surely does (see
      `SdmapJavaArchive.Exceptions`). One that nothing catches ends its
      path.
    * A call after which the flow never goes on ends its path. A method
      that never returns, since each way through it ends in a `throw`, in
      such a call or in an endless loop, makes its calls end theirs. Where
      it throws, a `throw` node of its own follows the call; a call of
      `System.exit` or of an endless loop leads to the `final` node. A
      call that may run several methods ends its path only if none of them
      returns.

    * A decision whether an object that the method creates is an instance
      of a class goes the one way that its class leaves.

  The nodes that nothing reaches any more stay in the graph, without
  edges, so that the n-th call of a method is still its n-th node; the
  calls made only there are none of the method any more. Those that a call
  leads to only if it returns stay: an aspect round the called method may
  catch its exception. For them the graph has `returning`, the edges as
  they were from such calls on. A truncated graph stays as it is.

  Everything is a pure function of the classes.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor, Exceptions, Hierarchy, Later}
  alias SdmapSdk.Parallel

  @exits ["java.lang.System#exit(I)V"] ++
           for(name <- ["exit", "halt"], do: "java.lang.Runtime##{name}(I)V")

  # What Java throws by itself, without a call or a `throw`.
  @by_code for name <-
                 ~w(ArithmeticException ArrayIndexOutOfBoundsException ArrayStoreException
                    ClassCastException IncompatibleClassChangeError MatchException
                    NegativeArraySizeException NullPointerException OutOfMemoryError
                    StackOverflowError),
               do: "java.lang." <> name

  @doc """
  The classes with the control flows and invocations of their methods as
  above. `resolved` has what each reference resolves to, as
  `SdmapJavaArchive.Hierarchy.resolve/2` gives it, and `overriding` is what
  `SdmapJavaArchive.Hierarchy.overrides/1` gives.
  """
  @spec apply(
          [ClassFile.t()],
          %{Hierarchy.ref() => term()},
          Hierarchy.t(),
          [Hierarchy.overriding()]
        ) :: [ClassFile.t()]
  def apply(classes, resolved, hierarchy, overriding) do
    methods =
      classes
      |> Parallel.map(nil, fn c, _ ->
        for %{control_flow: %{"truncated" => false} = flow} = m <- c.methods,
            do: {key({c.name, m.name, m.descriptor}), method(flow)}
      end)
      |> Enum.concat()
      |> Map.new()

    ctx = %{
      supers: Map.new(classes, &{&1.name, &1.super}),
      targets: targets(resolved, overriding),
      hierarchy: hierarchy,
      plain: plain(classes)
    }

    ended = ended(methods, ctx)

    changed =
      for({_key, method} = keyed <- methods, changes?(method, ended), do: keyed)
      |> Parallel.map({ended, ctx}, fn {key, method}, {ended, ctx} ->
        {key, connect(method, ended, ctx)}
      end)
      |> Map.new()

    for c <- classes do
      %{c | methods: Enum.map(c.methods, &changed(&1, c.name, changed))}
    end
  end

  defp changes?(%{flow: flow} = method, ended) do
    (method.throws != [] and flow["regions"] != []) or is_map_key(flow, "tested") or
      ends?(method, ended)
  end

  # The numbers of the returns, the throws and the calls of a method, the last
  # with what they call.
  defp method(%{"nodes" => nodes} = flow) do
    nodes
    |> Enum.with_index()
    |> Enum.reduce(%{flow: flow, returns: [], throws: [], calls: [], waits: waits(nodes)}, fn
      {%{"kind" => "return"}, i}, m -> %{m | returns: [i | m.returns]}
      {%{"kind" => "throw"}, i}, m -> %{m | throws: [i | m.throws]}
      {%{"lambda" => true}, _i}, m -> m
      {%{"method" => key}, i}, m -> %{m | calls: [{i, key} | m.calls]}
      _node, m -> m
    end)
  end

  defp ends?(method, ended) do
    Enum.any?(method.calls, fn {_i, key} -> is_map_key(ended, key) end) or
      Enum.any?(method.waits, fn {_i, code, _types} -> is_map_key(ended, code) end)
  end

  # The calls that wait for the result of code which the method hands to another thread:
  # its key, and what they throw if it has none.
  defp waits(nodes) do
    waits =
      for {%{"method" => key, "on" => %{"node" => i}} = node, n} <- Enum.with_index(nodes),
          node["lambda"] != true,
          types = Later.failing(key),
          do: {n, i, for(type <- types, do: {:exactly, type})}

    if waits == [], do: [], else: waits(waits, List.to_tuple(nodes), completed(nodes))
  end

  defp waits(waits, nodes, completed) do
    for {n, i, types} <- waits,
        i not in completed,
        %{"method" => start, "from" => [%{"node" => j} | _]} <- [elem(nodes, i)],
        Later.starts?(start),
        %{"lambda" => true, "method" => code} <- [elem(nodes, j)],
        do: {n, code, types}
  end

  # The futures that the method may give a result itself.
  defp completed(nodes) do
    for %{"method" => key, "on" => %{"node" => i}} <- nodes,
        not Later.resultless?(key),
        into: MapSet.new(),
        do: i
  end

  defp changed(method, class, changed) do
    case changed[key({class, method.name, method.descriptor})] do
      nil ->
        method

      {flow, dead, behind} ->
        dead = MapSet.new(dead -- behind)

        {gone, left} =
          method.control_flow["nodes"]
          |> Enum.with_index()
          |> Enum.split_with(fn {_node, i} -> i in dead end)

        gone = called(gone) -- called(left)
        calls = Enum.reject(method.invocations, fn {ref, _kind} -> key(ref) in gone end)
        %{method | control_flow: flow, invocations: calls}
    end
  end

  defp called(nodes), do: for({%{"method" => key}, _i} <- nodes, uniq: true, do: key)

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  # The methods that a call of each reference may run, by key; none where
  # one of them may lie outside the classes.
  defp targets(resolved, overriding) do
    below = Enum.group_by(overriding, fn {_from, to, _via, _kind} -> to end, &elem(&1, 0))

    for {ref, {:ok, target}} <- resolved, into: %{} do
      {key(ref), Enum.map([target | Map.get(below, target, [])], &key/1)}
    end
  end

  ## The methods that never return

  # What the calls that never return throw, by the reference they name. A
  # method without a return never returns; its calls may leave the methods
  # that make them without one. Each round looks at the methods that call what
  # the round before found.
  defp ended(methods, ctx) do
    exits = Map.new(@exits, &{&1, []})

    never =
      for {key, m} <- methods, m.returns == [] or never?(m, exits, ctx), into: %{} do
        {key, []}
      end

    {never, ended} = more(never, exits, methods, ctx)
    thrown(never, ended, {Map.take(methods, Map.keys(never)), Map.keys(never)}, ctx)
  end

  # Whether a method no longer reaches any of its returns.
  defp never?(%{flow: flow, returns: returns} = method, ended, ctx) do
    ends?(method, ended) and
      (
        {_ways, _now, unreached} = cut(flow, endings(method, ended), closed(flow, ctx), ctx)
        Enum.all?(returns, &(&1 in unreached))
      )
  end

  defp more(never, ended, methods, ctx) do
    called =
      for {called, targets} <- ctx.targets,
          Enum.all?(targets, &is_map_key(never, &1)),
          not is_map_key(ended, called),
          into: %{},
          do: {called, []}

    if called == %{} do
      {never, ended}
    else
      ended = Map.merge(ended, called)

      new =
        for {key, m} <- methods,
            not is_map_key(never, key) and ends?(m, called) and never?(m, ended, ctx),
            into: %{},
            do: {key, []}

      never |> Map.merge(new) |> more(ended, methods, ctx)
    end
  end

  # What each of them throws, with what the ones it calls throw. Each round looks
  # again at those that call what now throws something else.
  defp thrown(never, ended, {methods, again}, ctx) do
    next = Map.merge(never, Map.new(again, &{&1, leaving(methods[&1], ended, ctx)}))

    now =
      Map.new(ended, fn {called, _} ->
        types = Enum.flat_map(Map.get(ctx.targets, called, []), &Map.get(next, &1, []))
        {called, types |> Enum.uniq() |> Enum.sort()}
      end)

    case Map.reject(now, fn {called, types} -> ended[called] == types end) do
      other when other == %{} ->
        now

      other ->
        thrown(next, now, {methods, for({key, m} <- methods, ends?(m, other), do: key)}, ctx)
    end
  end

  defp leaving(method, ended, ctx) do
    around = around(method.flow)

    for {i, {:throws, types}} <- endings(method, ended),
        type <- types,
        {_handlers, false} <- [handlers(type, Map.get(around, i, []), ctx)],
        uniq: true,
        do: type
  end

  ## The graph of one method

  # The graph and the numbers of its nodes, as they were, that nothing
  # reaches any more, and those of them that a call leads to if it returns.
  defp connect(method, ended, ctx) do
    closed = closed(method.flow, ctx)

    case endings(method, ended) do
      none when none == %{} and closed == %{} -> {method.flow, [], []}
      endings -> connect_at(method.flow, endings, closed, ctx)
    end
  end

  # The ways out of decisions that no object goes, by node and guard.
  defp closed(flow, ctx) do
    for %{"node" => i, "created" => created, "class" => class, "yes" => yes} <-
          flow["tested"] || [],
        no = if(yes == "true", do: "false", else: "true"),
        guard <-
          (case Hierarchy.instance?(ctx.hierarchy, created, class) do
             :yes -> [no]
             :no -> [yes]
             :maybe -> []
           end),
        into: %{},
        do: {{i, guard}, true}
  end

  defp connect_at(flow, endings, closed, ctx) do
    {ways, now, unreached} = cut(flow, endings, closed, ctx)

    if ways == [] and MapSet.size(unreached) == 0 and closed == %{},
      do: {flow, [], []},
      else: ended(flow, now, unreached, thrown_by_calls(flow, endings))
  end

  # The edges from the endings, all edges with these, and the nodes that
  # nothing reaches any more.
  defp cut(%{"edges" => edges} = flow, endings, closed, ctx) do
    ways = ways(flow, endings, ctx)

    now =
      Enum.reject(edges, fn %{"from" => from} = edge ->
        is_map_key(endings, from) or is_map_key(closed, {from, edge["guard"]})
      end) ++ ways

    {ways, now, MapSet.difference(all(edges, flow), reached(now, flow, ctx))}
  end

  defp ended(flow, now, unreached, calls) do
    ways = Enum.map(flow["edges"], &{&1["from"], &1["to"]}) ++ handled(flow)
    behind = calls |> reach(MapSet.new(calls), next(ways)) |> MapSet.intersection(unreached)
    from = Enum.into(calls, behind)

    returning =
      if MapSet.size(behind) == 0, do: [], else: Enum.filter(flow["edges"], &(&1["from"] in from))

    {rebuild(flow, now, unreached, returning), MapSet.to_list(unreached), MapSet.to_list(behind)}
  end

  # The calls that always throw. An aspect may go on after one, but not
  # after one that ends the program.
  defp thrown_by_calls(flow, endings) do
    own = throws(flow)
    for {i, {:throws, _types}} <- endings, i not in own, do: i
  end

  defp throws(flow),
    do:
      for({%{"kind" => "throw"}, i} <- Enum.with_index(flow["nodes"]), into: MapSet.new(), do: i)

  # The edges from the endings to where the flow goes on.
  defp ways(%{"nodes" => nodes} = flow, endings, ctx) do
    # The `throw` after a call that always throws.
    throws = for i <- thrown_by_calls(flow, endings), into: %{}, do: {i, {:throw, i}}
    around = around(flow)
    final = length(nodes) - 1

    ways =
      for {i, ending} <- endings, to <- ways(ending, Map.get(around, i, []), final, ctx) do
        %{"from" => throws[i] || i, "to" => to}
      end

    ways ++ for {i, throw} <- throws, do: %{"from" => i, "to" => throw}
  end

  # Where the flow does not go on to the next node, by its number.
  defp endings(%{flow: flow} = method, ended) do
    values = Map.new(flow["thrown"] || [], &{&1["node"], &1["value"]})
    nodes = if method.throws == [], do: {}, else: List.to_tuple(flow["nodes"])
    throws = for i <- method.throws, into: %{}, do: {i, {:throws, types(values[i], nodes)}}

    throws =
      for {i, code, types} <- method.waits, is_map_key(ended, code), into: throws do
        {i, if(ended[code] == [], do: :exit, else: {:throws, types})}
      end

    for {i, called} <- method.calls, is_map_key(ended, called), into: throws do
      {i, if(ended[called] == [], do: :exit, else: {:throws, ended[called]})}
    end
  end

  # What a thrown value can be: a new object has its class, the result of
  # a call the type that the call returns, or one below it.
  defp types(%{"one_of" => values}, nodes),
    do: values |> Enum.flat_map(&types(&1, nodes)) |> Enum.uniq()

  defp types(%{"node" => i}, nodes) do
    case elem(nodes, i) do
      %{"kind" => "create", "class" => class} ->
        [{:exactly, class}]

      %{"kind" => "call", "method" => key} ->
        case key |> String.split(")") |> List.last() |> Descriptor.field() do
          {:ok, type} -> [{:below, type}]
          :error -> [:unknown]
        end
    end
  end

  defp types(_value, _nodes), do: [:unknown]

  defp ways(:exit, _regions, final, _ctx), do: [final]

  defp ways({:throws, types}, regions, _final, ctx),
    do: types |> Enum.flat_map(&elem(handlers(&1, regions, ctx), 0)) |> Enum.uniq()

  # The handlers that may catch the type, the innermost first, and whether
  # one surely does.
  defp handlers(type, regions, ctx) do
    Enum.reduce_while(regions, {[], false}, fn region, {handlers, false} ->
      case Exceptions.caught(type, region["exception"], ctx.supers) do
        :yes -> {:halt, {[region["handler"] | handlers], true}}
        :maybe -> {:cont, {[region["handler"] | handlers], false}}
        :no -> {:cont, {handlers, false}}
      end
    end)
  end

  # The regions around each node, in the order in which Java looks for a
  # handler.
  defp around(flow) do
    inside = for region <- flow["regions"], i <- region["nodes"], do: {i, region}
    Enum.group_by(inside, &elem(&1, 0), &elem(&1, 1))
  end

  # The nodes that the flow reaches from the start if every node may throw.
  defp all(edges, flow), do: reach_with(edges, handled(flow))

  defp handled(flow), do: for(r <- flow["regions"], i <- r["nodes"], do: {i, r["handler"]})

  # The nodes that the flow reaches from the start, a handler from each node
  # in its region that may throw what it catches, unless a handler before it
  # surely gets that. Where a `throw` goes, the edges say.
  defp reached(edges, %{"nodes" => nodes} = flow, ctx) do
    nodes = List.to_tuple(nodes)

    {handlers, _taken} =
      Enum.flat_map_reduce(flow["regions"], %{}, fn region, taken ->
        %{"exception" => type, "handler" => handler, "nodes" => inside} = region
        by_code? = catches?(@by_code, type, ctx)

        before =
          for {other, nodes} <- taken,
              Exceptions.caught({:below, type}, other, ctx.supers) == :yes,
              do: nodes

        ways =
          for i <- inside,
              by_code? or calls?(elem(nodes, i), ctx),
              not Enum.any?(before, &(i in &1)),
              do: {i, handler}

        {ways, Map.update(taken, type, MapSet.new(inside), &Enum.into(inside, &1))}
      end)

    reach_with(edges, handlers)
  end

  defp catches?(types, type, ctx),
    do: Enum.any?(types, &(Exceptions.caught({:exactly, &1}, type, ctx.supers) != :no))

  # Whether a node runs code that may throw anything. The constructors of
  # the JDK's exceptions throw nothing, nor do those that only call them.
  defp calls?(%{"kind" => "create", "class" => class}, ctx), do: not quiet?(class, ctx, 0)
  defp calls?(%{"kind" => kind}, _ctx), do: kind in ["call", "create"]

  defp quiet?(class, ctx, depth) do
    Exceptions.super(class) != nil or
      (depth < 64 and is_map_key(ctx.plain, class) and
         quiet?(ctx.plain[class], ctx, depth + 1))
  end

  # The super class of each class whose constructors do nothing but call
  # another constructor of the class or its super class.
  defp plain(classes) do
    for %{super: super} = c when super != nil <- classes,
        Enum.all?(c.methods, &(&1.name not in ["<init>", "<clinit>"] or plain?(&1, c))),
        into: %{},
        do: {c.name, super}
  end

  defp plain?(%{name: "<init>", control_flow: %{"nodes" => nodes, "truncated" => false}}, c) do
    Enum.all?(nodes, fn
      %{"kind" => "call", "constructor" => true, "method" => key} ->
        hd(String.split(key, "#")) in [c.name, c.super]

      %{"kind" => kind} ->
        kind in ["initial", "return", "final"]
    end)
  end

  defp plain?(_method, _class), do: false

  defp reach_with(edges, handlers) do
    ways = Enum.map(edges, &{&1["from"], &1["to"]}) ++ handlers
    reach([0], MapSet.new([0]), next(ways))
  end

  defp next(ways), do: Enum.group_by(ways, &elem(&1, 0), &elem(&1, 1))

  defp reach([], seen, _next), do: seen

  defp reach([i | rest], seen, next) do
    new = for j <- Map.get(next, i, []), j not in seen, uniq: true, do: j
    reach(new ++ rest, Enum.into(new, seen), next)
  end

  # The graph with these edges: a merge before each handler where flows
  # join now, and none where only one flow is left; and with the throws
  # after calls, and the edges if these returned.
  defp rebuild(flow, edges, unreached, returning) do
    dead = MapSet.to_list(unreached)
    edges = Enum.reject(edges, &(&1["from"] in unreached))
    raw = List.to_tuple(flow["nodes"])
    handlers = flow["regions"] |> Enum.map(& &1["handler"]) |> Enum.uniq()
    merges = for {%{"kind" => "merge"}, i} <- Enum.with_index(flow["nodes"]), do: i
    {edges, gone} = spliced((merges -- handlers) -- dead, edges)
    joins = joins(handlers -- merges, edges)
    order = order(Enum.to_list(0..(tuple_size(raw) - 1)) -- Map.keys(gone), joins, edges)
    at = order |> Enum.with_index() |> Map.new()
    entry = &(at[{:merge, &1}] || at[&1])

    edges =
      for(e <- edges, do: %{e | "from" => at[e["from"]], "to" => entry.(e["to"])}) ++
        for(h <- joins, do: %{"from" => at[{:merge, h}], "to" => at[h]})

    returning =
      for e <- returning, not is_map_key(gone, e["from"]) do
        %{e | "from" => at[e["from"]], "to" => entry.(past(e["to"], gone))}
      end

    regions =
      for %{"handler" => h, "nodes" => nodes} = r <- flow["regions"], h not in unreached do
        inside = for i <- nodes -- dead, n <- [at[i], at[{:throw, i}]], n != nil, do: n
        %{r | "handler" => entry.(h), "nodes" => inside}
      end

    %{
      flow
      | "nodes" => Enum.map(order, &renumbered(&1, raw, at)),
        "edges" => edges |> Enum.map(&renumbered(&1, at)) |> sorted(),
        "regions" => regions
    }
    |> Map.delete("tested")
    |> Map.merge(if returning == [], do: %{}, else: %{"returning" => sorted(returning)})
    |> cleanups(at)
    |> static_writes(at)
    |> statics(at)
    |> thrown_at(at)
  end

  # What the throws that are left throw, with the numbers that the nodes have now.
  defp thrown_at(%{"thrown" => thrown} = flow, at) do
    thrown =
      for %{"node" => i} = t <- thrown, at[i] != nil, do: %{renumbered(t, at) | "node" => at[i]}

    %{flow | "thrown" => thrown}
  end

  defp thrown_at(flow, _at), do: flow

  defp sorted(edges),
    do: edges |> Enum.uniq() |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""})

  # The copies of cleanups with the new merges and throws in them.
  defp cleanups(%{"cleanups" => cleanups} = flow, at) do
    cleanups =
      for %{"copies" => copies} <- cleanups do
        %{
          "copies" =>
            for copy <- copies do
              for i <- copy, n <- [at[{:merge, i}], at[i], at[{:throw, i}]], n != nil, do: n
            end
        }
      end

    %{flow | "cleanups" => cleanups}
  end

  defp cleanups(flow, _at), do: flow

  # The handlers that need a merge before them.
  defp joins(handlers, edges) do
    into = Enum.frequencies_by(edges, & &1["to"])
    Enum.filter(handlers, &(Map.get(into, &1, 0) > 1))
  end

  # The nodes in their new order, with the new merges and throws.
  defp order(nodes, joins, edges) do
    throws = for %{"from" => i, "to" => {:throw, i}} <- edges, into: MapSet.new(), do: i
    joins = MapSet.new(joins)

    Enum.flat_map(nodes, fn i ->
      if(i in joins, do: [{:merge, i}], else: []) ++
        [i | if(i in throws, do: [{:throw, i}], else: [])]
    end)
  end

  # A merge that one flow enters is no node: the flow goes on. The edges
  # without such merges, and these.
  defp spliced(merges, edges) do
    into = Enum.frequencies_by(edges, & &1["to"])
    out = Enum.group_by(edges, & &1["from"], & &1["to"])

    gone =
      for merge <- merges,
          into[merge] == 1,
          [to] when to != merge <- [out[merge]],
          into: %{},
          do: {merge, to}

    edges =
      for %{"from" => from, "to" => to} = edge <- edges,
          not is_map_key(gone, from),
          do: %{edge | "to" => past(to, gone)}

    {edges, gone}
  end

  defp past(to, gone), do: if(is_map_key(gone, to), do: past(gone[to], gone), else: to)

  defp renumbered({:merge, _handler}, _raw, _at), do: %{"kind" => "merge"}

  defp renumbered({:throw, call}, raw, _at),
    do: raw |> elem(call) |> Map.take(["line"]) |> Map.put("kind", "throw")

  defp renumbered(i, raw, at), do: raw |> elem(i) |> renumbered(at)

  # The values of a node or an edge.
  defp renumbered(%{} = named, at) do
    Map.new(named, fn
      {k, v} when k in ["on", "of", "value", "from", "same_as", "throws_if", "when", "by_way"] ->
        {k, value(v, at)}

      kv ->
        kv
    end)
  end

  defp static_writes(%{"static_writes" => writes} = flow, at),
    do: %{flow | "static_writes" => Enum.map(writes, &%{&1 | "value" => value(&1["value"], at)})}

  defp static_writes(flow, _at), do: flow

  defp statics(%{"statics" => statics} = flow, at),
    do: %{flow | "statics" => Enum.map(statics, &%{&1 | "node" => at[&1["node"]]})}

  defp statics(flow, _at), do: flow

  defp value(values, at) when is_list(values), do: Enum.map(values, &value(&1, at))
  defp value(%{"node" => i}, at), do: %{"node" => at[i]}
  defp value(%{} = value, at), do: Map.new(value, fn {k, v} -> {k, value(v, at)} end)
  defp value(value, _at), do: value
end
