# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Members do
  @moduledoc false
  # Classes, interfaces and object literals, and what is in them.

  import SdmapJs.Cursor

  alias SdmapJs.Parser.{Expressions, Functions, Statements, Types}

  @modifiers ~w(static public private protected readonly abstract override declare accessor async
                get set export)
  @plain_modifiers ~w(static accessor async get set)

  @doc false
  # Decorators, such as `@Component({…})`.
  def decorators(p, c), do: decorators(p, c, [])

  defp decorators(%{at: at} = p, c, acc) when at?(p, "@") do
    {expression, p} = Expressions.call_member(next(p), %{c | decorator: true})
    decorators(p, c, [node(p, :decorator, at, children: [expression]) | acc])
  end

  defp decorators(p, _c, acc), do: {Enum.reverse(acc), p}

  ## Classes

  @doc false
  # A class from its word `class` on; its node starts at `at`.
  def class(p, kind, at, modifiers, decorators, c) do
    p = next(p)

    {name, p} =
      if p.type == :name and not (c.ts and heritage?(p)), do: {p.value, next(p)}, else: {nil, p}

    {generics, p} = Types.parameters(p, c)
    {extends, implements, p} = heritage(p, c, [], [])
    {members, p} = body(expect(p, "{"), inside(c, p), [])

    fields = [
      value: name,
      modifiers: modifiers,
      types: generics ++ implements,
      children: decorators ++ extends ++ members
    ]

    {node(p, kind, at, fields), p}
  end

  # `class implements Foo {}` has no name.
  defp heritage?(p), do: word?(p, "implements") and not at?(next(p), "{")

  defp heritage(%{at: at} = p, c, extends, implements) do
    cond do
      word?(p, "extends") ->
        {list, p} = heirs(next(p), c, [])
        heritage(p, c, [node(p, :extends, at, children: list) | extends], implements)

      c.ts and word?(p, "implements") ->
        {list, p} = heirs(next(p), c, [])
        heritage(p, c, extends, [node(p, :implements, at, children: list) | implements])

      true ->
        {Enum.reverse(extends), Enum.reverse(implements), p}
    end
  end

  # What is inherited: expressions with type arguments.
  defp heirs(%{at: at} = p, c, acc) do
    {value, p} = Expressions.call_member(p, c)
    {types, p} = if c.ts, do: Types.arguments(p, c), else: {[], p}
    # `Base<T>` is read as an expression with type arguments, which belong to the heir.
    {value, types} =
      if value.kind == :typed, do: {hd(value.children), value.types}, else: {value, types}

    acc = [node(p, :heir, at, children: [value], types: types) | acc]
    if at?(p, ","), do: heirs(next(p), c, acc), else: {Enum.reverse(acc), p}
  end

  defp body(p, _c, acc) when at?(p, "}"), do: {Enum.reverse(acc), next(p)}
  defp body(p, c, acc) when at?(p, ";"), do: body(next(p), c, acc)

  defp body(%{at: at} = p, c, acc) do
    {decorators, p} = decorators(p, c)

    {member, p} =
      if word?(p, "static") and at?(next(p), "{") do
        {block, p} = Statements.block(next(p), %{Functions.context(c, []) | await: true})
        {node(p, :static_block, at, children: [block]), p}
      else
        {modifiers, p} = modifiers(p, c, [])
        member(p, at, modifiers, decorators, c)
      end

    body(p, c, [member | acc])
  end

  # Words before a member that are no name themselves.
  defp modifiers(%{type: :name, value: value} = p, c, acc) when value in @modifiers do
    following = next(p)

    if (c.ts or value in @plain_modifiers) and modifies?(value, following),
      do: modifiers(following, c, [value | acc]),
      else: {Enum.reverse(acc), p}
  end

  defp modifiers(%{type: :keyword, value: value} = p, %{ts: true} = c, acc)
       when value in ["const", "export", "default", "in"] do
    following = next(p)

    if modifies?(value, following),
      do: modifiers(following, c, [value | acc]),
      else: {Enum.reverse(acc), p}
  end

  defp modifiers(p, _c, acc) when at?(p, "*"), do: {Enum.reverse(["*" | acc]), next(p)}
  defp modifiers(p, _c, acc), do: {Enum.reverse(acc), p}

  # Whether what follows a word can be the name of a member, on the same line where that counts.
  defp modifies?(word, %{nl: true}) when word not in ["static", "get", "set"], do: false
  defp modifies?(word, p) when word in ["get", "set"] and at?(p, "*"), do: false
  defp modifies?(_word, %{type: :punct, value: value}), do: value in ["[", "*", "{"]
  defp modifies?(_word, %{type: type}), do: type not in [:eof, :template]

  defp member(p, at, modifiers, decorators, c) do
    if c.ts and index?(p) do
      index(p, at, modifiers, decorators, c)
    else
      written = p.type
      {name, key, p} = name(p, c)
      {mark, p} = if c.ts, do: mark(p), else: {[], p}
      modifiers = modifiers ++ mark

      if at?(p, "(") or (c.ts and at?(p, "<")),
        do: method(p, at, name, written, modifiers, decorators ++ key, c),
        else: field(p, at, name, modifiers, decorators ++ key, c)
    end
  end

  defp mark(%{type: :punct, value: value} = p) when value in ["?", "!"], do: {[value], next(p)}
  defp mark(p), do: {[], p}

  defp field(p, at, name, modifiers, children, c) do
    c = Functions.context(c, [])
    {types, p} = Types.annotation(p, c)
    {value, p} = Functions.default(p, c)
    p = Statements.ended(p)
    fields = [value: name, modifiers: modifiers, types: types, children: children ++ value]
    {node(p, :field, at, fields), p}
  end

  defp method(p, at, name, written, modifiers, children, c) do
    {kind, modifiers} = kind(name, written, modifiers)
    {fields, p} = Functions.rest(p, Functions.context(c, modifiers))
    fields = Keyword.update!(fields, :children, &(children ++ &1))
    {node(p, kind, at, [value: name, modifiers: modifiers] ++ fields), p}
  end

  defp kind(name, written, modifiers) do
    cond do
      "get" in modifiers ->
        {:getter, List.delete(modifiers, "get")}

      "set" in modifiers ->
        {:setter, List.delete(modifiers, "set")}

      name == "constructor" and written in [:name, :string] and constructor?(modifiers) ->
        {:constructor, modifiers}

      true ->
        {:method, modifiers}
    end
  end

  defp constructor?(modifiers), do: modifiers -- ["static", "*", "async"] == modifiers

  @doc false
  # The name of a member: as text, or computed by the only node of a list.
  def name(%{type: type} = p, _c) when type in [:name, :keyword, :string, :number, :private],
    do: {p.value, [], next(p)}

  def name(%{at: at} = p, c) when at?(p, "[") do
    {value, p} = Expressions.assignment(next(p), inside(c, p))
    p = expect(p, "]")
    {nil, [node(p, :computed, at, children: [value])], p}
  end

  def name(p, _c), do: unexpected(p)

  ## Object literals

  @doc false
  def object(p, c) do
    {properties, q} = items(p, c, {"{", "}"}, &property/2)
    {node(q, :object, p.at, children: properties), q}
  end

  defp property(%{at: at} = p, c) when at?(p, "...") do
    {value, p} = Expressions.assignment(next(p), c)
    {node(p, :spread, at, children: [value]), p}
  end

  defp property(%{at: at} = p, c) do
    {modifiers, p} = modifiers(p, c, [])
    first = p
    {name, key, p} = name(p, c)

    cond do
      at?(p, "(") or (c.ts and at?(p, "<")) ->
        {kind, modifiers} = kind(nil, nil, modifiers)
        {fields, p} = Functions.rest(p, Functions.context(c, modifiers))
        fields = Keyword.update!(fields, :children, &(key ++ &1))
        {node(p, kind, at, [value: name, modifiers: modifiers] ++ fields), p}

      modifiers != [] ->
        unexpected(p)

      at?(p, ":") ->
        {kind, key} = written(first, p, key)
        {value, p} = Expressions.assignment(next(p), c)
        {node(p, :property, at, value: kind, children: [key, value]), p}

      first.type == :name ->
        shorthand(p, at, name, c)

      true ->
        unexpected(p)
    end
  end

  defp written(_first, _p, [%{children: [key]}]), do: {:computed, key}

  defp written(first, p, []) do
    kind = if first.type in [:string, :number], do: first.type, else: :identifier
    {:init, node(p, kind, first.at, value: first.value)}
  end

  # `{a}`, and `{a = 1}` where the object turns out to be a pattern.
  defp shorthand(p, at, name, c) do
    key = node(p, :identifier, at, value: name)

    case Functions.default(p, c) do
      {[], p} ->
        {node(p, :property, at, value: :shorthand, children: [key, key]), p}

      {[value], p} ->
        default = node(p, :default, at, children: [key, value])
        {node(p, :property, at, value: :shorthand, children: [key, default]), p}
    end
  end

  ## Interfaces and type literals

  @doc false
  # An interface from its word `interface` on.
  def interface(p, at, modifiers, c) do
    p = next(p)
    name = p.value
    {generics, p} = Types.parameters(next(p), c)
    {extends, implements, p} = heritage(p, c, [], [])
    {members, p} = signatures(p, inside(c, p))

    fields = [
      value: name,
      modifiers: modifiers,
      types: generics ++ extends ++ implements,
      children: members
    ]

    {node(p, :interface, at, fields), p}
  end

  @doc false
  # The members between `{` and `}` of an interface or a type literal.
  def signatures(p, c), do: signatures(expect(p, "{"), c, [])

  @doc false
  def signatures(p, _c, acc) when at?(p, "}"), do: {Enum.reverse(acc), next(p)}

  def signatures(%{at: at} = p, c, acc) do
    {fields, kind, p} = signature(p, c)
    p = separated(p)
    signatures(p, c, [node(p, kind, at, fields) | acc])
  end

  defp separated(p) when at?(p, ",") or at?(p, ";"), do: next(p)
  defp separated(p) when at?(p, "}"), do: p
  defp separated(%{nl: true} = p), do: p
  defp separated(p), do: unexpected(p)

  defp signature(p, c) when at?(p, "(") or at?(p, "<"), do: call(p, :call_signature, [], c)

  defp signature(p, c) do
    following = next(p)

    if word?(p, "new") and (at?(following, "(") or at?(following, "<")) do
      call(following, :construct_signature, [], c)
    else
      {modifiers, p} = modifiers(p, c, [])
      named(p, modifiers, c)
    end
  end

  defp named(p, modifiers, c) do
    if index?(p) do
      {fields, p} = index_fields(p, modifiers, [], c)
      {fields, :index_signature, p}
    else
      {name, key, p} = name(p, c)
      {mark, p} = mark(p)
      fields = [value: name, modifiers: modifiers ++ mark]

      if at?(p, "(") or at?(p, "<"),
        do: method_signature(p, fields, key, c),
        else: property_signature(p, fields, key, c)
    end
  end

  defp method_signature(p, fields, key, c) do
    {kind, modifiers} = kind(nil, nil, fields[:modifiers])
    kind = if kind == :method, do: :method_signature, else: kind
    {more, kind, p} = call(p, kind, key, c)
    {[value: fields[:value], modifiers: modifiers] ++ more, kind, p}
  end

  defp property_signature(p, fields, key, c) do
    {types, p} = Types.annotation(p, c)
    {value, p} = Functions.default(p, c)
    {[types: types, children: key ++ value] ++ fields, :property_signature, p}
  end

  defp call(p, kind, children, c) do
    {generics, p} = Types.parameters(p, c)
    {parameters, p} = Functions.parameters(p, c)
    {returned, p} = Types.returned(p, c)
    {[types: generics ++ returned, children: children ++ parameters], kind, p}
  end

  # `[key: string]: T`
  defp index?(p) when at?(p, "[") do
    name = next(p)
    name.type == :name and at?(next(name), ":")
  end

  defp index?(_p), do: false

  defp index(p, at, modifiers, decorators, c) do
    {fields, p} = index_fields(p, modifiers, decorators, c)
    p = Statements.ended(p)
    {node(p, :index_signature, at, fields), p}
  end

  defp index_fields(p, modifiers, children, c) do
    key = next(p)
    {types, after_key} = Types.annotation(next(key), c)
    parameter = node(after_key, :parameter, key.at, value: key.value, types: types)
    p = if at?(after_key, ","), do: next(after_key), else: after_key
    {types, p} = p |> expect("]") |> Types.annotation(c)
    {[modifiers: modifiers, types: types, children: children ++ [parameter]], p}
  end
end
