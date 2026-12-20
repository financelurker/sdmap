# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf do
  @moduledoc """
  Thymeleaf plugin of the Software Documentation Map (SDMap).

    * `SdmapThymeleaf.Dialect` (type `thymeleaf`) is a dialect of the
      `html` analyzer: it reads the link expressions, bindings,
      fragments, conditions and message keys of Thymeleaf templates, so
      that a layout's navigation is one shared area and forms send to the
      addresses that `th:action` names.

  Expressions are only read, never evaluated.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapThymeleaf.Dialect]
end
