# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer do
  @moduledoc """
  OTP release plugin of the Software Documentation Map (SDMap).

    * `SdmapBeamAnalyzer.Connector` (type `otp_release`) delivers the files
      of an OTP release, or of applications in another form
      (`SdmapBeamAnalyzer.Delivery`), that describe its applications and
      modules.
    * `SdmapBeamAnalyzer.Analyzer` (type `beam`) turns them into the map's
      structure of the release: artifact, applications as libraries with
      their dependencies, namespaces, modules and their exported functions
      and macros.

  It reads BEAM, `.app` and `.rel` files through `SdmapBeam`; nothing is
  executed or loaded, and no atom is created from them.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapBeamAnalyzer.Connector, SdmapBeamAnalyzer.Analyzer]
end
