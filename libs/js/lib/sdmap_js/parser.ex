# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser do
  @moduledoc false
  # A Pratt parser over the tokens of `SdmapJs.Lexer`. Throws
  # `{:js, code, offset, detail}` on input it cannot parse.

  alias SdmapJs.Node

  @assign_ops ~w(= += -= *= /= %= **= <<= >>= >>>= &= |= ^= &&= ||= ??=)

  # Binding powers of the binary operators, and `:right` for `**`.
  @binary %{
    "??" => 1,
    "||" => 2,
    "&&" => 3,
    "|" => 4,
    "^" => 5,
    "&" => 6,
    "==" => 7,
    "!=" => 7,
    "===" => 7,
    "!==" => 7,
    "<" => 8,
    ">" => 8,
    "<=" => 8,
    ">=" => 8,
    "instanceof" => 8,
    "in" => 8,
    "<<" => 9,
    ">>" => 9,
    ">>>" => 9,
    "+" => 10,
    "-" => 10,
    "*" => 11,
    "/" => 11,
    "%" => 11,
    "**" => 12
  }

  @unary_puncts ~w(! - + ~)
  @unary_keywords ~w(typeof void delete)
  @unsupported_statements ~w(if for while do switch try throw function class break continue
                             with debugger import export)

  @doc false
  @spec expression([SdmapJs.Lexer.token()], pos_integer()) :: Node.t()
  def expression(tokens, max_depth) do
    {node, rest} = sequence(tokens, {max_depth, 0})
    expect_eof(rest)
    node
  end

  @doc false
  @spec statements([SdmapJs.Lexer.token()], pos_integer()) :: Node.t()
  def statements(tokens, max_depth) do
    {list, end_at} = statement_list(tokens, {max_depth, 0}, [])

    case list do
      [] -> %Node{kind: :statements, offset: end_at, length: 0}
      [first | _] -> node(:statements, nil, first.offset, end_at, list)
    end
  end

  ## Statements

  defp statement_list([{:eof, _, at, _, _}], _d, acc), do: {Enum.reverse(acc), at_end(acc, at)}

  defp statement_list(tokens, d, acc) do
    {statement, rest} = statement(tokens, d)
    statement_list(rest, d, [statement | acc])
  end

  defp at_end([], at), do: at
  defp at_end([last | _], _at), do: last.offset + last.length

  defp statement([{:punct, ";", at, 1, _} | rest], _d),
    do: {%Node{kind: :empty, offset: at, length: 1}, rest}

  defp statement([{:keyword, "return", at, len, _} | rest], d) do
    case rest do
      [{type, _, _, _, nl} | _] when type == :eof or nl ->
        {%Node{kind: :return, offset: at, length: len}, rest}

      [{:punct, p, _, _, _} | _] when p in [";", "}"] ->
        end_statement(%Node{kind: :return, offset: at, length: len}, rest)

      _ ->
        {value, rest} = sequence(rest, d)
        end_statement(node(:return, nil, at, finish(value), [value]), rest)
    end
  end

  defp statement([{:keyword, kind, at, _, _} | rest], d) when kind in ["var", "const"],
    do: declaration(kind, at, rest, d)

  defp statement([{:identifier, "let", at, _, _} | [{:identifier, _, _, _, _} | _] = rest], d),
    do: declaration("let", at, rest, d)

  defp statement([{:keyword, k, at, _, _} | _], _d) when k in @unsupported_statements,
    do: throw({:js, :unsupported_syntax, at, k})

  defp statement([{:punct, "{", at, _, _} | _], _d),
    do: throw({:js, :unsupported_syntax, at, "block"})

  defp statement(tokens, d) do
    {expr, rest} = sequence(tokens, d)
    end_statement(node(:expression_statement, nil, expr.offset, finish(expr), [expr]), rest)
  end

  defp declaration(kind, at, tokens, d) do
    {declarators, rest} = declarators(tokens, d, [])
    last = List.last(declarators)
    end_statement(node(:declaration, kind, at, finish(last), declarators), rest)
  end

  defp declarators([{:identifier, name, at, len, _} | rest], d, acc) do
    {declarator, rest} =
      case rest do
        [{:punct, "=", _, _, _} | rest] ->
          {init, rest} = assignment(rest, d)
          {node(:declarator, name, at, finish(init), [init]), rest}

        _ ->
          {%Node{kind: :declarator, value: name, offset: at, length: len}, rest}
      end

    case rest do
      [{:punct, ",", _, _, _} | rest] -> declarators(rest, d, [declarator | acc])
      _ -> {Enum.reverse([declarator | acc]), rest}
    end
  end

  defp declarators([{:punct, p, at, _, _} | _], _d, _acc) when p in ["[", "{"],
    do: throw({:js, :unsupported_syntax, at, "pattern"})

  defp declarators([token | _], _d, _acc), do: unexpected(token)

  # A statement ends at `;`, at the end, before `}`, or before a token on
  # a new line (automatic semicolon insertion, simplified).
  defp end_statement(statement, [{:punct, ";", at, 1, _} | rest]),
    do: {%{statement | length: at + 1 - statement.offset}, rest}

  defp end_statement(statement, [{:eof, _, _, _, _}] = rest), do: {statement, rest}
  defp end_statement(statement, [{_, _, _, _, true} | _] = rest), do: {statement, rest}
  defp end_statement(_statement, [token | _]), do: unexpected(token)

  ## Expressions

  defp sequence(tokens, d) do
    {first, rest} = assignment(tokens, d)

    case rest do
      [{:punct, ",", _, _, _} | _] ->
        {list, rest} = more(rest, d, [first])
        {node(:sequence, nil, first.offset, finish(List.last(list)), list), rest}

      _ ->
        {first, rest}
    end
  end

  defp more([{:punct, ",", _, _, _} | rest], d, acc) do
    {next, rest} = assignment(rest, d)
    more(rest, d, [next | acc])
  end

  defp more(rest, _d, acc), do: {Enum.reverse(acc), rest}

  defp assignment(tokens, d) do
    d = deeper(d, tokens)

    cond do
      single_arrow?(tokens) ->
        [{:identifier, name, at, len, _}, _arrow | rest] = tokens
        arrow([%Node{kind: :identifier, value: name, offset: at, length: len}], at, rest, d)

      paren_arrow?(tokens) ->
        [{:punct, "(", at, _, _} | rest] = tokens
        {params, rest} = params(rest, d, [])
        [_arrow | rest] = rest
        arrow(params, at, rest, d)

      true ->
        {left, rest} = conditional(tokens, d)

        case rest do
          [{:punct, op, _, _, _} | rest] when op in @assign_ops ->
            {right, rest} = assignment(rest, d)
            {node(:assign, op, left.offset, finish(right), [left, right]), rest}

          _ ->
            {left, rest}
        end
    end
  end

  defp single_arrow?([{:identifier, _, _, _, _}, {:punct, "=>", _, _, false} | _]), do: true
  defp single_arrow?(_), do: false

  defp paren_arrow?([{:punct, "(", _, _, _} | rest]) do
    case after_close(rest, 0) do
      [{:punct, "=>", _, _, false} | _] -> true
      _ -> false
    end
  end

  defp paren_arrow?(_), do: false

  # The tokens after the `)` that closes an open `(`.
  defp after_close([{:eof, _, _, _, _}] = rest, _depth), do: rest
  defp after_close([{:punct, ")", _, _, _} | rest], 0), do: rest

  defp after_close([{:punct, p, _, _, _} | rest], depth) when p in ["(", "[", "{"],
    do: after_close(rest, depth + 1)

  defp after_close([{:punct, p, _, _, _} | rest], depth) when p in [")", "]", "}"],
    do: after_close(rest, depth - 1)

  defp after_close([_ | rest], depth), do: after_close(rest, depth)

  defp params([{:punct, ")", _, _, _} | rest], _d, acc), do: {Enum.reverse(acc), rest}

  defp params(tokens, d, acc) do
    {param, rest} = param(tokens, d)

    case rest do
      [{:punct, ",", _, _, _} | rest] -> params(rest, d, [param | acc])
      [{:punct, ")", _, _, _} | rest] -> {Enum.reverse([param | acc]), rest}
      [token | _] -> unexpected(token)
    end
  end

  defp param([{:punct, "...", at, _, _}, {:identifier, name, i_at, len, _} | rest], _d) do
    id = %Node{kind: :identifier, value: name, offset: i_at, length: len}
    {node(:rest, nil, at, finish(id), [id]), rest}
  end

  defp param([{:identifier, name, at, len, _} | rest], d) do
    id = %Node{kind: :identifier, value: name, offset: at, length: len}

    case rest do
      [{:punct, "=", _, _, _} | rest] ->
        {default, rest} = assignment(rest, d)
        {node(:default, nil, at, finish(default), [id, default]), rest}

      _ ->
        {id, rest}
    end
  end

  defp param([{:punct, p, at, _, _} | _], _d) when p in ["[", "{"],
    do: throw({:js, :unsupported_syntax, at, "pattern"})

  defp param([token | _], _d), do: unexpected(token)

  defp arrow(_params, _at, [{:punct, "{", at, _, _} | _], _d),
    do: throw({:js, :unsupported_syntax, at, "arrow_block"})

  defp arrow(params, at, tokens, d) do
    {body, rest} = assignment(tokens, d)
    {node(:arrow, nil, at, finish(body), params ++ [body]), rest}
  end

  defp conditional(tokens, d) do
    {test, rest} = binary(tokens, 0, d)

    case rest do
      [{:punct, "?", _, _, _} | rest] ->
        {yes, rest} = assignment(rest, d)
        rest = expect(rest, ":")
        {no, rest} = assignment(rest, d)
        {node(:conditional, nil, test.offset, finish(no), [test, yes, no]), rest}

      _ ->
        {test, rest}
    end
  end

  defp binary(tokens, min, d) do
    {left, rest} = unary(tokens, d)
    binary_loop(left, rest, min, d)
  end

  defp binary_loop(left, [{type, op, _, _, _} | after_op] = rest, min, d)
       when type in [:punct, :keyword] and is_map_key(@binary, op) do
    bp = Map.fetch!(@binary, op)

    if bp >= min do
      next_min = if op == "**", do: bp, else: bp + 1
      {right, rest} = binary(after_op, next_min, deeper(d, after_op))
      binary_loop(node(:binary, op, left.offset, finish(right), [left, right]), rest, min, d)
    else
      {left, rest}
    end
  end

  defp binary_loop(left, rest, _min, _d), do: {left, rest}

  defp unary([{:punct, op, at, _, _} | rest], d) when op in @unary_puncts do
    {operand, rest} = unary(rest, deeper(d, rest))
    {node(:unary, op, at, finish(operand), [operand]), rest}
  end

  defp unary([{:keyword, op, at, _, _} | rest], d) when op in @unary_keywords do
    {operand, rest} = unary(rest, deeper(d, rest))
    {node(:unary, op, at, finish(operand), [operand]), rest}
  end

  defp unary([{:punct, op, at, _, _} | rest], d) when op in ["++", "--"] do
    {operand, rest} = unary(rest, deeper(d, rest))
    {node(:update, op, at, finish(operand), [operand]), rest}
  end

  defp unary(tokens, d) do
    {operand, rest} = call_member(tokens, d)

    case rest do
      [{:punct, op, at, len, false} | rest] when op in ["++", "--"] ->
        {node(:update, {:postfix, op}, operand.offset, at + len, [operand]), rest}

      _ ->
        {operand, rest}
    end
  end

  defp call_member(tokens, d) do
    {base, rest} = new_or_primary(tokens, d)
    chain(base, rest, d, true)
  end

  defp new_or_primary([{:keyword, "new", at, _, _} | rest], d) do
    case rest do
      [{:punct, ".", dot, _, _} | _] ->
        throw({:js, :unsupported_syntax, dot, "new.target"})

      _ ->
        {callee, rest} = new_or_primary(rest, deeper(d, rest))
        {callee, rest} = chain(callee, rest, d, false)

        case rest do
          [{:punct, "(", _, _, _} | rest] ->
            {args, close, rest} = arguments(rest, d)
            {node(:new, nil, at, close, [callee | args]), rest}

          _ ->
            {node(:new, nil, at, finish(callee), [callee]), rest}
        end
    end
  end

  defp new_or_primary(tokens, d), do: primary(tokens, d)

  # Member accesses, and with `calls?`, calls, after `base`.
  defp chain(base, [{:punct, ".", _, _, _} | rest], d, calls?) do
    {name, end_at, rest} = property_name(rest)
    chain(node(:member, name, base.offset, end_at, [base]), rest, d, calls?)
  end

  defp chain(base, [{:punct, "?.", _, _, _} | rest], d, true) do
    case rest do
      [{:punct, "(", _, _, _} | rest] ->
        {args, close, rest} = arguments(rest, d)

        chain(
          %{node(:call, nil, base.offset, close, [base | args]) | optional: true},
          rest,
          d,
          true
        )

      [{:punct, "[", _, _, _} | rest] ->
        {index, rest} = sequence(rest, deeper(d, rest))
        {close, rest} = closing(rest, "]")

        chain(
          %{node(:index, nil, base.offset, close, [base, index]) | optional: true},
          rest,
          d,
          true
        )

      _ ->
        {name, end_at, rest} = property_name(rest)
        chain(%{node(:member, name, base.offset, end_at, [base]) | optional: true}, rest, d, true)
    end
  end

  defp chain(base, [{:punct, "[", _, _, _} | rest], d, calls?) do
    {index, rest} = sequence(rest, deeper(d, rest))
    {close, rest} = closing(rest, "]")
    chain(node(:index, nil, base.offset, close, [base, index]), rest, d, calls?)
  end

  defp chain(base, [{:punct, "(", _, _, _} | rest], d, true) do
    {args, close, rest} = arguments(rest, d)
    chain(node(:call, nil, base.offset, close, [base | args]), rest, d, true)
  end

  defp chain(_base, [{:template, _, at, _, _} | _], _d, _calls?),
    do: throw({:js, :unsupported_syntax, at, "tagged_template"})

  defp chain(base, rest, _d, _calls?), do: {base, rest}

  # After `.` or `?.`: a name, reserved words included.
  defp property_name([{type, name, at, len, _} | rest]) when type in [:identifier, :keyword],
    do: {name, at + len, rest}

  defp property_name([token | _]), do: unexpected(token)

  # Arguments after `(`: the nodes, where the `)` ends, and the rest.
  defp arguments([{:punct, ")", at, 1, _} | rest], _d), do: {[], at + 1, rest}

  defp arguments(tokens, d), do: arguments(tokens, deeper(d, tokens), [])

  defp arguments(tokens, d, acc) do
    {arg, rest} = element(tokens, d)

    case rest do
      [{:punct, ",", _, _, _}, {:punct, ")", at, 1, _} | rest] ->
        {Enum.reverse([arg | acc]), at + 1, rest}

      [{:punct, ",", _, _, _} | rest] ->
        arguments(rest, d, [arg | acc])

      [{:punct, ")", at, 1, _} | rest] ->
        {Enum.reverse([arg | acc]), at + 1, rest}

      [token | _] ->
        unexpected(token)
    end
  end

  # An argument or array element: an expression, or `...` and one.
  defp element([{:punct, "...", at, _, _} | rest], d) do
    {operand, rest} = assignment(rest, d)
    {node(:spread, nil, at, finish(operand), [operand]), rest}
  end

  defp element(tokens, d), do: assignment(tokens, d)

  ## Primary expressions

  defp primary([{:identifier, name, at, len, _} | rest], _d),
    do: {%Node{kind: :identifier, value: name, offset: at, length: len}, rest}

  defp primary([{:keyword, "this", at, len, _} | rest], _d),
    do: {%Node{kind: :this, offset: at, length: len}, rest}

  defp primary([{:keyword, "null", at, len, _} | rest], _d),
    do: {%Node{kind: :null, offset: at, length: len}, rest}

  defp primary([{:keyword, b, at, len, _} | rest], _d) when b in ["true", "false"],
    do: {%Node{kind: :boolean, value: b == "true", offset: at, length: len}, rest}

  defp primary([{:number, n, at, len, _} | rest], _d),
    do: {%Node{kind: :number, value: n, offset: at, length: len}, rest}

  defp primary([{:string, s, at, len, _} | rest], _d),
    do: {%Node{kind: :string, value: s, offset: at, length: len}, rest}

  defp primary([{:regex, r, at, len, _} | rest], _d),
    do: {%Node{kind: :regex, value: r, offset: at, length: len}, rest}

  defp primary([{:template, {strings, subs}, at, len, _} | rest], d) do
    exprs =
      for tokens <- subs do
        {expr, rest} = sequence(tokens, deeper(d, tokens))
        expect_eof(rest)
        expr
      end

    {%Node{kind: :template, value: strings, children: exprs, offset: at, length: len}, rest}
  end

  defp primary([{:punct, "(", _, _, _} | rest], d) do
    {expr, rest} = sequence(rest, deeper(d, rest))
    {_close, rest} = closing(rest, ")")
    {expr, rest}
  end

  defp primary([{:punct, "[", at, _, _} | rest], d), do: array(rest, at, deeper(d, rest), [])
  defp primary([{:punct, "{", at, _, _} | rest], d), do: object(rest, at, deeper(d, rest), [])

  defp primary([{:keyword, k, at, _, _} | _], _d) when k in ["function", "class"],
    do: throw({:js, :unsupported_syntax, at, k})

  defp primary([token | _], _d), do: unexpected(token)

  defp array([{:punct, "]", close, 1, _} | rest], at, _d, acc),
    do: {node(:array, nil, at, close + 1, Enum.reverse(acc)), rest}

  defp array([{:punct, ",", _, _, _} | rest], at, d, acc), do: array(rest, at, d, [nil | acc])

  defp array(tokens, at, d, acc) do
    {item, rest} = element(tokens, d)

    case rest do
      [{:punct, ",", _, _, _} | rest] ->
        array_after_comma(rest, at, d, [item | acc])

      [{:punct, "]", close, 1, _} | rest] ->
        {node(:array, nil, at, close + 1, Enum.reverse([item | acc])), rest}

      [token | _] ->
        unexpected(token)
    end
  end

  # After an element's comma, another comma is a hole.
  defp array_after_comma([{:punct, "]", close, 1, _} | rest], at, _d, acc),
    do: {node(:array, nil, at, close + 1, Enum.reverse(acc)), rest}

  defp array_after_comma(tokens, at, d, acc), do: array(tokens, at, d, acc)

  defp object([{:punct, "}", close, 1, _} | rest], at, _d, acc),
    do: {node(:object, nil, at, close + 1, Enum.reverse(acc)), rest}

  defp object(tokens, at, d, acc) do
    {property, rest} = property(tokens, d)

    case rest do
      [{:punct, ",", _, _, _} | rest] ->
        object(rest, at, d, [property | acc])

      [{:punct, "}", close, 1, _} | rest] ->
        {node(:object, nil, at, close + 1, Enum.reverse([property | acc])), rest}

      [token | _] ->
        unexpected(token)
    end
  end

  defp property([{:punct, "...", at, _, _} | rest], d) do
    {operand, rest} = assignment(rest, d)
    {node(:spread, nil, at, finish(operand), [operand]), rest}
  end

  defp property([{:identifier, accessor, at, _, _}, {type, _, _, _, _} | _], _d)
       when accessor in ["get", "set", "async"] and
              type in [:identifier, :keyword, :string, :number],
       do: throw({:js, :unsupported_syntax, at, "method"})

  defp property([{:punct, "*", at, _, _} | _], _d),
    do: throw({:js, :unsupported_syntax, at, "method"})

  defp property([{:punct, "[", at, _, _} | rest], d) do
    {key, rest} = assignment(rest, d)
    {_close, rest} = closing(rest, "]")
    rest = expect_value(rest)
    {value, rest} = assignment(rest, d)
    {node(:property, :computed, at, finish(value), [key, value]), rest}
  end

  defp property([{type, name, at, len, _} | rest], d)
       when type in [:identifier, :keyword, :string, :number] do
    key_kind = if type in [:string, :number], do: type, else: :identifier
    key = %Node{kind: key_kind, value: name, offset: at, length: len}

    case rest do
      [{:punct, ":", _, _, _} | rest] ->
        {value, rest} = assignment(rest, d)
        {node(:property, :init, at, finish(value), [key, value]), rest}

      [{:punct, p, _, _, _} | _] when type == :identifier and p in [",", "}"] ->
        {%Node{kind: :property, value: :shorthand, offset: at, length: len, children: [key, key]},
         rest}

      [{:punct, "(", p_at, _, _} | _] ->
        throw({:js, :unsupported_syntax, p_at, "method"})

      [token | _] ->
        unexpected(token)
    end
  end

  defp property([token | _], _d), do: unexpected(token)

  defp expect_value([{:punct, ":", _, _, _} | rest]), do: rest

  defp expect_value([{:punct, "(", at, _, _} | _]),
    do: throw({:js, :unsupported_syntax, at, "method"})

  defp expect_value([token | _]), do: unexpected(token)

  ## Helpers

  defp node(kind, value, from, to, children),
    do: %Node{kind: kind, value: value, offset: from, length: to - from, children: children}

  defp finish(%Node{offset: o, length: l}), do: o + l

  defp expect([{:punct, p, _, _, _} | rest], p), do: rest
  defp expect([token | _], _p), do: unexpected(token)

  # The `p` that closes a bracket: where it ends, and the rest.
  defp closing([{:punct, p, at, len, _} | rest], p), do: {at + len, rest}
  defp closing([token | _], _p), do: unexpected(token)

  defp expect_eof([{:eof, _, _, _, _}]), do: :ok
  defp expect_eof([token | _]), do: unexpected(token)

  defp unexpected({:eof, _, at, _, _}), do: throw({:js, :unexpected_end, at, nil})

  defp unexpected({type, value, at, _, _}) when type in [:punct, :keyword],
    do: throw({:js, :unexpected_token, at, value})

  defp unexpected({type, _, at, _, _}),
    do: throw({:js, :unexpected_token, at, Atom.to_string(type)})

  # One level deeper; past the limit, the parse stops.
  defp deeper({max, depth}, tokens) do
    if depth + 1 > max do
      at =
        case tokens do
          [{_, _, at, _, _} | _] -> at
          _ -> 0
        end

      throw({:js, :limit_exceeded, at, "max_depth"})
    end

    {max, depth + 1}
  end
end
