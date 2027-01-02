# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm do
  @moduledoc """
  Connector and analyzer for JavaScript and TypeScript projects that npm,
  yarn or pnpm install, such as Angular workspaces.

    * `SdmapNpm.Connector` (type `npm`) finds the applications and
      libraries of a project and delivers their code and the files that say
      how they are built.
    * `SdmapNpm.Analyzer` (type `npm`) gives each of them an `artifact` and
      says which packages it needs.

  Neither npm nor a build runs, and nothing of the project is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapNpm.Connector, SdmapNpm.Analyzer]
end
