# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Binding do
  @moduledoc """
  Data that a node is bound to: `kind` (such as `object` for a form's
  model object or `field` for an input's field), the `name` it binds
  (such as `lastName`), and the `expression` as written in the document
  (never evaluated), or `nil`. `heuristic` is `true` if the name is
  inferred. The base analyzer uses the name of a `field` binding as the
  node's local name where it has no id.
  """

  @enforce_keys [:node, :kind, :name]
  defstruct [:node, :kind, :name, expression: nil, heuristic: false]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          kind: String.t(),
          name: String.t(),
          expression: String.t() | nil,
          heuristic: boolean()
        }
end
