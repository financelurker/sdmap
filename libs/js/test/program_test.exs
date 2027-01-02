# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.ProgramTest do
  use ExUnit.Case, async: true

  alias SdmapJs.Node

  @fixtures Path.expand("fixtures", __DIR__)
  @golden Path.expand("golden", __DIR__)

  defp program(text, opts \\ [language: :typescript]), do: SdmapJs.parse_program(text, opts)

  defp statements!(text, opts \\ [language: :typescript]) do
    {:ok, node} = program(text, opts)
    node.children
  end

  defp kinds(text, opts \\ [language: :typescript]),
    do: text |> statements!(opts) |> Enum.map(& &1.kind)

  # The tree as indented lines, with a `:` before each node that is only a type.
  defp print(nil, depth), do: [String.duplicate("  ", depth), "-\n"]

  defp print(%Node{} = node, depth) do
    mark = if node.optional, do: " ?.", else: ""
    value = if node.value == nil, do: "", else: " " <> inspect(node.value)
    modifiers = if node.modifiers == [], do: "", else: " " <> Enum.join(node.modifiers, " ")
    line = "#{node.offset}+#{node.length} #{node.kind}#{mark}#{value}#{modifiers}\n"

    types =
      Enum.map(node.types, &[String.duplicate("  ", depth + 1), ":\n", print(&1, depth + 2)])

    [String.duplicate("  ", depth), line, types, Enum.map(node.children, &print(&1, depth + 1))]
  end

  for {file, opts} <- [
        {"language.js", [module: true]},
        {"language.ts", [language: :typescript]},
        {"language.tsx", [language: :typescript, jsx: true]}
      ] do
    test "the tree of #{file}" do
      source = File.read!(Path.join(@fixtures, unquote(file)))
      assert {:ok, node} = SdmapJs.parse_program(source, unquote(opts))
      actual = node |> print(0) |> IO.iodata_to_binary()
      path = Path.join(@golden, unquote(file) <> ".txt")
      if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(path, actual)
      assert actual == File.read!(path), "the tree differs; SDMAP_UPDATE_GOLDEN=1 updates it"
    end
  end

  test "what only is a type is no child" do
    assert [%Node{kind: :function} = function] =
             statements!("function f<T>(a: A): B { return a }")

    assert [:type_parameter, :type_reference] = Enum.map(function.types, & &1.kind)
    assert [%{kind: :parameter, types: [_], children: []}, %{kind: :block}] = function.children

    assert [%Node{kind: :class} = class] = statements!("class A extends B<C> implements D<E> {}")
    assert [%{kind: :implements, children: [%{types: [_]}]}] = class.types
    assert [%{kind: :extends, children: [%{kind: :heir, types: [_]}]}] = class.children
  end

  test "words that are names unless the syntax says otherwise" do
    assert kinds("type = 1; declare; namespace\nfoo; async; of; let") ==
             List.duplicate(:expression_statement, 7)

    assert kinds("type A = B; interface C {}") == [:type_alias, :interface]
    assert kinds("using x = y; using(x); using\ny") |> hd() == :declaration
    assert kinds("yield = 1; await", module: false) |> Enum.uniq() == [:expression_statement]
  end

  test "TypeScript is only read where it is asked for" do
    assert {:error, %{code: :unexpected_token}} = program("let a: string", [])
    assert kinds("f<a>(b)", []) == [:expression_statement]
    assert [%{children: [%{kind: :binary}]}] = statements!("f<a>(b)", [])
    assert [%{children: [%{kind: :call, types: [_]}]}] = statements!("f<a>(b)")
    assert [%{children: [%{kind: :assertion}]}] = statements!("<a>b")
    assert {:error, %{code: :unexpected_end}} = program("<a>b", language: :typescript, jsx: true)
  end

  test "a file is a module or else a script" do
    assert [%{children: [%{kind: :await}]}] = statements!("await x")

    assert [%{kind: :expression_statement}, _] =
             statements!("await\n(x); <!-- a comment\nlet y", [])

    assert {:error, _} = program("await x", module: false)
    assert {:error, _} = program("<!-- comment", module: true)
    assert {:ok, %{children: []}} = program("<!-- comment")
    assert [%{offset: 20}] = statements!("#!/usr/bin/env node\nrun()", [])
    assert {:error, _} = SdmapJs.parse_statements("#!")
  end

  test "a newline ends a statement where the language says so" do
    assert kinds("a\n++b\nc") == List.duplicate(:expression_statement, 3)
    assert [%{children: []}, _] = statements!("function f() { return\na }") |> hd() |> body()
    assert {:error, %{code: :unexpected_token}} = program("throw\na")
    assert {:error, %{code: :unexpected_token}} = program("(a)\n=> b")
  end

  defp body(function), do: List.last(function.children).children

  test "what the grammar does not allow is an error at its place" do
    for {code, offset} <- [
          {"class {", 7},
          {"if (a", 5},
          {"for (const a of) {}", 15},
          {"import { a from 'b'", 11},
          {"let {a: } = b", 8},
          {"try {}", 6},
          {"type A = ;", 9},
          {"interface A { a b }", 16},
          {"@dec let a", 5},
          {"new.owner", 4}
        ] do
      assert {:error, %{offset: ^offset}} = program(code), code
    end
  end

  describe "limits" do
    test "size, depth and tokens" do
      assert {:error, %{code: :limit_exceeded, detail: "max_bytes"}} =
               program("aaaa", max_bytes: 3)

      assert {:error, %{detail: "max_tokens"}} = program("a + b + c", max_tokens: 4)
      deep = String.duplicate("{", 2000)
      assert {:error, %{detail: "max_depth"}} = program(deep)

      for open <- ["(", "[", "{a: ", "a => ", "`${", "<a>", "f(", "class { [", "!", "a ? b : "] do
        assert {:error, %{detail: "max_depth"}} = program("x = " <> String.duplicate(open, 2000)),
               open
      end
    end

    test "long lists, chains and `else if`s are not deep" do
      for {start, part} <- [
            {"", "if (a) b(); else "},
            {"x = ", "'a' + "},
            {"x", ".then(y)"},
            {"", "a;"}
          ] do
        text = start <> String.duplicate(part, 3000)
        text = if String.ends_with?(part, " "), do: text <> "c", else: text
        assert {:ok, _} = program(text), part
      end
    end
  end
end
