# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Kept do
  @moduledoc """
  The code of a source that its code keeps to call it later through a
  library type: lambdas, method references to methods of the source, and
  objects of its classes.

  `handlers.get(key).accept(event)` names `Consumer.accept`, not the
  lambda that `handlers.put(key, this::first)` puts there, nor the
  `accept` of the `new Audit()` that `handlers.put(key, new Audit())`
  does. The control flows of the methods tell what a field of an object, or
  a static one, gets:

    * a write of the field stores it, or
    * a call that adds to the collection in the field (`add`, `put`, …)
      gets it as an argument;
    * in both, it may be in a collection that the JDK makes of its
      arguments (`Map.of("a", new Audit())`), and a parameter of the
      method stands for each one that a caller passes for it
      (`new Adapter(handler::on)`, the constant of an enum).

  A call on a field, or on what calls on it give (`get(key)`,
  `iterator().next()`), reaches what is there and implements the method it
  names, and so does one on the result of a method that returns the field
  or an object that it creates (`called/3`). What comes to the field
  another way (through a second object) is not followed.

  The parameters that a method calls (`parameter_calls/3`) tell what a
  caller runs that passes an object there.
  """

  alias SdmapJavaArchive.Hierarchy

  @typedoc """
  What is kept: a lambda by the name and descriptor of the interface
  method it implements, with its code, or an object by its class, and
  whether it is the value itself or an element of it.
  """
  @type entry ::
          {:lambda, String.t(), Hierarchy.ref()} | {:object, String.t(), :itself | :element}

  @typedoc """
  The entries in each field, by class and field name; what the methods
  return, by key: objects and fields; and the methods of library types (name and descriptor)
  that a method calls on its parameters, by key and index.
  """
  @type t :: %{
          fields: %{{String.t(), String.t()} => [entry()]},
          returns: %{String.t() => [entry() | {:field, {String.t(), String.t()}}]},
          parameters: %{{String.t(), non_neg_integer()} => [String.t()]}
        }

  @typedoc "Where a call is made: what is kept, the class, and the nodes of the method."
  @type place :: %{
          :kept => t(),
          :self => Hierarchy.ref(),
          :nodes => tuple(),
          :hierarchy => Hierarchy.t(),
          optional(atom()) => term()
        }

  @adders ~w(add addAll addFirst addLast offer push put putAll putIfAbsent set)
  @max_depth 4

  @doc "What the methods of `classes` keep, return and call."
  @spec read([map()], Hierarchy.t()) :: t()
  def read(classes, hierarchy) do
    own = MapSet.new(classes, & &1.name)

    facts =
      for c <- classes,
          m <- c.methods,
          fact <- facts(c.name, m, hierarchy) ++ parameters(c.name, m, own),
          do: fact

    grouped = Enum.group_by(facts, &elem(&1, 0), &Tuple.delete_at(&1, 0))
    stores = by_key(grouped[:stores])

    passed =
      for {at, entry} <- grouped[:passed] || [],
          {field, how} <- stores[at] || [],
          do: {field, if(how == :element, do: element(entry), else: entry)}

    %{
      fields: by_key((grouped[:kept] || []) ++ passed),
      returns: by_key(grouped[:returns]),
      parameters: by_key(grouped[:calls])
    }
  end

  defp by_key(pairs) do
    (pairs || [])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The kept code that a call of the method `ref` on the value `on` reaches,
  made at `place`, or one on the elements of `on`.
  """
  @spec called(place(), map() | nil, Hierarchy.ref(), :itself | :element) :: [Hierarchy.ref()]
  def called(place, on, ref, how \\ :itself) do
    for entry <- entries(on, place, how, @max_depth),
        target <- target(entry, ref, place),
        uniq: true,
        do: target
  end

  @doc """
  The methods of library types, by name and descriptor, that the method
  `key` calls on its parameter `index`.
  """
  @spec parameter_calls(t(), String.t(), non_neg_integer()) :: [String.t()]
  def parameter_calls(kept, key, index), do: Map.get(kept.parameters, {key, index}, [])

  @doc "The method of an object of `class` that has the name and descriptor, if the source has its code."
  @spec method(Hierarchy.t(), String.t(), String.t()) :: [Hierarchy.ref()]
  def method(hierarchy, class, signature) do
    [name, rest] = String.split(signature, "(", parts: 2)

    with {:ok, target} <- Hierarchy.resolve(hierarchy, {class, name, "(" <> rest}),
         nil <- Hierarchy.inherited(hierarchy, target) do
      [target]
    else
      _ -> []
    end
  end

  defp target({:lambda, signature, target}, {_, name, descriptor}, _place),
    do: if(signature == name <> descriptor, do: [target], else: [])

  defp target({:object, class, _how}, {_, name, descriptor}, place),
    do: method(place.hierarchy, class, name <> descriptor)

  # What a value may be, or hold: a field, what a method of the source
  # returns, or, of its elements, what other calls on such a value give.
  defp entries(%{"field" => field, "of" => %{"this" => true}}, place, how, _depth),
    do: held(place.kept, {elem(place.self, 0), field}, how)

  defp entries(%{"static" => field}, place, how, _depth),
    do: held(place.kept, static(field), how)

  # A field of another object: its read names the class.
  defp entries(%{"field" => field}, place, how, _depth) do
    for %{"kind" => "read", "field" => ^field, "class" => class} <- Tuple.to_list(place.nodes),
        entry <- held(place.kept, {class, field}, how),
        uniq: true,
        do: entry
  end

  defp entries(%{"node" => i}, %{nodes: nodes} = place, how, depth)
       when depth > 0 and i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"kind" => "call", "method" => key} = call when not is_map_key(call, "lambda") ->
        case place.kept.returns[key] do
          nil -> entries(call["on"], place, :element, depth - 1)
          returned -> Enum.flat_map(returned, &returned(&1, place.kept, how))
        end

      _ ->
        []
    end
  end

  defp entries(_value, _place, _how, _depth), do: []

  defp returned({:field, field}, kept, how), do: held(kept, field, how)
  defp returned(entry, _kept, how), do: if(how?(entry, how), do: [entry], else: [])

  defp held(kept, field, how),
    do: kept.fields |> Map.get(field, []) |> Enum.filter(&how?(&1, how))

  # A call on a collection reaches none of its elements.
  defp how?({:object, _class, how}, asked), do: how == asked
  defp how?(_lambda, _asked), do: true

  # What the nodes of a method tell: what a field keeps, a parameter that
  # the method stores in a field, what it passes to a method, what it
  # returns, and what it calls on a parameter.
  defp facts(class, %{control_flow: %{"nodes" => nodes} = flow} = method, hierarchy) do
    lambdas =
      for {{c, n, d} = code, {_, name, descriptor}} <- method.lambdas,
          {:ok, target} <- [Hierarchy.resolve(hierarchy, code)],
          do: {"#{c}##{n}#{d}", {:lambda, name <> descriptor, target}}

    own = "#{class}##{method.name}#{method.descriptor}"
    ctx = %{nodes: List.to_tuple(nodes), class: class, own: own, lambdas: lambdas}
    static = for w <- flow["static_writes"] || [], do: Map.put(w, "kind", "write")
    Enum.flat_map(nodes ++ static, &fact(&1, ctx))
  end

  defp facts(_class, _method, _hierarchy), do: []

  defp fact(%{"kind" => "write", "class" => class, "field" => field, "value" => value}, ctx),
    do: stored(value, {class, field}, ctx)

  # A lambda that a method returns runs, for the map, where it is made.
  defp fact(%{"kind" => "return", "value" => value}, ctx) do
    for(field when field != nil <- [field(value, ctx)], do: {:returns, ctx.own, {:field, field}}) ++
      for {:object, _, _} = entry <- made(value, ctx, @max_depth), do: {:returns, ctx.own, entry}
  end

  defp fact(%{"method" => key, "from" => from} = node, ctx)
       when is_binary(key) and is_list(from) and not is_map_key(node, "lambda") do
    with {_, _} = field <- field(node["on"], ctx),
         [_class, name | _] when name in @adders <- String.split(key, ["#", "("]) do
      for fact <- Enum.flat_map(from, &stored(&1, field, ctx)), do: added(fact)
    else
      _ ->
        for {value, n} <- Enum.with_index(from),
            entry <- made(value, ctx, @max_depth),
            do: {:passed, {key, n}, entry}
    end
  end

  defp fact(_node, _ctx), do: []

  # The field that a value is: one of `this`, or a static one.
  defp field(%{"field" => field, "of" => %{"this" => true}}, ctx), do: {ctx.class, field}
  defp field(%{"static" => field}, _ctx), do: static(field)
  defp field(_value, _ctx), do: nil

  defp static(field), do: field |> String.split("#", parts: 2) |> List.to_tuple()

  # What a method calls on its parameters. A call through a type of the
  # source is a call of its method already.
  defp parameters(class, %{control_flow: %{"nodes" => nodes}} = method, own) do
    for %{"kind" => "call", "method" => key, "on" => %{"parameter" => n}} <- nodes,
        [type, signature] = String.split(key, "#", parts: 2),
        type not in own,
        do: {:calls, {"#{class}##{method.name}#{method.descriptor}", n}, signature}
  end

  defp parameters(_class, _method, _own), do: []

  defp added({:kept, field, entry}), do: {:kept, field, element(entry)}
  defp added({:stores, at, {field, _how}}), do: {:stores, at, {field, :element}}

  defp stored(%{"parameter" => n}, field, ctx), do: [{:stores, {ctx.own, n}, {field, :itself}}]

  defp stored(value, field, ctx),
    do: for(entry <- made(value, ctx, @max_depth), do: {:kept, field, entry})

  # The lambdas and objects that a value is, or holds as a collection that
  # the JDK makes of its arguments.
  defp made(%{"one_of" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))
  defp made(%{"computed" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))

  defp made(%{"node" => i}, ctx, depth) when depth > 0 and i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"lambda" => true, "method" => key} ->
        for {^key, lambda} <- ctx.lambdas, do: lambda

      %{"method" => "java.util." <> _, "from" => from} = node when not is_map_key(node, "on") ->
        from |> Enum.flat_map(&made(&1, ctx, depth - 1)) |> Enum.map(&element/1)

      %{"kind" => "create", "class" => class} ->
        [{:object, class, :itself}]

      _ ->
        []
    end
  end

  defp made(_value, _ctx, _depth), do: []

  defp element({:object, class, _how}), do: {:object, class, :element}
  defp element(lambda), do: lambda
end
