# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Affected do
  @moduledoc """
  Finds the projects that a change can break, so that a contributor checks
  only those before pushing.

  A project is affected when a changed file lies inside it, or when it uses
  an affected project:

    * as a dependency, declared through `sdmap_dep/2` in its `mix.exs`
    * as test data: a test reads a file of the other project through a
      relative path literal, such as
      `Path.expand("../../jar/test/fixtures/sample-app.jar", __DIR__)`

  Paths built at runtime, for example with interpolation, are not seen. The
  full CI run on the pull request remains the safety net.

  A change to `.tool-versions` affects every project. Other files outside
  every project, such as `docs/` or `.github/`, affect none; they are
  returned separately, because the repository checks cover them.
  """

  alias SdmapTools.DepGraph

  @all_projects_files [".tool-versions"]

  @path_literal ~r/"((?:\.\.\/)+[^"#]*)/

  @typedoc "Each project with the projects it uses, as dependency or test data."
  @type graph :: %{String.t() => [String.t()]}

  @typedoc "The affected projects and the changed files outside every project, both sorted."
  @type result :: %{projects: [String.t()], outside: [String.t()]}

  @doc """
  Returns the projects affected by the changed files and the changed files
  outside every project. `changed` holds paths relative to the repository
  root; `graph` comes from `graph/3`. The order of the inputs does not
  matter.
  """
  @spec affected([String.t()], [String.t()], graph()) :: result()
  def affected(changed, projects, graph) do
    owners = Enum.map(changed, &{&1, project_of(&1, projects)})
    outside = for {path, nil} <- owners, do: path
    direct = for {_path, project} <- owners, project != nil, do: project

    seeds = if Enum.any?(outside, &(&1 in @all_projects_files)), do: projects, else: direct

    %{
      projects: seeds |> close_over(users(graph)) |> Enum.sort(),
      outside: outside |> Enum.uniq() |> Enum.sort()
    }
  end

  @doc """
  Builds the graph of the given projects. `mix_exs` maps each project to the
  source of its `mix.exs`; `test_sources` holds `{path, source}` pairs of
  test files, with paths relative to the repository root.
  """
  @spec graph([String.t()], %{String.t() => binary()}, [{String.t(), binary()}]) :: graph()
  def graph(projects, mix_exs, test_sources) do
    deps =
      for project <- projects, into: %{} do
        case DepGraph.scan(Map.get(mix_exs, project, "")) do
          {:ok, deps, _findings} -> {project, deps}
          {:error, _} -> {project, []}
        end
      end

    test_data =
      for {path, source} <- test_sources,
          owner = project_of(path, projects),
          owner != nil,
          target <- referenced_projects(path, source, projects),
          target != owner,
          do: {owner, target}

    test_data
    |> Enum.reduce(deps, fn {owner, target}, acc -> Map.update!(acc, owner, &[target | &1]) end)
    |> Map.new(fn {project, used} -> {project, used |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc """
  Returns the project that holds `path`, the most deeply nested one if
  several do, or `nil` if the path lies outside every project.
  """
  @spec project_of(String.t(), [String.t()]) :: String.t() | nil
  def project_of(path, projects) do
    projects
    |> Enum.filter(&String.starts_with?(path, &1 <> "/"))
    |> Enum.max_by(&String.length/1, fn -> nil end)
  end

  # The projects that relative path literals in a test file point into.
  defp referenced_projects(path, source, projects) do
    dir = Path.dirname(path)

    for [_, literal] <- Regex.scan(@path_literal, source),
        target = project_of(resolve(dir, literal), projects),
        target != nil,
        uniq: true,
        do: target
  end

  # Resolves `literal` against `dir`, both relative to the repository root,
  # without touching the file system.
  defp resolve(dir, literal) do
    (Path.split(dir) ++ Path.split(literal))
    |> Enum.reduce([], fn
      ".", acc -> acc
      "..", [] -> []
      "..", [_ | acc] -> acc
      part, acc -> [part | acc]
    end)
    |> Enum.reverse()
    |> Enum.join("/")
  end

  # For each project, the projects that use it.
  defp users(graph) do
    for {user, used} <- graph, project <- used, reduce: %{} do
      acc -> Map.update(acc, project, [user], &[user | &1])
    end
  end

  defp close_over(seeds, users), do: close_over(Enum.uniq(seeds), users, MapSet.new(seeds))

  defp close_over([], _users, seen), do: MapSet.to_list(seen)

  defp close_over([project | rest], users, seen) do
    fresh = users |> Map.get(project, []) |> Enum.reject(&MapSet.member?(seen, &1))
    close_over(rest ++ fresh, users, Enum.into(fresh, seen))
  end
end
