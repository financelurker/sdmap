# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Expressions do
  @moduledoc false
  # Expressions: a Pratt parser for the operators, and what they stand between.

  import SdmapJs.Cursor

  alias SdmapJs.Lexer
  alias SdmapJs.Parser.{Functions, Jsx, Members, Statements, Types}

  @assign_ops ~w(= += -= *= /= %= **= <<= >>= >>>= &= |= ^= &&= ||= ??=)

  # Binding powers of the binary operators.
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
    "as" => 8,
    "satisfies" => 8,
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

  @doc false
  # One expression, or several with commas between them.
  def sequence(%{at: at} = p, c) do
    {first, p} = assignment(p, c)

    if at?(p, ",") do
      {list, p} = more(p, c, [first])
      {node(p, :sequence, at, children: list), p}
    else
      {first, p}
    end
  end

  defp more(p, c, acc) when at?(p, ",") do
    {expression, p} = assignment(next(p), c)
    more(p, c, [expression | acc])
  end

  defp more(p, _c, acc), do: {Enum.reverse(acc), p}

  @doc false
  def assignment(p, c) do
    c = deeper(c, p)
    if c.yield and word?(p, "yield"), do: yield(p, c), else: arrow(p, c) || assigned(p, c)
  end

  defp assigned(%{at: at} = p, c) do
    {left, p} = conditional(p, c)
    p = operator(p)

    if p.type == :punct and p.value in @assign_ops do
      op = p.value
      {right, p} = assignment(next(p), c)
      {node(p, :assign, at, value: op, children: [left, right]), p}
    else
      {left, p}
    end
  end

  defp yield(%{at: at} = p, c) do
    p = next(p)

    cond do
      at?(p, "*") and not p.nl ->
        {value, p} = assignment(next(p), c)
        {node(p, :yield, at, value: "*", children: [value]), p}

      p.nl or closes?(p) ->
        {node(p, :yield, at), p}

      true ->
        {value, p} = assignment(p, c)
        {node(p, :yield, at, children: [value]), p}
    end
  end

  # Whether no expression can start here.
  defp closes?(%{type: :eof}), do: true
  defp closes?(%{type: :punct, value: value}), do: value in [")", "]", "}", ",", ";", ":"]
  defp closes?(%{type: :keyword, value: value}), do: value in ["in", "instanceof"]
  defp closes?(p), do: word?(p, "of")

  ## Arrow functions

  # An arrow function, or `nil` if none starts here.
  defp arrow(%{type: :name, at: at} = p, c) do
    following = next(p)

    cond do
      at?(following, "=>") and not following.nl ->
        parameter = node(following, :parameter, at, value: p.value)
        arrow_body(following, at, [], [], [parameter], c)

      word?(p, "async") and not following.nl ->
        async(following, at, c)

      true ->
        nil
    end
  end

  defp arrow(p, c) when at?(p, "(") or at?(p, "<"), do: attempted(p, p.at, [], c)
  defp arrow(_p, _c), do: nil

  defp async(%{type: :name} = p, at, c) do
    following = next(p)

    if at?(following, "=>") and not following.nl do
      parameter = node(following, :parameter, p.at, value: p.value)
      arrow_body(following, at, ["async"], [], [parameter], c)
    end
  end

  defp async(p, at, c) when at?(p, "(") or at?(p, "<"), do: attempted(p, at, ["async"], c)
  defp async(_p, _at, _c), do: nil

  # `(…) =>`, which looks like an expression in parentheses up to its `=>`.
  defp attempted(p, at, modifiers, c) do
    if maybe_parameters?(p, c),
      do:
        attempt(p, {:arrow, c.then, c.in, c.await, c.yield}, fn ->
          parenthesized(p, at, modifiers, c)
        end)
  end

  defp parenthesized(p, at, modifiers, c) do
    {generics, p} = Types.parameters(p, c)
    {parameters, p} = Functions.parameters(p, %{c | await: c.await or modifiers != []})
    {returned, p} = Types.returned(p, c)
    if not at?(p, "=>") or p.nl, do: unexpected(p)
    {arrow, p} = arrow_body(p, at, modifiers, generics ++ returned, parameters, c)
    # In `a ? (b) : c => d`, the `:` belongs to the condition.
    if c.then and returned != [] and not at?(p, ":"), do: unexpected(p)
    {arrow, p}
  end

  # A look at two tokens that tells most expressions in parentheses apart.
  defp maybe_parameters?(p, c) when at?(p, "<") do
    name = next(p)

    c.ts and (name.type == :name or word?(name, "const")) and
      (not c.jsx or at?(next(name), ",") or word?(next(name), "extends") or
         word?(name, "const"))
  end

  defp maybe_parameters?(p, c) do
    case next(p) do
      %{type: :punct, value: value} -> value in [")", "[", "{", "..."] or (c.ts and value == "@")
      %{type: :name} = first -> after_name?(next(first), c)
      first -> c.ts and word?(first, "this")
    end
  end

  defp after_name?(%{type: :punct, value: value}, _c),
    do: value in [")", ",", "=", ":", "?", "[", "{"]

  defp after_name?(p, c), do: c.ts and p.type == :name

  # From the `=>` on.
  defp arrow_body(p, at, modifiers, types, parameters, c) do
    inner = %{
      c
      | await: "async" in modifiers,
        yield: false,
        decorator: false
    }

    p = next(p)

    {body, p} =
      if at?(p, "{"),
        do: Statements.block(p, %{inner | in: true, then: false}),
        else: once(p, {:body, c.then, c.in, inner.await}, fn -> assignment(p, inner) end)

    fields = [modifiers: modifiers, types: types, children: parameters ++ [body]]
    {node(p, :arrow, at, fields), p}
  end

  ## Operators

  defp conditional(%{at: at} = p, c) do
    {test, p} = binary(p, 0, c)

    if at?(p, "?") do
      {yes, p} = assignment(next(p), %{c | in: true, then: true})
      {no, p} = assignment(expect(p, ":"), c)
      {node(p, :conditional, at, children: [test, yes, no]), p}
    else
      {test, p}
    end
  end

  defp binary(%{at: at} = p, min, c) do
    {left, p} =
      if p.type == :private and word?(next(p), "in"),
        do: {node(next(p), :private_name, at, value: p.value), next(p)},
        else: unary(p, c)

    binary_loop(left, at, p, min, c)
  end

  defp binary_loop(left, at, p, min, c) do
    p = operator(p)

    case power(p, c) do
      nil ->
        {left, p}

      power when power < min ->
        {left, p}

      _ when p.value in ["as", "satisfies"] ->
        op = p.value
        {type, p} = as(next(p), c)
        left = node(p, :as, at, value: op, children: [left], types: [type])
        binary_loop(left, at, p, min, c)

      power ->
        op = p.value
        following = next(p)
        {right, p} = binary(following, if(op == "**", do: power, else: power + 1), deeper(c, p))
        binary_loop(node(p, :binary, at, value: op, children: [left, right]), at, p, min, c)
    end
  end

  # How strongly the operator here binds, or `nil` if there is none.
  defp power(%{type: :punct, value: value}, _c), do: @binary[value]
  defp power(%{type: :keyword, value: "in"}, c), do: if(c.in, do: @binary["in"])
  defp power(%{type: :keyword, value: "instanceof"}, _c), do: @binary["instanceof"]

  defp power(%{type: :name, value: value, nl: false}, %{ts: true})
       when value in ["as", "satisfies"],
       do: @binary[value]

  defp power(_p, _c), do: nil

  defp as(p, c) do
    if word?(p, "const") do
      following = next(p)
      {node(following, :keyword_type, p.at, value: "const"), following}
    else
      Types.type(p, inside(c, p))
    end
  end

  # With a `>` joined to what follows it.
  defp operator(%{type: :punct, value: ">"} = p) do
    {value, stop} = Lexer.greater(p.source, p.at)
    reread(p, :punct, value, stop)
  end

  defp operator(p), do: p

  @doc false
  def unary(%{type: :punct, value: op, at: at} = p, c) when op in ["!", "-", "+", "~"],
    do: prefixed(p, :unary, op, at, c)

  def unary(%{type: :punct, value: op, at: at} = p, c) when op in ["++", "--"],
    do: prefixed(p, :update, op, at, c)

  def unary(%{type: :keyword, value: op, at: at} = p, c) when op in ["typeof", "void", "delete"],
    do: prefixed(p, :unary, op, at, c)

  def unary(%{type: :name, value: "await", at: at} = p, %{await: true} = c),
    do: prefixed(p, :await, nil, at, c)

  def unary(%{at: at} = p, %{ts: true, jsx: false} = c) when at?(p, "<") do
    {type, p} = as(next(p), c)
    {value, p} = unary(expect(p, ">"), deeper(c, p))
    {node(p, :assertion, at, children: [value], types: [type]), p}
  end

  def unary(%{at: at} = p, c) do
    {value, p} = call_member(p, c)

    if p.type == :punct and p.value in ["++", "--"] and not p.nl do
      op = p.value
      p = next(p)
      {node(p, :update, at, value: {:postfix, op}, children: [value]), p}
    else
      {value, p}
    end
  end

  defp prefixed(p, kind, op, at, c) do
    {value, p} = unary(next(p), deeper(c, p))
    {node(p, kind, at, value: op, children: [value]), p}
  end

  ## Member accesses and calls

  @doc false
  def call_member(%{at: at} = p, c) do
    {base, p} = primary(p, c)
    chain(base, at, p, c, true)
  end

  # What follows `base`: member accesses and, with `calls?`, calls.
  defp chain(base, at, %{type: :punct, value: "."} = p, c, calls?) do
    {name, p} = property_name(next(p))
    chain(node(p, :member, at, value: name, children: [base]), at, p, c, calls?)
  end

  defp chain(base, at, %{type: :punct, value: "?."} = p, c, true) do
    p = next(p)

    {link, p} =
      cond do
        at?(p, "(") or (c.ts and at?(p, "<")) ->
          {types, p} = Types.arguments(p, c)
          {arguments, p} = arguments(p, c)
          {node(p, :call, at, children: [base | arguments], types: types), p}

        at?(p, "[") ->
          index(base, at, p, c)

        true ->
          {name, p} = property_name(p)
          {node(p, :member, at, value: name, children: [base]), p}
      end

    chain(%{link | optional: true}, at, p, c, true)
  end

  defp chain(base, at, %{type: :punct, value: "["} = p, %{decorator: false} = c, calls?) do
    {link, p} = index(base, at, p, c)
    chain(link, at, p, c, calls?)
  end

  defp chain(base, at, %{type: :punct, value: "("} = p, c, true) do
    {arguments, p} = arguments(p, c)
    # `f<T>(x)`: the type arguments belong to the call.
    {callee, types} =
      if base.kind == :typed, do: {hd(base.children), base.types}, else: {base, []}

    chain(node(p, :call, at, children: [callee | arguments], types: types), at, p, c, true)
  end

  defp chain(base, at, %{type: :template} = p, c, calls?) do
    start = p.at
    {value, children, p} = template(p, inside(c, p), &sequence/2, true)
    template = node(p, :template, start, value: value, children: children)
    {tag, types} = if base.kind == :typed, do: {hd(base.children), base.types}, else: {base, []}
    chain(node(p, :tagged, at, children: [tag, template], types: types), at, p, c, calls?)
  end

  defp chain(base, at, %{type: :punct, value: "!", nl: false} = p, %{ts: true} = c, calls?) do
    p = next(p)
    chain(node(p, :non_null, at, children: [base]), at, p, c, calls?)
  end

  defp chain(base, at, %{type: :punct, value: value} = p, %{ts: true} = c, calls?)
       when value in ["<", "<<"] do
    typed =
      attempt(p, :typed, fn ->
        {types, p} = Types.arguments(p, c)
        if continues?(p), do: unexpected(p)
        {node(p, :typed, at, children: [base], types: types), p}
      end)

    case typed do
      nil -> {base, p}
      {typed, p} -> chain(typed, at, p, c, calls?)
    end
  end

  defp chain(base, _at, p, _c, _calls?), do: {base, p}

  # Whether `f<T>` cannot end here, so that its `<` is a comparison.
  defp continues?(%{type: :punct, value: value, nl: nl}) do
    cond do
      value == "(" -> false
      value in ["<", ">", "+", "-"] -> true
      nl or is_map_key(@binary, value) -> false
      true -> value in ["[", "{", "!", "~", "++", "--", "@"]
    end
  end

  defp continues?(%{type: type, nl: nl}) when nl or type in [:eof, :template], do: false

  defp continues?(%{value: value}),
    do: value not in ["in", "instanceof", "as", "satisfies", "extends", "implements"]

  # After `.` or `?.`: a name, reserved words included.
  defp property_name(%{type: type} = p) when type in [:name, :keyword, :private],
    do: {p.value, next(p)}

  defp property_name(p), do: unexpected(p)

  defp index(base, at, p, c) do
    {index, p} = sequence(next(p), inside(c, p))
    p = expect(p, "]")
    {node(p, :index, at, children: [base, index]), p}
  end

  defp arguments(p, c),
    do: once(p, {:call, c.await, c.yield}, fn -> items(p, c, {"(", ")"}, &element/2) end)

  # An argument or array element: an expression, or `...` and one.
  defp element(%{at: at} = p, c) when at?(p, "...") do
    {value, p} = assignment(next(p), c)
    {node(p, :spread, at, children: [value]), p}
  end

  defp element(p, c), do: assignment(p, c)

  # Nothing between two commas is a hole.
  defp slot(p, _c) when at?(p, ","), do: {nil, p}
  defp slot(p, c), do: element(p, c)

  defp new(%{at: at} = p, c) do
    p = next(p)

    if at?(p, ".") do
      if not word?(next(p), "target"), do: unexpected(next(p))
      p = next(next(p))
      {node(p, :meta, at, value: "new.target"), p}
    else
      start = p.at
      {base, p} = primary(p, deeper(c, p))
      {callee, p} = chain(base, start, p, c, false)

      {callee, types} =
        if callee.kind == :typed, do: {hd(callee.children), callee.types}, else: {callee, []}

      {arguments, p} = if at?(p, "("), do: arguments(p, c), else: {[], p}
      {node(p, :new, at, children: [callee | arguments], types: types), p}
    end
  end

  # `import(…)`, `import.meta`, and `import.defer(…)`.
  defp import_call(%{at: at} = p) do
    p = next(p)

    if at?(p, ".") do
      {name, p} = property_name(next(p))
      kind = if name == "meta", do: :meta, else: :import_function
      {node(p, kind, at, value: "import." <> name), p}
    else
      if at?(p, "("), do: {node(p, :import_function, at, value: "import"), p}, else: unexpected(p)
    end
  end

  ## Primary expressions

  @doc false
  # An expression without operators, member accesses or calls.
  def primary(%{type: :name, value: value, at: at} = p, c) do
    following = next(p)

    if value == "async" and word?(following, "function") and not following.nl and
         word?(p, "async"),
       do: Functions.function(following, :function_expression, at, ["async"], c),
       else: {node(following, :identifier, at, value: value), following}
  end

  def primary(%{type: :keyword, value: value} = p, c), do: keyword(value, p, c)

  def primary(%{type: type, at: at, value: value} = p, _c) when type in [:number, :string] do
    p = next(p)
    {node(p, type, at, value: value), p}
  end

  def primary(%{type: :template, at: at} = p, c) do
    {value, children, p} = template(p, inside(c, p), &sequence/2)
    {node(p, :template, at, value: value, children: children), p}
  end

  def primary(%{type: :punct, value: value} = p, c), do: punctuator(value, p, c)
  def primary(p, _c), do: unexpected(p)

  defp keyword(value, %{at: at} = p, _c) when value in ["this", "null", "super"] do
    p = next(p)
    {node(p, String.to_existing_atom(value), at), p}
  end

  defp keyword(value, %{at: at} = p, _c) when value in ["true", "false"] do
    p = next(p)
    {node(p, :boolean, at, value: value == "true"), p}
  end

  defp keyword("new", p, c), do: new(p, c)
  defp keyword("import", p, _c), do: import_call(p)
  defp keyword("function", p, c), do: Functions.function(p, :function_expression, p.at, [], c)
  defp keyword("class", p, c), do: Members.class(p, :class_expression, p.at, [], [], c)
  defp keyword(_value, p, _c), do: unexpected(p)

  # What is in parentheses, whose node they are no part of.
  defp punctuator("(", p, c) do
    once(p, {:group, c.await, c.yield}, fn ->
      {value, p} = sequence(next(p), inside(c, p))
      {value, expect(p, ")")}
    end)
  end

  defp punctuator("[", p, c) do
    {elements, q} = items(p, c, {"[", "]"}, &slot/2)
    {node(q, :array, p.at, children: elements), q}
  end

  defp punctuator("{", p, c), do: Members.object(p, c)

  defp punctuator("@", p, c) do
    {decorators, class} = Members.decorators(p, c)

    if word?(class, "class"),
      do: Members.class(class, :class_expression, p.at, [], decorators, c),
      else: unexpected(class)
  end

  defp punctuator("<", p, %{jsx: true} = c), do: Jsx.element(p, inside(c, p))

  defp punctuator(slash, %{at: at} = p, _c) when slash in ["/", "/="] do
    {value, stop} = Lexer.regex(p.source, at)
    p = p |> reread(:regex, value, stop) |> next()
    {node(p, :regex, at, value: value), p}
  end

  defp punctuator(_value, p, _c), do: unexpected(p)

  @doc false
  # A template literal: its texts, and what `read` reads in its substitutions.
  def template(p, c, read, tagged? \\ false), do: template(p, p.stop, c, read, tagged?, [], [])

  defp template(p, from, c, read, tagged?, texts, acc) do
    {text, what, stop} = Lexer.template(p.source, from, p.at)
    if text == nil and not tagged?, do: throw({:js, :invalid_escape, p.at, nil})

    case what do
      :close ->
        p = p |> reread(:template, nil, stop) |> next()
        {Enum.reverse([text | texts]), Enum.reverse(acc), p}

      :open ->
        {value, q} = p |> reread(:template, nil, stop) |> next() |> read.(c)
        if not at?(q, "}"), do: unexpected(q)
        template(%{q | at: p.at}, q.stop, c, read, tagged?, [text | texts], [value | acc])
    end
  end
end
