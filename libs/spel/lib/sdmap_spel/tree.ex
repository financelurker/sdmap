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
