# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsTest do
  use ExUnit.Case, async: true

  alias SdmapJs.{Node, Tree}

  doctest SdmapJs
  doctest SdmapJs.Tree

  defp expr!(text) do
    {:ok, node} = SdmapJs.parse_expression(text)
    node
  end

  defp error(text, fun \\ :parse_expression) do
    {:error, d} = apply(SdmapJs, fun, [text])
    {d.code, d.offset, d.detail}
  end

  # A compact form of a tree, without positions.
  defp shape(nil), do: nil

  defp shape(%Node{kind: kind, value: value, children: []})
       when kind in [:identifier, :number, :string, :boolean],
       do: {kind, value}

  defp shape(%Node{} = n) do
    children = Enum.map(n.children, &shape/1)
    base = if n.value == nil, do: {n.kind, children}, else: {n.kind, n.value, children}
    if n.optional, do: {:optional, base}, else: base
  end

  describe "literals and names" do
    test "numbers are kept as written" do
      for n <- ~w(0 42 1.5 .5 1e3 1E-3 0x1F 0o17 0b101 1_000 10n 0xFFn) do
        assert %Node{kind: :number, value: ^n, offset: 0} = expr!(n)
      end
    end

    test "a number directly followed by a name is invalid" do
      assert error("3in x") == {:invalid_number, 0, nil}
      assert error("0x") == {:invalid_number, 0, nil}
    end

    test "strings undo their escapes" do
      assert expr!(~S("a\"b")).value == "a\"b"
      assert expr!(~S('it\'s')).value == "it's"
      assert expr!(~S("\n\t\x41\u0042\u{1F600}")).value == "\n\tAB😀"
      assert expr!(~S("\0")).value == <<0>>
      assert expr!(~S("a\
b")).value == "ab"
      assert expr!(~S("\uD800")).value == "\uFFFD"
    end

    test "unterminated strings, templates, comments and regular expressions" do
      assert error(~S("abc)) == {:unterminated_string, 0, nil}
      assert error("'a\nb'") == {:unterminated_string, 0, nil}
      assert {:unterminated_template, _, nil} = error("`a${b")
      assert error("`abc") == {:unterminated_template, 0, nil}

      assert error("a /* b") == {:unterminated_comment, 2, nil}
      assert error("x = /ab") == {:unterminated_regex, 4, nil}
      assert error(~S("\u{110000}")) == {:invalid_escape, 0, nil}
      assert error(~S("\uZZZZ")) == {:invalid_escape, 0, nil}
    end

    test "identifiers may hold Unicode letters, $ and escapes" do
      assert expr!("$el").value == "$el"
      assert expr!("_x1").value == "_x1"
      assert expr!("größe").value == "größe"
      assert expr!(~S(\u0061b)).value == "ab"
    end

    test "keywords" do
      assert expr!("this").kind == :this
      assert expr!("null").kind == :null
      assert shape(expr!("true")) == {:boolean, true}
      assert shape(expr!("false")) == {:boolean, false}
    end

    test "regular expressions follow operators, divisions follow values" do
      assert %Node{kind: :regex, value: {"a[/]b", "gi"}} = expr!("/a[/]b/gi")

      assert shape(expr!("a / b / c")) ==
               {:binary, "/",
                [{:binary, "/", [{:identifier, "a"}, {:identifier, "b"}]}, {:identifier, "c"}]}

      assert {:call, [_, {:regex, {"x", "g"}, []}, _]} = shape(expr!("s.replace(/x/g, '')"))
      assert shape(expr!("(a) / 2")) == {:binary, "/", [{:identifier, "a"}, {:number, "2"}]}
    end

    test "templates hold their strings and substitutions" do
      node = expr!("`a${b + 1}c${`d${e}`}`")
      assert node.kind == :template
      assert node.value == ["a", "c", ""]
      assert [%Node{kind: :binary}, %Node{kind: :template, value: ["d", ""]}] = node.children
      assert expr!("`x{}`").value == ["x{}"]
      assert expr!("`${ {a: 1}.a }`").children |> hd() |> Map.get(:kind) == :member
    end

    test "comments and white space are skipped" do
      assert shape(expr!("a /* x */ + // y\n b")) ==
               {:binary, "+", [{:identifier, "a"}, {:identifier, "b"}]}

      assert shape(expr!("\u00A0a\u2003")) == {:identifier, "a"}
    end

    test "characters that start no token" do
      assert error("a # b") == {:unexpected_character, 2, nil}
      assert error(<<"a + ", 0xFF>>) == {:unexpected_character, 4, nil}
    end
  end

  describe "expressions" do
    test "operator precedence and associativity" do
      assert shape(expr!("a + b * c")) ==
               {:binary, "+",
                [{:identifier, "a"}, {:binary, "*", [{:identifier, "b"}, {:identifier, "c"}]}]}

      assert shape(expr!("a - b - c")) ==
               {:binary, "-",
                [{:binary, "-", [{:identifier, "a"}, {:identifier, "b"}]}, {:identifier, "c"}]}

      assert shape(expr!("a ** b ** c")) ==
               {:binary, "**",
                [{:identifier, "a"}, {:binary, "**", [{:identifier, "b"}, {:identifier, "c"}]}]}

      assert shape(expr!("a || b && c")) ==
               {:binary, "||",
                [{:identifier, "a"}, {:binary, "&&", [{:identifier, "b"}, {:identifier, "c"}]}]}

      assert shape(expr!("a ?? b")) == {:binary, "??", [{:identifier, "a"}, {:identifier, "b"}]}
      assert {:binary, "instanceof", _} = shape(expr!("a instanceof B"))
      assert {:binary, "in", _} = shape(expr!("'x' in o"))
      assert {:binary, ">>>", _} = shape(expr!("a >>> 2"))
      assert {:binary, "!==", _} = shape(expr!("a !== b"))
    end

    test "conditional, assignment and sequence" do
      assert {:conditional, [_, _, {:conditional, _}]} = shape(expr!("a ? b : c ? d : e"))

      assert shape(expr!("a = b = c")) ==
               {:assign, "=",
                [{:identifier, "a"}, {:assign, "=", [{:identifier, "b"}, {:identifier, "c"}]}]}

      for op <- ~w(+= -= *= /= %= **= <<= >>= >>>= &= |= ^= &&= ||= ??=) do
        assert {:assign, ^op, _} = shape(expr!("x #{op} 1"))
      end

      assert {:sequence, [_, _, _]} = shape(expr!("a, b, c"))
    end

    test "unary and update operators" do
      assert {:unary, "!", [{:unary, "!", _}]} = shape(expr!("!!a"))
      assert {:unary, "typeof", _} = shape(expr!("typeof a"))
      assert {:unary, "void", _} = shape(expr!("void 0"))
      assert {:unary, "delete", _} = shape(expr!("delete a.b"))
      assert {:update, "++", _} = shape(expr!("++a"))
      assert {:update, {:postfix, "--"}, _} = shape(expr!("a--"))
    end

    test "member access, calls, optional chaining and new" do
      assert shape(expr!("a.b(c)[d]")) ==
               {:index,
                [
                  {:call, [{:member, "b", [{:identifier, "a"}]}, {:identifier, "c"}]},
                  {:identifier, "d"}
                ]}

      assert {:optional, {:member, "b", _}} = shape(expr!("a?.b"))
      assert {:optional, {:call, _}} = shape(expr!("a?.()"))
      assert {:optional, {:index, _}} = shape(expr!("a?.[0]"))
      assert {:conditional, _} = shape(expr!("a?.5:1"))
      assert {:member, "class", _} = shape(expr!("el.class"))
      assert {:new, [{:identifier, "Date"}]} = shape(expr!("new Date"))
      assert {:new, [{:member, "B", _}, {:number, "1"}]} = shape(expr!("new a.B(1)"))
      assert {:call, [{:new, _} | _]} = shape(expr!("new A()()"))
      assert {:call, [_, {:spread, _}]} = shape(expr!("f(...args)"))
      assert {:call, [_, _]} = shape(expr!("f(a,)"))
    end

    test "array and object literals" do
      assert {:array, [{:number, "1"}, nil, {:spread, _}]} = shape(expr!("[1, , ...b]"))
      assert {:array, [{:number, "1"}]} = shape(expr!("[1,]"))
      assert {:array, []} = shape(expr!("[]"))

      assert {:object,
              [
                {:property, :init, [{:identifier, "a"}, {:number, "1"}]},
                {:property, :shorthand, [{:identifier, "b"}, {:identifier, "b"}]},
                {:property, :computed, [{:identifier, "k"}, {:identifier, "v"}]},
                {:property, :init, [{:string, "s"}, _]},
                {:spread, _}
              ]} = shape(expr!("({a: 1, b, [k]: v, 's': 2, ...o})"))

      assert {:property, :init, [{:identifier, "if"}, _]} =
               expr!("({if: 1})") |> shape() |> then(fn {:object, [p]} -> p end)
    end

    test "arrow functions with an expression body" do
      assert {:arrow, [{:identifier, "x"}, {:binary, "*", _}]} = shape(expr!("x => x * 2"))

      assert {:arrow, [{:identifier, "a"}, {:default, _}, {:rest, _}, _]} =
               shape(expr!("(a, b = 1, ...c) => a"))

      assert {:arrow, [_]} = shape(expr!("() => 0"))
      assert {:call, [_, {:arrow, _}]} = shape(expr!("list.map(i => i.id)"))
    end

    test "constructs it does not read" do
      assert error("() => { x }") == {:unsupported_syntax, 6, "arrow_block"}
      assert error("function () {}") == {:unsupported_syntax, 0, "function"}
      assert error("class A {}") == {:unsupported_syntax, 0, "class"}
      assert error("({a() {}})") == {:unsupported_syntax, 3, "method"}
      assert error("({get a() {}})") == {:unsupported_syntax, 2, "method"}
      assert error("([a]) => a") == {:unsupported_syntax, 1, "pattern"}
      assert error("tag`x`") == {:unsupported_syntax, 3, "tagged_template"}
      assert error("new.target") == {:unsupported_syntax, 3, "new.target"}
    end

    test "syntax errors name the token, never its text" do
      assert error("a +") == {:unexpected_end, 3, nil}
      assert error("a b") == {:unexpected_token, 2, "identifier"}
      assert error("a 'secret'") == {:unexpected_token, 2, "string"}
      assert error("(a") == {:unexpected_end, 2, nil}
      assert error("a )") == {:unexpected_token, 2, ")"}
      assert error("") == {:unexpected_end, 0, nil}
      assert error("if") == {:unexpected_token, 0, "if"}
    end

    test "positions" do
      node = expr!("  foo.bar(1, 'x')  ")
      assert {node.offset, node.length} == {2, 15}
      [callee, one, x] = node.children
      assert {callee.offset, callee.length} == {2, 7}
      assert {one.offset, x.offset, x.length} == {10, 13, 3}

      {:error, d} = SdmapJs.parse_expression("a +\n  é *")
      assert {d.line, d.column} == {2, 6}
    end
  end

  describe "statements" do
    defp statements!(text) do
      {:ok, node} = SdmapJs.parse_statements(text)
      Enum.map(node.children, &shape/1)
    end

    test "handlers" do
      assert [{:return, [{:call, _}]}] = statements!("return confirmDelete(this)")
      assert [{:expression_statement, _}, {:expression_statement, _}] = statements!("a(); b()")
      assert [{:expression_statement, _}, {:expression_statement, _}] = statements!("a()\nb()")
      assert [{:expression_statement, _}, {:empty, []}] = statements!("a();;")
      assert [{:return, []}, {:expression_statement, _}] = statements!("return\nfoo()")
      assert [{:return, [{:boolean, false}]}] = statements!("return false;")
      assert [] = statements!("  ")
      assert [] = statements!("// nothing")
    end

    test "declarations" do
      assert [
               {:declaration, "var",
                [{:declarator, "a", [{:number, "1"}]}, {:declarator, "b", []}]}
             ] =
               statements!("var a = 1, b")

      assert [{:declaration, "let", _}, {:declaration, "const", _}] =
               statements!("let x = 1; const y = 2")

      assert [{:expression_statement, [{:identifier, "let"}]}] = statements!("let")
    end

    test "control flow and blocks are not read" do
      for {code, detail} <- [
            {"if (a) b()", "if"},
            {"for (;;) {}", "for"},
            {"while (a) {}", "while"},
            {"try {} catch (e) {}", "try"},
            {"throw e", "throw"},
            {"function f() {}", "function"},
            {"{ a() }", "block"}
          ] do
        assert {:unsupported_syntax, _, ^detail} = error(code, :parse_statements)
      end

      assert {:unsupported_syntax, 4, "pattern"} = error("var {a} = b", :parse_statements)
    end

    test "two statements on a line need a semicolon" do
      assert error("a() b()", :parse_statements) == {:unexpected_token, 4, "identifier"}
    end

    test "postfix operators do not cross a line break" do
      assert [
               {:expression_statement, [{:identifier, "a"}]},
               {:expression_statement, [{:update, "++", _}]}
             ] =
               statements!("a\n++b")
    end

    test "statement positions" do
      {:ok, node} = SdmapJs.parse_statements(" a(); return b ")
      assert {node.offset, node.length} == {1, 13}
      assert [%{offset: 1, length: 4}, %{offset: 6, length: 8}] = node.children
    end
  end

  describe "limits" do
    test "size" do
      assert {:error, %{code: :limit_exceeded, detail: "max_bytes"}} =
               SdmapJs.parse_expression("aaaa", max_bytes: 3)
    end

    test "tokens" do
      assert {:error, %{code: :limit_exceeded, detail: "max_tokens"}} =
               SdmapJs.parse_expression("a + b + c", max_tokens: 4)
    end

    test "depth" do
      deep = String.duplicate("(", 300) <> "a" <> String.duplicate(")", 300)

      assert {:error, %{code: :limit_exceeded, detail: "max_depth"}} =
               SdmapJs.parse_expression(deep)

      assert {:ok, _} = SdmapJs.parse_expression(deep, max_depth: 1000)

      assert {:error, %{code: :limit_exceeded, detail: "max_depth"}} =
               SdmapJs.parse_expression(String.duplicate("!", 500) <> "a")

      assert {:error, %{code: :limit_exceeded}} =
               SdmapJs.parse_expression(
                 String.duplicate("`${", 200) <> String.duplicate("}`", 200)
               )
    end
  end

  test "declared_functions: the top level's function declarations, in order" do
    code = """
    async function load() { if (a) { function inner() {} } }
    var save = function () {}
    let remove = async (id) => fetch(id)
    const show = id => id, count = 2
    const total = (a + b) * 2
    x = function notDeclared() {}
    function confirmDelete(id) { return confirm(`Delete ${id}?`) }; function load() {}
    """

    assert SdmapJs.declared_functions(code) ==
             {:ok, ["load", "save", "remove", "show", "confirmDelete"]}

    assert {:ok, []} = SdmapJs.declared_functions("")

    assert {:error, %{code: :unterminated_string}} =
             SdmapJs.declared_functions("function a() { 'b }")

    assert {:error, %{code: :limit_exceeded, detail: "max_bytes"}} =
             SdmapJs.declared_functions("function a() {}", max_bytes: 4)
  end

  test "Tree" do
    assert Tree.path(expr!("a.b.c")) == "a.b.c"
    assert Tree.path(expr!("a?.b")) == nil
    assert Tree.path(expr!("this.b")) == nil
    assert Tree.callee(expr!("a.b(1)")) == "a.b"
    assert Tree.callee(expr!("a().b()")) == nil
    assert Tree.callee(expr!("a")) == nil
    assert Tree.arguments(expr!("f(1, 2)")) |> length() == 2
    assert Tree.arguments(expr!("x")) == []
    assert Tree.constant_string(expr!("'/a'")) == "/a"
    assert Tree.constant_string(expr!("`/a/${b}`")) == nil
  end
end
