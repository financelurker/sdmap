# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j do
  @moduledoc """
  Neo4j plugin of the Software Documentation Map (SDMap).

    * `SdmapNeo4j.Analyzer` (type `neo4j`) builds on the `jar` analyzer and
      finds the nodes, relationships and procedures of a Neo4j database
      that code uses through the Neo4j Java driver and Neo4j-OGM.

  It reads the bytecode and only parses it; nothing is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapNeo4j.Analyzer]
end
