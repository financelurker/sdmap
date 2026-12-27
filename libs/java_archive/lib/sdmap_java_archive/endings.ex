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

  The nodes that nothing reaches any more stay in the graph, without
  edges, so that the n-th call of a method is still its n-th node; the
  calls made only there are none of the method any more. A truncated graph
  stays as it is.

  Everything is a pure function of the classes.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor, Exceptions, Hierarchy}

  @exits ["java.lang.System#exit(I)V"] ++
           for(name <- ["exit", "halt"], do: "java.lang.Runtime##{name}(I)V")

  @doc """
  The classes with the control flows and invocations of their methods as
  above. `resolved` has what each reference resolves to, as
  `SdmapJavaArchive.Hierarchy.resolve/2` gives it.
  """
  @spec apply([ClassFile.t()], %{Hierarchy.ref() => term()}, Hierarchy.t()) :: [ClassFile.t()]
  def apply(classes, resolved, hierarchy) do
    methods =
      for c <- classes,
          m <- c.methods,
          %{"truncated" => false} = flow <- [m.control_flow],
          into: %{},
          do: {key({c.name, m.name, m.descriptor}), method(flow)}

    ctx = %{
      supers: Map.new(classes, &{&1.name, &1.super}),
      targets: targets(resolved, hierarchy)
    }

    ended = ended(methods, ctx)

    changed =
      for {key, method} <- methods,
          (method.throws != [] and method.flow["regions"] != []) or ends?(method, ended),
          into: %{},
          do: {key, connect(method, ended, ctx)}

    for c <- classes do
      %{c | methods: Enum.map(c.methods, &changed(&1, c.name, changed))}
    end
  end

  # The numbers of the throws and of the calls of a method, these with what
  # they call.
  defp method(%{"nodes" => nodes} = flow) do
    {throws, calls} =
      nodes
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn
        {%{"kind" => "throw"}, i}, {throws, calls} -> {[i | throws], calls}
        {%{"lambda" => true}, _i}, acc -> acc
        {%{"method" => key}, i}, {throws, calls} -> {throws, [{i, key} | calls]}
        _node, acc -> acc
      end)

    %{flow: flow, throws: throws, calls: calls}
  end

  defp ends?(method, ended),
    do: Enum.any?(method.calls, fn {_i, key} -> is_map_key(ended, key) end)

  defp changed(method, class, changed) do
    case changed[key({class, method.name, method.descriptor})] do
      nil ->
        method

      {flow, dead} ->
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
  defp targets(resolved, hierarchy) do
    below =
      hierarchy
      |> Hierarchy.overrides()
      |> Enum.group_by(fn {_from, to, _via, _kind} -> to end, &elem(&1, 0))

    for {ref, {:ok, target}} <- resolved, into: %{} do
      {key(ref), Enum.map([target | Map.get(below, target, [])], &key/1)}
    end
  end

  ## The methods that never return

  # What the calls that never return throw, by the reference they name. A
  # method without a return never returns; its calls may leave the methods
  # that make them without one.
  defp ended(methods, ctx) do
    exits = Map.new(@exits, &{&1, []})

    never =
      for {key, m} <- methods, not returns?(m.flow) or never?(m, exits, ctx), into: %{} do
        {key, []}
      end

    {never, ended} = more(never, exits, methods, ctx)
    thrown(never, ended, methods, ctx)
  end

  # Whether a method, or a graph with its dead nodes, still returns.
  defp returns?({flow, dead}) do
    returns = for {%{"kind" => "return"}, i} <- Enum.with_index(flow["nodes"]), do: i
    returns -- dead != []
  end

  defp returns?(flow), do: Enum.any?(flow["nodes"], &(&1["kind"] == "return"))

  defp never?(method, ended, ctx),
    do: ends?(method, ended) and not (method |> connect(ended, ctx) |> returns?())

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
        for {key, m} <- methods, not is_map_key(never, key), never?(m, ended, ctx), into: %{} do
          {key, []}
        end

      never |> Map.merge(new) |> more(ended, methods, ctx)
    end
  end

  # What each of them throws, with what the ones it calls throw.
  defp thrown(never, ended, methods, ctx) do
    next = Map.new(never, fn {key, _} -> {key, leaving(methods[key], ended, ctx)} end)

    ended =
      Map.new(ended, fn {called, _} ->
        types = Enum.flat_map(Map.get(ctx.targets, called, []), &Map.get(next, &1, []))
        {called, types |> Enum.uniq() |> Enum.sort()}
      end)

    if next == never, do: ended, else: thrown(next, ended, methods, ctx)
  end

  defp leaving(method, ended, ctx) do
    for {i, {:throws, types}} <- endings(method, ended),
        type <- types,
        {_handlers, false} <- [handlers(type, around(i, method.flow), ctx)],
        uniq: true,
        do: type
  end

  ## The graph of one method

  # The graph and the numbers of its nodes, as they were, that nothing
  # reaches any more.
  defp connect(method, ended, ctx) do
    case endings(method, ended) do
      none when none == %{} -> {method.flow, []}
      endings -> connect_at(method.flow, endings, ctx)
    end
  end

  defp connect_at(%{"nodes" => nodes, "edges" => edges} = flow, endings, ctx) do
    calls = Enum.reject(endings, fn {i, _} -> Enum.at(nodes, i)["kind"] == "throw" end)
    # The `throw` after a call that always throws.
    throws = for {i, {:throws, _}} <- calls, into: %{}, do: {i, {:throw, i}}

    ways =
      for {i, ending} <- endings, to <- ways(ending, around(i, flow), length(nodes) - 1, ctx) do
        %{"from" => throws[i] || i, "to" => to}
      end

    ways = ways ++ for {i, throw} <- throws, do: %{"from" => i, "to" => throw}
    now = Enum.reject(edges, &is_map_key(endings, &1["from"])) ++ ways

    # Edges out of throws are new, so only calls can cut off nodes.
    dead =
      if calls == [],
        do: [],
        else: MapSet.to_list(MapSet.difference(reached(edges, flow), reached(now, flow)))

    if ways == [] and dead == [],
      do: {flow, []},
      else: {rebuild(flow, Enum.reject(now, &(&1["from"] in dead)), dead), dead}
  end

  # Where the flow does not go on to the next node, by its number.
  defp endings(%{flow: flow} = method, ended) do
    values = Map.new(flow["thrown"] || [], &{&1["node"], &1["value"]})

    throws =
      for i <- method.throws, into: %{}, do: {i, {:throws, types(values[i], flow["nodes"])}}

    for {i, called} <- method.calls, is_map_key(ended, called), into: throws do
      {i, if(ended[called] == [], do: :exit, else: {:throws, ended[called]})}
    end
  end

  # What a thrown value can be: a new object has its class, the result of
  # a call the type that the call returns, or one below it.
  defp types(%{"one_of" => values}, nodes),
    do: values |> Enum.flat_map(&types(&1, nodes)) |> Enum.uniq()

  defp types(%{"node" => i}, nodes) do
    case Enum.at(nodes, i) do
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

  # The regions around a node, in the order in which Java looks for a
  # handler.
  defp around(i, flow), do: Enum.filter(flow["regions"], &(i in &1["nodes"]))

  # The nodes that the flow reaches from the start, a handler from any node
  # in its region: each call may throw.
  defp reached(edges, flow) do
    handlers = for r <- flow["regions"], i <- r["nodes"], do: {i, r["handler"]}
    ways = Enum.map(edges, &{&1["from"], &1["to"]}) ++ handlers
    reach([0], MapSet.new([0]), Enum.group_by(ways, &elem(&1, 0), &elem(&1, 1)))
  end

  defp reach([], seen, _next), do: seen

  defp reach([i | rest], seen, next) do
    new = for j <- Map.get(next, i, []), j not in seen, uniq: true, do: j
    reach(new ++ rest, Enum.into(new, seen), next)
  end

  # The graph with these edges: a merge before each handler where flows
  # join now, and none where only one flow is left; and with the throws
  # after calls.
  defp rebuild(flow, edges, dead) do
    raw = List.to_tuple(flow["nodes"])
    handlers = flow["regions"] |> Enum.map(& &1["handler"]) |> Enum.uniq()
    merges = for {%{"kind" => "merge"}, i} <- Enum.with_index(flow["nodes"]), do: i
    {edges, gone} = Enum.reduce((merges -- handlers) -- dead, {edges, []}, &spliced/2)
    joins = joins(handlers -- merges, edges)
    order = order(Enum.to_list(0..(tuple_size(raw) - 1)) -- gone, joins, edges)
    at = order |> Enum.with_index() |> Map.new()
    entry = &(at[{:merge, &1}] || at[&1])

    edges =
      for(e <- edges, do: %{e | "from" => at[e["from"]], "to" => entry.(e["to"])}) ++
        for(h <- joins, do: %{"from" => at[{:merge, h}], "to" => at[h]})

    regions =
      for %{"handler" => h, "nodes" => nodes} = r <- flow["regions"], h not in dead do
        inside = for i <- nodes -- dead, n <- [at[i], at[{:throw, i}]], n != nil, do: n
        %{r | "handler" => entry.(h), "nodes" => inside}
      end

    %{
      flow
      | "nodes" => Enum.map(order, &renumbered(&1, raw, at)),
        "edges" =>
          edges |> Enum.uniq() |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""}),
        "regions" => regions
    }
    |> Map.delete("thrown")
    |> cleanups(at)
    |> static_writes(at)
    |> statics(at)
  end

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
    throws = for %{"from" => i, "to" => {:throw, i}} <- edges, do: i

    Enum.flat_map(nodes, fn i ->
      if(i in joins, do: [{:merge, i}], else: []) ++
        [i | if(i in throws, do: [{:throw, i}], else: [])]
    end)
  end

  # A merge that one flow enters is no node: the flow goes on.
  defp spliced(merge, {edges, gone}) do
    with [%{} = into] <- Enum.filter(edges, &(&1["to"] == merge)),
         [%{"to" => to}] when to != merge <- Enum.filter(edges, &(&1["from"] == merge)) do
      edges = Enum.reject(edges, &(&1["to"] == merge or &1["from"] == merge))
      {[%{into | "to" => to} | edges], [merge | gone]}
    else
      _ -> {edges, gone}
    end
  end

  defp renumbered({:merge, _handler}, _raw, _at), do: %{"kind" => "merge"}

  defp renumbered({:throw, call}, raw, _at),
    do: raw |> elem(call) |> Map.take(["line"]) |> Map.put("kind", "throw")

  defp renumbered(i, raw, at) do
    Map.new(elem(raw, i), fn
      {k, v} when k in ["on", "value", "from"] -> {k, value(v, at)}
      kv -> kv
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
