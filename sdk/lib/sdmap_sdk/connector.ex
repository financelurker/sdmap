# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Connector do
  @moduledoc """
  Behaviour of connectors: plugins that read a source during acquire.

  A connector is the only kind of plugin that may read outside the snapshot,
  such as files or, if the configuration allows it, the network. It returns
  the items it read; SDMap stores them in the snapshot with their provenance.
  A connector whose source has several parts, or that has warnings, returns
  an `SdmapSdk.Acquisition`.

  In mode `:pinned`, the connector MUST return an error if the source, with
  all its parts, does not match `revision`. Mode `:frozen` sources are not
  passed to connectors.
  """

  @doc "The source type this connector handles, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the connector was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the source's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc "Reads the source and returns its items, and parts if it has any, in any order."
  @callback acquire(SdmapSdk.Source.t()) ::
              {:ok, [SdmapSdk.Item.t()] | SdmapSdk.Acquisition.t()}
              | {:error, SdmapSdk.Diagnostic.t()}
end
