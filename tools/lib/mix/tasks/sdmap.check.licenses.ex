# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Licenses do
  @shortdoc "Checks that all dependencies come from Hex or npm under allowed licenses"
  @moduledoc """
  Checks every locked dependency of every project in the repository: it must
  come from Hex, be fetched, and use only licenses from
  `SdmapTools.Layout.allowed_licenses/0`. Packages locked in a
  `package-lock.json` (JavaScript test tools) must come from the npm
  registry under the same licenses. Vendored third-party files (see
  `SdmapTools.Layout.vendored?/1`) are listed and checked the same way.

      mix sdmap.check.licenses [ROOT]

  `ROOT` is the repository root and defaults to `..`. Run `mix deps.get` in
  each project first.
  """

  use Mix.Task

  alias SdmapTools.{Layout, Licenses, Report, Reuse, Spdx}

  @impl Mix.Task
  def run(args) do
    root = Report.root(args)

    entries =
      Enum.flat_map(Layout.projects(root), fn project ->
        case Licenses.read_entries(root, project) do
          {:ok, entries} -> entries
          {:error, reason} -> Mix.raise(reason)
        end
      end)

    npm =
      for path <- Spdx.list_files(root), Path.basename(path) == "package-lock.json" do
        case Licenses.read_npm_entries(root, path) do
          {:ok, entries} -> entries
          {:error, reason} -> Mix.raise(reason)
        end
      end

    entries = entries ++ List.flatten(npm)
    annotations = Reuse.read!(root)

    vendored =
      for path <- Spdx.list_files(root), Layout.vendored?(path) do
        license = Spdx.license_of(path, File.read!(Path.join(root, path)), annotations)
        Mix.shell().info("vendored: #{path} (#{license || "no license"})")
        {path, license}
      end

    (Licenses.check_entries(entries) ++ Licenses.check_vendored(vendored))
    |> Enum.map(&format/1)
    |> Report.finish("dependency licenses", length(entries) + length(vendored))
  end

  defp format({path, {:vendored, license}}),
    do:
      "#{path}: vendored file under #{license || "no declared license"}, which is not on the allowlist"

  defp format({project, dep, :not_fetched}),
    do: "#{project}: #{dep} is locked but not fetched, run mix deps.get"

  defp format({project, dep, {:not_hex, scm}}),
    do: "#{project}: #{dep} comes from #{scm}, only Hex and npm registry packages are allowed"

  defp format({project, dep, {:license, licenses}}),
    do: "#{project}: #{dep} has license #{inspect(licenses)}, which is not on the allowlist"
end
