# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFlyway do
  @moduledoc """
  Flyway plugin of the Software Documentation Map (SDMap).

    * `SdmapFlyway.Analyzer` (type `flyway`) builds on the `jar` analyzer and
      adds the database tables and stored routines that an application's
      Flyway migrations create, in their final state.

  It reads the JAR through `SdmapJavaArchive` and the SQL through `SdmapSql`;
  nothing is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapFlyway.Analyzer]
end
