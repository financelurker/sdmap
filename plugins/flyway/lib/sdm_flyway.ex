# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmFlyway do
  @moduledoc """
  Flyway plugin of the Software Documentation Map (SDMap).

    * `SdmFlyway.Analyzer` (type `flyway`) builds on the `jar` analyzer and
      adds the database tables and stored routines that an application's
      Flyway migrations create, in their final state.

  It reads the JAR through `SdmJavaArchive` and the SQL through `SdmSql`;
  nothing is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmFlyway.Analyzer]
end
