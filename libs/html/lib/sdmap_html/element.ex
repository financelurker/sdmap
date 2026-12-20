# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Element do
  @moduledoc """
  An element. `name` is in lower case; `namespace` is `:svg` or
  `:math` inside `<svg>` and `<math>` and `:html` elsewhere.
  `attributes` are in source order, each name once. `self_closing`
  says whether the start tag ended in `/>`. `line`, `column` and
  `offset` are where the start tag begins (`<`). `origin` is `nil` for
  an element of the parsed file; an element that a template engine's
  expansion copied in from another file (`SdmapHtml.Tree.renumber/1`)
  names that file's path, and its positions are in that file.
  """

  @enforce_keys [:id, :name, :line, :column, :offset]
  defstruct [
    :id,
    :name,
    :line,
    :column,
    :offset,
    namespace: :html,
    attributes: [],
    children: [],
    self_closing: false,
    origin: nil
  ]

  @typedoc "An element of the tree."
  @type t :: %__MODULE__{
          id: non_neg_integer(),
          name: String.t(),
          namespace: :html | :svg | :math,
          attributes: [SdmapHtml.Attribute.t()],
          children: [SdmapHtml.tree_node()],
          self_closing: boolean(),
          line: pos_integer(),
          column: pos_integer(),
          offset: non_neg_integer(),
          origin: String.t() | nil
        }
end
