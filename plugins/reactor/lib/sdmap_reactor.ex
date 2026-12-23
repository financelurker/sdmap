# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReactor do
  @moduledoc """
  Reactor plugin of the Software Documentation Map (SDMap).

    * `SdmapReactor.Analyzer` (type `reactor`) builds on the `jar` analyzer
      and marks the chains of operators that Java code writes with
      Reactor's `Mono` and `Flux`.

  It reads only what the `jar` analyzer found; nothing is executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapReactor.Analyzer]
end
