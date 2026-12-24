# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Kept do
  @moduledoc """
  The lambdas and method references to methods of a source that its code
  keeps in the fields of its classes.

  `handlers.get(key).accept(event)` names `Consumer.accept`, not the
  lambda that `handlers.put(key, this::first)` puts there. The control
  flows of the methods tell what a field of an object gets:

    * a write of the field stores a lambda, or
    * a call that adds to the collection in the field (`add`, `put`, …)
      gets a lambda as an argument;
    * in both, a parameter of the method stands for each lambda that a
      caller passes for it (`new Adapter(handler::on)`).

  A call on the field of `this`, or on what calls on it give (`get(key)`,
  `iterator().next()`), reaches the lambdas there that implement the
  method it names (see `called/5`). A lambda that comes to the field
  another way (through a second object, a static field, a method that
  returns it) is not followed.
  """

  alias SdmapJavaArchive.Hierarchy

  @typedoc """
  The lambdas kept in each field, by class and field name: the name and
  descriptor of the interface method each implements, and its code.
  """
  @type t :: %{{String.t(), String.t()} => [{String.t(), Hierarchy.ref()}]}

  @adders ~w(add addFirst addLast offer push put putIfAbsent set)

  @doc """
  The lambdas that the methods of `classes` keep in fields.
  """
  @spec lambdas([map()], Hierarchy.t()) :: t()
  def lambdas(classes, hierarchy) do
    facts = for c <- classes, m <- c.methods, fact <- facts(c.name, m, hierarchy), do: fact
    stores = for({:stores, at, field} <- facts, do: {at, field}) |> Enum.group_by(&elem(&1, 0))

    passed =
      for {:passed, at, lambda} <- facts, {_, field} <- stores[at] || [], do: {field, lambda}

    (for({:kept, field, lambda} <- facts, do: {field, lambda}) ++ passed)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, lambdas} -> {field, lambdas |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc """
  The code of the kept lambdas that a call of the method `key` on the
  value `on` reaches, made in a method of `class` with the nodes `nodes`.
  """
  @spec called(t(), String.t(), map() | nil, String.t(), tuple()) :: [Hierarchy.ref()]
  def called(kept, class, on, key, nodes) do
    for field <- field(on, nodes, 4),
        {signature, target} <- Map.get(kept, {class, field}, []),
        String.ends_with?(key, "#" <> signature),
        do: target
  end

  # The field of `this` that a value comes from: the field itself, or what
  # calls on it give.
  defp field(%{"field" => field, "of" => %{"this" => true}}, _nodes, _depth), do: [field]

  defp field(%{"node" => i}, nodes, depth) when depth > 0 and i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"kind" => "call", "on" => on} -> field(on, nodes, depth - 1)
      _ -> []
    end
  end

  defp field(_value, _nodes, _depth), do: []

  # What the nodes of a method tell: a field that keeps a lambda, a
  # parameter that the method stores in a field, a lambda passed to a
  # method.
  defp facts(class, %{control_flow: %{"nodes" => nodes}} = method, hierarchy) do
    lambdas =
      for {{c, n, d} = code, {_, name, descriptor}} <- method.lambdas,
          {:ok, target} <- [Hierarchy.resolve(hierarchy, code)],
          do: {"#{c}##{n}#{d}", {name <> descriptor, target}}

    own = "#{class}##{method.name}#{method.descriptor}"
    ctx = %{nodes: List.to_tuple(nodes), class: class, own: own, lambdas: lambdas}
    Enum.flat_map(nodes, &fact(&1, ctx))
  end

  defp facts(_class, _method, _hierarchy), do: []

  defp fact(%{"kind" => "write", "class" => class, "field" => field, "value" => value}, ctx),
    do: stored(value, {class, field}, ctx)

  defp fact(%{"method" => key, "from" => from} = node, ctx)
       when is_binary(key) and is_list(from) and not is_map_key(node, "lambda") do
    with %{"field" => field, "of" => %{"this" => true}} <- node["on"],
         [_class, name | _] when name in @adders <- String.split(key, ["#", "("]) do
      Enum.flat_map(from, &stored(&1, {ctx.class, field}, ctx))
    else
      _ ->
        for {value, n} <- Enum.with_index(from),
            l <- lambda(value, ctx),
            do: {:passed, {key, n}, l}
    end
  end

  defp fact(_node, _ctx), do: []

  defp stored(%{"parameter" => n}, field, ctx), do: [{:stores, {ctx.own, n}, field}]
  defp stored(value, field, ctx), do: for(l <- lambda(value, ctx), do: {:kept, field, l})

  # The lambda that a value is: the interface method it implements and its
  # code.
  defp lambda(%{"node" => i}, ctx) when i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"lambda" => true, "method" => key} -> for {^key, lambda} <- ctx.lambdas, do: lambda
      _ -> []
    end
  end

  defp lambda(_value, _ctx), do: []
end
