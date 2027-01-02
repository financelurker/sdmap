# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Statements do
  @moduledoc false
  # Statements and declarations.

  import SdmapJs.Cursor

  alias SdmapJs.Parser.{Expressions, Functions, Members, Modules, Types}

  @doc false
  # Statements up to the end of the source.
  def program(p, c), do: list(p, c, :eof, [])

  @doc false
  # Statements in braces.
  def block(%{at: at} = p, c) do
    {statements, p} = p |> expect("{") |> list(inside(c, p), "}", [])
    p = next(p)
    {node(p, :block, at, children: statements), p}
  end

  defp list(%{type: :eof} = p, _c, :eof, acc), do: {Enum.reverse(acc), p}
  defp list(%{type: :punct, value: "}"} = p, _c, "}", acc), do: {Enum.reverse(acc), p}

  defp list(p, c, until, acc) do
    {statement, p} = statement(p, c)
    list(p, c, until, [statement | acc])
  end

  @doc false
  # Past the end of a statement: a `;`, or nothing before a `}`, at the end, or where a
  # new line starts.
  def ended(p) when at?(p, ";"), do: next(p)
  def ended(p) when at?(p, "}"), do: p
  def ended(%{type: :eof} = p), do: p
  def ended(%{nl: true} = p), do: p
  def ended(p), do: unexpected(p)

  @doc false
  def statement(%{type: :keyword, value: value} = p, c), do: keyword(value, p, c)
  def statement(%{type: :name, value: value} = p, c), do: word(value, p, c)
  def statement(p, c) when at?(p, "{"), do: block(p, c)

  def statement(%{at: at} = p, _c) when at?(p, ";") do
    p = next(p)
    {node(p, :empty, at), p}
  end

  def statement(%{at: at} = p, c) when at?(p, "@") do
    {decorators, p} = Members.decorators(p, c)
    Modules.declaration(p, at, [], decorators, c)
  end

  def statement(p, c), do: expression(p, c)

  defp expression(%{at: at} = p, c) do
    {value, p} = Expressions.sequence(p, c)
    p = ended(p)
    {node(p, :expression_statement, at, children: [value]), p}
  end

  # The statement of an `if`, a loop or a label, where no declaration may stand.
  defp part(%{type: :name, value: "let"} = p, c) do
    following = next(p)
    if following.nl and not at?(following, "["), do: expression(p, c), else: statement(p, c)
  end

  defp part(p, c), do: statement(p, deeper(c, p))

  ## Statements with a reserved word

  defp keyword("if", p, c), do: conditional(p, c, [])
  defp keyword("for", p, c), do: loop(p, c)
  defp keyword("switch", p, c), do: switch(p, c)
  defp keyword("try", p, c), do: try_(p, c)
  defp keyword("do", p, c), do: do_(p, c)

  defp keyword(value, %{at: at} = p, c) when value in ["while", "with"] do
    {test, p} = parenthesized(next(p), c)
    {body, p} = part(p, c)
    {node(p, String.to_existing_atom(value), at, children: [test, body]), p}
  end

  defp keyword(value, %{at: at} = p, c) when value in ["return", "throw"] do
    p = next(p)
    none? = value == "return" and (p.nl or p.type == :eof or at?(p, ";") or at?(p, "}"))
    if value == "throw" and p.nl, do: unexpected(p)

    {children, p} =
      if none? do
        {[], p}
      else
        {value, p} = Expressions.sequence(p, c)
        {[value], p}
      end

    p = ended(p)
    {node(p, String.to_existing_atom(value), at, children: children), p}
  end

  defp keyword(value, %{at: at} = p, _c) when value in ["break", "continue"] do
    p = next(p)
    {label, p} = if p.type == :name and not p.nl, do: {p.value, next(p)}, else: {nil, p}
    p = ended(p)
    {node(p, String.to_existing_atom(value), at, value: label), p}
  end

  defp keyword("debugger", %{at: at} = p, _c) do
    p = ended(next(p))
    {node(p, :debugger, at), p}
  end

  defp keyword("import", p, c) do
    following = next(p)

    if at?(following, "(") or at?(following, "."),
      do: expression(p, c),
      else: Modules.import_from(p, p.at, [], c)
  end

  defp keyword("export", p, c), do: Modules.export(p, c)

  defp keyword(value, p, c) when value in ["var", "const", "function", "class", "enum"],
    do: Modules.declaration(p, p.at, [], [], c)

  defp keyword(_value, p, c), do: expression(p, c)

  defp parenthesized(p, c) do
    {value, p} = Expressions.sequence(expect(p, "("), inside(c, p))
    {value, expect(p, ")")}
  end

  # An `else if` goes on here instead of one level deeper, since a program may have many;
  # the nodes are put into each other at the end.
  defp conditional(%{at: at} = p, c, above) do
    {test, p} = parenthesized(next(p), c)
    {yes, p} = part(p, c)
    above = [{at, test, yes} | above]

    if word?(p, "else") do
      p = next(p)

      if word?(p, "if") do
        conditional(p, c, above)
      else
        {no, p} = part(p, c)
        {conditionals(p, above, [no]), p}
      end
    else
      {conditionals(p, above, []), p}
    end
  end

  defp conditionals(p, above, last) do
    [node] =
      Enum.reduce(above, last, fn {at, test, yes}, no ->
        [node(p, :if, at, children: [test, yes | no])]
      end)

    node
  end

  defp do_(%{at: at} = p, c) do
    {body, p} = part(next(p), c)
    if not word?(p, "while"), do: unexpected(p)
    {test, p} = parenthesized(next(p), c)
    # The `;` may be missing here, whatever follows.
    p = if at?(p, ";"), do: next(p), else: p
    {node(p, :do, at, children: [body, test]), p}
  end

  defp try_(%{at: at} = p, c) do
    {block, p} = block(next(p), c)
    {handler, p} = if word?(p, "catch"), do: catch_(p, c), else: {nil, p}

    {last, p} =
      if word?(p, "finally") do
        {last, p} = block(next(p), c)
        {last, p}
      else
        {nil, p}
      end

    if handler == nil and last == nil, do: unexpected(p)
    {node(p, :try, at, children: [block, handler, last]), p}
  end

  defp catch_(%{at: at} = p, c) do
    p = next(p)

    {parameter, p} =
      if at?(p, "(") do
        {declarator, p} = declarator(next(p), inside(c, p))
        {[declarator], expect(p, ")")}
      else
        {[], p}
      end

    {block, p} = block(p, c)
    {node(p, :catch, at, children: parameter ++ [block]), p}
  end

  defp switch(%{at: at} = p, c) do
    {value, p} = parenthesized(next(p), c)
    {cases, p} = cases(expect(p, "{"), inside(c, p), [])
    {node(p, :switch, at, children: [value | cases]), p}
  end

  defp cases(p, _c, acc) when at?(p, "}"), do: {Enum.reverse(acc), next(p)}

  defp cases(%{at: at} = p, c, acc) do
    {kind, test, p} =
      cond do
        word?(p, "case") ->
          {test, p} = Expressions.sequence(next(p), c)
          {:case, [test], p}

        word?(p, "default") ->
          {:default_case, [], next(p)}

        true ->
          unexpected(p)
      end

    {statements, p} = case_body(expect(p, ":"), c, [])
    cases(p, c, [node(p, kind, at, children: test ++ statements) | acc])
  end

  defp case_body(p, c, acc) do
    if at?(p, "}") or word?(p, "case") or word?(p, "default") do
      {Enum.reverse(acc), p}
    else
      {statement, p} = statement(p, c)
      case_body(p, c, [statement | acc])
    end
  end

  ## Loops with `for`

  defp loop(%{at: at} = p, c) do
    p = next(p)
    {modifiers, p} = if word?(p, "await"), do: {["await"], next(p)}, else: {[], p}
    inner = inside(c, p)
    {start, p} = p |> expect("(") |> loop_start(%{inner | in: false})

    {kind, parts, p} =
      cond do
        start != nil and word?(p, "of") ->
          {list, p} = Expressions.assignment(next(p), inner)
          {:for_of, [start, list], p}

        start != nil and word?(p, "in") ->
          {object, p} = Expressions.sequence(next(p), inner)
          {:for_in, [start, object], p}

        true ->
          {test, p} = p |> expect(";") |> unless_at(";", inner)
          {step, p} = p |> expect(";") |> unless_at(")", inner)
          {:for, [start, test, step], p}
      end

    {body, p} = p |> expect(")") |> part(c)
    {node(p, kind, at, modifiers: modifiers, children: parts ++ [body]), p}
  end

  defp unless_at(%{type: :punct, value: value} = p, value, _c), do: {nil, p}
  defp unless_at(p, _value, c), do: Expressions.sequence(p, c)

  defp loop_start(p, _c) when at?(p, ";"), do: {nil, p}

  defp loop_start(p, c) do
    case declares(p, c) do
      nil -> Expressions.sequence(p, c)
      {words, first} -> declarators(first, p.at, words, [], c)
    end
  end

  ## Declarations of variables

  @doc false
  # The words that start a declaration of variables here, such as `await using`, and the
  # place after them, or `nil` if there is none.
  def declares(%{type: :keyword, value: value} = p, _c) when value in ["var", "const"],
    do: {value, next(p)}

  def declares(%{type: :name, value: value} = p, c) when value in ["let", "using", "await"] do
    following = next(p)

    cond do
      not word?(p, value) -> nil
      value == "let" -> if target?(following), do: {"let", following}
      value == "using" -> if resource?(following, c, false), do: {"using", following}
      word?(following, "using") and not following.nl -> awaited(next(following), c)
      true -> nil
    end
  end

  def declares(_p, _c), do: nil

  defp target?(p), do: p.type == :name or at?(p, "[") or at?(p, "{")
  defp awaited(p, c), do: if(resource?(p, c, true), do: {"await using", p})

  # Whether the name after `using` is declared; `for (using of …)` uses a variable `using`.
  defp resource?(%{type: :name, nl: false} = p, c, await?) do
    following = next(p)

    not word?(p, "of") or c.in or (await? and word?(following, "of")) or
      (following.type == :punct and following.value in ["=", ";", ":"])
  end

  defp resource?(_p, _c, _await?), do: false

  @doc false
  def variables(p, at, words, modifiers, c) do
    {node, p} = declarators(p, at, words, modifiers, c)
    p = ended(p)
    {%{node | length: p.last - at}, p}
  end

  defp declarators(p, at, words, modifiers, c) do
    {list, p} = declarators(p, c, [])
    {node(p, :declaration, at, value: words, modifiers: modifiers, children: list), p}
  end

  defp declarators(p, c, acc) do
    {declarator, p} = declarator(p, c)
    acc = [declarator | acc]
    if at?(p, ","), do: declarators(next(p), c, acc), else: {Enum.reverse(acc), p}
  end

  defp declarator(%{at: at} = p, c) do
    {name, pattern, p} = Functions.target(p, c)
    p = if c.ts and at?(p, "!") and not p.nl, do: next(p), else: p
    {types, p} = Types.annotation(p, c)
    {value, p} = Functions.default(p, c)
    {node(p, :declarator, at, value: name, types: types, children: pattern ++ value), p}
  end

  ## Statements that start with a name

  defp word(value, %{at: at} = p, c) do
    following = next(p)

    cond do
      at?(following, ":") and not (value == "await" and c.await) ->
        {body, p} = part(next(following), c)
        {node(p, :labeled, at, value: value, children: [body]), p}

      Modules.declaration?(p, c) ->
        Modules.declaration(p, at, [], [], c)

      true ->
        expression(p, c)
    end
  end
end
