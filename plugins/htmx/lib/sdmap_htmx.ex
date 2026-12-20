# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmx do
  @moduledoc """
  htmx plugin of the Software Documentation Map (SDMap).

    * `SdmapHtmx.Dialect` (type `htmx`) is a dialect of the `html`
      analyzer: it reads the requests that `hx-get`, `hx-post` and the
      other request attributes of htmx send, with the event that starts
      them and where the answer is shown, so that they become
      interactions like the requests of links and forms.

  Nothing is evaluated or loaded.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapHtmx.Dialect]
end
