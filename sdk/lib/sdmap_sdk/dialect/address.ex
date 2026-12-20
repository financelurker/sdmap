# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Address do
  @moduledoc """
  A request that a node sends, as the canonical address of an operation of
  `technology` (such as `http` and `POST /owners/{}/edit`), in `namespace`
  or `nil`.

  `mode` says how it relates to what the plain markup says: `:replaces`
  if it is the node's own address that the dialect sets instead, such as
  `th:action` in place of `action`; `:adds` if it is a further request,
  such as htmx's `hx-post`. `heuristic` is `true` if it is inferred.
  The base analyzer links the node's element to the operation with
  `requests` and derives the interaction it offers, with `hints` as the
  attributes of its `offers` link (`SdmapSdk.Ui.offers/3`). `offer` is
  `false` for a request that no human starts, such as one that htmx sends
  when the page loads: the node then only `requests` the operation.
  """

  @enforce_keys [:node, :technology, :address]
  defstruct [
    :node,
    :technology,
    :address,
    namespace: nil,
    mode: :adds,
    heuristic: false,
    hints: %{},
    offer: true
  ]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          technology: String.t(),
          namespace: String.t() | nil,
          address: String.t(),
          mode: :replaces | :adds,
          heuristic: boolean(),
          hints: SdmapSdk.Ui.hints(),
          offer: boolean()
        }
end
