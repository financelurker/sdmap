# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.RuntimeConfig do
  @moduledoc """
  The configuration keys that the `runtime.exs` of an Elixir release sets,
  and the environment variables that their values come from, read from
  the text without running it.

  The text is parsed with `Code.string_to_quoted/2` and an encoder that
  keeps every atom and identifier as text, so that no atom is created. A
  text larger than #{div(1024 * 1024, 1024)} KiB, or nested deeper than
  #{64} levels, is refused.

  Each call of `config/2` and `config/3` outside of a `defmodule` with a
  constant application sets keys: `config :app, key: value` the key
  `[app, key]`, `config :app, Key, value` the key `[app, Key]`. A key
  whose value is a keyword list, also through a variable or at the head
  of a pipe, stands for one key per entry of the list, one level deep, as
  `config :app, MyApp.Repo, username: …` sets `[app, MyApp.Repo,
  username]`. Module names are written without `Elixir.`.

  `if`, `unless` and `case` on `config_env()` take the branch of the
  release's environment, if it is known; other conditions take every
  branch. An environment variable that a value reads by a constant name
  with `System.get_env/1,2`, `System.fetch_env/1` or `System.fetch_env!/1`
  binds the key: directly, through a variable bound before, or through a
  function that the file defines and that gets the name as an argument,
  up to #{3} levels deep. Only `System.fetch_env!/1` makes it required. A
  variable that a condition around the `config` call reads (an `if`, a
  `case` subject or a `cond` clause) is read for the keys within, but
  does not bind them.
  """

  @max_bytes 1024 * 1024
  @max_depth 64
  @max_calls 3
  @max_resolve 16

  @typedoc "An environment variable that a key's value or a condition around it reads."
  @type env :: %{name: String.t(), required: boolean(), binds: boolean()}

  @typedoc "A key and the environment variables it reads, by name."
  @type key :: %{path: [String.t()], envs: [env()]}

  @typedoc "Why a text cannot be read."
  @type reason :: :too_large | :too_deep | :syntax

  @doc """
  The keys that a `runtime.exs` sets in the environment `env` (such as
  `"prod"`, or `nil` if it is not known), sorted by path, each with its
  environment variables, sorted by name.

      iex> SdmapBeamIo.RuntimeConfig.read(~S|config :app, port: System.fetch_env!("PORT")|, "prod")
      {:ok, [%{path: ["app", "port"], envs: [%{name: "PORT", required: true, binds: true}]}]}
  """
  @spec read(binary(), String.t() | nil) :: {:ok, [key()]} | {:error, reason()}
  def read(text, _env) when byte_size(text) > @max_bytes, do: {:error, :too_large}

  def read(text, env) do
    with {:ok, ast} <- parse(text),
         :ok <- depth(ast, 0) do
      ctx = %{env: env, defs: defs(statements(ast)), vars: %{}, conds: [], module: nil, calls: 0}
      {:ok, merge(block(ast, ctx))}
    end
  end

  defp parse(text) do
    if String.valid?(text) do
      case Code.string_to_quoted(text, static_atoms_encoder: &encode/2, emit_warnings: false) do
        {:ok, ast} -> {:ok, ast}
        {:error, _} -> {:error, :syntax}
      end
    else
      {:error, :syntax}
    end
  rescue
    _ -> {:error, :syntax}
  end

  defp encode(text, _meta), do: {:ok, {:atom, text}}

  defp depth(_ast, d) when d > @max_depth, do: {:error, :too_deep}

  defp depth(ast, d) when is_list(ast), do: depth_all(ast, d + 1)
  defp depth(ast, d) when is_tuple(ast), do: depth_all(Tuple.to_list(ast), d + 1)
  defp depth(_ast, _d), do: :ok

  defp depth_all([], _d), do: :ok

  defp depth_all([x | rest], d) do
    with :ok <- depth(x, d), do: depth_all(rest, d)
  end

  defp merge(keys) do
    keys
    |> Enum.group_by(& &1.path, & &1.envs)
    |> Enum.map(fn {path, envs} -> %{path: path, envs: merge_envs(List.flatten(envs))} end)
    |> Enum.sort_by(& &1.path)
  end

  @doc "Reads of environment variables with each name once, sorted by it."
  @spec merge_envs([env()]) :: [env()]
  def merge_envs(envs) do
    envs
    |> Enum.group_by(& &1.name)
    |> Enum.map(fn {name, reads} ->
      %{
        name: name,
        required: Enum.any?(reads, & &1.required),
        binds: Enum.any?(reads, & &1.binds)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  ## Functions the file defines

  # The functions of the modules that the file defines at its top level,
  # by module and name: their clauses, each with its parameters and body.
  defp defs(statements) do
    for {{:atom, "defmodule"}, _, [alias, options]} <- statements,
        body = option(options, :do),
        module = alias_name(alias),
        module != nil,
        {{:atom, kind}, _, [head | rest]} <- statements(body),
        kind in ["def", "defp"],
        {name, params} <- [head(head)],
        body = clause_body(rest),
        body != nil,
        reduce: %{} do
      acc -> Map.update(acc, {module, name}, [{params, body}], &(&1 ++ [{params, body}]))
    end
  end

  defp head({:when, _, [head, _guard]}), do: head(head)
  defp head({{:atom, name}, _, params}) when is_list(params), do: {name, params}
  defp head({{:atom, name}, _, context}) when is_atom(context), do: {name, []}
  defp head(_head), do: {nil, []}

  defp clause_body([options]), do: option(options, :do)
  defp clause_body(_rest), do: nil

  # An option of a call, such as `do:`: `do ... end` gives the atom, `do:`
  # the encoded one.
  defp option(options, name) when is_list(options) do
    text = Atom.to_string(name)

    Enum.find_value(options, fn
      {^name, value} -> value
      {{:atom, ^text}, value} -> value
      _ -> nil
    end)
  end

  defp option(_options, _name), do: nil

  # The clause of a function that takes `arity` arguments; a parameter
  # with a default (`x \\ []`) may be left out, from the end.
  defp clause(clauses, arity) do
    Enum.find_value(clauses, fn {params, body} ->
      required = Enum.count(params, &(not match?({:\\, _, _}, &1)))

      if arity >= required and arity <= length(params) do
        bound = params |> Enum.take(arity) |> Enum.map(&param_name/1)
        {bound, body}
      end
    end)
  end

  defp param_name({:\\, _, [param, _default]}), do: param_name(param)
  defp param_name({{:atom, name}, _, context}) when is_atom(context), do: name
  defp param_name(_param), do: nil

  ## Statements

  defp statements({:__block__, _, list}), do: list
  defp statements(statement), do: [statement]

  # The keys of a block of statements, in order, each seeing the variables
  # that the statements before it bound.
  defp block(ast, ctx) do
    ast
    |> statements()
    |> Enum.flat_map_reduce(ctx, &statement/2)
    |> elem(0)
  end

  defp statement({{:atom, "defmodule"}, _, _}, ctx), do: {[], ctx}

  defp statement({:=, _, [{{:atom, name}, _, context}, expr]}, ctx) when is_atom(context),
    do: {[], put_in(ctx.vars[name], {expr, ctx})}

  defp statement({{:atom, "config"}, _, [app | rest]}, ctx) when length(rest) in [1, 2],
    do: {config(app, rest, ctx), ctx}

  defp statement({{:atom, kind}, _, [condition, branches]}, ctx)
       when kind in ["if", "unless"] and is_list(branches) do
    yes = option(branches, :do)
    no = option(branches, :else)
    {yes, no} = if kind == "if", do: {yes, no}, else: {no, yes}

    keys =
      case decide(condition, ctx) do
        :yes -> block(yes, ctx)
        :no -> block(no, ctx)
        :unknown -> block(yes, guarded(condition, ctx)) ++ block(no, guarded(condition, ctx))
      end

    {keys, ctx}
  end

  defp statement({{:atom, "case"}, _, [subject, options]}, ctx) do
    keys =
      for {pattern, body, inner} <- clauses(subject, option(options, :do), ctx),
          key <- block(body, bind_pattern(pattern, subject, inner)),
          do: key

    {keys, ctx}
  end

  defp statement({{:atom, "cond"}, _, [options]}, ctx) do
    keys =
      for {:->, _, [[condition], body]} <- List.wrap(option(options, :do)),
          key <- block(body, guarded(condition, ctx)),
          do: key

    {keys, ctx}
  end

  defp statement(_statement, ctx), do: {[], ctx}

  # A condition's variables are read for everything within it.
  defp guarded(condition, ctx) do
    reads = for env <- envs(condition, ctx), do: %{env | binds: false, required: false}
    %{ctx | conds: ctx.conds ++ reads}
  end

  # The clauses of a `case` to follow, each with its pattern, its body and
  # the context of its body: on `config_env()`, those that the release's
  # environment takes; on anything else, all of them, with what the
  # subject reads.
  defp clauses(subject, clauses, ctx) do
    arrows = for {:->, _, [[pattern], body]} <- List.wrap(clauses), do: {pattern, body}

    if config_env?(subject) and ctx.env != nil do
      taken(arrows, ctx.env, ctx)
    else
      inner = guarded(subject, ctx)
      for {pattern, body} <- arrows, do: {pattern, body, inner}
    end
  end

  # The clauses that the environment takes: up to the first that surely
  # matches, without those that surely do not.
  defp taken([], _env, _ctx), do: []

  defp taken([{pattern, body} | rest], env, ctx) do
    case pattern do
      {:atom, ^env} -> [{pattern, body, ctx}]
      {:atom, _other} -> taken(rest, env, ctx)
      {{:atom, _name}, _, context} when is_atom(context) -> [{pattern, body, ctx}]
      _ -> [{pattern, body, ctx} | taken(rest, env, ctx)]
    end
  end

  # A pattern that is a variable gets the subject.
  defp bind_pattern({{:atom, name}, _, context}, subject, ctx) when is_atom(context),
    do: put_in(ctx.vars[name], {subject, ctx})

  defp bind_pattern(_pattern, _subject, ctx), do: ctx

  ## Conditions on the environment

  defp config_env?({{:atom, "config_env"}, _, []}), do: true
  defp config_env?(_ast), do: false

  # Whether a condition holds in the release's environment: :yes, :no or
  # :unknown.
  defp decide(_condition, %{env: nil}), do: :unknown

  defp decide({op, _, [a, b]}, ctx) when op in [:==, :===, :!=, :!==] do
    equal =
      case {a, b} do
        {{:atom, x}, other} -> compare(other, x, ctx.env)
        {other, {:atom, x}} -> compare(other, x, ctx.env)
        _ -> :unknown
      end

    if op in [:!=, :!==], do: negate(equal), else: equal
  end

  defp decide({:in, _, [a, list]}, ctx) when is_list(list) do
    if config_env?(a) and Enum.all?(list, &match?({:atom, _}, &1)),
      do: if({:atom, ctx.env} in list, do: :yes, else: :no),
      else: :unknown
  end

  defp decide({op, _, [a, b]}, ctx) when op in [:and, :&&],
    do: both(decide(a, ctx), decide(b, ctx))

  defp decide({op, _, [a, b]}, ctx) when op in [:or, :||],
    do: negate(both(negate(decide(a, ctx)), negate(decide(b, ctx))))

  defp decide({op, _, [a]}, ctx) when op in [:not, :!], do: negate(decide(a, ctx))
  defp decide(_condition, _ctx), do: :unknown

  defp compare(other, x, env) do
    cond do
      not config_env?(other) -> :unknown
      x == env -> :yes
      true -> :no
    end
  end

  defp negate(:yes), do: :no
  defp negate(:no), do: :yes
  defp negate(:unknown), do: :unknown

  defp both(:no, _), do: :no
  defp both(_, :no), do: :no
  defp both(:yes, :yes), do: :yes
  defp both(_, _), do: :unknown

  ## Keys

  defp config({:atom, app}, [opts], ctx) do
    case keyword(opts, ctx, 0) do
      {:ok, pairs, kw_ctx} ->
        kw_ctx = %{kw_ctx | conds: ctx.conds}
        Enum.flat_map(pairs, fn {k, v} -> keys([app, k], v, kw_ctx) end)

      :error ->
        []
    end
  end

  defp config({:atom, app}, [key, value], ctx) do
    case segment(key) do
      nil -> []
      key -> keys([app, key], value, ctx)
    end
  end

  defp config(_app, _rest, _ctx), do: []

  # The keys of a value: one per entry if it is a keyword list, else one.
  defp keys(path, value, ctx) do
    case keyword(value, ctx, 0) do
      {:ok, pairs, kw_ctx} ->
        for {k, v} <- pairs, do: %{path: path ++ [k], envs: envs(v, kw_ctx) ++ ctx.conds}

      :error ->
        [%{path: path, envs: envs(value, ctx) ++ ctx.conds}]
    end
  end

  # A keyword list with its entries, the key of each as text, and the
  # context its values are read in: written as such, in a variable, or at
  # the head of a pipe.
  defp keyword(_ast, _ctx, n) when n > @max_resolve, do: :error

  defp keyword([_ | _] = list, ctx, _n) do
    if Enum.all?(list, &match?({{:atom, k}, _} when is_binary(k), &1)),
      do: {:ok, for({{:atom, k}, v} <- list, do: {k, v}), ctx},
      else: :error
  end

  defp keyword({:|>, _, [head, _call]}, ctx, n), do: keyword(head, ctx, n + 1)

  defp keyword({{:atom, name}, _, context}, ctx, n) when is_atom(context) do
    case ctx.vars do
      %{^name => {expr, bound}} -> keyword(expr, bound, n + 1)
      _ -> :error
    end
  end

  defp keyword(_ast, _ctx, _n), do: :error

  defp segment({:atom, name}), do: name
  defp segment(alias), do: alias_name(alias)

  defp alias_name({:__aliases__, _, parts}) do
    if Enum.all?(parts, &match?({:atom, _}, &1)),
      do: Enum.map_join(parts, ".", fn {:atom, p} -> p end)
  end

  defp alias_name(_ast), do: nil

  ## Environment variables

  @reads %{"get_env" => false, "fetch_env" => false, "fetch_env!" => true}

  # The environment variables that an expression reads by a constant name,
  # each binding what the expression gives.
  defp envs(ast, ctx), do: ast |> envs(ctx, 0) |> List.flatten()

  defp envs(_ast, _ctx, n) when n > @max_resolve, do: []

  defp envs(
         {{:., _, [{:__aliases__, _, [{:atom, "System"}]}, {:atom, fun}]}, _, [name | _] = args},
         ctx,
         n
       )
       when is_map_key(@reads, fun) do
    read =
      case text(name, ctx, n) do
        nil -> []
        text -> [%{name: text, required: @reads[fun], binds: true}]
      end

    [read | Enum.map(args, &envs(&1, ctx, n))]
  end

  defp envs({{:., _, [target, {:atom, fun}]}, _, args} = call, ctx, n) when is_list(args) do
    module = alias_name(target)
    [called(module, fun, args, ctx, n) | children(call, ctx, n)]
  end

  defp envs({{:atom, "case"}, _, [subject, options]}, ctx, n) do
    clauses = List.wrap(option(options, :do))

    if config_env?(subject) and ctx.env != nil do
      for {pattern, body, inner} <- clauses(subject, clauses, ctx),
          do: envs(body, bind_pattern(pattern, subject, inner), n)
    else
      [envs(subject, ctx, n) | for({:->, _, [_, body]} <- clauses, do: envs(body, ctx, n))]
    end
  end

  defp envs({{:atom, name}, _, context}, ctx, n) when is_atom(context) do
    case ctx.vars do
      %{^name => {expr, bound}} -> envs(expr, bound, n + 1)
      _ -> []
    end
  end

  defp envs({{:atom, fun}, _, args} = call, ctx, n) when is_list(args),
    do: [called(ctx.module, fun, args, ctx, n) | children(call, ctx, n)]

  defp envs(ast, ctx, n), do: children(ast, ctx, n)

  defp children(ast, ctx, n) when is_list(ast), do: Enum.map(ast, &envs(&1, ctx, n))

  defp children({:->, _, [_patterns, body]}, ctx, n), do: envs(body, ctx, n)

  defp children(ast, ctx, n) when is_tuple(ast),
    do: ast |> Tuple.to_list() |> Enum.map(&envs(&1, ctx, n))

  defp children(_ast, _ctx, _n), do: []

  # What a function of the file reads when called with `args`, its
  # parameters bound to them.
  defp called(nil, _fun, _args, _ctx, _n), do: []
  defp called(_module, _fun, _args, %{calls: calls}, _n) when calls >= @max_calls, do: []

  defp called(module, fun, args, ctx, n) do
    with clauses when is_list(clauses) <- Map.get(ctx.defs, {module, fun}),
         {params, body} <- clause(clauses, length(args)) do
      vars =
        for {param, arg} <- Enum.zip(params, args),
            param != nil,
            into: %{},
            do: {param, {arg, ctx}}

      envs(body, %{ctx | vars: vars, conds: [], module: module, calls: ctx.calls + 1}, n)
    else
      _ -> []
    end
  end

  # The text of a name: a string, or a variable or parameter bound to one.
  defp text(name, _ctx, _n) when is_binary(name), do: name
  defp text(_name, _ctx, n) when n > @max_resolve, do: nil

  defp text({{:atom, var}, _, context}, ctx, n) when is_atom(context) do
    case ctx.vars do
      %{^var => {expr, bound}} -> text(expr, bound, n + 1)
      _ -> nil
    end
  end

  defp text(_name, _ctx, _n), do: nil
end
