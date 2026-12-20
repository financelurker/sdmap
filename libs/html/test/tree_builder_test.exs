# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.TreeBuilderTest do
  use ExUnit.Case, async: true

  alias SdmapHtml.{Element, Text}

  defp parse(src, opts \\ []) do
    {:ok, doc} = SdmapHtml.parse(src, opts)
    doc
  end

  # The tree as nested `{name, children}` and text, without positions.
  defp shape(%SdmapHtml.Document{children: c}), do: Enum.map(c, &shape/1)
  defp shape(%Element{name: n, children: []}), do: n
  defp shape(%Element{name: n, children: c}), do: {n, Enum.map(c, &shape/1)}
  defp shape(%Text{text: t}), do: t
  defp shape(%SdmapHtml.Comment{}), do: :comment
  defp shape(%SdmapHtml.Doctype{}), do: :doctype

  defp codes(doc), do: Enum.map(doc.diagnostics, &{&1.code, &1.detail})

  test "no implied html, head, body or tbody" do
    assert shape(parse("<tr><td>a</td></tr>")) == [{"tr", [{"td", ["a"]}]}]

    assert shape(parse("<!DOCTYPE html><title>x</title><p>y")) == [
             :doctype,
             {"title", ["x"]},
             {"p", ["y"]}
           ]
  end

  test "void elements have no children" do
    doc = parse("<p>a<br>b<img src=x>c<input>d</p>")
    assert shape(doc) == [{"p", ["a", "br", "b", "img", "c", "input", "d"]}]
    assert doc.diagnostics == []
  end

  test "a trailing solidus on a non-void element is ignored" do
    doc = parse("<div/>x</div><br/>")
    assert shape(doc) == [{"div", ["x"]}, "br"]
    assert codes(doc) == [{:non_void_html_element_start_tag_with_trailing_solidus, "div"}]
  end

  test "with self_closing :all, a trailing solidus closes every element" do
    doc = parse(~s(<td/><a href="/x"/><th:block th:each="i"/>y<div>z</div>), self_closing: :all)
    assert shape(doc) == ["td", "a", "th:block", "y", {"div", ["z"]}]
    assert doc.diagnostics == []
    assert_raise ArgumentError, fn -> SdmapHtml.parse("", self_closing: :some) end
  end

  test "p is closed by block elements, in button scope" do
    assert shape(parse("<p>a<div>b</div><p>c<p>d")) == [
             {"p", ["a"]},
             {"div", ["b"]},
             {"p", ["c"]},
             {"p", ["d"]}
           ]

    assert shape(parse("<p><button><div>x</div></button></p>")) == [
             {"p", [{"button", [{"div", ["x"]}]}]}
           ]

    assert parse("<p>a<div>b</div><p>c<p>d").diagnostics == []
  end

  test "list items, definitions and options" do
    assert shape(parse("<ul><li>a<li>b<ul><li>c</ul></ul>")) ==
             [{"ul", [{"li", ["a"]}, {"li", ["b", {"ul", [{"li", ["c"]}]}]}]}]

    assert shape(parse("<dl><dt>a<dd>b<dt>c</dl>")) == [
             {"dl", [{"dt", ["a"]}, {"dd", ["b"]}, {"dt", ["c"]}]}
           ]

    assert shape(parse("<select><optgroup><option>a<option>b<optgroup><option>c</select>")) ==
             [
               {"select",
                [
                  {"optgroup", [{"option", ["a"]}, {"option", ["b"]}]},
                  {"optgroup", [{"option", ["c"]}]}
                ]}
             ]
  end

  test "li does not close across a special element" do
    assert shape(parse("<li>a<section><li>b</section>")) == [
             {"li", ["a", {"section", [{"li", ["b"]}]}]}
           ]
  end

  test "table rows and cells" do
    doc = parse("<table><thead><tr><th>h<tbody><tr><td>a<td>b<tr><td>c</table>")

    assert shape(doc) == [
             {"table",
              [
                {"thead", [{"tr", [{"th", ["h"]}]}]},
                {"tbody", [{"tr", [{"td", ["a"]}, {"td", ["b"]}]}, {"tr", [{"td", ["c"]}]}]}
              ]}
           ]

    assert doc.diagnostics == []
  end

  test "nested tables close at their own end tag" do
    assert shape(parse("<table><tr><td><table><tr><td>x</table>y</td></table>")) ==
             [{"table", [{"tr", [{"td", [{"table", [{"tr", [{"td", ["x"]}]}]}, "y"]}]}]}]
  end

  test "end tags close the elements in between and report the unclosed ones" do
    doc = parse("<div><span><b>x</div>y")
    assert shape(doc) == [{"div", [{"span", [{"b", ["x"]}]}]}, "y"]
    assert codes(doc) == [{:unclosed_element, "span"}, {:unclosed_element, "b"}]
  end

  test "end tags without an open element are ignored" do
    doc = parse("a</span>b</p>")
    assert shape(doc) == ["a", "b"]
    assert codes(doc) == [{:unexpected_end_tag, "span"}, {:unexpected_end_tag, "p"}]
  end

  test "end tags do not reach outside a cell" do
    doc = parse("<div><table><tr><td>x</div>y</td></tr></table></div>")
    assert shape(doc) == [{"div", [{"table", [{"tr", [{"td", ["x", "y"]}]}]}]}]
    assert codes(doc) == [{:unexpected_end_tag, "div"}]
  end

  test "</br> is a br" do
    assert shape(parse("a</br>b")) == ["a", "br", "b"]
  end

  test "misnested formatting elements are not moved" do
    assert shape(parse("<b><i>x</b>y</i>")) == [{"b", [{"i", ["x"]}]}, "y"]
  end

  test "a link in a link and a button in a button end the outer one" do
    assert shape(parse("<a>1<a>2</a>")) == [{"a", ["1"]}, {"a", ["2"]}]
    assert shape(parse("<button>1<button>2</button>")) == [{"button", ["1"]}, {"button", ["2"]}]
  end

  test "a form in a form is ignored" do
    doc = parse(~s(<form action=a><form action=b><input></form>x))
    assert shape(doc) == [{"form", ["input"]}, "x"]
    assert {:unexpected_start_tag, "form"} in codes(doc)
  end

  test "headings do not nest" do
    assert shape(parse("<h1>a<h2>b</h2>")) == [{"h1", ["a"]}, {"h2", ["b"]}]
  end

  test "unclosed elements at the end are reported, optional end tags are not" do
    doc = parse("<html><body><div><p>x")
    assert codes(doc) == [{:unclosed_element, "div"}]
  end

  test "svg and math" do
    doc =
      parse(
        ~s(<svg viewBox="0 0 1 1"><circle r="1"/><g><title>t</title></g></svg><math><mi>x</mi></math>)
      )

    [svg, math] = doc.children
    assert %Element{namespace: :svg, attributes: [%{name: "viewbox"}]} = svg

    assert [%Element{name: "circle", namespace: :svg}, %Element{name: "g", children: [title]}] =
             svg.children

    assert %Element{name: "title", namespace: :svg, children: [%Text{text: "t"}]} = title
    assert %Element{namespace: :math, children: [%Element{name: "mi", namespace: :math}]} = math
    assert doc.diagnostics == []
  end

  test "html in an svg integration point, and html breaking out of svg" do
    doc = parse("<svg><foreignObject><div>a</div></foreignObject></svg><svg><g><p>b")
    [%Element{children: [fo]}, svg2, p] = doc.children
    assert %Element{namespace: :svg, children: [%Element{name: "div", namespace: :html}]} = fo
    assert shape(svg2) == {"svg", ["g"]}
    assert %Element{name: "p", namespace: :html} = p
    assert {:unexpected_html_element_in_foreign_content, "p"} in codes(doc)
  end

  test "ids are in document order" do
    doc = parse("<!--c--><div><p>a</p>b<br></div>t")
    ids = doc |> SdmapHtml.Tree.nodes() |> Enum.map(& &1.id)
    assert ids == Enum.to_list(0..(doc.node_count - 1))
  end

  test "positions" do
    src = "<div>\r\n  <p class=x>é&amp;</p>\n</div>"
    [div] = parse(src).children
    [t1, p, _] = div.children
    assert {t1.line, t1.column, t1.offset, t1.length, t1.text} == {1, 6, 5, 4, "\n  "}
    assert {p.line, p.column, p.offset} == {2, 3, 9}
    [a] = p.attributes
    assert {a.line, a.column, a.offset, a.value_offset, a.value_length} == {2, 6, 12, 18, 1}
    [t2] = p.children
    assert {t2.line, t2.column, t2.offset, t2.length, t2.text} == {2, 14, 20, 7, "é&"}
    assert binary_part(src, t2.offset, t2.length) == "é&amp;"
  end
end
