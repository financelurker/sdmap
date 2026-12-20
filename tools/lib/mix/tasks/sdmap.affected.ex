# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Affected do
  @shortdoc "Lists, and optionally checks, the projects a change can break"
  @moduledoc """
  Lists the projects that the changes of the current branch can break, as
  `SdmapTools.Affected` finds them, and with `--run` checks each of them the
  way CI does.

      mix sdmap.affected [--base REF] [--run] [ROOT]

  The changes are the commits since the branch left `REF` (default
  `origin/main`), plus uncommitted and untracked files. `ROOT` is the
  repository root and defaults to `..`.

  `--run` runs, in each affected project and with `MIX_ENV=test`:
  `mix deps.get`, `mix format --check-formatted`,
  `mix compile --warnings-as-errors`, `mix credo --strict`, `mix dialyzer`
  and `mix test --warnings-as-errors`, then `mix sdmap.check.spdx` and
  `mix sdmap.check.deps` in `tools`. It goes on after a failure and lists
  all failures at the end.

  Browser tests, fixture rebuilds and the petclinic check are not run; the
  full CI run on the pull request covers them.
  """

  use Mix.Task

  alias SdmapTools.{Affected, Layout}

  @steps [
    ["deps.get"],
    ["format", "--check-formatted"],
    ["compile", "--warnings-as-errors"],
    ["credo", "--strict"],
    ["dialyzer"],
    ["test", "--warnings-as-errors"]
  ]

  @repository_checks [["sdmap.check.spdx"], ["sdmap.check.deps"]]

  @impl Mix.Task
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: [base: :string, run: :boolean])
    root = SdmapTools.Report.root(rest)
    base = Keyword.get(opts, :base, "origin/main")

    projects = Layout.projects(root)
    graph = Affected.graph(projects, read_mix_exs(root, projects), read_tests(root, projects))
    result = Affected.affected(changed_files(root, base), projects, graph)

    report(result, base)

    if opts[:run], do: check(root, result.projects)
  end

  defp report(%{projects: projects, outside: outside}, base) do
    shell = Mix.shell()
    shell.info("Projects affected by the changes since #{base}: #{length(projects)}")
    Enum.each(projects, &shell.info("  " <> &1))

    if outside != [] do
      shell.info("Changed files outside every project: #{length(outside)}")
      Enum.each(outside, &shell.info("  " <> &1))
    end
  end

  defp check(root, projects) do
    runs =
      for(project <- projects, step <- @steps, do: {project, step}) ++
        for step <- @repository_checks, do: {"tools", step}

    failures = for {project, step} <- runs, not mix(root, project, step), do: {project, step}

    case failures do
      [] ->
        Mix.shell().info("All checks passed in #{length(projects)} project(s)")

      _ ->
        Enum.each(failures, fn {project, step} ->
          Mix.shell().error("failed: #{project}: mix #{Enum.join(step, " ")}")
        end)

        Mix.raise("#{length(failures)} check(s) failed")
    end
  end

  defp mix(root, project, step) do
    Mix.shell().info("==> #{project}: mix #{Enum.join(step, " ")}")

    {_, status} =
      System.cmd("mix", step,
        cd: Path.join(root, project),
        env: [{"MIX_ENV", "test"}],
        into: IO.stream(),
        stderr_to_stdout: true
      )

    status == 0
  end

  defp changed_files(root, base) do
    committed = git(root, ["diff", "--name-only", "--no-renames", base <> "...HEAD"])
    uncommitted = git(root, ["diff", "--name-only", "--no-renames", "HEAD"])
    untracked = git(root, ["ls-files", "--others", "--exclude-standard"])
    Enum.uniq(committed ++ uncommitted ++ untracked)
  end

  defp git(root, args) do
    case System.cmd("git", args, cd: root, stderr_to_stdout: true) do
      {out, 0} -> String.split(out, "\n", trim: true)
      {out, _} -> Mix.raise("git #{Enum.join(args, " ")} failed: #{String.trim(out)}")
    end
  end

  defp read_mix_exs(root, projects) do
    Map.new(projects, &{&1, File.read!(Path.join([root, &1, "mix.exs"]))})
  end

  defp read_tests(root, projects) do
    for project <- projects,
        path <- Path.wildcard(Path.join([root, project, "test", "**", "*.{ex,exs}"])),
        do: {Path.relative_to(path, root), File.read!(path)}
  end
end
