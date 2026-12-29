# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Reaching do
  @moduledoc """
  Whether a method makes a call on an object that it is given: always,
  possibly or never. An analyzer asks it where what a method is given
  stands for other code, such as the rest of a chain of interceptors.

  `parameters/4` reads the `control_flow` of the methods:

    * a call on the parameter counts, also in a lambda, by a method
      reference (`rest::proceed`), and in a method that is given the
      parameter, however deep;
    * a lambda runs as surely as the method that is given it calls it. What
      code outside the map does with a lambda or the object is not known,
      so there the call is possible, as in a method that calls itself;
    * a dispatched call is as sure as all methods that it may run agree.

  The answer is `:always` if each way through the method that ends
  normally makes the call, `:never` if no code of it does, else
  `:possible`. Code that throws before the call does not count: `:always`
  says that nothing but a failure keeps the call from being made. A loop
  that counts up to a positive number (`i < 3`) runs its body at least
  once; any other loop may not.

  With the answers come the nodes that make the call: in each method that
  the object gets into, the call itself, or the node that hands the object
  or a lambda with the call on.

  Each method is read once for each of its parameters that is asked for,
  each of its steps once, so the work grows with the code.

  `returns?/1` tells whether a method can end normally at all, and
  `leaving/2` which objects of a method other code gets.
  """

  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.Element

  @counting ~r/\A\w+ (<|<=|!=) [1-9]\d*\z/

  @type outcome :: :always | :possible | :never

  @doc """
  Whether each of the methods calls, on its parameter with the index (from
  0), a method whose key `call?` accepts, by method id and index; and the
  nodes that do so, sorted, by the id of the method they are in.
  """
  @spec parameters(
          Classes.t(),
          Types.t(),
          [{Element.t(), non_neg_integer()}],
          (String.t() -> boolean())
        ) ::
          {%{{String.t(), non_neg_integer()} => outcome()}, %{String.t() => [non_neg_integer()]}}
  def parameters(java, types, asked, call?) do
    ctx = %{java: java, types: types, call?: call?}

    {answers, known} =
      Enum.map_reduce(asked, %{}, fn {method, index}, known ->
        {outcome, known} = follow(ctx, method, {index, :asked}, known)
        {{{method.id, index}, outcome}, known}
      end)

    places =
      for {{id, {_index, :asked}}, {_outcome, [_ | _] = nodes}} <- known,
          reduce: %{},
          do: (acc -> Map.update(acc, id, nodes, &Enum.uniq(Enum.sort(&1 ++ nodes))))

    {Map.new(answers), places}
  end

  @doc "Whether a method can end normally: not each way through it throws or goes on for ever."
  @spec returns?(Element.t()) :: boolean()
  def returns?(%Element{attributes: %{"control_flow" => %{"truncated" => false} = flow}}),
    do: flow |> graph() |> returns?(MapSet.new())

  def returns?(_method), do: true

  @doc """
  The nodes of a method whose object other code gets: a call as an argument, a
  field, or the caller. `on` says of a call, by its key, what becomes of the
  object that it is made on: the call gives it on (`:same`, as `append`), is
  done with it (`:done`), or may keep it (any other). Reads each node once.
  """
  @spec leaving(Element.t(), (String.t() -> atom())) :: MapSet.t(non_neg_integer())
  def leaving(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, on) do
    nodes
    |> Enum.with_index()
    |> Enum.reverse()
    |> Enum.reduce(MapSet.new(), fn {n, i}, leaving ->
      kept? =
        n["kind"] == "call" and n["lambda"] != true and
          case on.(n["method"]) do
            :same -> i not in leaving
            done -> done == :done
          end

      for %{"node" => used} <- values([n["from"], n["value"], if(kept?, do: nil, else: n["on"])]),
          into: leaving,
          do: used
    end)
  end

  def leaving(_method, _on), do: MapSet.new()

  # What a method does with a parameter: whether it makes one of the calls
  # that are `:asked` for, or `:any` call on it.
  defp follow(ctx, method, {index, calls} = what, known) do
    at = {method.id, what}

    case {known, method.attributes["control_flow"]} do
      {%{^at => {outcome, _nodes}}, _flow} ->
        {outcome, known}

      {_, %{"truncated" => false} = flow} ->
        graph = graph(flow)
        known = Map.put(known, at, {:possible, []})

        {found, known} =
          Enum.map_reduce(graph.nodes, known, fn {i, n}, known ->
            {outcome, known} = step(ctx, graph, {i, n}, {%{"parameter" => index}, calls}, known)
            {{i, outcome}, known}
          end)

        {outcome, nodes} = sum(graph, for({_, o} = f <- found, o != :never, do: f))
        {outcome, Map.put(known, at, {outcome, nodes})}

      _ ->
        {:possible, known}
    end
  end

  # What all calls of a method come to, and the nodes that make them.
  defp sum(graph, calls) do
    reached = reached(graph, [0 | graph.handlers], MapSet.new())
    calls = Enum.filter(calls, fn {i, _} -> is_map_key(reached, i) end)
    sure = for {i, :always} <- calls, into: MapSet.new(), do: i

    outcome =
      cond do
        calls == [] -> :never
        returns?(graph, sure) -> :possible
        MapSet.size(sure) > 0 -> :always
        true -> :possible
      end

    {outcome, calls |> Enum.map(&elem(&1, 0)) |> Enum.sort()}
  end

  ## A step of the method

  # A lambda or a method reference counts where it is handed on.
  defp step(ctx, graph, {i, %{"lambda" => true} = n}, {value, calls} = what, known) do
    {body, known} =
      if n["on"] == value,
        do: {if(counts?(ctx, calls, n["method"]), do: :always, else: :never), known},
        else: given(ctx, n, what, known)

    if body == :never do
      {:never, known}
    else
      {runs, known} = handed_on(ctx, Map.get(graph.uses, i, []), i, known)
      {if(:possible in [body, runs], do: :possible, else: :always), known}
    end
  end

  defp step(
         ctx,
         graph,
         {_i, %{"kind" => "call", "method" => key} = n},
         {value, calls} = what,
         known
       ) do
    cond do
      n["on"] == value and counts?(ctx, calls, key) -> {:always, known}
      n["standard_library"] || lambda?(graph, n["on"]) -> {:never, known}
      true -> given(ctx, n, what, known)
    end
  end

  # An object that is kept may be called later.
  defp step(_ctx, _graph, {_i, %{"kind" => kind} = n}, {value, _calls}, known)
       when kind in ["create", "write"],
       do: {if(value in values([n["from"], n["value"]]), do: :possible, else: :never), known}

  defp step(_ctx, _graph, _node, _what, known), do: {:never, known}

  defp counts?(_ctx, :any, _key), do: true
  defp counts?(ctx, :asked, key), do: ctx.call?.(key)

  # What a called method does with the value that it is given.
  defp given(ctx, n, {value, calls}, known) do
    (n["from"] || [])
    |> Enum.with_index()
    |> Enum.filter(fn {v, _} -> value in values(v) end)
    |> Enum.map_reduce(known, fn
      {^value, i}, known -> called(ctx, n, {i, calls}, known)
      _, known -> {:possible, known}
    end)
    |> strongest()
  end

  defp called(ctx, n, what, known) do
    case Types.runs(ctx.types, ctx.java, n["method"], n["dispatch"]) do
      [] ->
        {:possible, known}

      methods ->
        {outcomes, known} = Enum.map_reduce(methods, known, &follow(ctx, &1, what, &2))

        case Enum.uniq(outcomes) do
          [outcome] -> {outcome, known}
          _ -> {:possible, known}
        end
    end
  end

  # How surely the calls `uses` run the lambda of node `i`.
  defp handed_on(ctx, uses, i, known) do
    lambda = %{"node" => i}

    {outcome, known} =
      uses
      |> Enum.map_reduce(known, fn n, known ->
        if n["on"] == lambda,
          do: {:always, known},
          else: given(ctx, n, {lambda, :any}, known)
      end)
      |> strongest()

    {if(outcome == :never, do: :possible, else: outcome), known}
  end

  defp lambda?(graph, %{"node" => i}), do: match?(%{"lambda" => true}, graph.nodes[i])
  defp lambda?(_graph, _value), do: false

  @doc "A value of a node, or several, as those that it may be or is made of."
  @spec values(term()) :: [term()]
  def values(values) when is_list(values), do: Enum.flat_map(values, &values/1)
  def values(%{"one_of" => values}), do: values(values)
  def values(%{"computed" => values}), do: values(values)
  def values(value), do: [value]

  defp strongest({outcomes, known}),
    do: {Enum.find([:always, :possible], :never, &(&1 in outcomes)), known}

  ## The graph

  # The nodes, the ways on, the starts of the handlers, the calls that use
  # the result of each node, and the counting loops: the decision, by the
  # node that its body leads back to.
  defp graph(%{"nodes" => list, "edges" => edges} = flow) do
    nodes = list |> Enum.with_index() |> Map.new(fn {n, i} -> {i, n} end)
    repeated = for %{"from" => f, "to" => t} <- edges, f > t, into: MapSet.new(), do: t

    loops =
      for %{"from" => f, "to" => t} <- edges,
          f in repeated,
          %{"kind" => "decision", "condition" => c} <- [nodes[t]],
          c =~ @counting,
          into: %{},
          do: {f, t}

    uses =
      for %{"kind" => "call"} = n <- list,
          %{"node" => i} <- [n["on"] | n["from"] || []] |> values() |> Enum.uniq(),
          reduce: %{},
          do: (acc -> Map.update(acc, i, [n], &[n | &1]))

    %{
      nodes: nodes,
      next: Enum.group_by(edges, & &1["from"], &{&1["to"], &1["guard"]}),
      handlers: Enum.map(flow["regions"] || [], & &1["handler"]),
      uses: uses,
      loops: loops
    }
  end

  # Whether a way that makes none of the calls `without` ends in a return.
  defp returns?(graph, without) do
    graph
    |> reached([0], without)
    |> Enum.any?(fn {i, _} -> graph.nodes[i]["kind"] == "return" end)
  end

  # The nodes on the ways from `from` up to the nodes `without`. The way
  # out of a counting loop is open once its body has led back to it.
  defp reached(graph, from, without) do
    closed = graph.loops |> Map.values() |> MapSet.new()
    walk(graph, Enum.map(from, &{nil, &1}), without, closed, %{})
  end

  defp walk(_graph, [], _without, _closed, seen), do: seen

  defp walk(graph, [{before, i} | rest], without, closed, seen) do
    loop = if before != nil and before > i, do: graph.loops[i]

    cond do
      i in without ->
        walk(graph, rest, without, closed, seen)

      loop in closed ->
        ways = ways(graph, loop, &(is_map_key(seen, loop) and &1 != "true"))
        walk(graph, ways ++ [{nil, i} | rest], without, MapSet.delete(closed, loop), seen)

      is_map_key(seen, i) ->
        walk(graph, rest, without, closed, seen)

      true ->
        ways = ways(graph, i, &(i not in closed or &1 == "true"))
        walk(graph, ways ++ rest, without, closed, Map.put(seen, i, true))
    end
  end

  defp ways(graph, i, open?),
    do: for({to, guard} <- Map.get(graph.next, i, []), open?.(guard), do: {i, to})
end
