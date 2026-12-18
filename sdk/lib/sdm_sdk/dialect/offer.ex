# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Dialect.Offer do
  @moduledoc """
  A node lets a human start an interaction: the contract that `technology`
  (such as `web`) defines by `namespace` (the application, or `nil`) and
  `address`. `name` is a readable name, such as a constant label, or `nil`.
  `heuristic` is `true` if it is inferred, such as from a naming
  convention. The base analyzer builds the interaction with
  `SdmSdk.Ui.interaction/5` and the link with `SdmSdk.Ui.offers/2`.
  """

  @enforce_keys [:node, :technology, :address]
  defstruct [:node, :technology, :address, namespace: nil, name: nil, heuristic: false]

  @type t :: %__MODULE__{
          node: SdmSdk.Dialect.node_ref(),
          technology: String.t(),
          namespace: String.t() | nil,
          address: String.t(),
          name: String.t() | nil,
          heuristic: boolean()
        }
end
