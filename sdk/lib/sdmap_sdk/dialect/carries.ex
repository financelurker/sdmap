# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Carries do
  @moduledoc """
  The interactions that a node, or the elements inside it, offer take or
  give fields of a class or data type that an earlier analyzer found
  (`target`, its element id): field paths in `input` and `output` (an
  empty list stands for the object as a whole, `nil` for none; if both
  are `nil`, the object as a whole is input), `name` (the name by which
  the user interface knows the object, such as the model attribute
  `owner`, or `nil`) and `heuristic`.

  A form's object is carried by the interactions of its submit buttons:
  the base analyzer links every interaction offered by the node's element
  or by an element inside it to `target` with `carries`
  (`SdmapSdk.Ui.carries/3`).
  """

  @enforce_keys [:node, :target]
  defstruct [:node, :target, input: nil, output: nil, name: nil, heuristic: false]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          target: SdmapSpec.Id.t(),
          input: [String.t()] | nil,
          output: [String.t()] | nil,
          name: String.t() | nil,
          heuristic: boolean()
        }
end
