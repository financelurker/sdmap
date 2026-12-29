# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Mix.Tasks.Sdmap.Check.Unused do
  @shortdoc "Checks that the product uses every public function"
  @moduledoc """
  Checks that the product uses every public function of its projects, except
  those in `tools/priv/unused.txt` (see `SdmapTools.Unused`).

      mix sdmap.check.unused [ROOT]

  `ROOT` is the repository root (default: `..`). It reads the modules of the
  product, so build it first: `MIX_ENV=prod mix compile` in `cli/`. Exits
  with an error on an unused function that is not listed, and on a listed one
  that is used or gone.
  """

  use Mix.Task

  alias SdmapTools.{Report, Unused}

  @impl Mix.Task
  def run(args) do
    lib = args |> Report.root() |> Path.join("cli/_build/prod/lib")
    {own, others} = lib |> Path.join("*/ebin") |> Path.wildcard() |> Enum.split_with(&own?/1)
    if own == [], do: Mix.raise("no modules in #{lib}: run MIX_ENV=prod mix compile in cli/")

    {unused, checked} = Unused.find(own, others)

    new =
      for f <- unused -- Unused.known(),
          do: "#{f}: nothing in the product uses it; remove it, with the tests that only check it"

    gone =
      for f <- Unused.known() -- unused,
          do: "#{f}: it is used or gone; remove it from tools/priv/unused.txt"

    Report.finish(new ++ gone, "public functions that the product uses", checked)
  end

  defp own?(ebin), do: ebin |> Path.dirname() |> Path.basename() |> String.starts_with?("sdmap_")
end
