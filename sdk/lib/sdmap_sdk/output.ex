# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Output do
  @moduledoc """
  Behaviour of outputs: plugins that render the map into files.

  An output is a pure function of the map and its options, like an analyzer.
  It returns the files as data; SDMap checks the paths and writes them. Equal
  input MUST give byte-identical files.
  """

  @doc "The output type, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the output was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the output's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc """
  Renders the map. Paths are relative, use `/`, and must not contain `..`
  segments.
  """
  @callback render(SdmapSdk.Output.Input.t(), options :: map()) ::
              {:ok, [{path :: String.t(), iodata()}]} | {:error, SdmapSdk.Diagnostic.t()}

  @doc """
  The files that change when only the snapshots of the sources have.

  Reading an unchanged source again gives a new snapshot, but the same
  elements and links. SDMap then calls this instead of `c:render/2`: `input`
  and `options` are those of the last rendering except for the `snapshot`
  of each source, and `read` gives the content of a file that it wrote.
  SDMap replaces the files that are returned, each one that the last
  rendering wrote, and keeps the others. All files together MUST be the
  same as those of `c:render/2`.

  Optional. An output without it, or one that returns `:render`, is rendered
  whole.
  """
  @callback update_sources(
              SdmapSdk.Output.Input.t(),
              options :: map(),
              read :: (path :: String.t() -> {:ok, binary()} | :error)
            ) :: {:ok, [{path :: String.t(), iodata()}]} | :render

  @doc """
  Renders the map like `c:render/2`, and may take from `state` what is still the same.

  `state` is what the last rendering returned with its files, kept by SDMap in its cache:
  a binary that only the output itself knows how to read, or `nil` if there is none. It is of
  the same code and `options`, but may be of any earlier map. The files MUST be the same as
  those of `c:render/2`, whatever `state` is; so an output keeps in it what it has read of
  the map for each part that it takes again.

  Optional. SDMap calls it instead of `c:render/2` where it keeps a cache. If it fails with a
  `state`, SDMap calls it again without.
  """
  @callback render_after(
              SdmapSdk.Output.Input.t(),
              options :: map(),
              state :: binary() | nil
            ) ::
              {:ok, [{path :: String.t(), iodata()}], state :: binary()}
              | {:error, SdmapSdk.Diagnostic.t()}

  @optional_callbacks update_sources: 3, render_after: 3

  defmodule Input do
    @moduledoc """
    The map as an output gets it: its name, sources, analyzers, elements and
    links in map order, its inferencers (`nil` if the configuration lists
    none, like the map's `inferencers`) and estimates (`inferences`,
    sorted by id; empty unless inferencers ran), and the views an output
    may offer. An output
    that shows estimates shows them as estimates, apart from the facts.

    `views` are the configured views, or the default views if none are
    configured (see the specification's `configuration.md`), in order.
    Their `layers` are resolved: a view without `layers` lists all layers
    of the elements the output gets, sorted. How a view shows the map is
    specified in `data-model.md`, "Representation and views".

    `call_targets` is what the calls of the map run, as SDMap found it when
    it built the map, so that no output finds it again. It is opaque to the
    SDK and to outputs: only SDMap's library `sdmap_reach` reads it. It is
    `nil` from a core that does not give it.

    `shared` says that the elements, links and call targets are held where
    any process reads them without a copy of its own, so that an output can
    spread its work over processes cheaply. The result MUST NOT depend on
    it.

    `progress` is a function the output MAY call to say how far it has
    got, with the rules of `progress` in `SdmapSdk.Analyzer.Input`: the items
    done, their total and their unit (such as `"files"`); the result MUST
    NOT depend on it. By default it does nothing.
    """
    @enforce_keys [:name, :sources, :elements, :links]
    defstruct [
      :name,
      :sources,
      :elements,
      :links,
      call_targets: nil,
      analyzers: [],
      inferencers: nil,
      inferences: [],
      views: [],
      shared: false,
      progress: &SdmapSdk.Analyzer.no_progress/3
    ]

    @typedoc """
    A view: its name, the layers it selects, and the abstractions it selects
    (layers of representing elements, which shadow what they represent),
    both sorted.
    """
    @type view :: %{name: String.t(), layers: [String.t()], abstractions: [String.t()]}

    @typedoc """
    Sources carry `id`, `type`, `mode` and `snapshot`, analyzers `type`,
    `version` and `status`, as in the specification.
    """
    @type t :: %__MODULE__{
            name: String.t(),
            sources: [%{id: String.t(), type: String.t(), mode: atom(), snapshot: String.t()}],
            analyzers: [
              %{
                type: String.t(),
                version: String.t(),
                status: :ran | :failed | :skipped | :excluded | :not_applicable
              }
            ],
            elements: [SdmapSdk.Element.t()],
            links: [SdmapSdk.Link.t()],
            call_targets: term(),
            inferencers: [%{type: String.t(), version: String.t(), status: :ran | :failed}] | nil,
            inferences: [SdmapSdk.Inference.t()],
            views: [view()],
            shared: boolean(),
            progress: SdmapSdk.Analyzer.progress()
          }
  end
end
