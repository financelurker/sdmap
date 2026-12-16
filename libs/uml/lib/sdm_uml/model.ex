# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Node do
  @moduledoc """
  A shape in a UML diagram: a component, interface, package, class, table,
  artifact or library.

  Nodes nest: the children of a node form the diagram inside it, and
  `edges` are the relationships between those children. `element` is the
  id of the map element the node shows, or `nil` for a node that groups
  elements (such as "HTTP API" or "Database").

  `port` marks a child of a «component» that is one of the component's
  interfaces: `:provided` (such as the HTTP API, drawn as a ball on the
  component's border) or `:required` (such as the database or the
  configuration, drawn as a socket); `nil` for every other node.

  `packed: true` lays out the children as tightly as they fit, in their
  order, without routing the edges between them (viewers show the edges of
  a selected child), and without an empty compartment of operations; for
  diagrams of data types, such as gRPC messages, whose sizes vary much and
  whose edges come from generated code.

  `wide: true` lets a box whose lines are entries of a list, such as the
  configuration keys or the environment, grow wider than other boxes
  before its lines wrap.

  `contracts` are what a node offers that its code realizes, such as the
  HTTP endpoints, jobs and listened channels of a Spring bean; they are
  drawn in a compartment of their own, before the attributes.

  `behaviours` are what a node that represents code does: the methods
  that realize its contracts and its public operations, each an operation
  with the contracts it uses (`uses`, see `SdmUml.Use`), in order.

  `levels` are the lower levels of abstraction of a node that represents
  code (see the specification's "Representation and views"), most
  abstract first: each a name (such as `"java"`) and the diagram of what
  the node stands for on that level. A viewer shows the node itself by
  default and may show one of its levels in its place, in the same box.
  """

  @enforce_keys [:id, :kind, :name]
  defstruct [
    :id,
    :kind,
    :name,
    element: nil,
    stereotypes: [],
    annotations: [],
    abstract: false,
    contracts: [],
    attributes: [],
    operations: [],
    children: [],
    edges: [],
    layers: [],
    port: nil,
    levels: [],
    packed: false,
    wide: false,
    behaviours: []
  ]

  @type kind :: :component | :interface | :package | :class | :table | :artifact | :library

  @type t :: %__MODULE__{
          id: String.t(),
          kind: kind(),
          name: String.t(),
          element: SdmSpec.Id.t() | nil,
          stereotypes: [String.t()],
          annotations: [String.t()],
          abstract: boolean(),
          contracts: [SdmUml.Member.t()],
          attributes: [SdmUml.Member.t()],
          operations: [SdmUml.Member.t()],
          children: [t()],
          edges: [SdmUml.Edge.t()],
          layers: [String.t()],
          port: interface_kind() | nil,
          levels: [level()],
          packed: boolean(),
          wide: boolean(),
          behaviours: [SdmUml.Member.t()]
        }

  @typedoc "A lower level of abstraction of a node: its name and its diagram."
  @type level :: %{name: String.t(), children: [t()], edges: [SdmUml.Edge.t()]}

  @type interface_kind :: :provided | :required
end

defmodule SdmUml.Member do
  @moduledoc """
  An attribute or operation of a node: a field, method, column,
  configuration key, endpoint or job.

  `visibility` is `"+"`, `"-"`, `"#"`, `"~"` or `nil`; `type` is a simple
  type name or `nil`; `parameters` are simple type names, or `nil` for an
  attribute. `properties` are UML properties such as `"PK"` or
  `"cron = 0 0 3 * * *"`.
  """

  @enforce_keys [:name]
  defstruct [
    :name,
    element: nil,
    visibility: nil,
    type: nil,
    parameters: nil,
    static: false,
    stereotypes: [],
    annotations: [],
    properties: [],
    uses: []
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          element: SdmSpec.Id.t() | nil,
          visibility: String.t() | nil,
          type: String.t() | nil,
          parameters: [String.t()] | nil,
          static: boolean(),
          stereotypes: [String.t()],
          annotations: [String.t()],
          properties: [String.t()],
          uses: [SdmUml.Use.t()]
        }
end

defmodule SdmUml.Use do
  @moduledoc """
  A contract that a behaviour uses (see `SdmUml.Node`, `behaviours`): the
  contract element, its name and technology, the `shape` readers draw it
  as (`table`, `file`, `folder`, `records`, `call`, `channel`, `trigger`,
  `config` or `other`), its `category` (see
  `SdmSpec.Contract.category/1`), and its `side`: `:in` for what starts
  the behaviour or what it reads or requires (`exposes`, `listens`,
  `handles`, `reads`, `requires`, `provides`), `:out` for its effects
  (`requests`, `publishes`, `writes`). `start` marks what starts it;
  `deep` a contract that only a method the behaviour calls, directly or
  through others, uses.
  """

  @enforce_keys [:element, :name, :side]
  defstruct [
    :element,
    :name,
    :side,
    technology: nil,
    shape: "other",
    category: "control",
    start: false,
    deep: false
  ]

  @type t :: %__MODULE__{
          element: SdmSpec.Id.t(),
          name: String.t(),
          side: :in | :out,
          technology: String.t() | nil,
          shape: String.t(),
          category: String.t(),
          start: boolean(),
          deep: boolean()
        }
end

defmodule SdmUml.Edge do
  @moduledoc """
  A relationship between two sibling nodes.

    * `:generalization`: a class extends another
    * `:realization`: a class implements an interface, or code provides an
      interface
    * `:dependency`: anything else that the map links, with `labels` naming
      the kinds of links aggregated in it, such as `call`, `inject`, `read`
    * `:nesting`: a nested class and its outer class
  """

  @enforce_keys [:from, :to, :kind]
  defstruct [:from, :to, :kind, labels: [], heuristic: false]

  @type kind :: :generalization | :realization | :dependency | :nesting

  @type t :: %__MODULE__{
          from: String.t(),
          to: String.t(),
          kind: kind(),
          labels: [String.t()],
          heuristic: boolean()
        }
end
