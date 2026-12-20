# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.PropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpel.{Node, Tree}

  @pieces [
    "a",
    "b",
    "owner",
    "name",
    ".",
    "?.",
    "[",
    "]",
    "(",
    ")",
    "{",
    "}",
    ",",
    ":",
    "?",
    "?:",
    "=",
    "==",
    "!=",
    "<",
    "<=",
    ">",
    ">=",
    "+",
    "-",
    "*",
    "/",
    "%",
    "^",
    "!",
    "++",
    "--",
    "and",
    "or",
    "not",
    "eq",
    "div",
    "mod",
    "instanceof",
    "matches",
    "between",
    "new",
    "T",
    "#",
    "@",
    "&",
    "'",
    "''",
    "\"",
    "${",
    "\#{",
    ".?[",
    ".![",
    ".^[",
    ".$[",
    "0",
    "1",
    "42",
    "0x1F",
    "10L",
    "1.5",
    "2e3",
    "true",
    "null",
    "'x'",
    "\"y\"",
    "#this",
    "#root",
    "@bean",
    "T(java.lang.Math)",
    "new x.Y()",
    "{:}",
    " ",
    "\n",
    "\r",
    "é"
  ]

  defp input do
    piece =
      one_of([
        member_of(@pieces),
        string(:alphanumeric, max_length: 4),
        string(:printable, max_length: 3),
        binary(max_length: 2)
      ])

    gen(all(parts <- list_of(piece, max_length: 60), do: IO.iodata_to_binary(parts)))
  end

  # Expressions that are valid by construction.
  defp expression do
    leaf =
      one_of([
        map(integer(0..999), &Integer.to_string/1),
        constant("'text'"),
        constant("true"),
        constant("null"),
        constant("name"),
        constant("#this"),
        constant("@bean"),
        constant("T(java.lang.Math).PI"),
        constant("${app.key:1}")
      ])

    tree =
      tree(leaf, fn inner ->
        one_of([
          map({inner, member_of(~w(+ - * / % ^ == != < <= > >= and or)), inner}, fn {a, op, b} ->
            "(#{a} #{op} #{b})"
          end),
          map(inner, &"(#{&1})"),
          map(inner, &"!#{&1}"),
          map(inner, &"-#{&1}"),
          map(inner, &"owner.items.?[#{&1}]"),
          map(inner, &"owner?.items.![#{&1}]"),
          map({inner, inner}, fn {a, b} -> "call(#{a}, #{b})" end),
          map({inner, inner}, fn {a, b} -> "{#{a}, #{b}}" end),
          map(inner, &"{k: #{&1}}"),
          map({inner, inner, inner}, fn {a, b, c} -> "#{a} ? #{b} : #{c}" end),
          map({inner, inner}, fn {a, b} -> "#{a} ?: #{b}" end),
          map(inner, &"list[#{&1}]")
        ])
      end)

    scale(tree, &min(&1, 12))
  end

  defp check_node(%Node{} = node, size) do
    assert node.offset >= 0 and node.offset + node.length <= size

    for child <- node.children, child != nil do
      assert child.offset >= node.offset
      assert child.offset + child.length <= node.offset + node.length
      check_node(child, size)
    end
  end

  property "any input parses or gives a diagnostic, without raising" do
    check all(text <- input(), max_runs: 500) do
      case SdmapSpel.parse(text) do
        {:ok, node} ->
          check_node(node, byte_size(text))

        {:error, d} ->
          assert is_atom(d.code) and d.offset <= byte_size(text)
          assert d.line >= 1 and d.column >= 1
      end

      assert {:ok, template} = SdmapSpel.parse_template(text)
      assert Enum.sum(Enum.map(template.parts, & &1.length)) == byte_size(text)

      for %{kind: :expression, node: node} <- template.parts,
          do: check_node(node, byte_size(text))
    end
  end

  property "the same input gives the same result" do
    check all(text <- input(), max_runs: 200) do
      assert SdmapSpel.parse(text) == SdmapSpel.parse(text)
      assert SdmapSpel.parse_template(text) == SdmapSpel.parse_template(text)
    end
  end

  property "valid expressions parse" do
    check all(text <- expression(), max_runs: 300) do
      assert {:ok, node} = SdmapSpel.parse(text, max_depth: 10_000)
      check_node(node, byte_size(text))
      assert is_list(Tree.references(node))

      assert {:ok, %{parts: [%{kind: :expression}], diagnostics: []}} =
               SdmapSpel.parse_template("\#{" <> text <> "}", max_depth: 10_000)
    end
  end
end
