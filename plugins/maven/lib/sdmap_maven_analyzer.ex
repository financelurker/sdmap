# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer do
  @moduledoc """
  Maven plugin of the Software Documentation Map (SDMap).

    * `SdmapMavenAnalyzer.Connector` (type `maven`) finds the modules of a
      Maven project and delivers its POMs and, as a part of type `jar`, the
      artifact each module was built into.
    * `SdmapMavenAnalyzer.Analyzer` (type `maven`) says of each artifact
      which module it is and which profiles the module has, and shows the
      modules that were not built.

  POMs are read through `SdmapMaven`; Maven never runs, and nothing of the
  project is executed or loaded.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapMavenAnalyzer.Connector, SdmapMavenAnalyzer.Analyzer]
end
