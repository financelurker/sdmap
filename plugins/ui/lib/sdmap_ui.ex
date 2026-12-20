# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUi do
  @moduledoc """
  UI plugin of the Software Documentation Map (SDMap).

    * `SdmapUi.Analyzer` (type `ui`) runs after the analyzers that offer
      interactions and builds, for every technology alike, what happens
      after an interaction: its outcomes, the screens it leads to, and
      the diagnostics of requests that no code of the map serves.

  It reads only the map, never the artifact.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapUi.Analyzer]
end
