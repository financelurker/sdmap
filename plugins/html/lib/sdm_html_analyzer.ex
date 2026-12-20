# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmHtmlAnalyzer do
  @moduledoc """
  HTML plugin of the Software Documentation Map (SDMap).

    * `SdmHtmlAnalyzer.Analyzer` (type `html`) builds on the `jar`
      analyzer and adds the user interfaces that the HTML documents and
      templates of an artifact describe: screens, areas and UI elements,
      the interactions that forms, links and buttons offer, the requests
      they send, the code embedded in them, and diagnostics. It hosts the
      dialects of HTML (`SdmSdk.Dialect`), such as Thymeleaf.

  It reads the JAR through `SdmJavaArchive` and the HTML through `SdmHtml`;
  nothing is executed or loaded.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmHtmlAnalyzer.Analyzer]
end
