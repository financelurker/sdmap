# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Tree do
  @moduledoc """
  Reading a parsed tree: nodes in document order, a node by its `id`, its
  parent and ancestors, elements by name, attributes and text.

  Node ids are indexes in document order, so a node is found by descending
  from the top, choosing the last child whose id is not larger than the
  one sought; no index needs to be built.
  """

  alias SdmapHtml.{Document, Element, Text}

  @doc "All nodes of the document, in document order (preorder)."
  @spec nodes(Document.t()) :: [SdmapHtml.tree_node()]
  def nodes(%Document{children: children}), do: children |> collect([]) |> Enum.reverse()

  defp collect(nodes, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{children: children} = e, acc -> collect(children, [e | acc])
      node, acc -> [node | acc]
    end)
  end

  @doc """
  The document with its node ids given again in document order, and its
  `node_count` set, after nodes were replaced or copied in (such as a
  template engine's fragments).
  """
  @spec renumber(Document.t()) :: Document.t()
  def renumber(%Document{children: children} = document) do
    {children, count} = number(children, 0)
    %{document | children: children, node_count: count}
  end

  defp number(nodes, next) do
    Enum.map_reduce(nodes, next, fn
      %Element{children: children} = e, next ->
        {children, after_children} = number(children, next + 1)
        {%{e | id: next, children: children}, after_children}

      node, next ->
        {%{node | id: next}, next + 1}
    end)
  end

  @doc "The elements of the document named `name` (lower case), in document order."
  @spec elements(Document.t(), String.t()) :: [Element.t()]
  def elements(document, name),
    do: document |> nodes() |> Enum.filter(&match?(%Element{name: ^name}, &1))

  @doc "The node with `id`."
  @spec fetch(Document.t(), SdmapHtml.node_ref()) :: {:ok, SdmapHtml.tree_node()} | :error
  def fetch(document, id) do
    case path(document, id) do
      {:ok, [node | _]} -> {:ok, node}
      :error -> :error
    end
  end

  @doc """
  The parent element of the node with `id`, or `nil` for a top-level
  node; `:error` if there is no such node.
  """
  @spec parent(Document.t(), SdmapHtml.node_ref()) :: {:ok, Element.t() | nil} | :error
  def parent(document, id) do
    case path(document, id) do
      {:ok, [_, parent | _]} -> {:ok, parent}
      {:ok, [_]} -> {:ok, nil}
      :error -> :error
    end
  end

  @doc """
  The ancestors of the node with `id`, nearest first; `:error` if there
  is no such node.
  """
  @spec ancestors(Document.t(), SdmapHtml.node_ref()) :: {:ok, [Element.t()]} | :error
  def ancestors(document, id) do
    case path(document, id) do
      {:ok, [_ | ancestors]} -> {:ok, ancestors}
      :error -> :error
    end
  end

  # The node with `id` and its ancestors, nearest first.
  defp path(%Document{children: children}, id) when is_integer(id), do: descend(children, id, [])
  defp path(_, _), do: :error

  defp descend(nodes, id, acc) do
    case nodes |> Enum.take_while(&(&1.id <= id)) |> List.last() do
      %{id: ^id} = node -> {:ok, [node | acc]}
      %Element{children: children} = e -> descend(children, id, [e | acc])
      _ -> :error
    end
  end

  @doc "The value of an element's attribute (`name` in lower case), or `nil`."
  @spec attribute(Element.t(), String.t()) :: String.t() | nil
  def attribute(%Element{attributes: attributes}, name) do
    Enum.find_value(attributes, fn a -> if a.name == name, do: a.value end)
  end

  @doc "Whether an element has an attribute (`name` in lower case)."
  @spec attribute?(Element.t(), String.t()) :: boolean()
  def attribute?(%Element{attributes: attributes}, name),
    do: Enum.any?(attributes, &(&1.name == name))

  @doc "The text of a node and all nodes in it, in document order, without comments."
  @spec text(SdmapHtml.tree_node()) :: String.t()
  def text(node), do: node |> texts([]) |> Enum.reverse() |> IO.iodata_to_binary()

  defp texts(%Text{text: text}, acc), do: [text | acc]
  defp texts(%Element{children: children}, acc), do: Enum.reduce(children, acc, &texts/2)
  defp texts(_, acc), do: acc
end
