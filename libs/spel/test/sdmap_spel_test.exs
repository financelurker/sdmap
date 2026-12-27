# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpelTest do
  use ExUnit.Case, async: true

  alias SdmapSpel.{Node, Tree}

  doctest SdmapSpel
  doctest SdmapSpel.Tree

  # The tree as nested tuples, without positions: `{kind, value, children}`.
  defp shape(nil), do: nil

  defp shape(%Node{kind: kind, value: value, children: [], null_safe: false}),
    do: {kind, value}

  defp shape(%Node{kind: kind, value: value, children: children, null_safe: safe}) do
    base = {kind, value, Enum.map(children, &shape/1)}
    if safe, do: Tuple.insert_at(base, 3, :null_safe), else: base
  end

  defp parse!(text) do
    {:ok, node} = SdmapSpel.parse(text)
    shape(node)
  end

  defp error(text) do
    {:error, d} = SdmapSpel.parse(text)
    {d.code, d.offset, d.detail}
  end

  describe "literals" do
    test "numbers keep their text" do
      assert parse!("42") == {:int, "42"}
      assert parse!("0x1F") == {:int, "0x1F"}
      assert parse!("10L") == {:long, "10L"}
      assert parse!("0xFFl") == {:long, "0xFFl"}
      assert parse!("1.5") == {:real, "1.5"}
      assert parse!("6.0221415E+23") == {:real, "6.0221415E+23"}
      assert parse!("2e3") == {:real, "2e3"}
      assert parse!("3f") == {:real, "3f"}
      assert parse!("1.5D") == {:real, "1.5D"}
    end

    test "strings undo doubled quotes" do
      assert parse!("'Hello World'") == {:string, "Hello World"}
      assert parse!("'it''s'") == {:string, "it's"}
      assert parse!(~s("say ""hi""")) == {:string, ~s(say "hi")}
      assert parse!("'grüße'") == {:string, "grüße"}
    end

    test "booleans and null, in any case" do
      assert parse!("true") == {:boolean, true}
      assert parse!("FALSE") == {:boolean, false}
      assert parse!("null") == {:null, nil}
    end
  end

  describe "properties, methods and chains" do
    test "a chain of properties" do
      assert parse!("placeOfBirth.city") ==
               {:compound, nil, [{:property, "placeOfBirth"}, {:property, "city"}]}
    end

    test "methods with arguments" do
      assert parse!("'abc'.substring(1, 3)") ==
               {:compound, nil,
                [{:string, "abc"}, {:method, "substring", [{:int, "1"}, {:int, "3"}]}]}

      assert parse!("isMember('Mihajlo Pupin')") ==
               {:method, "isMember", [{:string, "Mihajlo Pupin"}]}
    end

    test "indexers" do
      assert parse!("inventions[3]") ==
               {:compound, nil, [{:property, "inventions"}, {:indexer, nil, [{:int, "3"}]}]}

      assert parse!("officers['president'].name") ==
               {:compound, nil,
                [
                  {:property, "officers"},
                  {:indexer, nil, [{:string, "president"}]},
                  {:property, "name"}
                ]}
    end

    test "safe navigation" do
      assert parse!("placeOfBirth?.city") ==
               {:compound, nil,
                [{:property, "placeOfBirth"}, {:property, "city", [], :null_safe}]}
    end

    test "variables, functions, beans and types" do
      assert parse!("#newName") == {:variable, "newName"}
      assert parse!("#this") == {:variable, "this"}
      assert parse!("#reverse('x')") == {:function, "reverse", [{:string, "x"}]}
      assert parse!("@orderService") == {:bean, {"@", "orderService"}}
      assert parse!("&factory") == {:bean, {"&", "factory"}}
      assert parse!("@'my bean'") == {:bean, {"@", "my bean"}}

      assert parse!("T(java.lang.Math).random()") ==
               {:compound, nil, [{:type, "java.lang.Math"}, {:method, "random"}]}

      assert parse!("T(String[])") == {:type, "String[]"}
      assert parse!("T") == {:property, "T"}
    end

    test "constructors and arrays" do
      assert parse!("new org.spring.Inventor('Tesla', 'Serbian')") ==
               {:constructor, "org.spring.Inventor", [{:string, "Tesla"}, {:string, "Serbian"}]}

      assert parse!("new int[4]") == {:array, "int", [{:int, "4"}]}

      assert parse!("new int[]{1, 2}") ==
               {:array, "int", [nil, {:list, nil, [{:int, "1"}, {:int, "2"}]}]}
    end

    test "inline lists and maps" do
      assert parse!("{1, 2}") == {:list, nil, [{:int, "1"}, {:int, "2"}]}
      assert parse!("{}") == {:list, nil}
      assert parse!("{:}") == {:map, nil}

      assert parse!("{name: 'Nikola', dob: '10-July-1856'}") ==
               {:map, nil,
                [
                  {:property, "name"},
                  {:string, "Nikola"},
                  {:property, "dob"},
                  {:string, "10-July-1856"}
                ]}
    end

    test "selection and projection" do
      assert parse!("members.?[nationality == 'Serbian']") ==
               {:compound, nil,
                [
                  {:property, "members"},
                  {:selection, :all,
                   [{:op, "==", [{:property, "nationality"}, {:string, "Serbian"}]}]}
                ]}

      assert parse!("map.^[value < 27]") |> elem(2) |> List.last() |> elem(1) == :first
      assert parse!("map.$[value < 27]") |> elem(2) |> List.last() |> elem(1) == :last

      assert parse!("members.![placeOfBirth.city]") ==
               {:compound, nil,
                [
                  {:property, "members"},
                  {:projection, nil,
                   [{:compound, nil, [{:property, "placeOfBirth"}, {:property, "city"}]}]}
                ]}
    end
  end

  describe "operators" do
    test "precedence and associativity" do
      assert parse!("1 + 2 * 3") ==
               {:op, "+", [{:int, "1"}, {:op, "*", [{:int, "2"}, {:int, "3"}]}]}

      assert parse!("1 - 2 - 3") ==
               {:op, "-", [{:op, "-", [{:int, "1"}, {:int, "2"}]}, {:int, "3"}]}

      assert parse!("a or b and c") ==
               {:op, "or", [{:property, "a"}, {:op, "and", [{:property, "b"}, {:property, "c"}]}]}

      assert parse!("2 ^ 3 * 4") ==
               {:op, "*", [{:op, "^", [{:int, "2"}, {:int, "3"}]}, {:int, "4"}]}
    end

    test "textual operators have one name" do
      assert parse!("a eq b") == parse!("a == b")
      assert parse!("a ne b") == parse!("a != b")
      assert parse!("a lt b") == parse!("a < b")
      assert parse!("a LE b") == parse!("a <= b")
      assert parse!("a gt b") == parse!("a > b")
      assert parse!("a ge b") == parse!("a >= b")
      assert parse!("a div b") == parse!("a / b")
      assert parse!("a mod b") == parse!("a % b")
      assert parse!("a && b") == parse!("a and b")
      assert parse!("a || b") == parse!("a or b")
      assert parse!("!a") == parse!("not a")
    end

    test "relational keywords" do
      assert parse!("'xyz' instanceof T(Integer)") ==
               {:op, "instanceof", [{:string, "xyz"}, {:type, "Integer"}]}

      assert parse!("'5.00' matches '^-?\\d+$'") |> elem(1) == "matches"
      assert parse!("1 between {1, 5}") |> elem(1) == "between"
    end

    test "unary, increment and decrement" do
      assert parse!("-5") == {:op, "-", [{:int, "5"}]}
      assert parse!("!!a") == {:op, "not", [{:op, "not", [{:property, "a"}]}]}
      assert parse!("++i") == {:op, "++", [{:property, "i"}]}
      assert parse!("i--") == {:op, "x--", [{:property, "i"}]}
    end

    test "ternary, elvis and assignment" do
      assert parse!("a ? 'x' : 'y'") ==
               {:ternary, nil, [{:property, "a"}, {:string, "x"}, {:string, "y"}]}

      assert parse!("name ?: 'Unknown'") ==
               {:elvis, nil, [{:property, "name"}, {:string, "Unknown"}]}

      assert parse!("name = 'Aleksandar'") ==
               {:assign, nil, [{:property, "name"}, {:string, "Aleksandar"}]}
    end

    test "parentheses" do
      assert parse!("(1 + 2) * 3") ==
               {:op, "*", [{:op, "+", [{:int, "1"}, {:int, "2"}]}, {:int, "3"}]}
    end

    test "a name that looks like an operator" do
      assert parse!("not.x") == {:compound, nil, [{:property, "not"}, {:property, "x"}]}
    end
  end

  describe "placeholders" do
    test "inside an expression" do
      assert parse!("${app.timeout:30} * 1000") ==
               {:op, "*", [{:placeholder, {"app.timeout", "30"}}, {:int, "1000"}]}

      assert parse!("${a}") == {:placeholder, {"a", nil}}
    end

    test "can be turned off" do
      assert {:error, %{code: :unexpected_character}} =
               SdmapSpel.parse("${a}", placeholders: false)
    end
  end

  describe "positions" do
    test "nodes cover their source" do
      text = "owner.pets.?[age > 2].size()"
      {:ok, node} = SdmapSpel.parse(text)

      slices =
        Tree.walk(node, [], fn n, acc -> [binary_part(text, n.offset, n.length) | acc] end)
        |> Enum.reverse()

      assert slices == [
               text,
               "owner",
               "pets",
               ".?[age > 2]" |> String.trim_leading("."),
               "age > 2",
               "age",
               "2",
               "size()"
             ]
    end

    test "diagnostics carry line and column" do
      {:error, d} = SdmapSpel.parse("a +\n  * b")
      assert {d.code, d.line, d.column, d.detail} == {:unexpected_token, 2, 3, "*"}
    end
  end

  describe "errors" do
    test "syntax errors name what was found, never the text" do
      assert error("") == {:empty_expression, 0, nil}
      assert error("a b") == {:unexpected_token, 2, "identifier"}
      assert error("'secret") == {:unterminated_string, 0, nil}
      assert error("f(1,") == {:unexpected_end, 4, nil}
      assert error("a.") == {:expected_name, 2, "end"}
      assert error("(a") == {:expected_token, 2, "rparen"}
      assert error("a ~ b") == {:unexpected_character, 2, nil}
      assert error("${a") == {:unclosed_placeholder, 0, nil}
      assert error("@ 'x") == {:unterminated_string, 2, nil}
    end

    test "limits" do
      deep = String.duplicate("(", 200) <> "1" <> String.duplicate(")", 200)
      assert {:limit_exceeded, _, "max_depth"} = error(deep)

      assert {:error, %{code: :limit_exceeded, detail: "max_bytes"}} =
               SdmapSpel.parse("1 + 1", max_bytes: 3)

      assert {:error, %{code: :limit_exceeded, detail: "max_tokens"}} =
               SdmapSpel.parse("1 + 1", max_tokens: 2)

      assert {:error, %{code: :limit_exceeded, detail: "max_depth"}} =
               SdmapSpel.parse(String.duplicate("-", 300) <> "1")
    end
  end

  describe "templates" do
    test "text, expressions and placeholders" do
      text = "Hi \#{user.name}! ${app.greeting:Hello ${user}}"
      {:ok, t} = SdmapSpel.parse_template(text)
      assert t.diagnostics == []

      assert [
               %{kind: :text, text: "Hi ", offset: 0, length: 3},
               %{kind: :expression, node: node, offset: 3, length: 12},
               %{kind: :text, text: "! "},
               %{kind: :placeholder, key: "app.greeting", default: default}
             ] = t.parts

      assert binary_part(text, node.offset, node.length) == "user.name"

      assert [%{kind: :text, text: "Hello "}, %{kind: :placeholder, key: "user", default: nil}] =
               default
    end

    test "braces and quotes inside an expression" do
      {:ok, t} = SdmapSpel.parse_template("\#{ {1, 2}.size() + '}'.length() }")
      assert [%{kind: :expression, node: %Node{kind: :op}}] = t.parts
    end

    test "a placeholder inside an expression" do
      {:ok, t} = SdmapSpel.parse_template("\#{${app.timeout:30} * 1000}")
      assert [%{kind: :expression, node: %Node{kind: :op, children: [ph, _]}}] = t.parts
      assert ph.kind == :placeholder
    end

    test "broken expressions are diagnostics, and the rest is read" do
      {:ok, t} = SdmapSpel.parse_template("a \#{1 +} b \#{c}")
      assert Enum.map(t.parts, & &1.kind) == [:text, :invalid, :text, :expression]
      assert [%{code: :unexpected_end, offset: 7}] = t.diagnostics

      {:ok, t} = SdmapSpel.parse_template("x \#{open")
      assert Enum.map(t.parts, & &1.kind) == [:text, :invalid]
      assert [%{code: :unclosed_expression, offset: 2}] = t.diagnostics
    end

    test "other delimiters and no placeholders" do
      {:ok, t} =
        SdmapSpel.parse_template("[[a]] ${b}", prefix: "[[", suffix: "]]", placeholders: false)

      assert Enum.map(t.parts, & &1.kind) == [:expression, :text]
    end

    test "too large" do
      assert {:error, %{code: :limit_exceeded}} = SdmapSpel.parse_template("abc", max_bytes: 2)
    end
  end

  describe "references" do
    test "calls/1 finds the methods with the steps before them" do
      calls = fn text ->
        {:ok, node} = SdmapSpel.parse(text)
        Tree.calls(node)
      end

      assert calls.("@b.a(1).c().d") == [
               {[bean: "b"], "a", 1},
               {[{:bean, "b"}, {:method, "a", 1}], "c", 0}
             ]

      assert calls.("T(a.B).k(#x?.y(), new a.C().z())") == [
               {[type: "a.B"], "k", 2},
               {[variable: "x"], "y", 0},
               {[new: "a.C"], "z", 0}
             ]

      assert calls.("list.?[ok(@b.a())].size() + #a[0].k()") == [
               {[:other], "ok", 1},
               {[bean: "b"], "a", 0},
               {[{:property, "list"}, :other], "size", 0},
               {[{:variable, "a"}, :other], "k", 0}
             ]

      assert calls.("'@b.a()'") == []
    end

    test "roots, not steps or items" do
      {:ok, node} = SdmapSpel.parse("owner.pets.?[age > minAge].![name] + #x + ${p}")

      assert Tree.references(node) == [
               {:placeholder, "p"},
               {:property, "owner"},
               {:variable, "x"}
             ]
    end

    test "arguments are read from the root" do
      {:ok, node} = SdmapSpel.parse("helper.format(owner.lastName, new java.util.Date())")

      assert Tree.references(node) == [
               {:property, "helper"},
               {:property, "owner"},
               {:type, "java.util.Date"}
             ]
    end
  end
end
