# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer do
  @moduledoc """
  JavaScript plugin of the Software Documentation Map (SDMap).

    * `SdmapJsAnalyzer.Analyzer` (type `js`) reads the JavaScript that the
      `html` analyzer marked in documents: the code of event handlers
      such as `onclick="confirmDelete(…)"`, whose calls of the page's
      functions and navigations become interactions. Scripts stay
      diagnostics.

  Code is parsed with `SdmapJs`, never run.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapJsAnalyzer.Analyzer]
end
