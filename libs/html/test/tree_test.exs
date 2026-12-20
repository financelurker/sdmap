# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.TreeTest do
  use ExUnit.Case, async: true

  doctest SdmapHtml
  doctest SdmapHtml.Url

  alias SdmapHtml.{Element, Text, Tree}

  setup do
    {:ok, doc} =
      SdmapHtml.parse(
        ~s(<!--c--><form action=/a><label>Name <b>x</b></label><input name=n required></form><p>t)
      )

    %{doc: doc}
  end

  test "nodes in document order", %{doc: doc} do
    assert doc |> Tree.nodes() |> Enum.map(& &1.id) == Enum.to_list(0..8)
  end

  test "fetch, parent and ancestors", %{doc: doc} do
    assert {:ok, %Text{text: "x"}} = Tree.fetch(doc, 5)
    assert {:ok, %Element{name: "b"}} = Tree.parent(doc, 5)

    assert {:ok, [%Element{name: "b"}, %Element{name: "label"}, %Element{name: "form"}]} =
             Tree.ancestors(doc, 5)

    assert {:ok, nil} = Tree.parent(doc, 0)
    assert {:ok, %Element{name: "p"}} = Tree.fetch(doc, 7)
    assert Tree.fetch(doc, 9) == :error
    assert Tree.parent(doc, -1) == :error
    assert Tree.ancestors(doc, :x) == :error
  end

  test "elements, attributes and text", %{doc: doc} do
    [input] = Tree.elements(doc, "input")
    assert Tree.attribute(input, "name") == "n"
    assert Tree.attribute(input, "required") == ""
    assert Tree.attribute(input, "type") == nil
    assert Tree.attribute?(input, "required")
    refute Tree.attribute?(input, "type")
    [form] = Tree.elements(doc, "form")
    assert Tree.text(form) == "Name x"
  end

  test "every node can be fetched by its id", %{doc: doc} do
    for node <- Tree.nodes(doc), do: assert(Tree.fetch(doc, node.id) == {:ok, node})
  end

  test "renumber gives ids in document order after nodes are copied in", %{doc: doc} do
    {:ok, other} = SdmapHtml.parse("<a href=/x>y</a>")
    [a] = Tree.elements(other, "a")
    [form | rest] = doc.children |> Enum.drop(1)
    copied = %{form | children: [%{a | origin: "f.html"} | form.children]}
    renumbered = Tree.renumber(%{doc | children: [hd(doc.children), copied | rest]})

    assert renumbered.node_count == doc.node_count + 2
    assert Enum.map(Tree.nodes(renumbered), & &1.id) == Enum.to_list(0..(doc.node_count + 1))
    assert {:ok, %Element{name: "a", origin: "f.html"}} = Tree.fetch(renumbered, 2)
    assert Tree.renumber(doc) == doc
  end
end
