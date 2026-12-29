# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.TreeTest do
  use ExUnit.Case, async: true

  doctest SdmapHtml
  doctest SdmapHtml.Url

  alias SdmapHtml.{Element, Tree}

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

  test "parents and ancestors, nearest first", %{doc: doc} do
    parents = Tree.parents(doc)
    [form] = Tree.elements(doc, "form")
    [label] = Tree.elements(doc, "label")
    [b] = Tree.elements(doc, "b")
    assert map_size(parents) == length(Tree.nodes(doc))
    assert Tree.ancestors(b.id, parents) == [label.id, form.id]
    assert Tree.ancestors(form.id, parents) == []
  end

  test "renumber gives ids in document order after nodes are copied in", %{doc: doc} do
    {:ok, other} = SdmapHtml.parse("<a href=/x>y</a>")
    [a] = Tree.elements(other, "a")
    [form | rest] = doc.children |> Enum.drop(1)
    copied = %{form | children: [%{a | origin: "f.html"} | form.children]}
    renumbered = Tree.renumber(%{doc | children: [hd(doc.children), copied | rest]})

    assert renumbered.node_count == doc.node_count + 2
    assert Enum.map(Tree.nodes(renumbered), & &1.id) == Enum.to_list(0..(doc.node_count + 1))
    assert %Element{name: "a", origin: "f.html"} = renumbered |> Tree.nodes() |> Enum.at(2)
    assert Tree.renumber(doc) == doc
  end
end
