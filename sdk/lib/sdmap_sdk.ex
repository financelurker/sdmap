# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk do
  @moduledoc """
  Plugin SDK of the Software Documentation Map (SDMap).

  SDMap is extended through plugins, each implementing one behaviour:

    * `SdmapSdk.Connector` reads a source and delivers items for the snapshot
      (the acquire step)
    * `SdmapSdk.Analyzer` turns snapshot items and the elements other analyzers
      found into elements and links (the build step)
    * `SdmapSdk.Dialect` is a hook inside the analyzer of its base language,
      such as Thymeleaf inside `html`: it reads each parsed document and
      returns what its dialect means (the build step)
    * `SdmapSdk.Inferencer` estimates, after the analyzers, what the sources
      do not say for certain (`SdmapSdk.Inference`), apart from the facts
      (the build step, only if configured)
    * `SdmapSdk.Output` renders the finished map into files (the build step)

  Data passes between SDMap and plugins as plain structs: `SdmapSdk.Element`,
  `SdmapSdk.Link`, `SdmapSdk.Item` and `SdmapSdk.Diagnostic`. Plugins never write
  files or open network connections during the build; SDMap does the writing.

  ## Versioning

  The behaviours are versioned together as the SDK version (`version/0`),
  following Semantic Versioning. Every plugin states the SDK version it was
  written for in `sdk_version/0`; SDMap refuses plugins for which
  `compatible?/1` is false.
  """

  @version "0.1.0"

  @doc "The version of the plugin behaviours in this SDK."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  Whether a plugin written for SDK version `plugin_version` works with SDK
  version `sdk_version` (by default this SDK): the major versions are equal and the plugin's minor version is not
  newer. While the major version is 0, the minor versions must be equal.

      iex> SdmapSdk.compatible?("0.1.0")
      true
      iex> SdmapSdk.compatible?("0.2.0")
      false
  """
  @spec compatible?(String.t(), String.t()) :: boolean()
  def compatible?(plugin_version, sdk_version \\ @version) do
    with {:ok, plugin} <- Version.parse(plugin_version),
         {:ok, sdk} <- Version.parse(sdk_version) do
      cond do
        plugin.major != sdk.major -> false
        sdk.major == 0 -> plugin.minor == sdk.minor
        true -> plugin.minor <= sdk.minor
      end
    else
      :error -> false
    end
  end
end
