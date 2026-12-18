# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Dialect.Mark do
  @moduledoc """
  What a dialect says about a node's place in the user interface, as
  members of the attribute `ui` (`t:SdmSdk.Ui.ui/0`): `kind` if the
  dialect makes the node a user interface element of its own (such as a
  `button` that htmx makes clickable), `label` (only a constant text),
  `label_key` (a message key, such as `owner.lastName`), `conditional` and
  `repeated`. `nil` members say nothing.
  """

  @enforce_keys [:node]
  defstruct [
    :node,
    kind: nil,
    label: nil,
    label_key: nil,
    conditional: nil,
    repeated: nil
  ]

  @type t :: %__MODULE__{
          node: SdmSdk.Dialect.node_ref(),
          kind: String.t() | nil,
          label: String.t() | nil,
          label_key: String.t() | nil,
          conditional: boolean() | nil,
          repeated: boolean() | nil
        }
end
