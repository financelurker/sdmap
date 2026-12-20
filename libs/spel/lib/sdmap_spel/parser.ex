# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Parser do
  @moduledoc false
  # A recursive descent parser over the tokens of `SdmapSpel.Lexer`, with the
  # grammar and precedence of Spring's `InternalSpelExpressionParser`:
  #
  #   expression := or (("=" | "?:") expression | "?" expression ":" expression)?
  #   or         := and (("or" | "||") and)*
  #   and        := relational (("and" | "&&") relational)*
  #   relational := sum (relop sum)?
  #   sum        := product (("+" | "-") product)*
  #   product    := power (("*" | "/" | "%" | "div" | "mod") power)*
  #   power      := unary ("^" unary)? ("++" | "--")?
  #   unary      := ("+" | "-" | "!" | "not" | "++" | "--") unary | primary
  #   primary    := start (("." | "?.") step | "[" expression "]")*
  #
  # Throws `{:spel, code, offset, detail}` on the first error.

  alias SdmapSpel.Node

  @relational %{
    "==" => "==",
    "!=" => "!=",
    "<" => "<",
    "<=" => "<=",
    ">" => ">",
    ">=" => ">=",
    "eq" => "==",
    "ne" => "!=",
    "lt" => "<",
    "le" => "<=",
    "gt" => ">",
    "ge" => ">=",
    "instanceof" => "instanceof",
    "matches" => "matches",
    "between" => "between"
  }

  @spec parse([SdmapSpel.Lexer.token()], non_neg_integer(), pos_integer()) :: Node.t()
  def parse(tokens, eof, max_depth) do
    st = %{eof: eof, max_depth: max_depth}

    case tokens do
      [] ->
        throw({:spel, :empty_expression, eof, nil})

      _ ->
        case expression(tokens, 0, st) do
          {node, []} -> node
          {_node, [t | _]} -> throw({:spel, :unexpected_token, offset(t), describe(t)})
        end
    end
  end

  ## Operators

  defp expression(ts, d, st) do
    depth!(ts, d, st)
    {left, ts} = or_expr(ts, d, st)

    case ts do
      [{:op, "=", _, _} | rest] ->
        {right, rest} = expression(rest, d + 1, st)
        {span(:assign, nil, [left, right]), rest}

      [{:elvis, _, _, _} | rest] ->
        {right, rest} = expression(rest, d + 1, st)
        {span(:elvis, nil, [left, right]), rest}

      [{:qmark, _, _, _} | rest] ->
        {yes, rest} = expression(rest, d + 1, st)
        {_, rest} = expect(rest, :colon, st)
        {no, rest} = expression(rest, d + 1, st)
        {span(:ternary, nil, [left, yes, no]), rest}

      _ ->
        {left, ts}
    end
  end

  defp or_expr(ts, d, st), do: left_assoc(ts, d, st, &and_expr/3, &or_op/1)
  defp and_expr(ts, d, st), do: left_assoc(ts, d, st, &relational/3, &and_op/1)
  defp sum(ts, d, st), do: left_assoc(ts, d, st, &product/3, &sum_op/1)
  defp product(ts, d, st), do: left_assoc(ts, d, st, &power/3, &product_op/1)

  defp left_assoc(ts, d, st, operand, operator) do
    {left, ts} = operand.(ts, d, st)
    left_assoc_rest(left, ts, d, st, operand, operator)
  end

  defp left_assoc_rest(left, [t | rest] = ts, d, st, operand, operator) do
    case operator.(t) do
      nil ->
        {left, ts}

      op ->
        {right, rest} = operand.(rest, d, st)
        left_assoc_rest(span(:op, op, [left, right]), rest, d, st, operand, operator)
    end
  end

  defp left_assoc_rest(left, [], _d, _st, _operand, _operator), do: {left, []}

  defp or_op({:op, "or", _, _}), do: "or"
  defp or_op({:ident, name, _, _}), do: if(lower(name) == "or", do: "or")
  defp or_op(_), do: nil

  defp and_op({:op, "and", _, _}), do: "and"
  defp and_op({:ident, name, _, _}), do: if(lower(name) == "and", do: "and")
  defp and_op(_), do: nil

  defp sum_op({:op, op, _, _}) when op in ["+", "-"], do: op
  defp sum_op(_), do: nil

  defp product_op({:op, op, _, _}) when op in ["*", "/", "%"], do: op

  defp product_op({:ident, name, _, _}) do
    case lower(name) do
      "div" -> "/"
      "mod" -> "%"
      _ -> nil
    end
  end

  defp product_op(_), do: nil

  defp relational(ts, d, st) do
    {left, ts} = sum(ts, d, st)

    case ts do
      [t | rest] ->
        case relational_op(t) do
          nil ->
            {left, ts}

          op ->
            {right, rest} = sum(rest, d, st)
            {span(:op, op, [left, right]), rest}
        end

      [] ->
        {left, ts}
    end
  end

  defp relational_op({:op, op, _, _}), do: Map.get(@relational, op)

  defp relational_op({:ident, name, _, _}) do
    name = lower(name)
    if name in ~w(eq ne lt le gt ge instanceof matches between), do: @relational[name]
  end

  defp relational_op(_), do: nil

  defp power(ts, d, st) do
    {left, ts} = unary(ts, d, st)

    {node, ts} =
      case ts do
        [{:op, "^", _, _} | rest] ->
          {right, rest} = unary(rest, d, st)
          {span(:op, "^", [left, right]), rest}

        _ ->
          {left, ts}
      end

    case ts do
      [{:op, op, at, len} | rest] when op in ["++", "--"] ->
        {%Node{
           kind: :op,
           value: "x" <> op,
           children: [node],
           offset: node.offset,
           length: at + len - node.offset
         }, rest}

      _ ->
        {node, ts}
    end
  end

  defp unary([{:op, op, at, _} | rest] = ts, d, st) when op in ["+", "-", "!", "++", "--"] do
    depth!(ts, d, st)
    {operand, rest} = unary(rest, d + 1, st)
    {prefix(if(op == "!", do: "not", else: op), at, operand), rest}
  end

  defp unary([{:ident, name, at, _} | rest] = ts, d, st) do
    if lower(name) == "not" and rest != [] and not stop?(hd(rest)) do
      depth!(ts, d, st)
      {operand, rest} = unary(rest, d + 1, st)
      {prefix("not", at, operand), rest}
    else
      primary(ts, d, st)
    end
  end

  defp unary(ts, d, st), do: primary(ts, d, st)

  # A token after which `not` is a name, not an operator.
  defp stop?({type, _, _, _}), do: type in [:dot, :safe_navi, :rparen, :rbracket, :rcurly, :comma]

  defp prefix(op, at, operand),
    do: %Node{kind: :op, value: op, children: [operand], offset: at, length: stop(operand) - at}

  ## Chains

  defp primary(ts, d, st) do
    {first, ts} = start(ts, d, st)
    {steps, ts} = steps(ts, d, st, [])

    case steps do
      [] -> {first, ts}
      _ -> {span(:compound, nil, [first | steps]), ts}
    end
  end

  defp steps([{:dot, _, _, _} | rest], d, st, acc) do
    {step, rest} = step(rest, false, d, st)
    steps(rest, d, st, [step | acc])
  end

  defp steps([{:safe_navi, _, _, _} | rest], d, st, acc) do
    {step, rest} = step(rest, true, d, st)
    steps(rest, d, st, [step | acc])
  end

  defp steps([{:lbracket, _, at, _} | rest], d, st, acc) do
    {node, rest} = indexer(at, rest, d, st)
    steps(rest, d, st, [node | acc])
  end

  defp steps(ts, _d, _st, acc), do: {Enum.reverse(acc), ts}

  defp step([{:ident, _, _, _} | _] = ts, safe, d, st),
    do: null_safe(method_or_property(ts, d, st), safe)

  defp step([{:hash, _, _, _} | _] = ts, safe, d, st), do: null_safe(variable(ts, d, st), safe)

  defp step([{type, _, _, _} | _] = ts, safe, d, st)
       when type in [:select, :select_first, :select_last, :project],
       do: null_safe(collection(ts, d, st), safe)

  defp step([t | _], _safe, _d, _st), do: throw({:spel, :expected_name, offset(t), describe(t)})
  defp step([], _safe, _d, st), do: throw({:spel, :expected_name, st.eof, "end"})

  defp null_safe({node, rest}, safe), do: {%{node | null_safe: safe}, rest}

  defp indexer(at, rest, d, st) do
    {index, rest} = expression(rest, d + 1, st)
    {close, rest} = expect(rest, :rbracket, st)
    {%Node{kind: :indexer, children: [index], offset: at, length: stop(close) - at}, rest}
  end

  defp collection([{type, _, at, _} | rest], d, st) do
    {inner, rest} = expression(rest, d + 1, st)
    {close, rest} = expect(rest, :rbracket, st)

    {kind, value} =
      case type do
        :select -> {:selection, :all}
        :select_first -> {:selection, :first}
        :select_last -> {:selection, :last}
        :project -> {:projection, nil}
      end

    {%Node{kind: kind, value: value, children: [inner], offset: at, length: stop(close) - at},
     rest}
  end

  ## Start nodes

  defp start([{type, value, at, len} | rest], _d, _st) when type in [:int, :long, :real, :string],
    do: {%Node{kind: type, value: value, offset: at, length: len}, rest}

  defp start([{:placeholder, value, at, len} | rest], _d, _st),
    do: {%Node{kind: :placeholder, value: value, offset: at, length: len}, rest}

  defp start([{:lparen, _, _, _} | rest] = ts, d, st) do
    depth!(ts, d, st)
    {inner, rest} = expression(rest, d + 1, st)
    {_, rest} = expect(rest, :rparen, st)
    {inner, rest}
  end

  defp start([{:ident, name, at, len} | rest] = ts, d, st) do
    case {lower(name), rest} do
      {"true", _} -> {%Node{kind: :boolean, value: true, offset: at, length: len}, rest}
      {"false", _} -> {%Node{kind: :boolean, value: false, offset: at, length: len}, rest}
      {"null", _} -> {%Node{kind: :null, value: nil, offset: at, length: len}, rest}
      {"new", [{:ident, _, _, _} | _]} -> constructor(at, rest, d, st)
      _ when name == "T" -> type_or_name(ts, d, st)
      _ -> method_or_property(ts, d, st)
    end
  end

  defp start([{:hash, _, _, _} | _] = ts, d, st), do: variable(ts, d, st)

  defp start([{type, _, at, _} | rest], _d, st) when type in [:at, :amp] do
    case rest do
      [{kind, name, n_at, n_len} | rest] when kind in [:ident, :string] ->
        {%Node{
           kind: :bean,
           value: {if(type == :at, do: "@", else: "&"), name},
           offset: at,
           length: n_at + n_len - at
         }, rest}

      [t | _] ->
        throw({:spel, :expected_name, offset(t), describe(t)})

      [] ->
        throw({:spel, :expected_name, st.eof, "end"})
    end
  end

  defp start([{:lcurly, _, at, _} | rest] = ts, d, st) do
    depth!(ts, d, st)
    inline(at, rest, d + 1, st)
  end

  defp start([{:lbracket, _, at, _} | rest], d, st), do: indexer(at, rest, d, st)

  defp start([{type, _, _, _} | _] = ts, d, st)
       when type in [:select, :select_first, :select_last, :project],
       do: collection(ts, d, st)

  defp start([t | _], _d, _st), do: throw({:spel, :unexpected_token, offset(t), describe(t)})
  defp start([], _d, st), do: throw({:spel, :unexpected_end, st.eof, nil})

  defp type_or_name([{:ident, _, at, _}, {:lparen, _, _, _} | rest] = ts, d, st) do
    case rest do
      [{:ident, _, _, _} | _] ->
        {name, rest} = qualified(rest, st)
        {name, rest} = dimensions(name, rest)
        {close, rest} = expect(rest, :rparen, st)
        {%Node{kind: :type, value: name, offset: at, length: stop(close) - at}, rest}

      _ ->
        method_or_property(ts, d, st)
    end
  end

  defp type_or_name(ts, d, st), do: method_or_property(ts, d, st)

  defp method_or_property([{:ident, name, at, _}, {:lparen, _, _, _} | rest], d, st) do
    {args, close, rest} = arguments(rest, d, st)

    {%Node{kind: :method, value: name, children: args, offset: at, length: stop(close) - at},
     rest}
  end

  defp method_or_property([{:ident, name, at, len} | rest], _d, _st),
    do: {%Node{kind: :property, value: name, offset: at, length: len}, rest}

  defp variable([{:hash, _, at, _} | rest], d, st) do
    case rest do
      [{:ident, name, _, _}, {:lparen, _, _, _} | rest] ->
        {args, close, rest} = arguments(rest, d, st)

        {%Node{
           kind: :function,
           value: name,
           children: args,
           offset: at,
           length: stop(close) - at
         }, rest}

      [{:ident, name, n_at, n_len} | rest] ->
        {%Node{kind: :variable, value: name, offset: at, length: n_at + n_len - at}, rest}

      [t | _] ->
        throw({:spel, :expected_name, offset(t), describe(t)})

      [] ->
        throw({:spel, :expected_name, st.eof, "end"})
    end
  end

  # The arguments after `(`, up to and with `)`.
  defp arguments([{:rparen, _, _, _} = close | rest], _d, _st), do: {[], close, rest}

  defp arguments(ts, d, st) do
    depth!(ts, d, st)
    list(ts, d + 1, st, :rparen, [])
  end

  defp list(ts, d, st, closer, acc) do
    {item, ts} = expression(ts, d, st)

    case ts do
      [{:comma, _, _, _} | rest] -> list(rest, d, st, closer, [item | acc])
      [{^closer, _, _, _} = close | rest] -> {Enum.reverse([item | acc]), close, rest}
      [t | _] -> throw({:spel, :unexpected_token, offset(t), describe(t)})
      [] -> throw({:spel, :unexpected_end, st.eof, nil})
    end
  end

  defp constructor(at, rest, d, st) do
    {name, rest} = qualified(rest, st)

    case rest do
      [{:lparen, _, _, _} | rest] ->
        {args, close, rest} = arguments(rest, d, st)

        {%Node{
           kind: :constructor,
           value: name,
           children: args,
           offset: at,
           length: stop(close) - at
         }, rest}

      [{:lbracket, _, _, _} | _] ->
        array(at, name, rest, d, st, [])

      [t | _] ->
        throw({:spel, :unexpected_token, offset(t), describe(t)})

      [] ->
        throw({:spel, :unexpected_end, st.eof, nil})
    end
  end

  defp array(at, name, [{:lbracket, _, _, _}, {:rbracket, _, _, _} = close | rest], d, st, dims),
    do: array(at, name, rest, d, st, [{nil, close} | dims])

  defp array(at, name, [{:lbracket, _, _, _} | rest], d, st, dims) do
    {size, rest} = expression(rest, d + 1, st)
    {close, rest} = expect(rest, :rbracket, st)
    array(at, name, rest, d, st, [{size, close} | dims])
  end

  defp array(at, name, ts, d, st, [{_, last_close} | _] = dims) do
    sizes = dims |> Enum.reverse() |> Enum.map(&elem(&1, 0))

    case ts do
      [{:lcurly, _, l_at, _} | rest] ->
        depth!(ts, d, st)
        {init, rest} = inline(l_at, rest, d + 1, st)

        {%Node{
           kind: :array,
           value: name,
           children: sizes ++ [init],
           offset: at,
           length: stop(init) - at
         }, rest}

      _ ->
        {%Node{
           kind: :array,
           value: name,
           children: sizes,
           offset: at,
           length: stop(last_close) - at
         }, ts}
    end
  end

  # An inline list or map after `{`.
  defp inline(at, [{:rcurly, _, _, _} = close | rest], _d, _st),
    do: {%Node{kind: :list, children: [], offset: at, length: stop(close) - at}, rest}

  defp inline(at, [{:colon, _, _, _}, {:rcurly, _, _, _} = close | rest], _d, _st),
    do: {%Node{kind: :map, children: [], offset: at, length: stop(close) - at}, rest}

  defp inline(at, ts, d, st) do
    {first, rest} = expression(ts, d, st)

    case rest do
      [{:colon, _, _, _} | rest] ->
        {value, rest} = expression(rest, d, st)
        map_entries(at, rest, d, st, [value, first])

      _ ->
        list_entries(at, rest, d, st, [first])
    end
  end

  defp list_entries(at, [{:comma, _, _, _} | rest], d, st, acc) do
    {item, rest} = expression(rest, d, st)
    list_entries(at, rest, d, st, [item | acc])
  end

  defp list_entries(at, ts, _d, st, acc) do
    {close, rest} = expect(ts, :rcurly, st)

    {%Node{kind: :list, children: Enum.reverse(acc), offset: at, length: stop(close) - at}, rest}
  end

  defp map_entries(at, [{:comma, _, _, _} | rest], d, st, acc) do
    {key, rest} = expression(rest, d, st)
    {_, rest} = expect(rest, :colon, st)
    {value, rest} = expression(rest, d, st)
    map_entries(at, rest, d, st, [value, key | acc])
  end

  defp map_entries(at, ts, _d, st, acc) do
    {close, rest} = expect(ts, :rcurly, st)
    {%Node{kind: :map, children: Enum.reverse(acc), offset: at, length: stop(close) - at}, rest}
  end

  # A dotted class name, such as `java.util.Date`.
  defp qualified([{:ident, name, _, _} | rest], st), do: qualified_rest(name, rest, st)

  defp qualified_rest(name, [{:dot, _, _, _}, {:ident, part, _, _} | rest], st),
    do: qualified_rest(name <> "." <> part, rest, st)

  defp qualified_rest(name, rest, _st), do: {name, rest}

  defp dimensions(name, [{:lbracket, _, _, _}, {:rbracket, _, _, _} | rest]),
    do: dimensions(name <> "[]", rest)

  defp dimensions(name, rest), do: {name, rest}

  ## Helpers

  defp expect([{type, _, _, _} = t | rest], type, _st), do: {t, rest}

  defp expect([t | _], type, _st),
    do: throw({:spel, :expected_token, offset(t), Atom.to_string(type)})

  defp expect([], type, st), do: throw({:spel, :expected_token, st.eof, Atom.to_string(type)})

  defp depth!([t | _], d, st), do: if(d >= st.max_depth, do: limit(offset(t)))
  defp depth!([], d, st), do: if(d >= st.max_depth, do: limit(st.eof))

  defp limit(at), do: throw({:spel, :limit_exceeded, at, "max_depth"})

  defp span(kind, value, [first | _] = children),
    do: %Node{
      kind: kind,
      value: value,
      children: children,
      offset: first.offset,
      length: stop(List.last(children)) - first.offset
    }

  defp stop(%Node{offset: at, length: len}), do: at + len
  defp stop({_, _, at, len}), do: at + len

  defp offset({_, _, at, _}), do: at

  # What a token is, without its text.
  defp describe({:ident, _, _, _}), do: "identifier"
  defp describe({:op, op, _, _}), do: op
  defp describe({type, _, _, _}), do: Atom.to_string(type)

  defp lower(name), do: String.downcase(name, :ascii)
end
