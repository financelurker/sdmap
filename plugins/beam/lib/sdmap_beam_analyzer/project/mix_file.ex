# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Project.MixFile do
  @moduledoc """
  What `mix.exs` and `mix.lock` say, read as text: neither is run.

  `mix.exs` is a program. Its values are followed through module attributes
  and the functions of the file, such as `deps()`. The libraries are all
  those that the value of `deps` names on any way, also in a branch. A
  value that the file computes otherwise, such as a version from another
  file, is not known.
  """

  alias SdmapBeam.Source
  alias SdmapBeam.Source.ElixirFile
  alias SdmapBeamAnalyzer.Project
  alias SdmapBeamAnalyzer.Project.Package

  # The options that tell a dependency from another pair.
  @options ~w(app branch compile env git github hex in_umbrella manager only optional
              organization override path ref repo runtime sparse submodules subdir system_env
              tag targets)
  # The keys of the ways of an `if`, written as a block or with `do:`.
  @branch ["do", "else"]
  @block [:do, :else]

  @doc "The project that the text of a `mix.exs` describes."
  @spec project(String.t()) :: {:ok, Project.described()} | {:error, Source.reason()}
  def project(text) do
    with {:ok, ast} <- ElixirFile.parse(text) do
      env = definitions(ast)
      options = options(env.functions["project"] || [], env)
      package = options(List.wrap(options["package"]), env)

      {:ok,
       %{
         app: name(options["app"]),
         version: value(options["version"], env),
         licenses: texts(package["licenses"], env),
         together?: options["apps_path"] != nil,
         releases:
           options["releases"] |> List.wrap() |> options(env) |> Map.keys() |> Enum.sort(),
         dependencies: dependencies(options["deps"], env)
       }}
    end
  end

  # The functions (the bodies of all clauses by name) and the attributes of
  # the file.
  defp definitions(ast) do
    {_ast, env} =
      Macro.prewalk(ast, %{functions: %{}, attributes: %{}}, fn
        {{:atom, kind}, _, [head, [{key, body} | _]]} = node, env
        when kind in ["def", "defp"] and key in [:do, {:atom, "do"}] ->
          {node, update_in(env.functions, &define(&1, head, body))}

        {:@, _, [{{:atom, name}, _, [value]}]} = node, env ->
          {node, put_in(env.attributes[name], value)}

        node, env ->
          {node, env}
      end)

    Map.update!(env, :functions, &Map.new(&1, fn {name, all} -> {name, Enum.reverse(all)} end))
  end

  defp define(functions, {{:atom, "when"}, _, [head, _]}, body), do: define(functions, head, body)
  defp define(functions, {:when, _, [head, _]}, body), do: define(functions, head, body)

  defp define(functions, {{:atom, name}, _, _}, body),
    do: Map.update(functions, name, [body], &[body | &1])

  defp define(functions, _head, _body), do: functions

  # The keys of a keyword list with their values, on any way to it.
  defp options(asts, env) do
    found =
      collect(asts, env, fn
        {{:atom, key}, value} when key not in @branch -> {:ok, {key, value}}
        _node -> :none
      end)

    for {key, value} <- Enum.reverse(found), into: %{}, do: {key, value}
  end

  defp dependencies(nil, _env), do: []

  defp dependencies(ast, env) do
    [ast]
    |> collect(env, fn
      {{:atom, name}, value} -> dependency(name, [value])
      {:{}, _, [{:atom, name} | values]} -> dependency(name, values)
      _node -> :none
    end)
    |> Enum.uniq()
  end

  defp dependency(name, values) do
    {options, required} = Enum.split_with(values, &is_list/1)
    options = for {{:atom, key}, value} <- Enum.concat(options), into: %{}, do: {key, value}

    if required?(required, options),
      do:
        {:ok,
         %{
           app: name,
           scope: scope(options),
           optional?: options["optional"] == true,
           local?: options["in_umbrella"] == true or options["path"] != nil,
           purl: nil
         }},
      else: :none
  end

  defp required?([], options), do: Enum.any?(@options, &is_map_key(options, &1))
  defp required?([text], _options) when is_binary(text), do: true
  defp required?([{:@, _, _}], _options), do: true
  defp required?(_required, _options), do: false

  # `nil` if the file computes it, such as `runtime: Mix.env() == :dev`.
  defp scope(options) do
    case {environments(options["only"]), Map.get(options, "runtime", true)} do
      {:development, _} -> "development"
      {:all, true} -> "runtime"
      {:all, false} -> "build"
      _ -> nil
    end
  end

  defp environments(nil), do: :all
  defp environments({:atom, name}), do: environments([{:atom, name}])

  defp environments([_ | _] = names) do
    cond do
      {:atom, "prod"} in names -> :all
      Enum.all?(names, &match?({:atom, _}, &1)) -> :development
      true -> nil
    end
  end

  defp environments(_ast), do: nil

  # What `pick` takes of a value, going through lists, operators, branches
  # and the functions of the file, each once.
  defp collect(asts, env, pick), do: collect(asts, env, pick, %{}, [])

  defp collect([], _env, _pick, _seen, found), do: Enum.reverse(found)

  defp collect([ast | rest], env, pick, seen, found) do
    case pick.(ast) do
      {:ok, one} ->
        collect(rest, env, pick, seen, [one | found])

      :none ->
        {next, seen} = below(ast, env, seen)
        collect(next ++ rest, env, pick, seen, found)
    end
  end

  defp below(list, _env, seen) when is_list(list), do: {list, seen}

  defp below({:@, _, [{{:atom, name}, _, nil}]}, env, seen),
    do: once({:@, name}, List.wrap(env.attributes[name]), [], seen)

  defp below({{:atom, name}, _, args}, env, seen) when is_list(args),
    do: once(name, env.functions[name] || [], args, seen)

  defp below({:{}, _, _}, _env, seen), do: {[], seen}
  defp below({:__block__, _, [_ | _] = all}, _env, seen), do: {[List.last(all)], seen}
  defp below({:->, _, [_head, body]}, _env, seen), do: {[body], seen}
  defp below({_, _, args}, _env, seen) when is_list(args), do: {args, seen}
  defp below({{:atom, key}, value}, _env, seen) when key in @branch, do: {[value], seen}
  defp below({key, value}, _env, seen) when key in @block, do: {[value], seen}
  defp below(_ast, _env, seen), do: {[], seen}

  defp once(name, asts, args, seen) do
    if is_map_key(seen, name), do: {args, seen}, else: {asts ++ args, Map.put(seen, name, true)}
  end

  defp value(text, _env) when is_binary(text), do: text

  defp value({:@, _, [{{:atom, name}, _, nil}]}, env) do
    case env.attributes[name] do
      text when is_binary(text) -> text
      _ -> nil
    end
  end

  defp value(_ast, _env), do: nil

  defp name({:atom, name}), do: name
  defp name(_ast), do: nil

  defp texts({:@, _, [{{:atom, name}, _, nil}]}, env), do: texts(env.attributes[name], env)

  defp texts({:sigil_w, _, [{:<<>>, _, [text]}, []]}, _env) when is_binary(text),
    do: String.split(text)

  defp texts(list, env) when is_list(list),
    do: for(one <- list, text = value(one, env), do: text)

  defp texts(_ast, _env), do: []

  @doc "The libraries of the text of a `mix.lock`, by application."
  @spec lock(String.t()) :: {:ok, %{String.t() => Project.locked()}} | {:error, Source.reason()}
  def lock(text) do
    case ElixirFile.parse(text) do
      {:ok, {:%{}, _, pairs}} ->
        {:ok,
         for(
           {{:atom, app}, {:{}, _, entry}} <- pairs,
           one = locked(app, entry),
           into: %{},
           do: {app, one}
         )}

      {:ok, _} ->
        {:error, {:syntax, 1}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Older versions of Hex wrote neither the needs nor the repository.
  defp locked(_app, [{:atom, "hex"}, {:atom, package}, version | rest]) when is_binary(version) do
    repository = Enum.at(rest, 3, "hexpm")

    needs =
      for {:{}, _, [{:atom, app}, _, options]} when is_list(options) <- needs(rest),
          do: {app, {{:atom, "optional"}, true} in options}

    %{version: version, purl: Package.hex(package, version, repository), needs: Enum.sort(needs)}
  end

  defp locked(app, [{:atom, "git"}, url, revision | _])
       when is_binary(url) and is_binary(revision),
       do: %{version: nil, purl: Package.git(app, url, revision), needs: []}

  defp locked(_app, _entry), do: nil

  defp needs([_checksum, _managers, needs | _]) when is_list(needs), do: needs
  defp needs(_rest), do: []
end
