# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Enrichment do
  @moduledoc """
  Layers and attributes that an analyzer adds to an element found by an
  earlier analyzer.

  Enrichments only add: layers are added to the element's layers, and each
  attribute must be new for the element, with five exceptions. One is
  `diagnostics` (of screens and areas, see the specification's "User
  interfaces"): an enrichment may add entries to it, and SDMap joins them
  with those the element has, without repeats and sorted
  (`SdmapSdk.Ui.diagnostics/1`), so that a later analyzer can report what
  it cannot recognize where an earlier one has reported something too.
  Another is `graph` (of graph data): SDMap joins what the enrichment
  says with what the element has (`SdmapSdk.Graph.join/1`). The third is
  `steps` (of the control flow of a function): SDMap adds the steps that
  fit to those of the analyzers before (`SdmapSdk.Steps.join/2`) and
  warns of any other. The fourth is `containers` (of an artifact or
  library): SDMap adds the types that the analyzers before did not
  describe (`SdmapSdk.Containers.join/2`) and warns of a contradiction.
  The fifth is `stored_as` (of a class): several databases may hold its
  objects, and `entity` wins over `embedded`.
  An analyzer can never change or remove what another one found.

  A framework analyzer uses enrichments, for example, to put a class found
  by a language analyzer on its own layer and to record the class's role
  in the framework.
  """

  @enforce_keys [:element]
  defstruct [:element, layers: [], attributes: %{}]

  @type t :: %__MODULE__{
          element: SdmapSpec.Id.t(),
          layers: [String.t()],
          attributes: map()
        }

  @doc """
  Creates an enrichment of the element with id `element`. Options:
  `:layers` and `:attributes`. Layers are sorted and deduplicated.
  """
  @spec new(SdmapSpec.Id.t(), keyword()) :: t()
  def new(element, opts \\ []) do
    %__MODULE__{
      element: element,
      layers: opts |> Keyword.get(:layers, []) |> Enum.sort() |> Enum.dedup(),
      attributes: Keyword.get(opts, :attributes, %{})
    }
  end
end
