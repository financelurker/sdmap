# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore do
  @moduledoc """
  Core of the Software Documentation Map (SDMap).

  The core runs the two steps of SDMap with the plugins it is given:

    * `acquire/3`: connectors read the sources into a snapshot
      (`SdmapCore.Acquire`)
    * `build/3`: analyzers and outputs turn the snapshot into the map and
      its outputs, offline and deterministically (`SdmapCore.Build`)
    * `build_map/3`: the same map, without outputs, for callers that use
      the map themselves

  `clean/1` removes what the steps wrote (`SdmapCore.Clean`).

  It knows no specific source or output format; those are plugins.
  """

  alias SdmapCore.{Acquire, Build, Clean, Config, Plugins}

  @doc "Loads the configuration at `config_path` and runs acquire with the given plugin modules."
  @spec acquire(Path.t(), [module()], keyword()) ::
          {:ok, Acquire.report()} | {:error, [SdmapSdk.Diagnostic.t()]}
  def acquire(config_path, plugin_modules, opts \\ []) do
    with {:ok, config} <- Config.load(config_path) do
      Acquire.run(config, Plugins.new(plugin_modules), opts)
    end
  end

  @doc """
  Loads the configuration at `config_path` and runs the build with the given
  plugin modules. Options as in `SdmapCore.Build.run/3`.
  """
  @spec build(Path.t(), [module()], keyword()) ::
          {:ok, Build.report()} | {:error, [SdmapSdk.Diagnostic.t()]}
  def build(config_path, plugin_modules, opts \\ []) do
    with {:ok, config} <- Config.load(config_path) do
      Build.run(config, Plugins.new(plugin_modules), opts)
    end
  end

  @doc """
  Loads the configuration at `config_path` and builds the map without
  writing any output (see `SdmapCore.Build.map/3`), offline. Returns the
  configuration too.
  """
  @spec build_map(Path.t(), [module()], keyword()) ::
          {:ok, Config.t(), Build.built()} | {:error, [SdmapSdk.Diagnostic.t()]}
  def build_map(config_path, plugin_modules, opts \\ []) do
    with {:ok, config} <- Config.load(config_path),
         {:ok, built} <- Build.map(config, Plugins.new(plugin_modules), opts) do
      {:ok, config, built}
    end
  end

  @doc """
  Loads the configuration at `config_path` and removes the outputs, the map
  cache and the snapshot (see `SdmapCore.Clean`).
  """
  @spec clean(Path.t()) :: {:ok, Clean.report()} | {:error, [SdmapSdk.Diagnostic.t()]}
  def clean(config_path) do
    with {:ok, config} <- Config.load(config_path) do
      Clean.run(config)
    end
  end
end
