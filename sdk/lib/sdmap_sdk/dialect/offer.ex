# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Offer do
  @moduledoc """
  A node lets a human start an interaction: the contract that `technology`
  (such as `web`) defines by `namespace` (the application, or `nil`) and
  `address`. `name` is a readable name, such as a constant label, or `nil`.
  `heuristic` is `true` if it is inferred, such as from a naming
  convention. `hints` say how the node starts it, as attributes of the
  `offers` link (`SdmapSdk.Ui.offers/3`), such as `%{"event" => "click"}`.
  The base analyzer builds the interaction with `SdmapSdk.Ui.interaction/5`
  and the link with `SdmapSdk.Ui.offers/3`.
  """

  @enforce_keys [:node, :technology, :address]
  defstruct [
    :node,
    :technology,
    :address,
    namespace: nil,
    name: nil,
    heuristic: false,
    hints: %{}
  ]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          technology: String.t(),
          namespace: String.t() | nil,
          address: String.t(),
          name: String.t() | nil,
          heuristic: boolean(),
          hints: SdmapSdk.Ui.hints()
        }
end
