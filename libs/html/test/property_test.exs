# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.PropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapHtml.{Element, Text, Tree}

  @pieces ~w(< > </ / = " ' & ; # x - ! ? <div <p <li <td <tr <table </table> <ul </div> </p> <a
             <form </form> <input <br/> <script> </script> <style> </style> <textarea> </textarea>
             <title> <plaintext> <svg> </svg> <math> <foreignObject> <![CDATA[ ]]> <!-- --> --!>
             <!DOCTYPE html PUBLIC <? &amp; &amp &notit; &#x41; &#0; &#128 &#xD800; &nbsp
             <select> <option> <button> <h1> <h2> <dl> <dt> <dd> <p/> </br> <!x>)
  @spaces ["\s", "\n", "\r", "\r\n", "\t", "\f", <<0>>]

  defp html do
    piece =
      one_of([
        member_of(@pieces),
        member_of(@spaces),
        string(:alphanumeric, max_length: 6),
        string(:printable, max_length: 4)
      ])

    gen(all(parts <- list_of(piece, max_length: 80), do: IO.iodata_to_binary(parts)))
  end

  defp limits do
    fixed_map(%{
      max_depth: integer(1..6),
      max_attributes: integer(0..3),
      max_nodes: integer(0..40),
      max_character_references: integer(0..3),
      max_diagnostics: integer(0..5)
    })
  end

  defp encoding,
    do: member_of([nil, "utf-8", "windows-1252", "iso-8859-15", "utf-16le", "utf-16be"])

  # Checks the invariants of a parsed document.
  defp check(doc, bytes, opts) do
    nodes = Tree.nodes(doc)
    assert Enum.map(nodes, & &1.id) == Enum.to_list(0..(doc.node_count - 1)//1)
    assert doc.node_count <= Keyword.get(opts, :max_nodes, 500_000)

    offsets = Enum.map(nodes, & &1.offset)
    assert offsets == Enum.sort(offsets)

    for node <- nodes do
      assert node.offset <= byte_size(bytes) and node.line >= 1 and node.column >= 1
      check_node(node, bytes, opts)
    end

    assert depth(doc.children) <= Keyword.get(opts, :max_depth, 512)
    assert length(doc.diagnostics) <= Keyword.get(opts, :max_diagnostics, 1_000) + 1

    assert doc.diagnostics ==
             Enum.sort_by(doc.diagnostics, &{&1.line, &1.column, &1.code, &1.detail})

    for d <- doc.diagnostics,
        d.detail,
        do: assert(byte_size(d.detail) <= 64 and String.valid?(d.detail))
  end

  defp check_node(%Element{} = e, bytes, opts) do
    assert length(e.attributes) <= Keyword.get(opts, :max_attributes, 256)
    assert length(Enum.uniq_by(e.attributes, & &1.name)) == length(e.attributes)

    for a <- e.attributes, a.value_offset do
      assert a.value_offset + a.value_length <= byte_size(bytes)
    end
  end

  defp check_node(%Text{} = t, bytes, _) do
    assert t.text != "" and String.valid?(t.text)
    assert t.offset + t.length <= byte_size(bytes)
  end

  defp check_node(_, _, _), do: :ok

  defp depth(nodes), do: Enum.max([0 | for(%Element{children: c} <- nodes, do: 1 + depth(c))])

  property "any bytes parse without raising" do
    check all(bytes <- binary(max_length: 300), enc <- encoding(), max_runs: 500) do
      opts = [encoding: enc]
      assert {:ok, doc} = SdmapHtml.parse(bytes, opts)
      check(doc, bytes, opts)
    end
  end

  property "HTML-like input parses without raising, within the limits" do
    check all(src <- html(), limits <- limits(), enc <- encoding(), max_runs: 500) do
      opts = [{:encoding, enc} | Map.to_list(limits)]
      assert {:ok, doc} = SdmapHtml.parse(src, opts)
      check(doc, src, opts)
    end
  end

  property "HTML-like input without limits keeps all content in the tree" do
    check all(src <- html()) do
      assert {:ok, doc} = SdmapHtml.parse(src)
      check(doc, src, [])
    end
  end

  property "parsing is deterministic" do
    check all(src <- html(), limits <- limits()) do
      opts = Map.to_list(limits)
      assert SdmapHtml.parse(src, opts) == SdmapHtml.parse(src, opts)
    end
  end

  property "raw attribute values are the bytes of the file" do
    check all(
            values <- list_of(string(:printable, max_length: 10), max_length: 5),
            quote <- member_of([~s("), "'"])
          ) do
      values = Enum.map(values, &String.replace(&1, [quote, "&", "\r", <<0>>], ""))

      attrs =
        values
        |> Enum.with_index()
        |> Enum.map_join(" ", fn {v, i} -> "a#{i}=#{quote}#{v}#{quote}" end)

      src = "<p #{attrs}>"
      {:ok, %{children: [%Element{attributes: parsed}]}} = SdmapHtml.parse(src)
      assert Enum.map(parsed, & &1.value) == values
      for a <- parsed, do: assert(binary_part(src, a.value_offset, a.value_length) == a.value)
    end
  end

  property "text survives a round trip through windows-1252 and UTF-16" do
    check all(
            text <-
              string(Enum.concat([?a..?z, [?\s, ?é, ?€, ?ü]]), min_length: 1, max_length: 40)
          ) do
      for {enc, bytes} <- [
            {"windows-1252", :unicode.characters_to_binary(text, :utf8, :latin1) |> cp1252(text)},
            {"utf-16le", :unicode.characters_to_binary(text, :utf8, {:utf16, :little})},
            {"utf-16be", :unicode.characters_to_binary(text, :utf8, {:utf16, :big})}
          ] do
        {:ok, %{children: [%Text{text: parsed, length: length}]}} =
          SdmapHtml.parse(bytes, encoding: enc)

        assert parsed == text
        assert length == byte_size(bytes)
      end
    end
  end

  # :latin1 has no €; windows-1252 has it at 0x80.
  defp cp1252({:error, _, _}, text),
    do: for(<<c::utf8 <- text>>, into: <<>>, do: if(c == ?€, do: <<0x80>>, else: <<c>>))

  defp cp1252(bytes, _), do: bytes
end
