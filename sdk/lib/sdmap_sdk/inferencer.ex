# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Inferencer do
  @moduledoc """
  Behaviour of inferencers: plugins that estimate, from the finished
  analysis, what the sources do not say for certain, such as which data
  structures are alike (`SdmapSdk.Inference`).

  Estimates stay apart from the facts: they go into the map's `inferences`,
  never into its elements or links, and readers show them as estimates.

  An inferencer runs only if the configuration lists it, after all
  analyzers, one after another by type; each gets the elements and links
  of the map and the estimates of the inferencers before it. Like an
  analyzer, it is a pure function of its input: it MUST NOT read files,
  the network, the clock or the environment, MUST NOT train or change a
  model during the build, and MUST return the same result for the same
  input, whatever order its input lists are in. A model it uses is part of
  the plugin and named, with its version, in each estimate's `model`.

  A failing inferencer is reported and left out; the build goes on.
  """

  @doc "The inferencer type, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the inferencer was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the inferencer's `options` from the configuration. Errors carry
  JSON Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc "Estimates from the input."
  @callback infer(SdmapSdk.Inferencer.Input.t()) ::
              {:ok, SdmapSdk.Inferencer.Result.t()} | {:error, SdmapSdk.Diagnostic.t()}

  defmodule Input do
    @moduledoc """
    What an inferencer gets.

    * `elements`, `links`: the map's elements and links, in map order
    * `inferences`: the estimates of the inferencers before it, sorted by id
    * `options`: the inferencer's options from the configuration
    """
    @enforce_keys [:elements, :links, :options]
    defstruct [:elements, :links, :options, inferences: []]

    @type t :: %__MODULE__{
            elements: [SdmapSdk.Element.t()],
            links: [SdmapSdk.Link.t()],
            inferences: [SdmapSdk.Inference.t()],
            options: map()
          }
  end

  defmodule Result do
    @moduledoc """
    What an inferencer estimated, and its warnings. Order does not matter;
    SDMap sorts. SDMap leaves out the whole result, and reports why, if an
    estimate names an element that is not in the map, is not of a valid
    kind or value, or has the id of another estimate.
    """
    defstruct inferences: [], diagnostics: []

    @type t :: %__MODULE__{
            inferences: [SdmapSdk.Inference.t()],
            diagnostics: [SdmapSdk.Diagnostic.t()]
          }
  end
end
