# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa do
  @moduledoc """
  JPA plugin of the Software Documentation Map (SDMap).

    * `SdmapJpa.Analyzer` (type `jpa`) builds on the `jar` analyzer and links
      JPA entities to the tables they map, creating the tables that no
      earlier analyzer found.

  It reads only the annotations that the `jar` analyzer recorded; nothing
  is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapJpa.Analyzer]
end
