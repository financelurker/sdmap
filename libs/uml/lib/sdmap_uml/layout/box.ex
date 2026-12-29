# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Box do
  @moduledoc """
  A laid-out node: its rectangle in the coordinates of the diagram around
  it, its lines of text, the lines between its compartments, and, if it
  has children, the inner diagram.

  `inner` is the area of the inner diagram in the box's coordinates (`x`,
  `y`) and the size of the inner diagram in its own units (`w`, `h`),
  which are `scale` times smaller when drawn. `children` and `paths` are in
  those units. An inner diagram of more than 40 packages is laid out as a
  grid (see `SdmapUml.Layout.Diagram`): it has no `paths`, and its edges are
  in `relations` instead, as paths without points, for viewers to show on
  demand. `separators` are the y of the lines that start each
  compartment, across the whole box.

  `ports` are the interfaces of a root «component», drawn on its border
  (see `SdmapUml.Layout.Port`). They lie outside the box's rectangle, in the
  box's coordinates; the layout keeps room for them.

  A part of a component with inner ports has `feeds` (see `t:feed/0`):
  the lines from each of its inner ports into its inner diagram, to the
  beans that serve or need the port's interface. Such a bean has a port of
  its own for the interface (`inner` and `bean`, see
  `SdmapUml.Layout.Port`) and `feeds` from that port to the contracts beside
  it that the interface lists, in its own coordinates: each level of
  structure has its own ports, sized by its own scale.

  A box of a node that represents code (a bean) shows its `state`
  compartment (the band from `y` of height
  `h`, if it has properties) and its `behaviours` (see `t:behaviours/0`)
  in place of lists of its contracts and operations.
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
    relations: [],
    ports: [],
    state: nil,
    behaviours: nil,
    frame: nil,
    regions: nil,
    feeds: []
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
          kind: SdmapUml.Node.kind(),
          x: integer(),
          y: integer(),
          w: pos_integer(),
          h: pos_integer(),
          element: SdmapSpec.Id.t() | nil,
          layers: [String.t()],
          lines: [SdmapUml.Layout.Line.t()],
          separators: [non_neg_integer()],
          inner: inner() | nil,
          children: [t()],
          paths: [SdmapUml.Layout.Path.t()],
          relations: [SdmapUml.Layout.Path.t()],
          ports: [SdmapUml.Layout.Port.t()],
          state: %{y: non_neg_integer(), h: non_neg_integer()} | nil,
          behaviours: behaviours() | nil,
          frame: %{x: non_neg_integer(), w: pos_integer()} | nil,
          regions: %{left: region() | nil, right: region() | nil} | nil,
          feeds: [feed()]
        }

  @typedoc """
  A line from a port to what lies behind it, one level down: in a part,
  from an inner port to a bean that serves or needs the port's interface;
  in a bean, from its port to a contract beside it that the interface
  lists (see `t:region/0`). It names the interface (`node`) and its
  `kind`, the bean's or the contract's `element`, whether it is a response
  that goes back to the caller (`back`, see `SdmapUml.Use`; only in a
  bean), and the `points` of the line from where the port meets the
  border to the bean's border or the contract's side.

  In a part the points are in the units of its inner diagram (they start
  outside it, where they may be negative) and end where the bean's port
  meets the bean's border; `glyph` is where the line ends instead once the
  bean's port shows: at its ball or socket. The lines of one port share
  their first segments: from the border they run to a trunk of their own
  beside the inner diagram, along it, and from it to each bean, through
  the gaps between the beans where another bean lies in the way. In a bean
  the points are in the bean's units and `glyph` is nil.
  """
  @type feed :: %{
          optional(:line) => boolean(),
          node: String.t(),
          kind: SdmapUml.Node.interface_kind(),
          element: SdmapSpec.Id.t(),
          back: boolean(),
          points: [{integer(), integer()}],
          glyph: {integer(), integer()} | nil
        }

  @typedoc """
  A region beside a bean (see `regions`): its rectangle and title, and a
  slot for each contract that its behaviours use on that side, with the
  contract's structure (see `SdmapUml.Use`) and the indexes of the behaviours
  (in `behaviours.items`) that use it, as `users`. A bean with regions has
  a `frame`: the part of the box that the bean itself takes, between them.
  The right one has its contracts in frames (`groups`).
  """
  @type region :: %{
          optional(:groups) => [group()],
          x: non_neg_integer(),
          y: non_neg_integer(),
          w: pos_integer(),
          h: pos_integer(),
          title: String.t(),
          items: [map()]
        }

  @typedoc """
  A frame in the right region of a bean: its rectangle and title, the
  indexes of the behaviours that use its contracts (`users`; none if only
  code in front of the behaviours uses them), how many of the region's
  `items` it holds (they follow each other in the order of the frames) and
  the points of the `line` that leads into it, from the lane beside the
  bean where the lines of its users join. See `SdmapUml.Layout.Groups`.
  """
  @type group :: %{
          x: non_neg_integer(),
          y: non_neg_integer(),
          w: pos_integer(),
          h: pos_integer(),
          title: String.t(),
          users: [non_neg_integer()],
          items: pos_integer(),
          line: [{integer(), integer()}] | nil
        }

  @typedoc """
  The behaviours of a bean: a box for each method that offers one of its
  entries and for each of its public operations, in which viewers draw
  its flow (its sequence of calls or its activity).

  `items` are in the units of `inner`: they lie at `inner.x`, `inner.y` in
  the box, drawn `inner.scale` times smaller. They lie one below the
  other. Each has its `element`, its `kind` (`:operation`), its rectangle
  and its name: its first `line` and, for a long name, the lines it
  `continued` in, at the top of the rectangle; the flow goes below the
  name. All boxes of a bean have room for as many lines of name as the
  longest needs. Each has the contracts it `uses` (see `SdmapUml.Use`) and,
  in a bean with regions, its `ports`: where the line from each contract
  in the left region meets it, by the
  contract's `element` and `index` in its region and the `y` on the
  behaviour's side, in the units of `inner`. Few behaviours lie in the box
  and have no `frame`; more lie inside a `frame` (in the box's units) with
  a `title` line, such as "Behaviour (12)", in the frame's units.
  """
  @type behaviours :: %{
          frame:
            %{
              x: non_neg_integer(),
              y: non_neg_integer(),
              w: pos_integer(),
              h: pos_integer(),
              title: SdmapUml.Layout.Line.t()
            }
            | nil,
          inner: %{x: non_neg_integer(), y: non_neg_integer(), scale: pos_integer()},
          items: [behaviour()],
          h: pos_integer()
        }

  @type behaviour :: %{
          optional(:ports) => [behaviour_port()],
          element: SdmapSpec.Id.t(),
          kind: :operation,
          x: non_neg_integer(),
          y: non_neg_integer(),
          w: pos_integer(),
          h: pos_integer(),
          line: SdmapUml.Layout.Line.t(),
          continued: [SdmapUml.Layout.Line.t()],
          uses: [SdmapUml.Use.t()]
        }

  @typedoc """
  Where the line of a contract meets a behaviour: the contract's `element`
  and `index` in its region, the port's `y` and whether the port is the
  one that a bus of the behaviour's contracts on that side leads into
  (`bus`, shared by all of them). The lines to the right region start in
  the middle of the behaviour's right side.
  """
  @type behaviour_port :: %{
          element: SdmapSpec.Id.t(),
          index: non_neg_integer(),
          y: integer(),
          bus: boolean()
        }
end

defmodule SdmapUml.Layout.Port do
  @moduledoc """
  An interface of a «component» in UML notation, in the coordinates of the
  component's box.

  A `:provided` interface (`kind`) is a ball on the left border, a
  `:required` one a socket on the right border. `{x, y}` is where its stub
  leaves the border; the stub runs horizontally to the circle of radius
  `r` around `{cx, cy}`: a ball is the whole circle, a socket the half
  that faces the component. `label` names the interface and how much it
  holds, such as "HTTP API (17)". `node` is the id of the node inside the
  component that holds the interface's content, and `layers` its layers,
  so that a viewer hides the port with the node.

  An interface used by parts of the component in several rows has a port
  at each (see `SdmapUml.Layout`): the one of the part that uses it most is
  its main port, with a `note` such as "+2 more" under its label; the
  others are `secondary`, for viewers to show from nearer. The main port
  has the interface's box (its `card`, in the component's inner diagram)
  beside it: `card` is that box's rectangle in the component's units.

  Ports of an interface that more than one row uses carry their row's
  `share` of its entries ("15 of 23"); the main port also a `note` of how
  many more ports there are.

  A part of the component that uses an interface has a port of its own
  (`inner`) where the delegation from the component's port meets it, in
  the part's coordinates: on its left or right side the stub runs
  horizontally, on its bottom downwards. An inner port has no `label`;
  viewers show it with the delegations. A bean behind such a port has an
  inner port of its own (`bean`), on its left side for a provided
  interface and on its right side for a required one, at the height of
  the first contract it leads to; viewers show it with the bean's
  contracts.

  The ends of a line between two parts (see `SdmapUml.Layout`) are inner
  ports too, marked `line`: a socket where the line starts and a ball
  where it ends. Their delegations to the beans are for viewers to show
  only once the beans can be read.

  A port of the component grows with its parts: `scale` is the factor
  its stub, circle and the gaps between ports were multiplied by, and
  viewers draw its `label`, `note` and `share` that many times as large.
  """

  @enforce_keys [:node, :kind, :x, :y, :cx, :cy, :r, :label]
  defstruct [
    :node,
    :kind,
    :x,
    :y,
    :cx,
    :cy,
    :r,
    :label,
    scale: 1,
    layers: [],
    secondary: false,
    inner: false,
    bean: false,
    line: false,
    note: nil,
    share: nil,
    card: nil
  ]

  @type t :: %__MODULE__{
          node: String.t(),
          kind: SdmapUml.Node.interface_kind(),
          x: integer(),
          y: integer(),
          cx: integer(),
          cy: integer(),
          r: pos_integer(),
          scale: pos_integer(),
          label: SdmapUml.Layout.Line.t() | nil,
          layers: [String.t()],
          secondary: boolean(),
          inner: boolean(),
          bean: boolean(),
          line: boolean(),
          note: SdmapUml.Layout.Line.t() | nil,
          share: SdmapUml.Layout.Line.t() | nil,
          card: %{x: integer(), y: integer(), w: pos_integer(), h: pos_integer()} | nil
        }
end

defmodule SdmapUml.Layout.Line do
  @moduledoc """
  A line of text: `x` of its left end, `y` of its baseline, its `width` in
  units, the text as drawn and, if it was shortened, the `full` text.

  `style` is `:stereotype`, `:name`, `:abstract_name` (italic),
  `:member`, `:static_member` (underlined), `:label` (of an edge or a
  port), `:behaviour` (the name of a behaviour box) or
  `:behaviours` (the title of the box round many of them).
  `element` is the map element of a member line.
  """

  @enforce_keys [:x, :y, :width, :text, :style]
  defstruct [:x, :y, :width, :text, :style, full: nil, element: nil]

  @type style ::
          :stereotype
          | :name
          | :abstract_name
          | :member
          | :static_member
          | :label
          | :behaviour
          | :behaviours

  @type t :: %__MODULE__{
          x: integer(),
          y: integer(),
          width: non_neg_integer(),
          text: String.t(),
          full: String.t() | nil,
          style: style(),
          element: SdmapSpec.Id.t() | nil
        }
end

defmodule SdmapUml.Layout.Path do
  @moduledoc """
  A laid-out edge: the polyline from the border of its `from` box to the
  border of its `to` box, and its label, if any.

  In the diagram of a «component», a `:delegation` joins a port on the
  component's border to the part that realizes or uses its interface; it
  runs from the border to the part for a provided interface, from the part
  to the border for a required one, and is `secondary` if its port is
  (see `SdmapUml.Layout.Port`).

  Lines between two parts of a component show more the nearer one zooms
  in: `levels` are the first and last of the zoom levels 0 to 2 a line
  is drawn on. On level 0 all lines between two parts are one, of kind
  `:bundle`, labelled with what it stands for ("call, 2 events"); on
  level 1 there is one line per kind; on level 2 one per event, each
  `single`, which ends in a socket where the event is emitted and a ball
  where it is consumed. The lines lie side by side, and `split` is how
  far apart they lie on levels 1 and 2: viewers split them only where
  that is far enough to see. A line without `levels` is drawn on every
  level.

  A `single` line whose event the map knows the class of has that class
  (its data structure) as a `card`: its `box` lies at `{x, y}`, `w` wide
  and `h` high in the diagram's units, beside the line's longest segment,
  and is drawn `scale` times smaller than its own units, so that it reads
  once one zooms in on the line.
  """

  @enforce_keys [:from, :to, :kind, :points]
  defstruct [
    :from,
    :to,
    :kind,
    :points,
    heuristic: false,
    label: nil,
    secondary: false,
    levels: nil,
    single: false,
    split: nil,
    card: nil
  ]

  @type t :: %__MODULE__{
          from: String.t(),
          to: String.t(),
          kind: SdmapUml.Edge.kind() | :delegation | :bundle,
          heuristic: boolean(),
          secondary: boolean(),
          levels: {0..2, 0..2} | nil,
          single: boolean(),
          split: {non_neg_integer(), non_neg_integer()} | nil,
          card:
            %{
              box: SdmapUml.Layout.Box.t(),
              x: integer(),
              y: integer(),
              w: pos_integer(),
              h: pos_integer(),
              scale: pos_integer()
            }
            | nil,
          points: [{integer(), integer()}],
          label: SdmapUml.Layout.Line.t() | nil
        }
end
