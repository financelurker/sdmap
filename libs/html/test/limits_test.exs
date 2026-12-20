# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.LimitsTest do
  use ExUnit.Case, async: true

  alias SdmapHtml.{Element, Tree}

  defp codes(doc), do: Enum.map(doc.diagnostics, & &1.code)

  test "input over max_bytes is refused" do
    assert {:error, %SdmapHtml.Diagnostic{code: :input_too_large}} =
             SdmapHtml.parse("12345", max_bytes: 4)

    assert {:ok, _} = SdmapHtml.parse("1234", max_bytes: 4)
  end

  test "elements deeper than max_depth are added flat" do
    {:ok, doc} =
      SdmapHtml.parse(String.duplicate("<div>", 10) <> "x" <> String.duplicate("</div>", 10),
        max_depth: 3
      )

    depth = fn depth, %Element{children: c} ->
      1 + Enum.max([0 | for(%Element{} = e <- c, do: depth.(depth, e))])
    end

    assert depth.(depth, hd(doc.children)) == 3
    assert length(Tree.elements(doc, "div")) == 10
    assert codes(doc) == [:depth_limit_exceeded]
    assert Tree.text(hd(doc.children)) == "x"
  end

  test "raw text at the depth limit stays raw text" do
    {:ok, doc} = SdmapHtml.parse("<div><script><b>x</b></script></div>", max_depth: 2)

    assert [%Element{children: [%Element{name: "script"}, %SdmapHtml.Text{text: "<b>x</b>"}]}] =
             doc.children
  end

  test "attributes over max_attributes are dropped" do
    {:ok, doc} = SdmapHtml.parse("<p a=1 b=2 c=3 d=4><i x y z>", max_attributes: 2)
    [%Element{attributes: a, children: [%Element{attributes: b}]}] = doc.children
    assert Enum.map(a, & &1.name) == ["a", "b"]
    assert Enum.map(b, & &1.name) == ["x", "y"]
    assert Enum.count(codes(doc), &(&1 == :attribute_limit_exceeded)) == 2
  end

  test "nodes over max_nodes are left out" do
    {:ok, doc} = SdmapHtml.parse("<p>a</p><p>b</p><p>c</p>", max_nodes: 3)
    assert doc.node_count == 3
    assert Tree.nodes(doc) |> length() == 3
    assert codes(doc) == [:node_limit_exceeded]
  end

  test "character references over the limit stay as written" do
    {:ok, doc} = SdmapHtml.parse("&amp;&amp;&amp;&amp;", max_character_references: 2)
    assert Tree.text(hd(doc.children)) == "&&&amp;&amp;"
    assert codes(doc) == [:character_reference_limit_exceeded]
  end

  test "diagnostics over the limit are summed up in one" do
    {:ok, doc} = SdmapHtml.parse(String.duplicate("</x>", 50), max_diagnostics: 5)
    assert length(doc.diagnostics) == 6
    assert List.last(doc.diagnostics).code == :too_many_diagnostics
  end

  test "details are cut and never hold values" do
    name = String.duplicate("é", 100)
    {:ok, doc} = SdmapHtml.parse("</x#{name}><p secret=hunter2 secret=x>")
    [d1, d2 | _] = doc.diagnostics
    assert byte_size(d1.detail) <= 64 and String.valid?(d1.detail)
    assert d2.detail == "secret"
    refute Enum.any?(doc.diagnostics, &(&1.detail && &1.detail =~ "hunter2"))
  end

  test "deeply nested input is flattened at the default depth" do
    {:ok, doc} = SdmapHtml.parse(String.duplicate("<div><span>", 100_000))
    assert doc.node_count == 200_000
    assert codes(doc) |> Enum.uniq() |> Enum.sort() == [:depth_limit_exceeded, :unclosed_element]
  end

  test "a large document" do
    src =
      String.duplicate(
        ~s(<tr><td class="c">a &amp; b</td><td><a href="/x?y=1">l</a></td></tr>\n),
        20_000
      )

    {:ok, doc} = SdmapHtml.parse("<table>" <> src <> "</table>")
    assert doc.node_count == 1 + 20_000 * 7
  end
end
