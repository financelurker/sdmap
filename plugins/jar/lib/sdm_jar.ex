# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJar do
  @moduledoc """
  Java JAR plugin of the Software Documentation Map (SDMap).

    * `SdmJar.Connector` (type `jar`) delivers a JAR file for the snapshot.
    * `SdmJar.Analyzer` (type `jar`) turns it into the Java structure of the
      map: artifact, bundled libraries, packages, classes, methods and the
      links between them.

  JARs and class files are only parsed, never executed or loaded.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmJar.Connector, SdmJar.Analyzer]
end
