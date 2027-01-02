# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJs.GrowthTest do
  # The calls of all processes are counted, so no other test runs beside this one.
  use ExUnit.Case, async: false

  alias SdmapJs.{Cursor, Declared, Lexer, Parser}

  @modules [SdmapJs, Cursor, Declared, Lexer, Enum] ++
             [Parser.Expressions, Parser.Functions, Parser.Jsx, Parser.Members] ++
             [Parser.Modules, Parser.Statements, Parser.Types]

  defp calls(text) do
    SdmapTest.CallCount.total(@modules, fn ->
      assert {:ok, _} = SdmapJs.parse_program(text, language: :typescript, max_depth: 5000)

      assert {:ok, _} =
               SdmapJs.declared_functions(text, max_bytes: 10_000_000, max_tokens: 1_000_000)
    end)
  end

  for {name, source} <- [
        {"statements", {"", "const f = (a: A, b = 1) => { if (a < b) g<A>(a); };\n", ""}},
        {"comparisons that could be type arguments", {"f(", "a<b, ", "c)"}},
        {"parentheses that could be parameters", {"x = [", "(a), ", "b]"}},
        {"object literals that could be patterns", {"x = [", "({a: 1}), ", "b]"}},
        {"templates", {"x = ", "`a${b}c` + ", "d"}},
        {"class members", {"class A {", "@Input() a?: B<C[]> = d;\n", "}"}},
        {"else if", {"", "if (a) b(); else ", "c()"}},
        # What could be arrow functions within each other, and is none.
        {"assignments within each other", {"x = ", "(a = ", "b", ")"}},
        {"calls of async within each other", {"x = ", "async(a = ", "b", ")"}},
        {"conditions before arrow functions", {"x = ", "a ? (b) : c => ", "d"}}
      ] do
    test "the work grows with the source: #{name}" do
      [once, twice] = for n <- [200, 400], do: calls(source(unquote(Macro.escape(source)), n))
      assert twice < 2.1 * once
    end
  end

  defp source({start, part, stop}, n), do: start <> String.duplicate(part, n) <> stop

  defp source({start, part, middle, stop}, n),
    do: source({start, part, middle}, n) <> String.duplicate(stop, n)
end
