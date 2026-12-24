# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventFlow do
  @moduledoc """
  Finds the class of an object that code passes to a call, such as the
  event of `publishEvent`, where it is not created right at the call.

  The `jar` analyzer keeps, in the `control_flow` of each method, where
  the arguments of its calls come from (`from`) and what it returns
  (`value`). `sites/4` follows that for one argument:

    * an object the method creates (`new OrderPlaced(...)`) has its class;
    * one of several values (`ok ? new A() : new B()`) has each of their
      classes, none of them for sure;
    * the result of a call of a method of the map has the classes of the
      objects that method creates and returns, for sure unless the call is
      dispatched;
    * a parameter of the method has what each caller passes. The place is
      then the caller's call, also where it names a method further up that
      the method overrides or implements (not for sure then), and in other
      `jar` sources;
    * the result of a call on a parameter (`supplier.get()`) has what the
      lambda or the method reference that a caller passes returns.

  Callers are followed three levels up, above the first one only if at
  most #{50} methods call a method, and a called method one level down.
  Where that ends, the place has no class. Nothing is executed.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @max_callers 3
  @max_wide 50

  @typedoc """
  What `sites/4` reads: the code, the ids of the methods that call each
  method (`SdmapSpring.CodeValues.callers_of/1`) and the methods of all
  `jar` sources by id.
  """
  @type context :: %{
          java: Java.t(),
          callers: %{String.t() => [String.t()]},
          methods: %{String.t() => Element.t()}
        }

  @typedoc """
  A place where the object is passed: the method, the line of its call,
  and the class of the object with whether it is sure, or `nil` if the
  class is not known.
  """
  @type site :: %{
          method: Element.t(),
          line: pos_integer() | nil,
          class: String.t() | nil,
          sure: boolean()
        }

  @doc "The context of `sites/4`."
  @spec context(Java.t(), %{String.t() => [String.t()]}) :: context()
  def context(java, callers) do
    methods = for {_class, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}
    %{java: java, callers: callers, methods: methods}
  end

  @doc """
  The places where the argument at `index` of the call `node` (a `call`
  node of the `control_flow` of `method`) gets its object, sorted.
  """
  @spec sites(context(), Element.t(), map(), non_neg_integer()) :: [site()]
  def sites(ctx, method, node, index) do
    ctx
    |> passed(method, node, index, @max_callers, MapSet.new([method.id]))
    |> Enum.uniq()
    |> Enum.sort_by(&{&1.method.key, &1.line || 0, &1.class || "", &1.sure})
  end

  defp passed(ctx, method, node, index, depth, seen) do
    values = node |> origin(index) |> values(ctx, method, true)
    sure = match?([{:class, _, true}], values)

    Enum.flat_map(values, fn
      {:class, class, _} -> [site(method, node, class, sure)]
      {:parameter, i} -> from_callers(ctx, method, node, i, depth, seen, &passed/6)
      {:supplied, i} -> from_callers(ctx, method, node, i, depth, seen, &supplied/6)
      :unknown -> [site(method, node, nil, false)]
    end)
  end

  # The same for an argument that is called (`supplier.get()`): what the
  # lambda or method reference passed there returns.
  defp supplied(ctx, method, node, index, depth, seen) do
    case origin(node, index) do
      %{"parameter" => i} ->
        from_callers(ctx, method, node, i, depth, seen, &supplied/6)

      %{"node" => n} ->
        values = method |> nodes() |> Enum.at(n) |> lambda(ctx)
        for value <- values, do: site(method, node, class_of(value), match?([_], values))

      _ ->
        [site(method, node, nil, false)]
    end
  end

  defp class_of({:class, class, _}), do: class
  defp class_of(_value), do: nil

  defp lambda(%{"kind" => "call", "lambda" => true, "method" => key}, ctx) do
    case String.split(key, "#<init>(", parts: 2) do
      [class, _] -> [{:class, class, true}]
      _ -> returned(ctx, key)
    end
  end

  defp lambda(_node, _ctx), do: [:unknown]

  # What the callers of `method` pass as its parameter `index`, found by
  # `next`. Without a caller in the map, the method is the place.
  defp from_callers(ctx, method, node, index, depth, seen, next) do
    targets = targets(ctx.java, method)
    calls = if depth > 0, do: calls_of(ctx, targets, seen), else: []
    open = [site(method, node, nil, false)]

    if calls == [] or (depth < @max_callers and length(calls) > @max_wide) do
      open
    else
      Enum.flat_map(calls, fn
        {_caller, nil, _sure?} ->
          open

        {caller, call, sure?} ->
          ctx
          |> next.(caller, call, index, depth - 1, MapSet.put(seen, caller.id))
          |> Enum.map(&%{&1 | sure: &1.sure and sure?})
      end)
    end
  end

  # The calls of the targets by the methods that the map has as their
  # callers: the calling method, its call node and whether the call surely
  # reaches the method (it names the method itself, or no other is above).
  # The node is `nil` where the caller's control flow shows no plain call:
  # a method reference, a call behind its cut, or no code.
  defp calls_of(ctx, targets, seen) do
    own = Map.new(targets, fn {m, own?} -> {m.key, own? or tl(targets) == []} end)
    ids = Enum.flat_map(targets, fn {m, _} -> Map.get(ctx.callers, m.id, []) end)

    for id <- ids |> Enum.uniq() |> Enum.sort(),
        not MapSet.member?(seen, id),
        caller = ctx.methods[id],
        call <- calls_in(caller, own),
        do: {caller, call, call != nil and own[call["method"]]}
  end

  defp calls_in(caller, keys) do
    found =
      for %{"kind" => "call", "method" => key} = call <- nodes(caller),
          is_map_key(keys, key),
          do: if(is_map_key(call, "lambda"), do: nil, else: call)

    if found == [], do: [nil], else: found
  end

  # The method, and the methods further up that it overrides or
  # implements, which a call may name instead.
  defp targets(java, method) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    class = java.types[class_key]

    above =
      if class == nil or String.starts_with?(signature, "<init>") do
        []
      else
        for type <- tl(Java.hierarchy(java, class)),
            m <- Java.methods(java, type),
            Java.signature(m) == signature,
            do: {m, false}
      end

    [{method, true} | above]
  end

  # What a value of a method is: classes of objects, each with whether it
  # is sure, parameters, results of calls on parameters, or unknown.
  defp values(%{"one_of" => origins}, ctx, method, deeper?),
    do: origins |> Enum.flat_map(&values(&1, ctx, method, deeper?)) |> Enum.uniq()

  defp values(%{"parameter" => i}, _ctx, _method, _deeper?), do: [{:parameter, i}]

  defp values(%{"node" => n}, ctx, method, deeper?),
    do: method |> nodes() |> Enum.at(n) |> produced(ctx, deeper?)

  defp values(_origin, _ctx, _method, _deeper?), do: [:unknown]

  defp produced(%{"kind" => "create", "class" => class}, _ctx, _deeper?),
    do: [{:class, class, true}]

  defp produced(%{"kind" => "call", "method" => key} = call, ctx, deeper?)
       when not is_map_key(call, "lambda") do
    case {method_of(ctx.java, key), call["on"]} do
      {nil, %{"parameter" => i}} ->
        [{:supplied, i}]

      {%Element{}, _on} when deeper? ->
        ctx |> returned(key) |> Enum.map(&unsure(&1, call["dispatch"] == true))

      _ ->
        [:unknown]
    end
  end

  defp produced(_node, _ctx, _deeper?), do: [:unknown]

  # A dispatched call may reach another method than the one it names.
  defp unsure({:class, class, _}, true), do: {:class, class, false}
  defp unsure(value, _dispatch?), do: value

  # What a method of the map returns, as far as it creates it.
  defp returned(ctx, key) do
    with %Element{} = method <- method_of(ctx.java, key),
         [_ | _] = found <-
           for(
             %{"kind" => "return", "value" => origin} <- nodes(method),
             value <- values(origin, ctx, method, false),
             uniq: true,
             do: if(match?({:class, _, _}, value), do: value, else: :unknown)
           ) do
      found
    else
      _ -> [:unknown]
    end
  end

  defp method_of(java, key) do
    with [class_key, _] <- String.split(key, "#", parts: 2),
         %Element{} = class <- java.types[class_key] do
      Enum.find(Java.methods(java, class), &(&1.key == key))
    else
      _ -> nil
    end
  end

  defp origin(node, index), do: node |> Map.get("from", []) |> Enum.at(index)

  defp nodes(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}) when is_list(nodes),
    do: nodes

  defp nodes(_method), do: []

  defp site(method, node, class, sure) do
    line = node["line"]
    sure = sure and class != nil
    %{method: method, line: if(is_integer(line) and line > 0, do: line), class: class, sure: sure}
  end
end
