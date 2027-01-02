# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Types do
  @moduledoc false
  # The types of TypeScript.

  import SdmapJs.Cursor

  alias SdmapJs.Parser.{Expressions, Functions, Members}

  @simple ~w(any unknown string number bigint symbol boolean undefined object never)

  @doc false
  # The type after a `:`, if there is one.
  def annotation(p, %{ts: true} = c) when at?(p, ":") do
    {type, p} = type(next(p), c)
    {[type], p}
  end

  def annotation(p, _c), do: {[], p}

  @doc false
  # What a function returns, after a `:`, which may be a condition on a parameter.
  def returned(p, %{ts: true} = c) when at?(p, ":") do
    {type, p} = predicate(next(p), c)
    {[type], p}
  end

  def returned(p, _c), do: {[], p}

  # `x is T`, `asserts x`, `asserts x is T`, or a type.
  defp predicate(%{at: at} = p, c) do
    c = %{c | extends: true}
    after_word = next(p)

    cond do
      word?(p, "asserts") and not after_word.nl and subject?(after_word) and
          not word?(after_word, "is") ->
        condition(after_word, at, ["asserts"], c)

      subject?(p) and word?(after_word, "is") and not after_word.nl ->
        condition(p, at, [], c)

      true ->
        type(p, c)
    end
  end

  defp subject?(p), do: p.type == :name or word?(p, "this")

  defp condition(%{value: name} = p, at, modifiers, c) do
    p = next(p)

    {types, p} =
      if word?(p, "is") and not p.nl do
        {type, p} = type(next(p), c)
        {[type], p}
      else
        {[], p}
      end

    {node(p, :type_predicate, at, value: name, modifiers: modifiers, children: types), p}
  end

  @doc false
  def type(p, c) do
    c = deeper(c, p)

    cond do
      at?(p, "<") -> function(p, :function_type, [], p.at, c)
      at?(p, "(") and function?(next(p), c) -> function(p, :function_type, [], p.at, c)
      word?(p, "new") -> function(next(p), :constructor_type, [], p.at, c)
      word?(p, "abstract") and word?(next(p), "new") -> abstract(p, c)
      true -> conditional(p, c)
    end
  end

  defp abstract(p, c), do: function(next(next(p)), :constructor_type, ["abstract"], p.at, c)

  defp function(p, kind, modifiers, at, c) do
    {types, p} = parameters(p, c)
    {children, p} = Functions.parameters(p, c)
    {returned, p} = predicate(expect(p, "=>"), c)
    fields = [modifiers: modifiers, types: types ++ [returned], children: children]
    {node(p, kind, at, fields), p}
  end

  # Whether the parentheses that opened before `p` are the parameters of a function type.
  defp function?(p, _c) when at?(p, ")") or at?(p, "..."), do: true

  defp function?(p, c) do
    after_first =
      cond do
        p.type == :name or word?(p, "this") -> next(p)
        at?(p, "{") or at?(p, "[") -> attempt(p, :pattern, fn -> skip_pattern(p, c) end)
        true -> nil
      end

    case after_first do
      %{type: :punct, value: v} when v in [":", ",", "?", "="] -> true
      %{type: :punct, value: ")"} = p -> at?(next(p), "=>")
      _ -> false
    end
  end

  defp skip_pattern(p, c), do: p |> Functions.pattern(c) |> elem(1)

  defp conditional(p, c) do
    at = p.at
    {type, p} = union(p, c)

    if c.extends and word?(p, "extends") and not p.nl do
      {limit, p} = type(next(p), %{c | extends: false})
      {yes, p} = type(expect(p, "?"), %{c | extends: true})
      {no, p} = type(expect(p, ":"), %{c | extends: true})
      {node(p, :conditional_type, at, children: [type, limit, yes, no]), p}
    else
      {type, p}
    end
  end

  defp union(p, c), do: joined(p, c, "|", :union_type, &intersection/2)
  defp intersection(p, c), do: joined(p, c, "&", :intersection_type, &operator/2)

  # Types joined by an operator, which may also stand before the first.
  defp joined(p, c, op, kind, part) do
    at = p.at
    leading? = at?(p, op)
    p = if leading?, do: next(p), else: p
    {first, p} = member(p, c, part)
    {list, p} = more(p, c, op, part, [first])

    case list do
      [one] when not leading? -> {one, p}
      _ -> {node(p, kind, at, children: list), p}
    end
  end

  defp more(p, c, op, part, acc) when at?(p, op) do
    {type, p} = p |> next() |> member(c, part)
    more(p, c, op, part, [type | acc])
  end

  defp more(p, _c, _op, _part, acc), do: {Enum.reverse(acc), p}

  # A function type may stand in a union, though only as its last part is it clear.
  defp member(p, c, part) do
    if at?(p, "<") or word?(p, "new") or (at?(p, "(") and function?(next(p), c)),
      do: type(p, c),
      else: part.(p, c)
  end

  defp operator(p, c) do
    cond do
      p.type == :name and p.value in ["keyof", "unique", "readonly"] and operand?(next(p)) ->
        {type, after_type} = operator(next(p), deeper(c, p))
        {node(after_type, :type_operator, p.at, value: p.value, children: [type]), after_type}

      word?(p, "infer") and next(p).type == :name ->
        infer(p, c)

      true ->
        {type, after_type} = primary(p, c)
        postfix(type, p.at, after_type, c)
    end
  end

  # Whether a type starts here, so that the word before it is an operator.
  defp operand?(%{type: :punct, value: v}), do: v in ["(", "[", "{", "<"]
  defp operand?(%{type: :eof}), do: false
  defp operand?(%{type: :keyword} = p), do: p.value not in ["extends", "in", "instanceof"]
  defp operand?(_p), do: true

  defp infer(%{at: at} = p, c) do
    name = next(p)
    after_name = next(name)

    {types, p} = limit(after_name, c) || {[], after_name}
    {node(p, :infer_type, at, value: name.value, children: types), p}
  end

  # What `infer U` extends; before a `?`, the `extends` is that of a conditional type.
  defp limit(p, c) do
    if word?(p, "extends"), do: attempt(p, {:infer, c.extends}, fn -> limited(p, c) end)
  end

  defp limited(p, c) do
    {type, p} = type(next(p), %{c | extends: false})
    if c.extends and at?(p, "?"), do: unexpected(p), else: {[type], p}
  end

  defp postfix(type, at, p, c) when at?(p, "[") and not p.nl do
    inner = next(p)

    if at?(inner, "]") do
      p = next(inner)
      postfix(node(p, :array_type, at, children: [type]), at, p, c)
    else
      {index, p} = type(inner, inside(c, p))
      p = expect(p, "]")
      postfix(node(p, :indexed_type, at, children: [type, index]), at, p, c)
    end
  end

  defp postfix(type, _at, p, _c), do: {type, p}

  ## Types without operators

  defp primary(%{type: :name, value: value} = p, c) when value in @simple do
    after_word = next(p)

    if at?(after_word, "."),
      do: reference(p, c),
      else: {node(after_word, :keyword_type, p.at, value: value), after_word}
  end

  defp primary(%{type: :name} = p, c), do: reference(p, c)

  defp primary(%{type: :keyword, value: value} = p, _c) when value in ["void", "null", "this"] do
    after_word = next(p)
    {node(after_word, :keyword_type, p.at, value: value), after_word}
  end

  defp primary(%{type: :keyword, value: "typeof"} = p, c) do
    if word?(next(p), "import") do
      imported(next(p), p.at, ["typeof"], c)
    else
      {name, after_name} = entity(next(p))

      {types, after_types} =
        if after_name.nl, do: {[], after_name}, else: arguments(after_name, c)

      {node(after_types, :type_query, p.at, value: name, types: types), after_types}
    end
  end

  defp primary(%{type: :keyword, value: "import"} = p, c), do: imported(p, p.at, [], c)

  defp primary(%{type: :keyword, value: value} = p, c) when value in ["true", "false"],
    do: literal(p, c)

  defp primary(%{type: type} = p, c) when type in [:string, :number], do: literal(p, c)
  defp primary(p, c) when at?(p, "-"), do: literal(p, c)

  defp primary(%{type: :template} = p, c) do
    {value, types, after_template} = Expressions.template(p, inside(c, p), &type/2)
    {node(after_template, :template_type, p.at, value: value, children: types), after_template}
  end

  defp primary(p, c) when at?(p, "(") do
    {type, p} = type(next(p), inside(c, p))
    {type, expect(p, ")")}
  end

  defp primary(p, c) when at?(p, "[") do
    {elements, q} = items(p, c, {"[", "]"}, &element/2)
    {node(q, :tuple_type, p.at, children: elements), q}
  end

  defp primary(p, c) when at?(p, "{") do
    inner = inside(c, p)

    if mapped?(next(p)) do
      mapped(next(p), inner, p.at)
    else
      {members, after_members} = Members.signatures(p, inner)
      {node(after_members, :type_literal, p.at, children: members), after_members}
    end
  end

  defp primary(p, _c), do: unexpected(p)

  defp literal(p, c) do
    {value, after_value} = value(p, c)
    {node(after_value, :literal_type, p.at, children: [value]), after_value}
  end

  # A negative number, or a value alone: a `[` after it belongs to the type.
  defp value(p, c) do
    if at?(p, "-"), do: Expressions.unary(p, c), else: Expressions.primary(p, c)
  end

  @doc false
  # A name of a type, such as `ns.Page`, with its type arguments.
  def reference(%{at: at} = p, c) do
    {name, p} = entity(p)
    {types, p} = if p.nl, do: {[], p}, else: arguments(p, c)
    {node(p, :type_reference, at, value: name, types: types), p}
  end

  @doc false
  # Names joined by dots.
  def entity(%{type: type} = p) when type in [:name, :keyword], do: entity(next(p), [p.value])
  def entity(p), do: unexpected(p)

  defp entity(p, acc) when at?(p, ".") do
    case next(p) do
      %{type: type} = name when type in [:name, :keyword, :private] ->
        entity(next(name), [name.value | acc])

      p ->
        unexpected(p)
    end
  end

  defp entity(p, acc), do: {acc |> Enum.reverse() |> Enum.join("."), p}

  defp imported(p, at, modifiers, c) do
    p = p |> next() |> expect("(")
    {source, p} = type(p, inside(c, p))

    {options, p} =
      if at?(p, ",") and not at?(next(p), ")") do
        {options, p} = Expressions.assignment(next(p), inside(c, p))
        {[options], p}
      else
        {[], p}
      end

    p = if at?(p, ","), do: next(p), else: p
    p = expect(p, ")")
    {name, p} = if at?(p, "."), do: entity(next(p)), else: {nil, p}
    {types, p} = if p.nl, do: {[], p}, else: arguments(p, c)
    fields = [value: name, modifiers: modifiers, children: [source | options], types: types]
    {node(p, :import_type, at, fields), p}
  end

  defp element(%{at: at} = p, c) do
    {rest, name} = if at?(p, "..."), do: {["..."], next(p)}, else: {[], p}

    case named(name) do
      {optional, after_colon} ->
        {type, p} = type(after_colon, c)
        fields = [value: name.value, modifiers: rest ++ optional, children: [type]]
        {node(p, :named_type, at, fields), p}

      nil when rest != [] ->
        {type, p} = type(name, c)
        {node(p, :rest_type, at, children: [type]), p}

      nil ->
        {type, p} = type(p, c)

        if at?(p, "?") do
          p = next(p)
          {node(p, :optional_type, at, children: [type]), p}
        else
          {type, p}
        end
    end
  end

  # After a name and a colon in a tuple: whether it may be missing, and where its type starts.
  defp named(%{type: type} = p) when type in [:name, :keyword] do
    p = next(p)
    after_mark = if at?(p, "?"), do: next(p), else: p

    if at?(after_mark, ":"),
      do: {if(at?(p, "?"), do: ["?"], else: []), next(after_mark)}
  end

  defp named(_p), do: nil

  # `{ [K in T]: … }`, also with `readonly`, `+readonly` or `-readonly`.
  defp mapped?(p) when at?(p, "+") or at?(p, "-"), do: word?(next(p), "readonly")

  defp mapped?(p) do
    p = if word?(p, "readonly"), do: next(p), else: p
    at?(p, "[") and next(p).type == :name and word?(next(next(p)), "in")
  end

  defp mapped(p, c, at) do
    {readonly, p} = mark(p, "readonly")
    name = next(p)
    {keys, p} = type(next(next(name)), c)

    {as, p} =
      if word?(p, "as") do
        {type, p} = type(next(p), c)
        {[type], p}
      else
        {[], p}
      end

    {optional, p} = p |> expect("]") |> mark("?")
    {value, p} = annotation(p, c)
    p = if at?(p, ";") or at?(p, ","), do: next(p), else: p
    {members, p} = Members.signatures(p, c, [])

    parameter = %{
      node(p, :type_parameter, name.at, value: name.value, children: [keys])
      | length: keys.offset + keys.length - name.at
    }

    fields = [
      modifiers: readonly ++ optional,
      types: [parameter],
      children: as ++ value ++ members
    ]

    {node(p, :mapped_type, at, fields), p}
  end

  # `readonly`, `+?` or `-?`, as it is written.
  defp mark(p, word) when at?(p, "+") or at?(p, "-"),
    do: {[p.value <> word], p |> next() |> expect(word)}

  defp mark(%{value: word} = p, word) when p.type != :string, do: {[word], next(p)}
  defp mark(p, _word), do: {[], p}

  ## Type parameters and arguments

  @doc false
  # The type parameters between `<` and `>`, if there are any.
  def parameters(p, %{ts: true} = c) when at?(p, "<"),
    do: items(p, c, {"<", ">"}, &parameter/2)

  def parameters(p, _c), do: {[], p}

  defp parameter(%{at: at} = p, c) do
    {modifiers, p} = variance(p, [])
    if p.type != :name, do: unexpected(p)
    name = p.value
    {limit, p} = optional(next(p), "extends", c)
    {default, p} = optional(p, "=", c)
    # The first child is what the parameter extends, also if it only has a default.
    children = if limit == [] and default != [], do: [nil | default], else: limit ++ default

    fields = [value: name, modifiers: modifiers, children: children]
    {node(p, :type_parameter, at, fields), p}
  end

  defp variance(%{value: value, type: type} = p, acc)
       when value in ["const", "in", "out"] and type in [:name, :keyword] do
    after_word = next(p)

    if after_word.type == :name or word?(after_word, "in"),
      do: variance(after_word, [value | acc]),
      else: {Enum.reverse(acc), p}
  end

  defp variance(p, acc), do: {Enum.reverse(acc), p}

  defp optional(%{value: word, type: type} = p, word, c) when type in [:punct, :keyword] do
    {type, p} = type(next(p), c)
    {[type], p}
  end

  defp optional(p, _word, _c), do: {[], p}

  @doc false
  # The type arguments between `<` and `>`, if there are any.
  def arguments(p, c) when at?(p, "<"),
    do: once(p, :arguments, fn -> arguments(next(p), inside(c, p), []) end)

  # A `<<` here starts two lists: `f<<T>(x: T) => void>`.
  def arguments(p, c) when at?(p, "<<"), do: arguments(second(p), inside(c, p), [])
  def arguments(p, _c), do: {[], p}

  defp arguments(p, c, acc) do
    {type, p} = type(p, c)

    cond do
      at?(p, ",") -> arguments(next(p), c, [type | acc])
      at?(p, ">") -> {Enum.reverse([type | acc]), next(p)}
      true -> unexpected(p)
    end
  end

  defp second(p), do: %{p | value: "<", at: p.at + 1}
end
