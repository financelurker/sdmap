# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Tree do
  @moduledoc """
  Reads a tree of `SdmapJs.Node`s: walks it, and names what a chain of names
  refers to.
  """

  alias SdmapJs.Node

  @doc """
  Calls `fun` with each node below `node` and itself, types included, and
  what it gave for the nodes before, as `Enum.reduce/3` does. A node comes
  before its parts.

      iex> {:ok, node} = SdmapJs.parse_expression("a(b) + 1")
      iex> SdmapJs.Tree.reduce(node, [], &[&1.kind | &2]) |> Enum.reverse()
      [:binary, :call, :identifier, :identifier, :number]
  """
  @spec reduce(Node.t(), acc, (Node.t(), acc -> acc)) :: acc when acc: term()
  def reduce(%Node{} = node, acc, fun) do
    acc = reduce_all(node.children, fun.(node, acc), fun)
    reduce_all(node.types, acc, fun)
  end

  defp reduce_all([], acc, _fun), do: acc
  defp reduce_all([nil | rest], acc, fun), do: reduce_all(rest, acc, fun)
  defp reduce_all([node | rest], acc, fun), do: reduce_all(rest, reduce(node, acc, fun), fun)

  @doc """
  The dotted name of a chain of plain names, such as `owners.remove` for
  `owners.remove`, or `nil` for anything else: a computed or optional
  access, a call in the chain, `this` (`this.x` is `nil`).

      iex> {:ok, node} = SdmapJs.parse_expression("window.app.save")
      iex> SdmapJs.Tree.path(node)
      "window.app.save"

      iex> {:ok, node} = SdmapJs.parse_expression("a[0].b")
      iex> SdmapJs.Tree.path(node)
      nil
  """
  @spec path(Node.t()) :: String.t() | nil
  def path(%Node{kind: :identifier, value: name}), do: name

  def path(%Node{kind: :member, value: name, optional: false, children: [object]}) do
    case path(object) do
      nil -> nil
      prefix -> prefix <> "." <> name
    end
  end

  def path(%Node{}), do: nil

  @doc """
  The dotted name of what a call or `new` calls (`path/1` of its
  callee), or `nil` if the node is no such call or the callee is no
  chain of plain names.

      iex> {:ok, node} = SdmapJs.parse_expression("location.assign('/owners')")
      iex> SdmapJs.Tree.callee(node)
      "location.assign"
  """
  @spec callee(Node.t()) :: String.t() | nil
  def callee(%Node{kind: kind, children: [callee | _]}) when kind in [:call, :new],
    do: path(callee)

  def callee(%Node{}), do: nil

  @doc """
  The arguments of a call or `new`, `[]` for any other node.
  """
  @spec arguments(Node.t()) :: [Node.t()]
  def arguments(%Node{kind: kind, children: [_ | args]}) when kind in [:call, :new], do: args
  def arguments(%Node{}), do: []

  @doc """
  The text of a string literal, or of a template literal without
  substitutions, or `nil` for any other node.

      iex> {:ok, node} = SdmapJs.parse_expression("`/owners/new`")
      iex> SdmapJs.Tree.constant_string(node)
      "/owners/new"
  """
  @spec constant_string(Node.t()) :: String.t() | nil
  def constant_string(%Node{kind: :string, value: s}), do: s
  def constant_string(%Node{kind: :template, value: [s], children: []}), do: s
  def constant_string(%Node{}), do: nil
end
