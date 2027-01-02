# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Functions do
  @moduledoc false
  # Functions: their parameters, patterns and bodies.

  import SdmapJs.Cursor

  alias SdmapJs.Parser.{Expressions, Members, Statements, Types}

  @parameter_modifiers ~w(public private protected readonly override)

  @doc false
  # The context in a function with these modifiers.
  def context(c, modifiers) do
    %{
      c
      | await: "async" in modifiers,
        yield: "*" in modifiers,
        in: true,
        then: false,
        decorator: false
    }
  end

  @doc false
  # A function from its word `function` on; its node starts at `at`.
  def function(p, kind, at, modifiers, c) do
    p = next(p)
    {modifiers, p} = if at?(p, "*"), do: {modifiers ++ ["*"], next(p)}, else: {modifiers, p}
    {name, p} = if p.type == :name, do: {p.value, next(p)}, else: {nil, p}
    {fields, p} = rest(p, context(c, modifiers))
    {node(p, kind, at, [value: name, modifiers: modifiers] ++ fields), p}
  end

  @doc false
  # What follows the name of a function: type parameters, parameters, what it
  # returns, and the body, which a declaration of TypeScript may lack.
  def rest(p, c) do
    c = deeper(c, p)
    {generics, p} = Types.parameters(p, c)
    {parameters, p} = parameters(p, c)
    {returned, p} = Types.returned(p, c)

    {body, p} =
      if at?(p, "{") or not c.ts do
        {body, p} = Statements.block(p, c)
        {[body], p}
      else
        {[], Statements.ended(p)}
      end

    {[types: generics ++ returned, children: parameters ++ body], p}
  end

  @doc false
  # The parameters with their parentheses.
  def parameters(p, c), do: items(p, c, {"(", ")"}, &parameter/2)

  defp parameter(%{at: at} = p, c) do
    {decorators, p} = Members.decorators(p, c)
    {modifiers, p} = if c.ts, do: modifiers(p, []), else: {[], p}
    {modifiers, p} = if at?(p, "..."), do: {modifiers ++ ["..."], next(p)}, else: {modifiers, p}
    {name, pattern, p} = target(p, c)

    {modifiers, p} =
      if c.ts and at?(p, "?"), do: {modifiers ++ ["?"], next(p)}, else: {modifiers, p}

    {types, p} = Types.annotation(p, c)
    {default, p} = default(p, c)

    fields = [
      value: name,
      modifiers: modifiers,
      types: types,
      children: decorators ++ pattern ++ default
    ]

    {node(p, :parameter, at, fields), p}
  end

  defp modifiers(%{type: :name, value: value} = p, acc) when value in @parameter_modifiers do
    after_word = next(p)

    if after_word.type == :name or at?(after_word, "{") or at?(after_word, "["),
      do: modifiers(after_word, [value | acc]),
      else: {Enum.reverse(acc), p}
  end

  defp modifiers(p, acc), do: {Enum.reverse(acc), p}

  @doc false
  # What a value is bound to: a name, or a pattern as the only node of a list.
  def target(%{type: :name} = p, _c), do: {p.value, [], next(p)}
  def target(%{type: :keyword, value: "this"} = p, %{ts: true}), do: {"this", [], next(p)}

  def target(p, c) do
    {pattern, p} = pattern(p, c)
    {nil, [pattern], p}
  end

  @doc false
  # The value after a `=`, if there is one.
  def default(p, c) when at?(p, "=") do
    {value, p} = Expressions.assignment(next(p), c)
    {[value], p}
  end

  def default(p, _c), do: {[], p}

  @doc false
  def pattern(p, c) when at?(p, "["), do: pattern(p, c, {"[", "]"}, :array_pattern, &slot/2)
  def pattern(p, c) when at?(p, "{"), do: pattern(p, c, {"{", "}"}, :object_pattern, &property/2)
  def pattern(p, _c), do: unexpected(p)

  defp pattern(p, c, brackets, kind, part) do
    {parts, q} = items(p, c, brackets, part)
    {node(q, kind, p.at, children: parts), q}
  end

  # Nothing between two commas is a hole.
  defp slot(p, _c) when at?(p, ","), do: {nil, p}
  defp slot(p, c), do: binding(p, p.at, [], c)

  defp property(p, c) when at?(p, "..."), do: binding(p, p.at, [], c)

  defp property(%{at: at} = p, c) do
    if p.type == :name and not at?(next(p), ":") do
      binding(p, at, [], c)
    else
      {key, p} = key(p, c)
      binding(expect(p, ":"), at, [key], c)
    end
  end

  defp key(%{at: at} = p, c) do
    {name, computed, p} = Members.name(p, c)
    {node(p, :key, at, value: name, children: computed), p}
  end

  # One part of a pattern: `a`, `a = 1`, `...rest`, or after its key a pattern again.
  defp binding(p, at, key, c) do
    {modifiers, p} = if at?(p, "..."), do: {["..."], next(p)}, else: {[], p}
    {name, pattern, p} = target(p, c)
    {default, p} = default(p, c)

    {node(p, :binding, at,
       value: name,
       modifiers: modifiers,
       children: key ++ pattern ++ default
     ), p}
  end
end
