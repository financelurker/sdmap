# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Dialect.Result do
  @moduledoc """
  What a dialect recognized in one document. Order does not matter; `sort/1`
  (which `SdmSdk.Dialect.run/3` applies) removes repeats and sorts.

  Entries about the document name their `node` (`t:SdmSdk.Dialect.node_ref/0`);
  the base analyzer turns them into the document's elements and links with
  `SdmSdk.Ui`:

    * `offers`: interactions that a node lets a human start
      (`SdmSdk.Dialect.Offer`)
    * `addresses`: requests that a node sends (`SdmSdk.Dialect.Address`)
    * `bindings`: data that a node is bound to (`SdmSdk.Dialect.Binding`)
    * `marks`: what the dialect says about a node's place in the user
      interface, such as its label key or that it is conditional
      (`SdmSdk.Dialect.Mark`)
    * `diagnostics`: what the dialect could not recognize, recorded in the
      map at the screen or area (`SdmSdk.Dialect.UiDiagnostic`)

  Besides:

    * `enrichments`: layers and attributes for elements that earlier
      analyzers found (`SdmSdk.Enrichment`), never for the document's own
    * `warnings`: problems of the run, reported apart from the map
      (`SdmSdk.Diagnostic`)
  """

  alias SdmSdk.Dialect.{Address, Binding, Mark, Offer, UiDiagnostic}

  defstruct offers: [],
            addresses: [],
            bindings: [],
            marks: [],
            diagnostics: [],
            enrichments: [],
            warnings: []

  @type t :: %__MODULE__{
          offers: [Offer.t()],
          addresses: [Address.t()],
          bindings: [Binding.t()],
          marks: [Mark.t()],
          diagnostics: [UiDiagnostic.t()],
          enrichments: [SdmSdk.Enrichment.t()],
          warnings: [SdmSdk.Diagnostic.t()]
        }

  @doc """
  The result with every list without repeats and sorted by a stable key:
  entries about the document by node first, then in Erlang term order;
  enrichments by element first; warnings by location, code and message
  first.
  """
  @spec sort(t()) :: t()
  def sort(%__MODULE__{} = r) do
    %__MODULE__{
      offers: sorted(r.offers),
      addresses: sorted(r.addresses),
      bindings: sorted(r.bindings),
      marks: sorted(r.marks),
      diagnostics: sorted(r.diagnostics),
      enrichments: r.enrichments |> Enum.uniq() |> Enum.sort_by(&{&1.element, &1}),
      warnings: r.warnings |> Enum.uniq() |> Enum.sort_by(&{&1.location, &1.code, &1.message, &1})
    }
  end

  defp sorted(list), do: list |> Enum.uniq() |> Enum.sort_by(&{&1.node, &1})
end
