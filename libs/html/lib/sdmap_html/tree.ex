# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Tree do
  @moduledoc """
  Reading a parsed tree: nodes in document order, elements by name,
  attributes and text.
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

  @doc "The id of the parent of each node of the document by the node's id; `nil` at the top."
  @spec parents(Document.t()) :: %{non_neg_integer() => non_neg_integer() | nil}
  def parents(%Document{children: children}), do: parents(children, nil, %{})

  defp parents(nodes, parent, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{id: id, children: children}, acc -> parents(children, id, Map.put(acc, id, parent))
      node, acc -> Map.put(acc, node.id, parent)
    end)
  end

  @doc "The ids of the ancestors of the node `id` in what `parents/1` gives, nearest first."
  @spec ancestors(non_neg_integer(), %{non_neg_integer() => non_neg_integer() | nil}) ::
          [non_neg_integer()]
  def ancestors(id, parents) do
    case parents[id] do
      nil -> []
      parent -> [parent | ancestors(parent, parents)]
    end
  end

  @doc "The elements of the document named `name` (lower case), in document order."
  @spec elements(Document.t(), String.t()) :: [Element.t()]
  def elements(document, name),
    do: document |> nodes() |> Enum.filter(&match?(%Element{name: ^name}, &1))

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
