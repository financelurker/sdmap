# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSourceCode do
  @moduledoc """
  Source code plugin of the Software Documentation Map (SDMap).

  `SdmapSourceCode.Connector` (type `source_code`) delivers the source files
  of a project, next to the source with what was built from them. The
  analyzer of the built artifact takes from them what a compiler leaves
  out, such as the names of parameters and descriptions.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapSourceCode.Connector]
end
