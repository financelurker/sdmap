# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Appends do
  @shortdoc "Checks that no list grows at its end in a loop"
  @moduledoc """
  Checks that no code in `lib` folders appends to the end of a list in a
  loop, except where `tools/priv/appends.txt` says that the list stays short
  (see `SdmapTools.Appends`).

      mix sdmap.check.appends [ROOT]

  `ROOT` is the repository root (default: `..`). Exits with an error on an
  append that is not listed, and on a listed one that is gone.
  """

  use Mix.Task

  alias SdmapTools.{Appends, Known, Report, Spdx}

  @impl Mix.Task
  def run(args) do
    root = Report.root(args)

    files =
      for path <- Spdx.list_files(root), path =~ ~r"^(\w+/){1,2}lib/.*\.ex$", into: %{} do
        {path, root |> Path.join(path) |> File.read!() |> Appends.names()}
      end

    files
    |> Known.compare(Appends.known())
    |> Enum.map(&format/1)
    |> Report.finish("lists that grow at their end", map_size(files))
  end

  defp format({path, :new, name}),
    do:
      "#{path}: #{name} ++ … in a loop: add to the front and reverse, or list it in " <>
        "tools/priv/appends.txt if it stays short"

  defp format({path, :gone, name}),
    do: "#{path}: #{name} is there less often; lower its number in tools/priv/appends.txt"
end
