# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Modules do
  @moduledoc false
  # What a module declares, imports and exports.

  import SdmapJs.Cursor

  alias SdmapJs.Parser.{Expressions, Functions, Members, Statements, Types}

  # Words of TypeScript before a declaration.
  @ambient ~w(declare abstract public private protected static readonly override accessor)

  ## Declarations

  @doc false
  # Whether the name here starts a declaration and is no expression.
  def declaration?(%{type: :name, value: value} = p, c) do
    following = next(p)

    cond do
      not word?(p, value) -> false
      value in ["let", "using", "await"] -> Statements.declares(p, c) != nil
      value == "async" -> word?(following, "function") and not following.nl
      c.ts and not following.nl -> declares?(value, following, c)
      true -> false
    end
  end

  # Whether a word of TypeScript before this starts a declaration.
  defp declares?("global", p, _c), do: at?(p, "{")
  defp declares?("module", p, _c), do: p.type in [:name, :string]

  defp declares?(word, p, _c) when word in ["type", "interface", "namespace"],
    do: p.type == :name

  defp declares?(word, %{type: :keyword, value: value}, _c) when word in @ambient,
    do: value in ["var", "const", "function", "class", "enum", "import", "export"]

  defp declares?(word, p, c) when word in @ambient, do: p.type == :name and declaration?(p, c)
  defp declares?(_word, _p, _c), do: false

  @doc false
  # A declaration whose node starts at `at`, after the `modifiers` and `decorators`.
  def declaration(%{value: value} = p, _at, _modifiers, [_ | _], _c)
      when value not in ["class", "export", "abstract", "declare"],
      do: unexpected(p)

  def declaration(%{type: type, value: value} = p, at, modifiers, decorators, c)
      when type in [:name, :keyword] do
    case value do
      "function" -> Functions.function(p, :function, at, modifiers, c)
      "class" -> Members.class(p, :class, at, modifiers, decorators, c)
      "enum" when c.ts -> enum(p, at, modifiers, c)
      "const" -> constant(p, at, modifiers, c)
      "export" when decorators != [] -> export(p, at, decorators, c)
      "import" when modifiers != [] -> import_from(p, at, modifiers, c)
      _ -> word(p, at, modifiers, decorators, c)
    end
  end

  def declaration(p, _at, _modifiers, _decorators, _c), do: unexpected(p)

  defp constant(p, at, modifiers, c) do
    following = next(p)

    if c.ts and word?(following, "enum"),
      do: enum(following, at, modifiers ++ ["const"], c),
      else: Statements.variables(following, at, "const", modifiers, c)
  end

  defp word(%{value: value} = p, at, modifiers, decorators, c) do
    variables = Statements.declares(p, c)

    cond do
      variables != nil ->
        {words, p} = variables
        Statements.variables(p, at, words, modifiers, c)

      value == "async" or (c.ts and value in @ambient) ->
        declaration(next(p), at, modifiers ++ [value], decorators, c)

      c.ts ->
        typed(value, p, at, modifiers, c)

      true ->
        unexpected(p)
    end
  end

  defp typed("type", p, at, modifiers, c), do: alias_(next(p), at, modifiers, c)
  defp typed("interface", p, at, modifiers, c), do: Members.interface(p, at, modifiers, c)
  defp typed("global", p, at, modifiers, c), do: namespace(p, at, modifiers, c)

  defp typed(word, p, at, modifiers, c) when word in ["namespace", "module"],
    do: namespace(next(p), at, modifiers, c)

  defp typed(_word, p, _at, _modifiers, _c), do: unexpected(p)

  defp alias_(%{type: :name} = p, at, modifiers, c) do
    name = p.value
    {generics, p} = Types.parameters(next(p), c)
    {type, p} = p |> expect("=") |> aliased(c)
    p = Statements.ended(p)
    fields = [value: name, modifiers: modifiers, types: generics, children: [type]]
    {node(p, :type_alias, at, fields), p}
  end

  defp alias_(p, _at, _modifiers, _c), do: unexpected(p)

  # Only here `intrinsic` says that the compiler makes the type.
  defp aliased(p, c) do
    following = next(p)

    if word?(p, "intrinsic") and not at?(following, "."),
      do: {node(following, :keyword_type, p.at, value: "intrinsic"), following},
      else: Types.type(p, c)
  end

  defp enum(p, at, modifiers, c) do
    p = next(p)
    name = p.value
    {members, p} = p |> next() |> items(c, {"{", "}"}, &enum_member/2)
    {node(p, :enum, at, value: name, modifiers: modifiers, children: members), p}
  end

  defp enum_member(%{at: at} = p, c) do
    {name, key, p} = Members.name(p, c)
    {value, p} = Functions.default(p, c)
    {node(p, :enum_member, at, value: name, children: key ++ value), p}
  end

  # A namespace, or with a string as its name what another module has.
  defp namespace(p, at, modifiers, c) do
    {kind, name, p} =
      if p.type == :string do
        {:ambient_module, p.value, next(p)}
      else
        {name, p} = Types.entity(p)
        {:namespace, name, p}
      end

    {body, p} =
      if at?(p, "{") do
        {body, p} = Statements.block(p, c)
        {[body], p}
      else
        {[], Statements.ended(p)}
      end

    {node(p, kind, at, value: name, modifiers: modifiers, children: body), p}
  end

  ## Imports

  @doc false
  # An import from its word `import` on; its node starts at `at`.
  def import_from(p, at, modifiers, c) do
    p = next(p)
    {phase, p} = phase(p, c)
    modifiers = modifiers ++ phase

    cond do
      p.type == :string -> source(p, :import, at, modifiers, [], c)
      c.ts and p.type == :name and at?(next(p), "=") -> import_equals(p, at, modifiers)
      true -> imported(p, at, modifiers, c)
    end
  end

  defp imported(%{type: :name, at: start, value: name} = p, at, modifiers, c) do
    p = next(p)
    default = node(p, :import_specifier, start, value: {"default", name})
    {others, p} = if at?(p, ","), do: names(next(p), c, :import_specifier), else: {[], p}
    p |> from() |> source(:import, at, modifiers, [default | others], c)
  end

  defp imported(p, at, modifiers, c) do
    {names, p} = names(p, c, :import_specifier)
    p |> from() |> source(:import, at, modifiers, names, c)
  end

  # `type`, `defer` or `source` before what is imported, where it is no name itself.
  defp phase(%{type: :name, value: value} = p, c) when value in ["type", "defer", "source"] do
    following = next(p)

    phase? =
      (value != "type" or c.ts) and
        (at?(following, "{") or at?(following, "*") or
           (following.type == :name and
              (not word?(following, "from") or word?(next(following), "from") or
                 at?(next(following), "="))))

    if phase?, do: {[value], following}, else: {[], p}
  end

  defp phase(p, _c), do: {[], p}

  defp from(p), do: if(word?(p, "from"), do: next(p), else: unexpected(p))

  defp import_equals(%{value: name} = p, at, modifiers) do
    p = next(next(p))
    start = p.at

    {value, p} =
      if word?(p, "require") and at?(next(p), "(") do
        string = next(next(p))
        if string.type != :string, do: unexpected(string)
        p = string |> next() |> expect(")")
        {node(p, :require, start, value: string.value), p}
      else
        {name, p} = Types.entity(p)
        {node(p, :entity, start, value: name), p}
      end

    p = Statements.ended(p)
    {node(p, :import_equals, at, value: name, modifiers: modifiers, children: [value]), p}
  end

  # The source of an import or export, its attributes, and the end.
  defp source(%{type: :string, value: source} = p, kind, at, modifiers, children, c) do
    p = next(p)
    {attributes, p} = attributes(p, c)
    p = Statements.ended(p)
    fields = [value: source, modifiers: modifiers, children: children ++ attributes]
    {node(p, kind, at, fields), p}
  end

  defp source(p, _kind, _at, _modifiers, _children, _c), do: unexpected(p)

  # `with { type: "json" }`, before written with `assert`.
  defp attributes(%{at: at} = p, c) do
    following = next(p)

    if at?(following, "{") and (word?(p, "with") or (word?(p, "assert") and not p.nl)) do
      {object, p} = Members.object(following, c)
      {[node(p, :import_attributes, at, children: object.children)], p}
    else
      {[], p}
    end
  end

  # `* as ns` or `{a, b as c}`.
  defp names(%{at: at} = p, _c, kind) when at?(p, "*") do
    p = next(p)

    if word?(p, "as") do
      {name, p} = name(next(p))
      {[node(p, kind, at, value: {"*", name})], p}
    else
      {[], p}
    end
  end

  defp names(p, c, kind), do: items(p, c, {"{", "}"}, &specifier(&1, &2, kind))

  defp specifier(%{at: at} = p, _c, kind) do
    {modifiers, p} = if type_only?(p), do: {["type"], next(p)}, else: {[], p}
    {name, p} = name(p)
    {other, p} = if word?(p, "as"), do: name(next(p)), else: {name, p}
    {node(p, kind, at, value: {name, other}, modifiers: modifiers), p}
  end

  # Whether `type` marks a specifier: `{type A}`, but not `{type}` or `{type as A}`.
  defp type_only?(p) do
    if word?(p, "type") do
      second = next(p)
      third = next(second)

      cond do
        second.type not in [:name, :keyword, :string] -> false
        not word?(second, "as") -> true
        # `{type as as B}` imports the type `as`, `{type as as}` the value `type`.
        word?(third, "as") -> next(third).type in [:name, :keyword, :string]
        true -> third.type not in [:name, :keyword, :string]
      end
    else
      false
    end
  end

  defp name(%{type: type} = p) when type in [:name, :keyword, :string], do: {p.value, next(p)}
  defp name(p), do: unexpected(p)

  ## Exports

  @doc false
  def export(p, c), do: export(p, p.at, [], c)

  defp export(p, at, decorators, c) do
    p = next(p)

    cond do
      word?(p, "default") -> default(next(p), at, decorators, c)
      braces?(p) -> exported(p, at, [], c)
      word?(p, "type") and braces?(next(p)) -> exported(next(p), at, ["type"], c)
      word?(p, "import") -> import_from(p, at, ["export"], c)
      whole?(p, c) -> whole(p, at, c)
      true -> declared(p, at, ["export"], decorators, c)
    end
  end

  defp whole?(p, c), do: c.ts and (at?(p, "=") or word?(p, "as"))

  # `export = value`, or `export as namespace Name`
  defp whole(p, at, c) when at?(p, "="), do: value(next(p), :export_equals, at, c)

  defp whole(p, at, _c) do
    p = p |> next() |> expect("namespace")
    {name, p} = name(p)
    p = Statements.ended(p)
    {node(p, :export_namespace, at, value: name), p}
  end

  defp braces?(p), do: at?(p, "{") or at?(p, "*")

  defp declared(p, at, modifiers, decorators, c) do
    {more, p} = Members.decorators(p, c)
    declaration(p, at, modifiers, decorators ++ more, c)
  end

  defp exported(p, at, modifiers, c) do
    modifiers = if at?(p, "*"), do: modifiers ++ ["*"], else: modifiers
    {names, p} = names(p, c, :export_specifier)

    if word?(p, "from") do
      source(next(p), :export, at, modifiers, names, c)
    else
      if "*" in modifiers, do: unexpected(p)
      p = Statements.ended(p)
      {node(p, :export, at, modifiers: modifiers, children: names), p}
    end
  end

  defp value(p, kind, at, c) do
    {value, p} = Expressions.assignment(p, c)
    p = Statements.ended(p)
    {node(p, kind, at, children: [value]), p}
  end

  defp default(p, at, decorators, c) do
    if default_declaration?(p, c),
      do: declared(p, at, ["export", "default"], decorators, c),
      else: value(p, :export_default, at, c)
  end

  defp default_declaration?(%{type: :keyword, value: value}, _c),
    do: value in ["function", "class"]

  defp default_declaration?(%{type: :name, value: "async"} = p, c), do: declaration?(p, c)

  defp default_declaration?(%{type: :name, value: value} = p, c)
       when value in ["abstract", "interface"],
       do: declaration?(p, c)

  defp default_declaration?(p, _c), do: at?(p, "@")
end
