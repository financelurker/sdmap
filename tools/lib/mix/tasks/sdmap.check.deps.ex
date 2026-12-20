# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Deps do
  @shortdoc "Checks the dependency direction between the repository's projects"
  @moduledoc """
  Checks that the repository's Mix projects depend on each other only in the
  allowed direction, as defined by `SdmapTools.Layout`, and only through
  `sdmap_dep/2`.

      mix sdmap.check.deps [ROOT]

  `ROOT` is the repository root and defaults to `..`.
  """

  use Mix.Task

  alias SdmapTools.{DepGraph, Layout, Report}

  @impl Mix.Task
  def run(args) do
    root = Report.root(args)
    projects = Layout.projects(root)

    projects
    |> Enum.map(&{&1, File.read!(Path.join([root, &1, "mix.exs"]))})
    |> DepGraph.check_sources()
    |> Enum.map(&format/1)
    |> Report.finish("project dependencies", length(projects))
  end

  defp format({project, {:forbidden_dep, dep}}),
    do: "#{project}: must not depend on #{dep}"

  defp format({project, {:dependency_cycle, path}}),
    do: "#{project}: depends on itself through #{Enum.join(path, " -> ")}"

  defp format({project, :unknown_project}),
    do: "#{project}: unknown project, add it to SdmapTools.Layout"

  defp format({project, :non_literal_sdmap_dep}),
    do: "#{project}: sdmap_dep/2 needs a string literal as folder"

  defp format({project, {:literal_path, path}}),
    do: "#{project}: path dependency #{inspect(path)}, use sdmap_dep/2 instead"

  defp format({project, {:scm_dep, key}}),
    do: "#{project}: #{key} dependencies are not allowed"

  defp format({project, {:syntax_error, reason}}),
    do: "#{project}: cannot parse mix.exs: #{reason}"
end
