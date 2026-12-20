# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Presents do
  @moduledoc """
  A node shows or edits fields of a class or data type that an earlier
  analyzer found (`target`, its element id), or shows their validation
  errors: field paths in `shows`, `edits` and `errors`, as the
  specification's "Information" names them (such as `lastName` or
  `pets.name`). `object_errors` (`"all"` or `"global"`) says that it
  shows the validation errors of the object as a whole. `heuristic` is
  `true` if it is inferred, such as from an expression.

  The base analyzer links the element of the node, or else the nearest
  screen, area or UI element that holds it, to `target` with `presents`
  (`SdmapSdk.Ui.presents/3`); entries of several nodes that end at the
  same element are joined.
  """

  @enforce_keys [:node, :target]
  defstruct [
    :node,
    :target,
    shows: [],
    edits: [],
    errors: [],
    object_errors: nil,
    heuristic: false
  ]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          target: SdmapSpec.Id.t(),
          shows: [String.t()],
          edits: [String.t()],
          errors: [String.t()],
          object_errors: String.t() | nil,
          heuristic: boolean()
        }
end
