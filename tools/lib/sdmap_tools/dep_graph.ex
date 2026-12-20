# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.DepGraph do
  @moduledoc """
  Checks the dependencies between the repository's Mix projects.

  A project declares a sibling dependency as `{:app, sdmap_dep("dir", req)}`,
  where `dir` is the sibling's folder. The check reads each `mix.exs` as
  source code, without evaluating it, and reports:

    * dependencies on siblings that `SdmapTools.Layout.allowed_deps/1` does not
      allow, for example from an Apache-2.0 project to an AGPL-3.0-only one
    * cycles: a project that depends, directly or through other projects,
      on itself (libraries may depend on each other, but not in a circle)
    * `sdmap_dep` calls whose folder is not a string literal
    * literal `path:` dependencies, which bypass the check
    * `git:` and `github:` dependencies, which Hex cannot publish and which
      bypass the license check
  """

  alias SdmapTools.Layout

  @typedoc "A finding: the project and what is wrong with its dependencies."
  @type issue ::
          {project :: String.t(),
           {:forbidden_dep, String.t()}
           | :unknown_project
           | {:dependency_cycle, [String.t()]}
           | :non_literal_sdmap_dep
           | {:literal_path, String.t()}
           | {:scm_dep, :git | :github}
           | {:syntax_error, String.t()}}

  @doc """
  Checks the given projects, each a `{project, mix_exs_source}` pair, and
  returns the findings sorted. The order of the input does not matter.
  """
  @spec check_sources([{String.t(), binary()}]) :: [issue()]
  def check_sources(sources) do
    graph =
      for {project, source} <- sources, {:ok, deps, _} <- [scan(source)], into: %{} do
        {project, deps}
      end

    sources
    |> Enum.flat_map(&check_source/1)
    |> Kernel.++(cycles(graph))
    |> Enum.sort()
  end

  # Each project that reaches itself, with the shortest such path found by
  # a breadth-first search in sorted order.
  defp cycles(graph) do
    for project <- graph |> Map.keys() |> Enum.sort(),
        path = cycle(graph, project),
        path != nil,
        do: {project, {:dependency_cycle, path}}
  end

  defp cycle(graph, start), do: bfs(graph, start, [[start]], %{})

  defp bfs(_graph, _start, [], _seen), do: nil

  defp bfs(graph, start, [path | rest], seen) do
    deps = graph |> Map.get(hd(path), []) |> Enum.sort()

    if start in deps do
      Enum.reverse([start | path])
    else
      fresh = Enum.reject(deps, &Map.has_key?(seen, &1))
      next = rest ++ Enum.map(fresh, &[&1 | path])
      bfs(graph, start, next, Enum.reduce(fresh, seen, &Map.put(&2, &1, true)))
    end
  end

  @doc """
  Returns the sibling folders that a `mix.exs` source declares through
  `sdmap_dep/2`, plus findings about how its dependencies are declared.
  """
  @spec scan(binary()) :: {:ok, [String.t()], [term()]} | {:error, String.t()}
  def scan(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        {_, acc} = Macro.prewalk(ast, {[], []}, &collect/2)
        {deps, findings} = acc
        {:ok, Enum.sort(deps), Enum.sort(findings)}

      {:error, {_meta, message, token}} ->
        {:error, to_string_message(message) <> to_string_message(token)}
    end
  end

  defp check_source({project, source}) do
    case {Layout.allowed_deps(project), scan(source)} do
      {_, {:error, reason}} ->
        [{project, {:syntax_error, reason}}]

      {:error, _} ->
        [{project, :unknown_project}]

      {{:ok, allowed}, {:ok, deps, findings}} ->
        forbidden =
          for dep <- deps, not Layout.dep_allowed?(allowed, dep), do: {:forbidden_dep, dep}

        Enum.map(forbidden ++ findings, &{project, &1})
    end
  end

  # Skip the head of the `sdmap_dep/2` definition itself; walk only its body.
  defp collect({kind, meta, [{:sdmap_dep, _, _} | body]}, acc) when kind in [:def, :defp],
    do: {{kind, meta, body}, acc}

  defp collect({:sdmap_dep, _, [dir, _req]} = node, {deps, findings}) when is_binary(dir),
    do: {node, {[dir | deps], findings}}

  defp collect({:sdmap_dep, _, [_, _]} = node, {deps, findings}),
    do: {node, {deps, [:non_literal_sdmap_dep | findings]}}

  defp collect({:path, value} = node, {deps, findings}) when is_binary(value),
    do: {node, {deps, [{:literal_path, value} | findings]}}

  defp collect({key, _} = node, {deps, findings}) when key in [:git, :github],
    do: {node, {deps, [{:scm_dep, key} | findings]}}

  defp collect(node, acc), do: {node, acc}

  defp to_string_message(message) when is_binary(message), do: message
  defp to_string_message(message), do: inspect(message)
end
