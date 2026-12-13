# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Layout.Box do
  @moduledoc """
  A laid-out node: its rectangle in the coordinates of the diagram around
  it, its lines of text, the lines between its compartments, and, if it
  has children, the inner diagram.

  `inner` is the area of the inner diagram in the box's coordinates (`x`,
  `y`) and the size of the inner diagram in its own units (`w`, `h`),
  which are `scale` times smaller when drawn. `children` and `paths` are in
  those units. An inner diagram of more than 40 packages is laid out as a
  grid (see `SdmUml.Layout.Diagram`): it has no `paths`, and its edges are
  in `relations` instead, as paths without points, for viewers to show on
  demand. `separators` are the y of the lines that start each
  compartment, across the whole box.
  """

  @enforce_keys [:id, :kind, :w, :h]
  defstruct [
    :id,
    :kind,
    :w,
    :h,
    x: 0,
    y: 0,
    element: nil,
    layers: [],
    lines: [],
    separators: [],
    inner: nil,
    children: [],
    paths: [],
    relations: []
  ]

  @type inner :: %{
          x: non_neg_integer(),
          y: non_neg_integer(),
          w: non_neg_integer(),
          h: non_neg_integer(),
          scale: pos_integer()
        }

  @type t :: %__MODULE__{
          id: String.t(),
          kind: SdmUml.Node.kind(),
          x: integer(),
          y: integer(),
          w: pos_integer(),
          h: pos_integer(),
          element: SdmSpec.Id.t() | nil,
          layers: [String.t()],
          lines: [SdmUml.Layout.Line.t()],
          separators: [non_neg_integer()],
          inner: inner() | nil,
          children: [t()],
          paths: [SdmUml.Layout.Path.t()],
          relations: [SdmUml.Layout.Path.t()]
        }
end

defmodule SdmUml.Layout.Line do
  @moduledoc """
  A line of text: `x` of its left end, `y` of its baseline, its `width` in
  units, the text as drawn and, if it was shortened, the `full` text.

  `style` is `:stereotype`, `:name`, `:abstract_name` (italic),
  `:member`, `:static_member` (underlined) or `:label` (of an edge).
  `element` is the map element of a member line.
  """

  @enforce_keys [:x, :y, :width, :text, :style]
  defstruct [:x, :y, :width, :text, :style, full: nil, element: nil]

  @type style :: :stereotype | :name | :abstract_name | :member | :static_member | :label

  @type t :: %__MODULE__{
          x: integer(),
          y: integer(),
          width: non_neg_integer(),
          text: String.t(),
          full: String.t() | nil,
          style: style(),
          element: SdmSpec.Id.t() | nil
        }
end

defmodule SdmUml.Layout.Path do
  @moduledoc """
  A laid-out edge: the polyline from the border of its `from` box to the
  border of its `to` box, and its label, if any.
  """

  @enforce_keys [:from, :to, :kind, :points]
  defstruct [:from, :to, :kind, :points, heuristic: false, label: nil]

  @type t :: %__MODULE__{
          from: String.t(),
          to: String.t(),
          kind: SdmUml.Edge.kind(),
          heuristic: boolean(),
          points: [{integer(), integer()}],
          label: SdmUml.Layout.Line.t() | nil
        }
end
