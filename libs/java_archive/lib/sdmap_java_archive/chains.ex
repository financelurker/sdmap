# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Chains do
  @moduledoc """
  Where a method passes elements through a chain of operators
  (`orders.stream().filter(Order::isOpen).toList()`): the steps `chain` of
  the attribute `steps` of the specification.

  Which calls start a chain and what each operator does is the knowledge
  of a technology, such as Java's streams; a module with this behaviour
  holds it. This module finds the chains and works out their types:

    * An operator belongs to the chain it is called on, by the data flow
      (`on` of its node, see the specification), if the flow leads
      straight from one to the other and only the operator's arguments
      are computed between them. Anything else ends the chain.
    * The arguments of an operator are the nodes whose results go into it,
      with the reads of fields and the null checks between them.
    * The type of the elements comes from the descriptors of the lambdas
      and method references, and from the generic type that these return.
      What they do not say is left out.

  Everything is a pure function of the control flow and the attributes of
  the methods it calls.
  """

  @typedoc "How many elements a chain has, as the specification names it."
  @type elements :: String.t()

  @typedoc """
  The type after an operator:

    * `:keeps`: the elements keep their type;
    * `{:keeps, elements}`: so they do, but there are that many;
    * `:maps`: what the function given to it returns;
    * `:inner`: the elements of what that function returns;
    * `{:wraps, prefix, suffix}`: elements of a type made of theirs;
    * `{:gives, type}`: the chain ends with a result of that type, a
      function of the element type and of what the given function returns,
      or `nil` if it is not known;
    * `:ends`: the chain ends without a result;
    * `:unknown`: none of these.
  """
  @type typing ::
          :keeps
          | {:keeps, elements()}
          | :maps
          | :inner
          | {:wraps, String.t(), String.t()}
          | {:gives, String.t() | (String.t(), String.t() -> String.t()) | nil}
          | :ends
          | :unknown

  @typedoc """
  What an operator is given: how many `parameters` it has, the class and
  name of the `calls` among its arguments and, if exactly one constant is
  given to it, the `number` from `0` or the simple name of the `class`
  that it is.
  """
  @type given :: %{
          parameters: non_neg_integer(),
          calls: [{class :: String.t(), name :: String.t()}],
          number: non_neg_integer() | nil,
          class: String.t() | nil
        }

  @doc "Whether a call of a method starts a chain, is an operator, or neither."
  @callback role(class :: String.t(), name :: String.t(), descriptor :: String.t()) ::
              :start | :operator | nil

  @doc """
  How many elements an object of a class passes on, and whether it does so
  later; `nil` for a class that is no chain.
  """
  @callback elements(class :: String.t()) :: {elements(), later :: boolean()} | nil

  @doc """
  What an operator does: its fields `does`, `limit`, `error` and `fails`
  of the specification, and the type after it. One that does something else with each of its
  arguments, such as `Optional.ifPresentOrElse`, gives that for each of them, in their order.
  """
  @callback operator(class :: String.t(), name :: String.t(), given()) ::
              {map(), typing()} | [{map(), typing()}]

  @doc """
  The steps `chain` of a control flow, of layer `layer`, sorted by their
  nodes. `steps` are the steps of Java itself (`SdmapJavaArchive.Steps`):
  their `mechanics` may stand among an operator's arguments, the nodes
  that walk a loop may not; `lookup` gives the
  attributes of the method with a key, or `nil`.
  """
  @spec of(map(), [map()], String.t(), module(), (String.t() -> map() | nil)) :: [map()]
  def of(%{"nodes" => nodes, "edges" => edges}, steps, layer, technology, lookup) do
    roles =
      for {n, i} <- Enum.with_index(nodes), role = role(n, technology), into: %{}, do: {i, role}

    operators = for {i, :operator} <- roles, do: i

    if operators == [] do
      []
    else
      ctx = %{
        raw: List.to_tuple(nodes),
        roles: roles,
        succ: Enum.group_by(edges, & &1["from"], & &1["to"]),
        pred: Enum.group_by(edges, & &1["to"], & &1["from"]),
        mechanics: nodes_of(steps, "mechanics"),
        walking: nodes_of(steps, "iteration"),
        users: users(nodes),
        technology: technology,
        lookup: lookup
      }

      operators
      |> Enum.sort()
      |> Enum.reduce(%{}, &link(&1, &2, ctx))
      |> Map.values()
      |> Enum.map(&step(&1, layer, ctx))
      |> Enum.sort_by(& &1["nodes"])
    end
  end

  defp nodes_of(steps, kind),
    do: for(%{"kind" => ^kind} = s <- steps, i <- s["nodes"], into: MapSet.new(), do: i)

  defp role(%{"kind" => "call", "lambda" => true}, _technology), do: nil

  defp role(%{"kind" => "call", "method" => key}, technology) when is_binary(key) do
    {class, name, descriptor} = parts(key)
    technology.role(class, name, descriptor)
  end

  defp role(_node, _technology), do: nil

  # ---- Links ----

  # The chains by their last node, each its start (or nil) and its
  # operators with their arguments, the last one first.
  defp link(i, chains, ctx) do
    feeds = feeds(i, ctx)
    on = receiver(elem(ctx.raw, i))

    case on && between(i, on, feeds, ctx) do
      nil ->
        Map.put(chains, i, {nil, [{i, leading(i, feeds, ctx)}]})

      arguments ->
        new = {if(start?(on, ctx), do: on), []}
        {{start, operators}, chains} = Map.pop(chains, on, new)
        Map.put(chains, i, {start, [{i, arguments} | operators]})
    end
  end

  # Whether node `j` only starts a chain. One that is given a function to
  # make the elements with does more: it stays a call before the chain.
  defp start?(j, ctx) do
    ctx.roles[j] == :start and
      not Enum.any?(refs(elem(ctx.raw, j)["from"] || []), &(elem(ctx.raw, &1)["lambda"] == true))
  end

  defp receiver(%{"on" => %{"node" => j}}), do: j
  defp receiver(_node), do: nil

  # The nodes on the straight way from `on` to `i`, if only arguments of
  # `i` lie on it.
  defp between(i, on, feeds, ctx) do
    case back(i, on, feeds, ctx) do
      {nodes, ^on} -> nodes
      _ -> nil
    end
  end

  # The arguments of an operator that starts a chain. A read before them
  # belongs to them only if a null check follows it: any other one may be
  # that of the object the operator is called on.
  defp leading(i, feeds, ctx) do
    on = receiver(elem(ctx.raw, i))
    {nodes, _stop} = back(i, on, feeds, ctx)
    trim(nodes, ctx)
  end

  defp trim([read, next | _] = nodes, ctx) do
    if read?(read, ctx) and not MapSet.member?(ctx.mechanics, next),
      do: trim(tl(nodes), ctx),
      else: nodes
  end

  defp trim([read], ctx), do: if(read?(read, ctx), do: [], else: [read])
  defp trim([], _ctx), do: []

  # The arguments before `i` on a straight way, and the node before them.
  defp back(i, on, feeds, ctx, acc \\ []) do
    with [j] <- Enum.uniq(Map.get(ctx.pred, i, [])),
         [^i] <- Enum.uniq(Map.get(ctx.succ, j, [])),
         false <- j in acc do
      argument? =
        j != on and not MapSet.member?(ctx.walking, j) and
          (MapSet.member?(feeds, j) or read?(j, ctx) or MapSet.member?(ctx.mechanics, j))

      if argument?, do: back(j, on, feeds, ctx, [j | acc]), else: {acc, j}
    else
      _ -> {acc, nil}
    end
  end

  defp read?(i, ctx), do: elem(ctx.raw, i)["kind"] == "read"

  # The nodes whose results go only into the arguments of node `i`, also by
  # way of others. A node comes after those it uses. What a lambda captures
  # is no argument: the code holds it in a variable.
  defp feeds(i, ctx) do
    elem(ctx.raw, i)
    |> Map.get("from", [])
    |> refs()
    |> feeds(ctx, %{})
    |> Map.keys()
    |> Enum.sort(:desc)
    |> Enum.reduce(MapSet.new([i]), fn j, kept ->
      if Enum.all?(ctx.users[j], &MapSet.member?(kept, &1)), do: MapSet.put(kept, j), else: kept
    end)
  end

  # The nodes that use the result of each node.
  defp users(nodes) do
    for {n, i} <- Enum.with_index(nodes), j <- used(n), reduce: %{} do
      acc -> Map.update(acc, j, [i], &[i | &1])
    end
  end

  defp used(%{"kind" => "write"}), do: []
  defp used(n), do: refs([n["on"], n["value"] | n["from"] || []])

  defp feeds([], _ctx, seen), do: seen

  defp feeds([j | rest], ctx, seen) do
    if is_map_key(seen, j) do
      feeds(rest, ctx, seen)
    else
      n = elem(ctx.raw, j)
      inner = if n["lambda"], do: refs(n["on"]), else: used(n)
      feeds(inner ++ rest, ctx, Map.put(seen, j, true))
    end
  end

  # The nodes that values are made of. The control flow limits how deep
  # they go.
  defp refs(values) when is_list(values), do: Enum.flat_map(values, &refs/1)
  defp refs(%{"node" => j}), do: [j]
  defp refs(%{"of" => value}), do: refs(value)
  defp refs(%{"computed" => values}), do: refs(values)
  defp refs(%{"one_of" => values}), do: refs(values)
  defp refs(_value), do: []

  # ---- Steps ----

  defp step({start, reversed}, layer, ctx) do
    operators = reversed |> Enum.reverse() |> Enum.flat_map(&operators(&1, ctx))
    first = hd(operators)
    {elements, later?} = ctx.technology.elements(first.class)
    type = start_type(operators)
    nodes = Enum.flat_map(operators, &[&1.node | &1.arguments])

    {fields, _type} = Enum.map_reduce(operators, type, &fields(&1, &2, ctx))

    %{
      "layer" => layer,
      "kind" => "chain",
      "nodes" => Enum.sort(if start, do: [start | nodes], else: nodes) |> Enum.dedup(),
      "elements" => elements,
      "operators" => fields
    }
    |> put("later", later?)
    |> put("type", type)
  end

  # What a call does: one thing, or something else with each of its arguments.
  defp operators({i, arguments}, ctx) do
    {class, name, descriptor} = parts(elem(ctx.raw, i)["method"])
    nodes = Enum.map(arguments, &elem(ctx.raw, &1))

    calls =
      for %{"kind" => "call", "method" => key} = n when is_binary(key) <- nodes,
          n["lambda"] != true,
          do: key |> parts() |> Tuple.delete_at(2)

    {parameters, returns} = types(descriptor)
    given = Map.merge(constant(elem(ctx.raw, i)), %{parameters: length(parameters), calls: calls})
    operator = &operator(i, class, returns, &1, &2, ctx)

    case ctx.technology.operator(class, name, given) do
      [_ | _] = each -> Enum.zip_with(each, apart(i, arguments, ctx), operator)
      one -> [operator.(one, arguments)]
    end
  end

  # The nodes for each argument of node `i`: they are made one after the other.
  defp apart(i, arguments, ctx) do
    {each, rest} =
      Enum.map_reduce(elem(ctx.raw, i)["from"], arguments, fn value, nodes ->
        last = Enum.max(refs(value), fn -> -1 end)
        Enum.split_while(nodes, &(&1 <= last))
      end)

    List.update_at(each, -1, &(&1 ++ rest))
  end

  defp operator(i, class, returns, {does, typing}, arguments, ctx) do
    nodes = Enum.map(arguments, &elem(ctx.raw, &1))

    %{
      node: i,
      class: class,
      arguments: arguments,
      does: does,
      typing: typing,
      gives: ctx.technology.elements(returns),
      function: Enum.find_value(nodes, %{in: nil, out: nil, returns: nil}, &function(&1, ctx)),
      direct?: Enum.any?(arguments, &direct?(&1, i, ctx))
    }
  end

  # Whether node `i` is given `j` itself, a lambda or method reference that
  # gets one element.
  defp direct?(j, i, ctx) do
    function = function(elem(ctx.raw, j), ctx)
    function != nil and function.count == 1 and %{"node" => j} in elem(ctx.raw, i)["from"]
  end

  # The only constant among what a call is given.
  defp constant(node) do
    case node |> Map.get("arguments", []) |> Enum.reject(&is_nil/1) do
      [text] -> constant(Integer.parse(text), String.split(text, ".class"))
      _ -> %{number: nil, class: nil}
    end
  end

  defp constant({n, ""}, _class) when n >= 0, do: %{number: n, class: nil}
  defp constant(_number, [class, ""]), do: %{number: nil, class: class}
  defp constant(_number, _class), do: %{number: nil, class: nil}

  # The operator as the specification has it, and the type after it.
  defp fields(op, type, ctx) do
    {elements, type} = after_operator(op, type)

    fields =
      %{"node" => op.node}
      |> Map.merge(op.does)
      |> put("nodes", op.arguments != [] && op.arguments)
      |> put("elements", elements)
      |> put("type", type)
      |> put("receives", receives(op, ctx))

    {fields, if(elements, do: type)}
  end

  defp put(map, _key, value) when value in [nil, false], do: map
  defp put(map, key, value), do: Map.put(map, key, value)

  defp after_operator(op, type) do
    many = if op.gives, do: elem(op.gives, 0)
    after_typing(op.typing, type, many, element(op.function.out), op.function.returns)
  end

  defp after_typing(:keeps, type, many, _out, _returns), do: {many, type}
  defp after_typing({:keeps, elements}, type, _many, _out, _returns), do: {elements, type}
  defp after_typing(:maps, _type, many, out, _returns), do: {many, out}

  defp after_typing(:inner, _type, many, _out, returns),
    do: {many, element(argument(returns))}

  defp after_typing({:wraps, before, behind}, type, many, _out, _returns),
    do: {many, type && before <> type <> behind}

  defp after_typing({:gives, fun}, type, _many, out, _returns) when is_function(fun),
    do: {nil, fun.(type || "…", out || "…")}

  defp after_typing({:gives, result}, _type, _many, _out, _returns), do: {nil, result}
  defp after_typing(:ends, _type, _many, _out, _returns), do: {"none", nil}
  defp after_typing(:unknown, _type, many, _out, _returns), do: {many, nil}

  # How many elements an operator gets from what its function returns.
  defp receives(%{typing: :inner, function: %{returns: returns}}, ctx) when is_binary(returns) do
    with type when type != nil <- element(argument(returns)),
         {elements, true} <- returns |> String.split("<") |> hd() |> ctx.technology.elements(),
         do: if(elements == "many", do: "many", else: "one"),
         else: (_ -> nil)
  end

  defp receives(_op, _ctx), do: nil

  # The type of the elements that go into the first operator: that of the
  # first function that gets them unchanged. One that ends the chain may be
  # given functions for something else.
  defp start_type(operators) do
    Enum.reduce_while(operators, nil, fn op, _type ->
      cond do
        op.function.in != nil and (op.direct? or takes_elements?(op.typing)) ->
          {:halt, element(op.function.in)}

        keeps?(op.typing) ->
          {:cont, nil}

        true ->
          {:halt, nil}
      end
    end)
  end

  defp takes_elements?(typing),
    do: keeps?(typing) or typing in [:maps, :inner] or match?({:gives, _}, typing)

  defp keeps?(typing), do: typing == :keeps or match?({:keeps, _}, typing)

  # What a lambda or method reference gets, gives and, with its type
  # arguments, returns. The values that a lambda captures come first among
  # its parameters, after the object that runs it, if any; a method reference without an object to run on gets it.
  defp function(%{"kind" => "call", "lambda" => true, "method" => key} = n, ctx)
       when is_binary(key) do
    {class, name, descriptor} = parts(key)
    {parameters, returns} = types(descriptor)

    if String.starts_with?(name, "lambda$") do
      static? = "static" in ((ctx.lookup.(key) || %{})["access"] || [])
      captured = length(n["from"] || []) - if(static?, do: 0, else: 1)
      own = Enum.drop(parameters, max(captured, 0))
      %{in: List.last(own), count: length(own), out: returns, returns: returned(key, ctx)}
    else
      %{
        in: List.last(parameters, if(n["on"], do: nil, else: class)),
        count: max(length(parameters), 1),
        out: returns,
        returns: (ctx.lookup.(key) || %{})["generic_returns"]
      }
    end
  end

  defp function(_node, _ctx), do: nil

  # What a lambda's body returns: what the last call in it does.
  defp returned(key, ctx) do
    nodes = get_in(ctx.lookup.(key) || %{}, ["control_flow", "nodes"]) || []

    nodes
    |> Enum.filter(&(&1["kind"] == "call" and &1["lambda"] != true and is_binary(&1["method"])))
    |> List.last()
    |> case do
      nil -> nil
      call -> (ctx.lookup.(call["method"]) || %{})["generic_returns"]
    end
  end

  # ---- Types ----

  # Erased types say nothing about the elements.
  defp element(type) when type in [nil, "java.lang.Object", "boolean", "void"], do: nil
  defp element(type), do: type

  # "reactor.core.publisher.Mono<a.b.Price>" -> "a.b.Price".
  defp argument(type) when is_binary(type) do
    case Regex.run(~r/^[^<]*<([^<>,?]+)>$/, type) do
      [_, argument] -> argument
      _ -> nil
    end
  end

  defp argument(_type), do: nil

  defp parts(key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, descriptor] <- String.split(rest, "(", parts: 2),
         do: {class, name, "(" <> descriptor},
         else: (_ -> {key, "", ""})
  end

  defp types(descriptor) do
    case SdmapJavaArchive.Descriptor.method(descriptor) do
      {:ok, types} -> types
      :error -> {[], ""}
    end
  end
end
