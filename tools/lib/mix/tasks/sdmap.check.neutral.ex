# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Neutral do
  @shortdoc "Checks that outputs hold no names of a technology"
  @moduledoc """
  Checks that the code of outputs holds no names of a technology, such as
  `java.util.List`, `grpc` or `<init>`, except those that
  `tools/priv/neutral.txt` lists (see `SdmapTools.Neutral`).

      mix sdmap.check.neutral [ROOT]

  `ROOT` is the repository root and defaults to `..`. Exits with an error
  on a name that is there more often than listed, and on a listed one
  that is gone.
  """

  use Mix.Task

  alias SdmapTools.{Neutral, Report, Spdx}

  @impl Mix.Task
  def run(args) do
    root = Report.root(args)

    files =
      for scope <- Neutral.scopes(), path <- Spdx.list_files(Path.join(root, scope)) do
        {scope <> "/" <> path, File.read!(Path.join([root, scope, path]))}
      end

    files
    |> Neutral.check(Neutral.words(root), Neutral.known())
    |> Enum.map(&format/1)
    |> Report.finish("technology names in outputs", length(files))
  end

  defp format({path, :new, name}),
    do:
      "#{path}: #{name}: let an analyzer mark what this name stands for, in the words of the spec"

  defp format({path, :gone, name}),
    do: "#{path}: #{name} is there less often; lower its number in tools/priv/neutral.txt"
end
