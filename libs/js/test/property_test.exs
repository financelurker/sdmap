# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.PropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJs.Node

  @pieces [
    "a",
    "b",
    "owner",
    "confirmDelete",
    "this",
    "null",
    "true",
    "new",
    "return",
    "var",
    "let",
    "if",
    "function",
    "=>",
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
    ";",
    "=",
    "==",
    "===",
    "+=",
    "&&=",
    "??",
    "||",
    "&&",
    "!",
    "~",
    "+",
    "-",
    "*",
    "**",
    "/",
    "%",
    "<",
    ">>>",
    "++",
    "--",
    "...",
    "typeof",
    "in",
    "'",
    "\"",
    "`",
    "${",
    "'x'",
    "\"y\"",
    "`t${a}`",
    "/re/g",
    "0",
    "1.5",
    "0x1F",
    "10n",
    "1e",
    "\\u0061",
    "\\",
    "//c\n",
    "/*c*/",
    "/*",
    " ",
    "\n",
    "\t",
    "é",
    "\u2028",
    "#",
    "@",
    <<0xFF>>
  ]

  # The nodes of a tree, `nil` holes left out.
  defp preorder(%Node{} = node),
    do: [node | Enum.flat_map(node.children, &if(&1, do: preorder(&1), else: []))]

  defp checked(text, result) do
    case result do
      {:ok, node} ->
        for n <- preorder(node) do
          assert n.offset >= 0 and n.length >= 0
          assert n.offset + n.length <= byte_size(text)
        end

      {:error, d} ->
        assert is_atom(d.code)
        assert d.offset >= 0 and d.offset <= byte_size(text)
        assert d.line >= 1 and d.column >= 1
        assert d.detail == nil or is_binary(d.detail)
    end
  end

  property "pieces of JavaScript never raise, stay in the input and give the same result" do
    check all(parts <- list_of(member_of(@pieces), max_length: 30)) do
      text = Enum.join(parts)

      for fun <- [:parse_expression, :parse_statements] do
        result = apply(SdmapJs, fun, [text])
        checked(text, result)
        assert apply(SdmapJs, fun, [text]) == result
      end
    end
  end

  property "any bytes never raise" do
    check all(bytes <- binary(max_length: 200)) do
      checked(bytes, SdmapJs.parse_expression(bytes))
      checked(bytes, SdmapJs.parse_statements(bytes))
    end
  end

  property "a printed tree parses to the same tree" do
    check all(tree <- expression()) do
      text = print(tree)
      assert {:ok, node} = SdmapJs.parse_expression(text), text
      assert shape(node) == tree, text
    end
  end

  ## Trees: a compact form without positions, and a printer

  defp expression do
    tree(leaf(), fn child ->
      one_of([
        tuple(
          {constant(:binary),
           member_of(~w(+ - * / % ** && || ?? == === != < >= << >>> & | ^ in instanceof)), child,
           child}
        ),
        tuple({constant(:unary), member_of(~w(! - + ~ typeof void)), child}),
        tuple({constant(:conditional), child, child, child}),
        tuple({constant(:assign), member_of(~w(= += **= ??= ||=)), name(), child}),
        tuple({constant(:member), child, name()}),
        tuple({constant(:index), child, child}),
        tuple({constant(:call), child, list_of(child, max_length: 3)}),
        tuple({constant(:array), list_of(child, max_length: 3)}),
        tuple({constant(:object), list_of(tuple({name(), child}), max_length: 3)}),
        tuple({constant(:arrow), name(), child}),
        tuple({constant(:template), child})
      ])
    end)
  end

  defp leaf do
    one_of([
      map(name(), &{:identifier, &1}),
      map(member_of(~w(0 7 1.5 0x2A 3n)), &{:number, &1}),
      map(string(:alphanumeric, max_length: 5), &{:string, &1}),
      constant(:this),
      constant(:null)
    ])
  end

  defp name, do: member_of(~w(a b owner $el _x save))

  defp print({:identifier, n}), do: n
  defp print({:number, n}), do: n
  defp print({:string, s}), do: "'" <> s <> "'"
  defp print(:this), do: "this"
  defp print(:null), do: "null"
  defp print({:binary, op, l, r}), do: "(#{print(l)} #{op} #{print(r)})"
  defp print({:unary, op, e}), do: "(#{op} #{print(e)})"
  defp print({:conditional, a, b, c}), do: "(#{print(a)} ? #{print(b)} : #{print(c)})"
  defp print({:assign, op, n, e}), do: "(#{n} #{op} #{print(e)})"
  defp print({:member, e, n}), do: "(#{print(e)}).#{n}"
  defp print({:index, e, i}), do: "(#{print(e)})[#{print(i)}]"
  defp print({:call, e, args}), do: "(#{print(e)})(#{Enum.map_join(args, ", ", &print/1)})"
  defp print({:array, items}), do: "[#{Enum.map_join(items, ", ", &print/1)}]"

  defp print({:object, props}),
    do: "({#{Enum.map_join(props, ", ", fn {k, v} -> "#{k}: #{print(v)}" end)}})"

  defp print({:arrow, p, body}), do: "((#{p}) => #{print(body)})"
  defp print({:template, e}), do: "`<${#{print(e)}}>`"

  defp shape(%Node{kind: :identifier, value: n}), do: {:identifier, n}
  defp shape(%Node{kind: :number, value: n}), do: {:number, n}
  defp shape(%Node{kind: :string, value: s}), do: {:string, s}
  defp shape(%Node{kind: :this}), do: :this
  defp shape(%Node{kind: :null}), do: :null

  defp shape(%Node{kind: :binary, value: op, children: [l, r]}),
    do: {:binary, op, shape(l), shape(r)}

  defp shape(%Node{kind: :unary, value: op, children: [e]}), do: {:unary, op, shape(e)}

  defp shape(%Node{kind: :conditional, children: [a, b, c]}),
    do: {:conditional, shape(a), shape(b), shape(c)}

  defp shape(%Node{kind: :assign, value: op, children: [%Node{value: n}, e]}),
    do: {:assign, op, n, shape(e)}

  defp shape(%Node{kind: :member, value: n, children: [e]}), do: {:member, shape(e), n}
  defp shape(%Node{kind: :index, children: [e, i]}), do: {:index, shape(e), shape(i)}

  defp shape(%Node{kind: :call, children: [e | args]}),
    do: {:call, shape(e), Enum.map(args, &shape/1)}

  defp shape(%Node{kind: :array, children: items}), do: {:array, Enum.map(items, &shape/1)}

  defp shape(%Node{kind: :object, children: props}),
    do: {:object, Enum.map(props, fn %Node{children: [k, v]} -> {k.value, shape(v)} end)}

  defp shape(%Node{kind: :arrow, children: [%Node{value: p}, body]}), do: {:arrow, p, shape(body)}
  defp shape(%Node{kind: :template, value: ["<", ">"], children: [e]}), do: {:template, shape(e)}
end
