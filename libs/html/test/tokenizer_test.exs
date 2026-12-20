# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.TokenizerTest do
  use ExUnit.Case, async: true

  alias SdmapHtml.{Attribute, Element, Text}

  defp parse(src, opts \\ []) do
    {:ok, doc} = SdmapHtml.parse(src, opts)
    doc
  end

  defp codes(doc), do: Enum.map(doc.diagnostics, & &1.code)

  defp text(src),
    do: src |> parse() |> SdmapHtml.Tree.nodes() |> Enum.map_join(&SdmapHtml.Tree.text/1)

  describe "character references" do
    test "named, with and without a semicolon" do
      assert text("&amp;&lt;&gt;&quot;&nbsp;&auml;") == "&<>\"\u00A0ä"
      assert text("&amp &copy x") == "& © x"
      assert codes(parse("&amp x")) == [:missing_semicolon_after_character_reference]
    end

    test "the longest name wins, the rest is text" do
      assert text("&notit;") == "¬it;"
      assert text("&notin;") == "∉"
      assert text("&CounterClockwiseContourIntegral;") == "∳"
    end

    test "names of two code points" do
      assert text("&NotEqualTilde;") == "≂̸"
    end

    test "unknown names stay as written" do
      doc = parse("&nosuch; &x")
      assert SdmapHtml.Tree.text(hd(doc.children)) == "&nosuch; &x"
      assert codes(doc) == [:unknown_named_character_reference]
    end

    test "numeric" do
      assert text("&#65;&#x42;&#X43;&#x1F600;") == "ABC😀"
      assert text("&#0;&#xD800;&#x110000;&#99999999999999;") == String.duplicate("\uFFFD", 4)
      assert text("&#128;&#x9F;") == "€Ÿ"
      assert text("&#;&#x;") == "&#;&#x;"
    end

    test "numeric errors" do
      assert codes(parse("&#0;")) == [:null_character_reference]
      assert codes(parse("&#xD800;")) == [:surrogate_character_reference]
      assert codes(parse("&#x110000;")) == [:character_reference_outside_unicode_range]
      assert codes(parse("&#128;")) == [:control_character_reference]
      assert codes(parse("&#xFFFF;")) == [:noncharacter_character_reference]
      assert codes(parse("&#65")) == [:missing_semicolon_after_character_reference]
      assert codes(parse("&#;")) == [:absence_of_digits_in_numeric_character_reference]
    end

    test "legacy names in attributes are not decoded before = or alphanumerics" do
      [%Element{attributes: attrs}] =
        parse(~s(<a href="?a=1&copy=2&amp=3&copy;x&copy-y">)).children

      assert [%Attribute{value: "?a=1&copy=2&amp=3©x©-y"}] = attrs
    end

    test "are not decoded in script and style, but in textarea and title" do
      doc =
        parse(
          "<script>&amp;</script><style>&amp;</style><textarea>&amp;</textarea><title>&amp;</title>"
        )

      assert Enum.map(doc.children, &SdmapHtml.Tree.text/1) == ["&amp;", "&amp;", "&", "&"]
    end
  end

  describe "tags and attributes" do
    test "names are lower case, attributes in source order" do
      [%Element{name: "div", attributes: attrs}] = parse(~s(<DIV Z=1 a='2' M="3" n>)).children

      assert Enum.map(attrs, &{&1.name, &1.value}) == [
               {"z", "1"},
               {"a", "2"},
               {"m", "3"},
               {"n", ""}
             ]
    end

    test "a repeated attribute keeps the first" do
      doc = parse(~s(<p id=a ID=b>))
      assert [%Element{attributes: [%Attribute{name: "id", value: "a"}]}] = doc.children
      assert :duplicate_attribute in codes(doc)
    end

    test "raw value positions, before decoding" do
      src = ~S{<a onclick="go(&quot;x&quot;)" title=t&amp;u data-x='q'>}
      [%Element{attributes: attrs}] = parse(src).children

      for a <- attrs do
        raw = binary_part(src, a.value_offset, a.value_length)

        assert raw ==
                 %{"onclick" => "go(&quot;x&quot;)", "title" => "t&amp;u", "data-x" => "q"}[
                   a.name
                 ]

        assert binary_part(src, a.offset, byte_size(a.name)) |> String.downcase() == a.name
      end
    end

    test "broken tags are read as the standard says" do
      doc = parse(~s(<a href="x"title=y/z><b =c d<e>))
      [%Element{attributes: a1, children: [%Element{attributes: a2}]}] = doc.children
      assert Enum.map(a1, &{&1.name, &1.value}) == [{"href", "x"}, {"title", "y/z"}]
      assert Enum.map(a2, &{&1.name, &1.value}) == [{"=c", ""}, {"d<e", ""}]

      assert codes(doc) |> Enum.sort() ==
               Enum.sort([
                 :missing_whitespace_between_attributes,
                 :unexpected_equals_sign_before_attribute_name,
                 :unexpected_character_in_attribute_name,
                 :unclosed_element,
                 :unclosed_element
               ])
    end

    test "a tag cut off by the end of the input is dropped" do
      doc = parse(~s(<p>x<a href="y))
      assert [%Element{name: "p", children: [%Text{text: "x"}]}] = doc.children
      assert :eof_in_tag in codes(doc)
    end

    test "less-than signs that start no tag are text" do
      assert text("a < b <3 <") == "a < b <3 <"
      assert text("</") == "</"
      assert text("a</>b") == "ab"
    end

    test "end tags with attributes" do
      doc = parse(~s(<p></p class=x>))
      assert :end_tag_with_attributes in codes(doc)
    end

    test "NUL characters" do
      doc = parse(<<"a", 0, "b<p t", 0, "=1>">>)

      assert [%Text{text: "ab"}, %Element{attributes: [%Attribute{name: "t\uFFFD"}]}] =
               doc.children
    end
  end

  describe "comments, doctype, CDATA" do
    test "comments" do
      doc = parse("<!-- a -- b --><!----><!--><!--->x<!-- y --!><!-- z")
      comments = for %SdmapHtml.Comment{text: t} <- SdmapHtml.Tree.nodes(doc), do: t
      assert comments == [" a -- b ", "", "", "", " y ", " z"]

      assert codes(doc) == [
               :abrupt_closing_of_empty_comment,
               :abrupt_closing_of_empty_comment,
               :incorrectly_closed_comment,
               :eof_in_comment
             ]
    end

    test "bogus comments" do
      doc = parse("<?xml version='1.0'?><!foo></ x>")

      assert for(%SdmapHtml.Comment{text: t} <- doc.children, do: t) == [
               "?xml version='1.0'?",
               "foo",
               " x"
             ]
    end

    test "doctype" do
      [d] =
        parse(
          ~s(<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" 'http://www.w3.org/TR/html4/strict.dtd'>)
        ).children

      assert %SdmapHtml.Doctype{name: "html", public_id: "-//W3C//DTD HTML 4.01//EN"} = d
      assert d.system_id == "http://www.w3.org/TR/html4/strict.dtd"

      assert [%SdmapHtml.Doctype{name: "html", public_id: nil}] =
               parse("<!doctype html>").children

      assert [%SdmapHtml.Doctype{name: nil}] = parse("<!DOCTYPE>").children

      assert [%SdmapHtml.Doctype{system_id: "about:legacy-compat"}] =
               parse(~s(<!DOCTYPE html SYSTEM "about:legacy-compat">)).children
    end

    test "CDATA is text in SVG and a comment in HTML" do
      doc = parse("<svg><![CDATA[a<b]]></svg><![CDATA[c]]>")

      assert [%Element{children: [%Text{text: "a<b"}]}, %SdmapHtml.Comment{text: "[CDATA[c]]"}] =
               doc.children

      assert codes(doc) == [:cdata_in_html_content]
    end
  end

  describe "script data" do
    test "ends at the first end tag outside an escaped part" do
      [%Element{children: [%Text{text: t}]}, %Element{name: "p"}] =
        parse("<script>a</scripts><!--<script></script>--></script><p>").children

      assert t == "a</scripts><!--<script></script>-->"
    end

    test "ends inside an escaped part without a nested script" do
      [%Element{children: [%Text{text: t}]}, %Text{text: "-->"}] =
        parse("<script><!-- x </script>-->").children

      assert t == "<!-- x "
    end

    test "end tags in any case end raw text" do
      [%Element{children: [%Text{text: "x"}]}, %Text{text: "y"}] =
        parse("<STYLE>x</Style >y").children
    end

    test "plaintext takes the rest" do
      [%Element{name: "plaintext", children: [%Text{text: "</plaintext><b>"}]}] =
        parse("<plaintext></plaintext><b>").children
    end
  end
end
