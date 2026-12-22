# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Acquisition do
  @moduledoc """
  What a connector read, where the items alone do not say it all.

  * `items`: the items of the source itself
  * `parts`: the parts of the source, such as the built artifacts of a
    project with several modules. Each part becomes a source of its own in
    the snapshot and in the map, with the id `<source>/<name>` and its own
    `type`, so that the analyzers for that type read it like a configured
    source. `name` is unique within the source and matches
    `^[A-Za-z0-9._-]{1,128}$`.
  * `diagnostics`: warnings about what could not be read. What makes the
    whole source unusable is an `{:error, diagnostic}` of the connector
    instead.
  """

  alias SdmapSdk.{Diagnostic, Item}

  defstruct items: [], parts: [], diagnostics: []

  @typedoc "A part of the source: its name, its source type and its items."
  @type part :: %{name: String.t(), type: String.t(), items: [Item.t()]}

  @type t :: %__MODULE__{items: [Item.t()], parts: [part()], diagnostics: [Diagnostic.t()]}
end
