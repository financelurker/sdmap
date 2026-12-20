# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Spdx do
  @shortdoc "Checks SPDX license headers against the folder layout"
  @moduledoc """
  Checks that every source file carries the SPDX license identifier of its
  folder, as defined by `SdmapTools.Layout`, in a header or in an annotation
  of the repository's `REUSE.toml`.

      mix sdmap.check.spdx [ROOT]

  `ROOT` is the repository root and defaults to `..`. Exits with an error if
  any file is missing a header or declares the wrong license.
  """

  use Mix.Task

  alias SdmapTools.{Report, Reuse, Spdx}

  @impl Mix.Task
  def run(args) do
    root = Report.root(args)

    files =
      for path <- Spdx.list_files(root) do
        {path, File.read!(Path.join(root, path))}
      end

    files
    |> Spdx.check_files(Reuse.read!(root))
    |> Enum.map(&format/1)
    |> Report.finish("SPDX headers", length(files))
  end

  defp format({path, :missing}),
    do: "#{path}: no SPDX-License-Identifier header and no REUSE.toml annotation"

  defp format({path, {:vendored_license, found}}),
    do: "#{path}: vendored file under #{found}, which is not on the license allowlist"

  defp format({path, {:mismatch, found, expected}}),
    do: "#{path}: declares #{found}, but its folder requires #{expected}"
end
