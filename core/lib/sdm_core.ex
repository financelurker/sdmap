# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore do
  @moduledoc """
  Core of the Software Documentation Map (SDM).

  The core runs the two steps of SDM with the plugins it is given:

    * `acquire/3`: connectors read the sources into a snapshot
      (`SdmCore.Acquire`)
    * `build/2`: analyzers and outputs turn the snapshot into the map and
      its outputs, offline and deterministically (`SdmCore.Build`)
    * `build_map/2`: the same map, without outputs, for callers that use
      the map themselves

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

  @doc """
  Loads the configuration at `config_path` and builds the map without
  writing any output (see `SdmCore.Build.map/2`), offline. Returns the
  configuration too, for its visibility levels.
  """
  @spec build_map(Path.t(), [module()]) ::
          {:ok, Config.t(), Build.built()} | {:error, [SdmSdk.Diagnostic.t()]}
  def build_map(config_path, plugin_modules) do
    with {:ok, config} <- Config.load(config_path),
         {:ok, built} <- Build.map(config, Plugins.new(plugin_modules)) do
      {:ok, config, built}
    end
  end
end
