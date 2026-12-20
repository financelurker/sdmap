# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring do
  @moduledoc """
  Spring plugin of the Software Documentation Map (SDMap).

    * `SdmapSpring.Analyzer` (type `spring`) builds on the `jar` analyzer and
      adds what a Spring (Boot) application offers to the outside: HTTP
      endpoints, configuration keys, database tables, templates, scheduled
      jobs and files, and Spring's view of its classes: stereotypes,
      injection, configuration reads and rendered templates.

  It reads the JAR through `SdmapJavaArchive`; nothing is executed or loaded.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapSpring.Analyzer]
end
