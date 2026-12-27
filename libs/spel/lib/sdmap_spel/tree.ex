# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Tree do
  @moduledoc ~S"""
  Walks a parsed expression and finds what it refers to.
  """

  alias SdmapSpel.Node

  @doc ~S"""
  Folds `fun` over the nodes of a tree in preorder (a node before its
  children, children in source order), starting with `acc`.

      iex> {:ok, node} = SdmapSpel.parse("a + b.c")
      iex> SdmapSpel.Tree.walk(node, [], &[&1.kind | &2]) |> Enum.reverse()
      [:op, :property, :compound, :property, :property]
  """
  @spec walk(Node.t(), acc, (Node.t(), acc -> acc)) :: acc when acc: term()
  def walk(%Node{} = node, acc, fun) do
    acc = fun.(node, acc)

    Enum.reduce(node.children, acc, fn child, acc ->
      if child, do: walk(child, acc, fun), else: acc
    end)
  end

  @doc ~S"""
  The names of a chain of plain property reads, such as `owner.lastName`
  or `owner?.lastName`, or nil for any other expression.

      iex> {:ok, node} = SdmapSpel.parse("owner.address.city")
      iex> SdmapSpel.Tree.property_path(node)
      ["owner", "address", "city"]

      iex> {:ok, node} = SdmapSpel.parse("owner.pets[0]")
      iex> SdmapSpel.Tree.property_path(node)
      nil
  """
  @spec property_path(Node.t()) :: [String.t()] | nil
  def property_path(%Node{kind: :property, value: name}), do: [name]

  def property_path(%Node{kind: :compound, children: steps}) do
    if Enum.all?(steps, &match?(%Node{kind: :property}, &1)),
      do: Enum.map(steps, & &1.value)
  end

  def property_path(_node), do: nil

  @doc ~S"""
  What an expression refers to, sorted, without repeats:

    * `{:property, name}`: a property or method read from the root object
      (the first step of a chain, or a name on its own), such as `owner`
      in `owner.lastName` or `#{isNew()}`; names inside selections and
      projections read from the items and are left out;
    * `{:variable, name}`: a variable or function, such as `this`;
    * `{:bean, name}`: a bean, such as `orderService` (also a factory bean);
    * `{:type, name}`: a class of `T(…)`, `new` or an array;
    * `{:placeholder, key}`: a property placeholder.

      iex> {:ok, node} = SdmapSpel.parse("@orders.find(#id).?[total > T(java.math.BigDecimal).ZERO]")
      iex> SdmapSpel.Tree.references(node)
      [{:bean, "orders"}, {:type, "java.math.BigDecimal"}, {:variable, "id"}]
  """
  @spec references(Node.t()) :: [{atom(), String.t()}]
  def references(%Node{} = node) do
    node |> refs(:root) |> Enum.uniq() |> Enum.sort()
  end

  @typedoc """
  A step on the way to a called method: where a chain starts (a bean, a
  class of `T(…)`, a new object, a variable), or what it reads or calls
  on the value before. `:other` is any other value, such as an element of
  a list.
  """
  @type step ::
          {:bean | :type | :new | :variable | :property, String.t()}
          | {:method, String.t(), arity()}
          | :other

  @doc ~S"""
  The methods that an expression calls, in source order: each with the
  steps before it (`on`; none for a method of the root object), its name
  and the number of its arguments.

      iex> {:ok, node} = SdmapSpel.parse("@guard.mayRead(#order.owner()) and isAdmin()")
      iex> SdmapSpel.Tree.calls(node)
      [
        {[bean: "guard"], "mayRead", 1},
        {[variable: "order"], "owner", 0},
        {[], "isAdmin", 0}
      ]
  """
  @spec calls(Node.t()) :: [{on :: [step()], name :: String.t(), arity()}]
  def calls(%Node{} = node), do: calls(node, [])

  # `item` is what a name on its own is read from: nothing for the root
  # object, an element inside a selection or projection.
  defp calls(%Node{kind: :compound, children: [first | steps]}, item) do
    {calls, _on} =
      Enum.flat_map_reduce(steps, start(first, item), fn node, on ->
        {called(node, on, item), [step(node) | on]}
      end)

    calls(first, item) ++ calls
  end

  defp calls(%Node{kind: :method} = node, item), do: called(node, item, item)

  defp calls(%Node{kind: kind, children: children}, _item)
       when kind in [:selection, :projection],
       do: Enum.flat_map(children, &calls(&1, [:other]))

  defp calls(%Node{children: children}, item),
    do: children |> Enum.reject(&is_nil/1) |> Enum.flat_map(&calls(&1, item))

  # A name is read from the item, a bean or variable is there everywhere.
  defp start(%Node{kind: kind} = node, item) when kind in [:property, :method],
    do: [step(node) | item]

  defp start(node, _item), do: [step(node)]

  defp called(%Node{kind: :method, value: name, children: arguments}, on, item),
    do: [{Enum.reverse(on), name, length(arguments)} | Enum.flat_map(arguments, &calls(&1, item))]

  defp called(node, _on, item), do: calls(node, item)

  defp step(%Node{kind: :bean, value: {"@", name}}), do: {:bean, name}
  defp step(%Node{kind: :constructor, value: name}), do: {:new, name}

  defp step(%Node{kind: kind, value: name}) when kind in [:type, :variable, :property],
    do: {kind, name}

  defp step(%Node{kind: :method, value: name, children: c}), do: {:method, name, length(c)}
  defp step(_node), do: :other

  # `ctx` is `:root` where a name is read from the root object, `:item`
  # inside a selection or projection, where it is read from each item.
  defp refs(%Node{kind: kind, value: name, children: args}, ctx)
       when kind in [:property, :method] do
    own = if ctx == :root, do: [{:property, name}], else: []
    own ++ Enum.flat_map(args, &refs(&1, ctx))
  end

  defp refs(%Node{kind: :compound, children: [first | steps]}, ctx) do
    refs(first, ctx) ++ Enum.flat_map(steps, &step_refs(&1, ctx))
  end

  defp refs(%Node{kind: kind, children: children}, _ctx) when kind in [:selection, :projection],
    do: Enum.flat_map(children, &refs(&1, :item))

  defp refs(%Node{kind: kind, value: name, children: args}, ctx)
       when kind in [:variable, :function],
       do: [{:variable, name} | Enum.flat_map(args, &refs(&1, ctx))]

  defp refs(%Node{kind: :bean, value: {_, name}}, _ctx), do: [{:bean, name}]
  defp refs(%Node{kind: :type, value: name}, _ctx), do: [{:type, name}]

  defp refs(%Node{kind: kind, value: name, children: children}, ctx)
       when kind in [:constructor, :array] do
    sizes = children |> Enum.reject(&is_nil/1) |> Enum.flat_map(&refs(&1, ctx))
    [{:type, String.replace(name, "[]", "")} | sizes]
  end

  defp refs(%Node{kind: :placeholder, value: {key, _}}, _ctx), do: [{:placeholder, key}]
  defp refs(%Node{children: children}, ctx), do: Enum.flat_map(children, &refs(&1, ctx))

  # A step of a chain after the first: its own name is read from the
  # value before it, its arguments and index from the context.
  defp step_refs(%Node{kind: kind, children: args}, ctx) when kind in [:property, :method],
    do: Enum.flat_map(args, &refs(&1, ctx))

  defp step_refs(node, ctx), do: refs(node, ctx)
end
