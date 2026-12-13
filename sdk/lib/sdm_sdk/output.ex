# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Output do
  @moduledoc """
  Behaviour of outputs: plugins that render the map into files.

  An output is a pure function of the map and its options, like an analyzer.
  It returns the files as data; SDM checks the paths and writes them. Equal
  input MUST give byte-identical files.

  The map an output gets is already filtered to the output's
  `max_visibility`.
  """

  @doc "The output type, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the output was written for. See `SdmSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the output's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmSpec.error()]}

  @doc """
  Renders the map. Paths are relative, use `/`, and must not contain `..`
  segments.
  """
  @callback render(SdmSdk.Output.Input.t(), options :: map()) ::
              {:ok, [{path :: String.t(), iodata()}]} | {:error, SdmSdk.Diagnostic.t()}

  defmodule Input do
    @moduledoc """
    The map as an output gets it: its name, sources, elements and links in
    map order, and the visibility levels of the configuration, from least to
    most restrictive.
    """
    @enforce_keys [:name, :sources, :elements, :links, :visibility_levels]
    defstruct [:name, :sources, :elements, :links, :visibility_levels]

    @typedoc "Sources carry `id`, `type`, `mode` and `snapshot` as in the specification."
    @type t :: %__MODULE__{
            name: String.t(),
            sources: [%{id: String.t(), type: String.t(), mode: atom(), snapshot: String.t()}],
            elements: [SdmSdk.Element.t()],
            links: [SdmSdk.Link.t()],
            visibility_levels: [String.t()]
          }
  end
end
