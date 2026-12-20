# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.EncodingTest do
  use ExUnit.Case, async: true

  alias SdmapHtml.{Element, Encoding, Text}

  defp parse(src, opts \\ []) do
    {:ok, doc} = SdmapHtml.parse(src, opts)
    doc
  end

  test "labels" do
    assert Encoding.label(" UTF8 ") == {:ok, "utf-8"}
    assert Encoding.label("ISO-8859-1") == {:ok, "windows-1252"}
    assert Encoding.label("us-ascii") == {:ok, "windows-1252"}
    assert Encoding.label("L9") == {:ok, "iso-8859-15"}
    assert Encoding.label("utf-16") == {:ok, "utf-16le"}
    assert Encoding.label("shift_jis") == :error
  end

  test "a byte order mark wins and counts in offsets" do
    doc = parse(<<0xEF, 0xBB, 0xBF, "<p>x">>, encoding: "windows-1252")
    assert {doc.encoding, doc.encoding_source} == {"utf-8", :bom}
    assert [%Element{offset: 3, line: 1, column: 1}] = doc.children
  end

  test "UTF-16 with a byte order mark, offsets in bytes of the file" do
    src =
      <<0xFF, 0xFE>> <>
        :unicode.characters_to_binary("<p a=\"é\">😀x</p>", :utf8, {:utf16, :little})

    doc = parse(src)
    assert doc.encoding == "utf-16le"
    [%Element{name: "p", offset: 2, attributes: [a], children: [t]}] = doc.children
    assert {a.value, a.value_offset, a.value_length} == {"é", 14, 2}
    assert {t.text, t.offset, t.length, t.column} == {"😀x", 20, 6, 10}

    be = <<0xFE, 0xFF>> <> :unicode.characters_to_binary("<b>ü</b>", :utf8, {:utf16, :big})
    assert [%Element{children: [%Text{text: "ü"}]}] = parse(be).children
  end

  test "the transport encoding comes before meta" do
    doc = parse(<<"<meta charset=utf-8><p>", 0xE9>>, encoding: "latin1")
    assert {doc.encoding, doc.encoding_source} == {"windows-1252", :transport}
  end

  test "meta charset and http-equiv" do
    assert parse(<<"<!-- <meta charset=x> --><meta charset='windows-1252'>">>).encoding ==
             "windows-1252"

    doc =
      parse(
        ~s(<head><title>t</title><meta http-equiv="Content-Type" content="text/html; charset=ISO-8859-15">)
      )

    assert {doc.encoding, doc.encoding_source} == {"iso-8859-15", :meta}
    assert parse(<<"<meta charset=utf-16>">>).encoding == "utf-8"
  end

  test "windows-1252 and iso-8859-15 bytes" do
    [%Element{children: [%Text{text: t}]}] =
      parse(<<"<p>", 0x80, 0xA4, 0xE9, "</p>">>, encoding: "cp1252").children

    assert t == "€¤é"

    [%Element{children: [%Text{text: t}]}] =
      parse(<<"<p>", 0xA4, "</p>">>, encoding: "l9").children

    assert t == "€"
  end

  test "a meta beyond 1024 bytes is not seen" do
    doc = parse(String.duplicate(" ", 1024) <> "<meta charset=latin1>")
    assert {doc.encoding, doc.encoding_source} == {"utf-8", :default}
  end

  test "unsupported encodings are read as UTF-8 and reported" do
    doc = parse("<meta charset=shift_jis><p>ü")
    assert doc.encoding == "utf-8"
    assert [%{code: :unsupported_encoding, detail: "shift_jis"}] = doc.diagnostics
    assert [%{code: :unsupported_encoding}] = parse("x", encoding: "ebcdic").diagnostics
  end

  test "invalid bytes become U+FFFD, reported once at the first" do
    doc = parse(<<"<p>a\r\nb", 0xFF, "c", 0xC3, "</p>">>)
    [%Element{children: [%Text{text: t}]}] = doc.children
    assert t == "a\nb\uFFFDc\uFFFD"
    assert [%{code: :invalid_byte_sequence, line: 2, column: 2}] = doc.diagnostics
  end

  test "the default encoding is an option and must be supported" do
    assert parse(<<0xE9>>, default_encoding: "latin1").encoding == "windows-1252"
    assert_raise ArgumentError, fn -> SdmapHtml.parse("x", default_encoding: "nope") end
  end

  test "line breaks" do
    [_, %Element{line: 4, column: 1}] = parse("a\r\n\rb\n<p>").children
  end
end
