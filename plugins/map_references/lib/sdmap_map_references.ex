# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMapReferences do
  @moduledoc """
  References to the maps of other projects, for the Software Documentation
  Map (SDMap), as the specification's "References between maps" defines them.

    * `SdmapMapReferences.Connector` (type `sdmap`) delivers another project's map,
      such as the `map.json` of its `json` output, for the snapshot.
    * `SdmapMapReferences.Analyzer` (type `sdmap`) matches it to a bundled `library`
      element by purl and SHA-256, records the reference on the library and,
      if configured, bundles the referenced map's elements below it.

  A referenced map is untrusted input: it is only parsed and validated
  against the specification, never executed.
  """

  @doc "The largest map document read, in bytes."
  @spec max_size() :: pos_integer()
  def max_size, do: 256 * 1024 * 1024

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapMapReferences.Connector, SdmapMapReferences.Analyzer]
end
