# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source.ElixirFile do
  @moduledoc """
  The modules of an Elixir source file (see `SdmapBeam.Source`).

  The file is parsed by `Code.string_to_quoted/2` with an encoder that
  keeps every name as text, `{:atom, name}`, so that no atom is created.
  """

  alias SdmapBeam.Source
  alias SdmapBeam.Source.ElixirType

  # What defines a function or a macro, and whether other modules can use it.
  @functions %{
    "def" => {:function, true},
    "defp" => {:function, false},
    "defdelegate" => {:function, true},
    "defmacro" => {:macro, true},
    "defmacrop" => {:macro, false},
    "defguard" => {:macro, true},
    "defguardp" => {:macro, false}
  }
  @branches ~w(if unless case cond with for try)
  # What a module body holds that writes no function of its own.
  @silent ~w(alias import require)

  @doc "The modules of the text of a file."
  @spec read(String.t()) :: {:ok, [Source.unit()], []} | {:error, Source.reason()}
  def read(text) do
    with {:ok, ast} <- parse(text) do
      env = %{module: nil, aliases: %{}, branch: nil, depth: 0, targets: 32}
      {_env, _unit, units} = walk(statements(ast), env, nil, [])
      {:ok, units |> Enum.reverse() |> Enum.sort_by(& &1.line), []}
    end
  end

  @doc """
  The syntax tree of Elixir code, in which each name of the code, also that
  of a variable or a call, is `{:atom, name}`.

      iex> SdmapBeam.Source.ElixirFile.parse("[app: :shop]")
      {:ok, [{{:atom, "app"}, {:atom, "shop"}}]}
  """
  @spec parse(String.t()) :: {:ok, term()} | {:error, Source.reason()}
  def parse(text) do
    opts = [
      static_atoms_encoder: fn name, _meta -> {:ok, {:atom, name}} end,
      emit_warnings: false
    ]

    case Code.string_to_quoted(text, opts) do
      {:ok, ast} -> {:ok, ast}
      {:error, {meta, _message, _token}} -> {:error, {:syntax, meta[:line]}}
    end
  end

  defp statements({:__block__, _, list}), do: list
  defp statements(nil), do: []
  defp statements(one), do: [one]

  # Goes through the statements of a file or a module. `unit` gathers what
  # the module around them has, `units` the modules that are complete.
  defp walk(statements, env, unit, units) do
    Enum.reduce(statements, {env, unit, units}, fn statement, {env, unit, units} ->
      statement(statement, env, unit, units)
    end)
  end

  defp statement({{:atom, "defmodule"}, meta, [name, body]}, env, unit, units) do
    case module_name(name, env) do
      nil ->
        {env, unit, units}

      name ->
        # A module in a module is known by its last name there.
        inner = module(name, meta, body, env, units)
        short = name |> String.split(".") |> List.last()
        aliases = if env.module, do: Map.put(env.aliases, short, name), else: env.aliases
        {%{env | aliases: aliases}, unit, inner}
    end
  end

  defp statement({{:atom, "defprotocol"}, meta, [name, body]}, env, unit, units),
    do: statement({{:atom, "defmodule"}, meta, [name, body]}, env, unit, units)

  defp statement({{:atom, "defimpl"}, meta, [protocol | rest]}, env, unit, units) do
    options = rest |> Enum.filter(&is_list/1) |> Enum.concat()
    protocol = ElixirType.module(protocol, env)

    targets =
      case option(options, "for") do
        nil -> [env.module]
        list when is_list(list) -> Enum.map(list, &ElixirType.module(&1, env))
        one -> [ElixirType.module(one, env)]
      end

    # The body is read for each type, so their number is bounded, and one in another
    # has a single type.
    targets = for target when is_binary(target) <- Enum.take(targets, env.targets), do: target
    inner = %{env | targets: 1}

    units =
      if protocol,
        do: Enum.reduce(targets, units, &module(protocol <> "." <> &1, meta, options, inner, &2)),
        else: units

    {env, unit, units}
  end

  defp statement({{:atom, "alias"}, _, args}, env, unit, units),
    do: {%{env | aliases: ElixirType.aliases(args, env)}, unit, units}

  defp statement({{:atom, name}, _, _}, env, unit, units) when name in @silent,
    do: {env, unit, units}

  defp statement(_statement, env, nil, units), do: {env, nil, units}

  defp statement({:@, _, [{{:atom, name}, _, [value]}]}, env, unit, units),
    do: {env, attribute(name, value, env, unit), units}

  defp statement({{:atom, define}, meta, [head | body]}, env, unit, units)
       when is_map_key(@functions, define) do
    meta =
      if body == [] and define in ["def", "defp", "defmacro", "defmacrop"],
        do: [{:head, true} | meta],
        else: meta

    {env, define(@functions[define], head, meta, env, unit), units}
  end

  # Code under a condition may not have been compiled.
  defp statement({{:atom, name}, meta, args}, env, unit, units)
       when name in @branches and is_list(args) do
    unit = if name == "for", do: written(unit, meta), else: unit

    branches =
      for {_block, body} <- List.last(args, []) |> List.wrap(),
          branch <- branches(body),
          do: branch

    {unit, units} =
      for {branch, n} <- Enum.with_index(branches), reduce: {unit, units} do
        {unit, units} ->
          {_env, unit, units} =
            walk(
              branch,
              %{env | branch: {line(meta), n, env.depth}, depth: env.depth + 1},
              unit,
              units
            )

          {unit, units}
      end

    {env, unit, units}
  end

  defp statement({name, _, args} = call, env, unit, units) when name != :@ and is_list(args),
    do: {env, lines(call, unit), units}

  defp statement(_statement, env, unit, units), do: {env, unit, units}

  defp branches([{:->, _, _} | _] = clauses),
    do: for({:->, _, [_, body]} <- clauses, do: statements(body))

  defp branches(body), do: [statements(body)]

  # The value of an option or of a block, such as `do`, which has another
  # form where it is written as a keyword.
  defp option(options, name) when is_list(options) do
    Enum.find_value(options, fn
      {{:atom, ^name}, value} -> value
      {key, value} when is_atom(key) -> if Atom.to_string(key) == name, do: value
      _ -> nil
    end)
  end

  defp option(_options, _name), do: nil

  ## Modules

  defp module(name, meta, body, env, units) do
    unit = %{
      name: name,
      line: line(meta),
      documentation: nil,
      doc: nil,
      deprecated: nil,
      heads: %{},
      specs: %{},
      types: %{},
      required: [],
      written: MapSet.new()
    }

    {_env, unit, units} =
      body |> option("do") |> statements() |> walk(%{env | module: name}, unit, units)

    [complete(unit) | units]
  end

  defp module_name({:__aliases__, _, _} = name, %{module: nil} = env),
    do: ElixirType.module(name, %{env | aliases: %{}})

  defp module_name({:__aliases__, _, [{:atom, _} | _]} = name, env) do
    case ElixirType.module(name, %{env | aliases: %{}}) do
      nil -> nil
      inner -> ElixirType.short_enough(env.module <> "." <> inner)
    end
  end

  defp module_name(name, env), do: ElixirType.module(name, env)

  defp complete(unit) do
    %{
      name: unit.name,
      line: unit.line,
      documentation: unit.documentation,
      functions:
        unit.heads
        |> Enum.map(&code(&1, unit.specs))
        |> Enum.sort_by(&{&1.line, &1.name, &1.arity, &1.kind}),
      fields: fields(unit),
      records: [],
      written: unit.written
    }
  end

  # The first clause with a body counts for the line, as the compiler sees
  # it, and the first one that has them for the description and what is
  # deprecated.
  defp code({{{kind, name, arity}, branch}, clauses}, specs) do
    clauses = Enum.reverse(clauses)
    specs = specs |> Map.get({kind, name, arity}, []) |> Enum.reverse()
    declared = specs |> List.first(%{names: []}) |> Map.fetch!(:names)

    %{
      kind: kind,
      name: name,
      arity: arity,
      line: Enum.find(clauses, hd(clauses), &(not &1.head?)).line,
      names: Source.names(Enum.map(clauses, & &1.names), declared),
      parameters: if(specs != [], do: parameters(specs)),
      returns: if(specs != [], do: Source.alternatives(Enum.map(specs, & &1.returns))),
      documentation: Enum.find_value(clauses, & &1.documentation),
      deprecated: Enum.find_value(clauses, & &1.deprecated),
      exported: hd(clauses).exported,
      conditional: branch != nil
    }
  end

  defp parameters(specs),
    do: specs |> Enum.map(& &1.parameters) |> Enum.zip_with(&Source.alternatives/1)

  defp fields(unit) do
    required = MapSet.new(unit.required)

    unit.types
    |> Map.keys()
    |> Enum.concat(unit.required)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&%{name: &1, type: unit.types[&1], required: &1 in required})
  end

  ## Attributes

  defp attribute("moduledoc", value, _env, unit), do: %{unit | documentation: text(value)}

  defp attribute("doc", options, _env, unit) when is_list(options) do
    case option(options, "deprecated") do
      nil -> unit
      value -> %{unit | deprecated: text(value) || true}
    end
  end

  defp attribute("doc", value, _env, unit), do: %{unit | doc: text(value)}
  defp attribute("deprecated", value, _env, unit), do: %{unit | deprecated: text(value) || true}

  defp attribute("spec", value, env, unit) do
    case ElixirType.spec(value, env) do
      nil -> unit
      spec -> add_spec(unit, :function, spec)
    end
  end

  defp attribute(name, {_, meta, _} = value, env, unit)
       when name in ["callback", "macrocallback"] do
    case ElixirType.spec(value, env) do
      nil ->
        unit

      spec ->
        unit
        |> add_spec(:callback, spec)
        |> add_head(
          {:callback, spec.name, length(spec.names)},
          Enum.map(spec.names, fn _ -> nil end),
          meta,
          env
        )
        |> no_doc()
    end
  end

  defp attribute("enforce_keys", value, _env, unit),
    do: %{unit | required: for({:atom, key} <- List.wrap(value), do: key)}

  # The type of the module's own struct gives its fields their types.
  defp attribute(name, value, env, %{types: types} = unit)
       when name in ["type", "opaque", "typep"] and types == %{},
       do: %{unit | types: ElixirType.struct_fields(value, env)}

  defp attribute("typedoc", _value, _env, unit), do: unit
  defp attribute(_name, _value, _env, unit), do: unit

  defp add_spec(unit, kind, spec) do
    key = {kind, spec.name, length(spec.names)}
    %{unit | specs: Map.update(unit.specs, key, [spec], &[spec | &1])}
  end

  defp no_doc(unit), do: %{unit | doc: nil, deprecated: nil}

  # A description: a text, with `…` for what is known only to the compiler.
  defp text(text) when is_binary(text), do: blank(text)

  defp text({:<<>>, _, parts}),
    do: parts |> Enum.map_join(&if(is_binary(&1), do: &1, else: "…")) |> blank()

  defp text({sigil, _, [text, _modifiers]}) when sigil in [:sigil_s, :sigil_S], do: text(text)
  defp text({:atom, _}), do: nil
  defp text(_value), do: nil

  defp blank(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  ## Functions

  defp define({kind, exported?}, head, meta, env, unit) do
    case ElixirType.head(head) do
      {name, args} ->
        names = Enum.map(args, &name(&1, env))
        optional = Enum.count(args, &match?({:\\, _, _}, &1))
        required = length(args) - optional

        # A parameter with a default makes a function without it, too; the
        # ones on the left get the values first.
        0..optional
        |> Enum.reduce(unit, fn given, unit ->
          key = {kind, name, required + given}
          add_head(unit, key, given(args, names, given), meta, env, exported?)
        end)
        |> no_doc()

      nil ->
        unit |> written(meta) |> no_doc()
    end
  end

  defp given(args, names, given) do
    {names, _left} =
      args
      |> Enum.zip(names)
      |> Enum.flat_map_reduce(given, fn
        {{:\\, _, _}, _name}, 0 -> {[], 0}
        {{:\\, _, _}, name}, left -> {[name], left - 1}
        {_arg, name}, left -> {[name], left}
      end)

    names
  end

  defp add_head(unit, key, names, meta, env, exported? \\ true) do
    clause = %{
      line: line(meta),
      head?: Keyword.get(meta, :head, false),
      names: names,
      documentation: unit.doc,
      deprecated: unit.deprecated,
      exported: exported?
    }

    # Each case of a condition has a definition of its own.
    %{unit | heads: Map.update(unit.heads, {key, env.branch}, [clause], &[clause | &1])}
  end

  defp name({{:atom, "_"}, _, context}, _env) when is_atom(context), do: nil
  defp name({{:atom, name}, _, context}, _env) when is_atom(context), do: name
  defp name({:\\, _, [arg, _default]}, env), do: name(arg, env)
  defp name({:=, _, [left, right]}, env), do: name(right, env) || name(left, env)
  defp name(_pattern, _env), do: nil

  ## Lines

  defp line(meta), do: Keyword.get(meta, :line, 1)

  defp written(unit, meta), do: %{unit | written: MapSet.put(unit.written, line(meta))}

  # The lines of the calls in a part of the file, since a macro gives the
  # functions it writes the line of its use or of a part of it.
  defp lines({name, meta, args}, unit) when is_list(meta),
    do: lines(args, lines(name, written(unit, meta)))

  defp lines({left, right}, unit), do: lines(right, lines(left, unit))
  defp lines(list, unit) when is_list(list), do: Enum.reduce(list, unit, &lines/2)
  defp lines(_other, unit), do: unit
end
