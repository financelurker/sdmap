# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdm.Check.Licenses do
  @shortdoc "Checks that all dependencies come from Hex under allowed licenses"
  @moduledoc """
  Checks every locked dependency of every project in the repository: it must
  come from Hex, be fetched, and use only licenses from
  `SdmTools.Layout.allowed_licenses/0`.

      mix sdm.check.licenses [ROOT]

  `ROOT` is the repository root and defaults to `..`. Run `mix deps.get` in
  each project first.
  """

  use Mix.Task

  alias SdmTools.{Layout, Licenses, Report}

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

    entries
    |> Licenses.check_entries()
    |> Enum.map(&format/1)
    |> Report.finish("dependency licenses", length(entries))
  end

  defp format({project, dep, :not_fetched}),
    do: "#{project}: #{dep} is locked but not fetched, run mix deps.get"

  defp format({project, dep, {:not_hex, scm}}),
    do: "#{project}: #{dep} comes from #{scm}, only Hex packages are allowed"

  defp format({project, dep, {:license, licenses}}),
    do: "#{project}: #{dep} has license #{inspect(licenses)}, which is not on the allowlist"
end
