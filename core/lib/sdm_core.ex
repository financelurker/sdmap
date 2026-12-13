# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore do
  @moduledoc """
  Core of the Software Documentation Map (SDM).

  The core runs the two steps of SDM with the plugins it is given:

    * `acquire/3`: connectors read the sources into a snapshot
      (`SdmCore.Acquire`)
    * `build/3`: analyzers and outputs turn the snapshot into the map and
      its outputs, offline and deterministically (`SdmCore.Build`)

  It knows no specific source or output format; those are plugins.
  """

  alias SdmCore.{Acquire, Build, Config, Plugins}

  @doc "Loads the configuration at `config_path` and runs acquire with the given plugin modules."
  @spec acquire(Path.t(), [module()], keyword()) ::
          {:ok, Acquire.report()} | {:error, [SdmSdk.Diagnostic.t()]}
  def acquire(config_path, plugin_modules, opts \\ []) do
    with {:ok, config} <- Config.load(config_path) do
      Acquire.run(config, Plugins.new(plugin_modules), opts)
    end
  end

  @doc "Loads the configuration at `config_path` and runs the build with the given plugin modules."
  @spec build(Path.t(), [module()]) :: {:ok, Build.report()} | {:error, [SdmSdk.Diagnostic.t()]}
  def build(config_path, plugin_modules) do
    with {:ok, config} <- Config.load(config_path) do
      Build.run(config, Plugins.new(plugin_modules))
    end
  end
end
