# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Connector do
  @moduledoc """
  Behaviour of connectors: plugins that read a source during acquire.

  A connector is the only kind of plugin that may read outside the snapshot,
  such as files or, if the configuration allows it, the network. It returns
  the items it read; SDMap stores them in the snapshot with their provenance.

  In mode `:pinned`, the connector MUST return an error if the source does not
  match `revision`. Mode `:frozen` sources are not passed to connectors.
  """

  @doc "The source type this connector handles, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the connector was written for. See `SdmSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the source's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmSpec.error()]}

  @doc "Reads the source and returns its items, sorted by key or not."
  @callback acquire(SdmSdk.Source.t()) ::
              {:ok, [SdmSdk.Item.t()]} | {:error, SdmSdk.Diagnostic.t()}
end
