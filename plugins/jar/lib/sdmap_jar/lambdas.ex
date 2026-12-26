# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Lambdas do
  @moduledoc """
  Where the lambdas and method references that a method makes run.

  The code writes a lambda where it makes it, which says neither when it
  runs nor that it does. The control flow tells where its value goes (the
  `on`, `from` and `value` of the nodes):

    * **Called here.** `Runnable r = () -> a(); b(); r.run();`: the node of
      `r.run()` names the lambda's code. If one of several lambdas may be
      the one called, the node lists them as `handed`.
    * **Given away.** A call whose code is not in the source counts as
      running what it gets. A method of the source runs it only if its own
      code calls it or gives it away: of `fold(ok, err)`, what `fold` calls.
    * **Lazy.** An operator of a stream that gives a stream runs nothing:
      its lambda runs at the call that ends the stream. If the method does
      something else before that call, the lambda's node says so (`runs`).
    * **Only kept.** A lambda that the method just stores in a field, in a
      collection there or in an object, or gives to code that does no more:
      its node has `kept: true`, and the link to its code `handed: true`.
    * **Never run.** One that the control flow shows to go nowhere: to a
      method of the source that does not use it, into a field that no code
      reads (see `SdmapJar.Unread`), to `hashCode()`, or into a stream that
      no call ends. Its node has `kept: true`, and there is no link.

  In doubt a lambda counts as run: if the method returns it, if the control
  flow does not show where it goes (as in an array), or if the method goes
  on to use the field or the object that it stores the lambda in.
  """

  alias SdmapJar.Unread
  alias SdmapJavaArchive.{Descriptor, Hierarchy}

  @typedoc "The methods of the source, the methods that stand in for each, and the fields."
  @type t :: %{
          hierarchy: Hierarchy.t(),
          methods: %{Hierarchy.ref() => map()},
          overriders: %{Hierarchy.ref() => [Hierarchy.ref()]},
          fields: Unread.t()
        }

  # What a call on a lambda does not run: the methods of every object.
  @of_objects ~w(equals getClass hashCode toString)
  @adders Unread.adders()
  # The types of `java.util` that hold what the JDK's factories get.
  @holders ~w(Collection Comparator Deque List Map Map$Entry Queue Set)
  @max_depth 8

  @doc "What `flow/3` needs to know of `classes`."
  @spec read([map()], Hierarchy.t(), [Hierarchy.overriding()]) :: t()
  def read(classes, hierarchy, overrides) do
    overriders =
      Enum.group_by(overrides, fn {_, to, _, _} -> to end, fn {from, _, _, _} -> from end)

    methods = for c <- classes, m <- c.methods, into: %{}, do: {{c.name, m.name, m.descriptor}, m}
    fields = Unread.read(classes)
    %{hierarchy: hierarchy, methods: methods, overriders: overriders, fields: fields}
  end

  @doc """
  The control flow of a method with what the rules add to its nodes, and
  the keys of the methods that only lambdas lead to: of those that the
  method just keeps, and of those that never run. `lambdas` are the
  lambdas of the method: the code of each and the interface method that it
  implements.
  """
  @spec flow(map() | nil, [{Hierarchy.ref(), Hierarchy.ref()}], t()) ::
          {map() | nil, MapSet.t(String.t()), MapSet.t(String.t())}
  def flow(%{"nodes" => nodes} = flow, [_ | _] = lambdas, known) do
    signatures =
      for {code, {_class, name, descriptor}} <- lambdas,
          {:ok, target} <- [Hierarchy.resolve(known.hierarchy, code)],
          into: MapSet.new(),
          do: {key(target), name <> descriptor}

    ctx = Map.merge(known, %{nodes: List.to_tuple(nodes), signatures: signatures})
    nodes = Enum.map(nodes, &called(&1, ctx))
    static = for write <- flow["static_writes"] || [], do: Map.put(write, "kind", "write")
    ctx = %{ctx | nodes: List.to_tuple(nodes ++ static)}

    nodes =
      for {node, i} <- Enum.with_index(nodes),
          do: if(node["lambda"] == true, do: placed(node, i, ctx), else: node)

    ranks =
      for {%{"kind" => "call", "method" => key} = n, i} <- Enum.with_index(nodes), reduce: %{} do
        acc ->
          rank = rank(n, i, flow, ctx)
          Map.update(acc, key, rank, &max(&1, rank))
      end

    [never, kept] = for r <- [0, 1], do: for({key, ^r} <- ranks, into: MapSet.new(), do: key)
    {%{flow | "nodes" => nodes}, kept, never}
  end

  def flow(flow, _lambdas, _known), do: {flow, MapSet.new(), MapSet.new()}

  # Of several nodes that name a method, the one that runs it most counts.
  defp rank(%{"kept" => true}, i, flow, ctx) do
    if flow["truncated"] or not never?(%{"node" => i}, ctx, @max_depth), do: 1, else: 0
  end

  defp rank(_node, _i, _flow, _ctx), do: 2

  # A call on a lambda of the method names its code.
  defp called(%{"kind" => "call", "method" => key, "on" => on} = node, ctx)
       when is_binary(key) and not is_map_key(node, "lambda") do
    [_class, signature] = String.split(key, "#", parts: 2)
    values = one_of(on)

    lambdas =
      for %{"node" => i} <- values,
          %{"lambda" => true, "method" => code} = lambda <- [node(ctx, i)],
          MapSet.member?(ctx.signatures, {code, signature}),
          do: lambda

    case lambdas do
      [] -> node
      [lambda] when length(values) == 1 -> call_of(node, lambda)
      _ -> Map.put(node, "handed", lambdas |> Enum.map(& &1["method"]) |> Enum.uniq())
    end
  end

  defp called(node, _ctx), do: node

  # The code gets what the lambda captured before the arguments.
  defp call_of(node, lambda) do
    # An object that it is called on is no argument.
    [_class, _name, descriptor] = parts(lambda["method"])
    count = descriptor |> parameters() |> length()
    from = Enum.take(List.wrap(lambda["from"]) ++ List.wrap(node["from"]), -count)

    node
    |> Map.drop(["standard_library", "from"])
    |> Map.merge(Map.take(lambda, ["method", "dispatch"]))
    |> Map.merge(if(from == [], do: %{}, else: %{"from" => from}))
  end

  defp placed(node, i, ctx) do
    if shown_run?(i, ctx, @max_depth) do
      case ends(i, ctx) do
        nil -> node
        at -> Map.put(node, "runs", at)
      end
    else
      Map.put(node, "kept", true)
    end
  end

  # ---- Whether a value runs ----

  # Whether the nodes of `ctx` run the code that a value holds.
  defp runs?(_value, _ctx, 0), do: true

  defp runs?(value, ctx, depth),
    do: Enum.any?(uses(value, ctx), fn {node, i} -> run?(node, i, value, ctx, depth - 1) end)

  # Whether the result of node `i` runs, as far as the nodes show where it
  # goes.
  defp shown_run?(i, ctx, depth) do
    value = %{"node" => i}
    uses(value, ctx) == [] or runs?(value, ctx, depth)
  end

  # The nodes that get a value.
  defp uses(value, ctx) do
    for {node, i} <- ctx.nodes |> Tuple.to_list() |> Enum.with_index(),
        holds?([node["on"], node["value"], node["from"]], value),
        do: {node, i}
  end

  defp run?(%{"kind" => "return"}, _i, _value, _ctx, _depth), do: true

  defp run?(%{"kind" => "write", "field" => field}, i, _value, ctx, _depth),
    do: read?(field, i, ctx)

  defp run?(%{"method" => key} = node, i, value, ctx, depth) when is_binary(key) do
    at = for {given, n} <- Enum.with_index(List.wrap(node["from"])), holds?(given, value), do: n

    (holds?(node["on"], value) and method_name(key) not in @of_objects) or
      (at != [] and (node["lambda"] == true or given?(node, i, at, ctx, depth)))
  end

  defp run?(_node, _i, _value, _ctx, _depth), do: false

  # Whether a call runs what it gets as the arguments `at`.
  defp given?(%{"method" => key} = node, i, at, ctx, depth) do
    [class, name, descriptor] = parts(key)

    with {:ok, target} <- Hierarchy.resolve(ctx.hierarchy, {class, name, descriptor}),
         nil <- Hierarchy.inherited(ctx.hierarchy, target) do
      case at |> Enum.map(&parameter(target, &1, ctx, depth)) |> Enum.max() do
        :ran -> true
        :kept -> goes_on?(node, i, ctx, depth)
        :ignored -> false
      end
    else
      _ ->
        outside?(node, i, ctx, depth)
    end
  end

  # Whether a call of code that is not in the source runs what it gets.
  defp outside?(%{"method" => key} = node, i, ctx, depth) do
    [class, name, descriptor] = parts(key)
    kept_in = if name in @adders, do: field(node["on"])

    cond do
      kept_in != nil -> read?(kept_in, i, ctx)
      stream?(class, descriptor) -> runs?(%{"node" => i}, ctx, depth)
      holder?(node, descriptor) -> shown_run?(i, ctx, depth)
      true -> true
    end
  end

  # What a method of the source does with its parameter `n`, in the order
  # of the atoms. One without code runs it if all that stand in for it do.
  # The control flow does not follow the elements of an array.
  defp parameter({_class, _name, descriptor} = ref, n, ctx, depth) do
    array? = descriptor |> parameters() |> Enum.at(n, "") |> String.ends_with?("[]")

    case not array? && ctx.methods[ref] do
      %{control_flow: %{"nodes" => nodes, "truncated" => false}} ->
        use_of(%{"parameter" => n}, %{ctx | nodes: List.to_tuple(nodes)}, depth)

      %{control_flow: nil} when depth > 0 ->
        (ctx.overriders[ref] || [])
        |> Enum.map(&parameter(&1, n, ctx, depth - 1))
        |> Enum.min(fn -> :ran end)

      _ ->
        :ran
    end
  end

  defp use_of(value, ctx, depth) do
    cond do
      ctx.nodes |> Tuple.to_list() |> Enum.any?(&unknown?/1) -> :ran
      runs?(value, ctx, depth) -> :ran
      uses(value, ctx) == [] -> :ignored
      true -> :kept
    end
  end

  # Whether a node gets a value that the control flow does not know.
  defp unknown?(%{"on" => nil}), do: true
  defp unknown?(node), do: nil in List.wrap(node["from"])

  # Whether the method goes on to use the object that call `i` stores a
  # lambda in: the one it is made on, the one it creates, or its result.
  defp goes_on?(%{"method" => key} = node, i, ctx, depth) do
    on = node["on"]

    (is_map(on) and not is_map_key(on, "this") and used?(on, i, ctx, &(&1["method"] == key))) or
      runs?(%{"node" => i}, ctx, depth)
  end

  # Whether a node other than `i` uses what a field keeps.
  defp read?(field, i, ctx) do
    adds? = &(is_binary(&1["method"]) and method_name(&1["method"]) in @adders)

    ctx.nodes
    |> Tuple.to_list()
    |> Enum.reject(&(&1["kind"] == "write"))
    |> Enum.flat_map(&[&1["on"], &1["value"] | List.wrap(&1["from"])])
    |> Enum.filter(&(field(&1) == field))
    |> Enum.uniq()
    |> Enum.any?(&used?(&1, i, ctx, adds?))
  end

  defp used?(value, i, ctx, but) do
    Enum.any?(uses(value, ctx), fn {node, j} ->
      j != i and node["kind"] != "write" and not but.(node) and
        not (is_binary(node["method"]) and method_name(node["method"]) in @of_objects)
    end)
  end

  # A call that gives a stream, which no call ends yet.
  defp stream?(class, descriptor) do
    String.starts_with?(class, "java.util.stream.") and
      String.contains?(descriptor, ")Ljava/util/stream/")
  end

  # A call that gives a collection or a comparator of what it gets.
  defp holder?(node, descriptor) do
    case String.split(descriptor, ")Ljava/util/") do
      [_, type] -> node["on"] == nil and String.trim_trailing(type, ";") in @holders
      _ -> false
    end
  end

  # ---- Whether a value goes nowhere ----

  # Whether nothing can run a value: each node that gets it does nothing
  # with it, now or later.
  defp never?(_value, _ctx, 0), do: false

  defp never?(value, ctx, depth) do
    not Enum.any?(Tuple.to_list(ctx.nodes), &unknown?/1) and
      Enum.all?(uses(value, ctx), fn {node, i} -> ignored?(node, i, value, ctx, depth - 1) end)
  end

  defp ignored?(%{"kind" => "write", "field" => name}, _i, _value, ctx, _depth),
    do: Unread.all?(ctx.fields.unread, ctx.nodes, name)

  defp ignored?(%{"method" => key} = node, i, value, ctx, depth) when is_binary(key) do
    at = for {given, n} <- Enum.with_index(List.wrap(node["from"])), holds?(given, value), do: n

    cond do
      holds?(node["value"], value) or node["lambda"] == true -> false
      holds?(node["on"], value) -> at == [] and method_name(key) in @of_objects
      true -> unused?(node, i, at, ctx, depth)
    end
  end

  defp ignored?(_node, _i, _value, _ctx, _depth), do: false

  # Whether a call does nothing with what it gets as the arguments `at`. A
  # dispatched one may run code that is not in the source.
  defp unused?(%{"dispatch" => true}, _i, _at, _ctx, _depth), do: false

  defp unused?(%{"method" => key} = node, i, at, ctx, depth) do
    [class, name, descriptor] = parts(key)
    kept_in = field(node["on"])

    with {:ok, target} <- Hierarchy.resolve(ctx.hierarchy, {class, name, descriptor}),
         nil <- Hierarchy.inherited(ctx.hierarchy, target) do
      Enum.all?(at, &(parameter(target, &1, ctx, depth) == :ignored))
    else
      _ ->
        cond do
          stream?(class, descriptor) ->
            never?(%{"node" => i}, ctx, depth)

          not String.starts_with?(class, "java.util.") or name not in @adders ->
            false

          kept_in == nil or uses(%{"node" => i}, ctx) != [] ->
            false

          true ->
            Unread.all?(ctx.fields.own, ctx.nodes, kept_in)
        end
    end
  end

  # ---- Streams ----

  # The call that ends the stream whose operator gets lambda `i`, if the
  # method makes other calls before it.
  defp ends(i, ctx) do
    with [first] <- for({n, j} <- calls(ctx), holds?(n["from"], %{"node" => i}), do: j),
         last when last != first <- last(first, ctx),
         true <- Enum.any?(calls(ctx), fn {n, j} -> j in first..last and other?(n) end) do
      last
    else
      _ -> nil
    end
  end

  defp last(j, ctx) do
    with [_, descriptor] <- String.split(node(ctx, j)["method"], ")"),
         "Ljava/util/stream/" <> _ <- descriptor,
         [next] <- for({n, k} <- calls(ctx), n["on"] == %{"node" => j}, k > j, do: k) do
      last(next, ctx)
    else
      _ -> j
    end
  end

  defp other?(node),
    do: node["lambda"] != true and not String.starts_with?(node["method"], "java.util.stream.")

  defp calls(ctx) do
    for {%{"kind" => "call", "method" => key} = n, j} when is_binary(key) <-
          ctx.nodes |> Tuple.to_list() |> Enum.with_index(),
        do: {n, j}
  end

  # ---- Values ----

  defp holds?(value, value), do: true
  defp holds?(values, value) when is_list(values), do: Enum.any?(values, &holds?(&1, value))
  defp holds?(%{"one_of" => values}, value), do: holds?(values, value)
  defp holds?(%{"computed" => values}, value), do: holds?(values, value)
  defp holds?(_other, _value), do: false

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  # The name of the field that a value is.
  defp field(%{"field" => name}), do: name
  defp field(%{"static" => field}), do: field |> String.split("#") |> List.last()
  defp field(_value), do: nil

  defp node(%{nodes: nodes}, i) when i < tuple_size(nodes), do: elem(nodes, i)
  defp node(_ctx, _i), do: nil

  defp parts(key), do: Regex.run(~r/^([^#]*)#([^(]*)(.*)$/s, key, capture: :all_but_first)
  defp method_name(key), do: key |> parts() |> Enum.at(1)

  defp parameters(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {parameters, _returns}} -> parameters
      :error -> []
    end
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"
end
