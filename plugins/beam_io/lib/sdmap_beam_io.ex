# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo do
  @moduledoc """
  BEAM I/O plugin of the Software Documentation Map (SDMap).

    * `SdmapBeamIo.Analyzer` (type `beam_io`) builds on the `beam`
      analyzer and finds the files and folders that Elixir and Erlang code
      reads and writes, as `dataset` contracts of the technology `file`,
      and the environment variables it reads, as `config_source`
      contracts of the technology `env`.

  It reads the BEAM files and only parses them; nothing is loaded or
  executed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapBeamIo.Analyzer]
end
