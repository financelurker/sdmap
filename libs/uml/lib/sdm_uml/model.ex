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

  `row` places a child of a «component» that is not an interface in a row
  of the component's diagram (see `SdmUml.Layout`): `:entry` (where work
  starts, such as web controllers or jobs), `:core` (the logic) or `:data`
  (persistence); `nil` puts it in the support row below them.

  `packed: true` lays out the children as tightly as they fit, in their
  order, without routing the edges between them (viewers show the edges of
  a selected child), and without an empty compartment of operations; for
  diagrams of data types, such as gRPC messages, whose sizes vary much and
  whose edges come from generated code.

  `wide: true` lets a box whose lines are entries of a list, such as the
  configuration keys or the environment, grow wider than other boxes
  before its lines wrap.

  `sections` are named compartments of an interface (UML), in order, each
  a title and its members, such as the channels of the Emitted events
  that the artifact publishes to and those it uses neither way; a member can be in
  more than one. A node with sections shows them in place of its
  attributes and operations.

  `owns` are further elements that a node stands for without a line of
  their own, such as the same topic on a second broker: edges to them end
  at the node.

  `contracts` are what a node offers that its code realizes, such as the
  HTTP endpoints, jobs and listened channels of a Spring bean; they are
  drawn in a compartment of their own, before the attributes.

  `behaviours` are what a node that represents code does: the methods
  that realize its contracts and its public operations, each an operation
  with the contracts it uses (`uses`, see `SdmUml.Use`), in order.

  `users` are, for an interface of a component, the elements that use
  each of its entries (see `entry_elements/1`): the methods that serve,
  read or write it, the classes that read a value, and the components
  that represent those classes; entries nobody uses are left out.

  `levels` are the lower levels of abstraction of a node that represents
  code (see the specification's "Representation and views"), most
  abstract first: each a name (such as `"java"`) and the diagram of what
  the node stands for on that level. A viewer shows the node itself by
  default and may show one of its levels in its place, in the same box.
  Outputs may add levels of their own to a node, such as other views of a
  data structure. `level` names the node's own level among them; without
  it, the first of its layers (or `"abstraction"`).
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
    row: nil,
    levels: [],
    level: nil,
    packed: false,
    wide: false,
    sections: [],
    owns: [],
    behaviours: [],
    users: %{}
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
          row: row() | nil,
          levels: [level()],
          level: String.t() | nil,
          packed: boolean(),
          wide: boolean(),
          sections: [section()],
          owns: [SdmSpec.Id.t()],
          behaviours: [SdmUml.Member.t()],
          users: %{SdmSpec.Id.t() => [SdmSpec.Id.t()]}
        }

  @typedoc "A named compartment: its title and its members."
  @type section :: {String.t(), [SdmUml.Member.t()]}

  @typedoc "A lower level of abstraction of a node: its name and its diagram."
  @type level :: %{name: String.t(), children: [t()], edges: [SdmUml.Edge.t()]}

  @type interface_kind :: :provided | :required

  @type row :: :entry | :core | :data

  @doc """
  The members of a node's sections, each once, in order of first
  appearance.
  """
  @spec section_members(t()) :: [SdmUml.Member.t()]
  def section_members(%__MODULE__{sections: sections}) do
    sections |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq_by(& &1.element)
  end

  @doc """
  The entries an interface lists, as element ids, each once: its members
  (sections, contracts, attributes, operations) and the nodes below it
  (such as the tables of the Database), in that order.
  """
  @spec entry_elements(t()) :: [SdmSpec.Id.t()]
  def entry_elements(%__MODULE__{} = node) do
    members = section_members(node) ++ node.contracts ++ node.attributes ++ node.operations
    nodes = Enum.flat_map(node.children, &nodes_below/1)

    (Enum.map(members, & &1.element) ++ Enum.map(nodes, & &1.element))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp nodes_below(node), do: [node | Enum.flat_map(node.children, &nodes_below/1)]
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
  `config`, `message` or `other`), its `category` (see
  `SdmSpec.Contract.category/1`), and its `side`: `:in` for what starts
  the behaviour (`exposes`, `listens`, `handles`), `:out` for everything
  else it uses or brings about (`requests`, `publishes`, `writes`,
  `reads`, `requires`, `provides`). `start` marks what starts it; `deep` a
  contract that only a method of another class uses, which the behaviour
  calls directly or through others (what a method of the same class uses,
  such as a private helper, is the behaviour's own).

  An operation that a behaviour serves (such as a gRPC method) is shown
  by the messages it carries, if the map knows them: its request, which
  starts the behaviour, and its response, which goes back to the caller
  the same way (`back`). Both are on the `:in` side, the response right below its
  request; `operation` is the operation they belong to and `fields` the
  message's fields as `name: type`.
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
    deep: false,
    back: false,
    operation: nil,
    fields: []
  ]

  @type t :: %__MODULE__{
          element: SdmSpec.Id.t(),
          name: String.t(),
          side: :in | :out,
          technology: String.t() | nil,
          shape: String.t(),
          category: String.t(),
          start: boolean(),
          deep: boolean(),
          back: boolean(),
          operation: SdmSpec.Id.t() | nil,
          fields: [String.t()]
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
    * `:event`: code publishes an event that other code listens on, inside
      the same artifact, with `labels` naming the events; `types` holds
      the class of each event the map knows, by its name: its data
      structure
  """

  @enforce_keys [:from, :to, :kind]
  defstruct [:from, :to, :kind, labels: [], heuristic: false, types: %{}]

  @type kind :: :generalization | :realization | :dependency | :nesting | :event

  @type t :: %__MODULE__{
          from: String.t(),
          to: String.t(),
          kind: kind(),
          labels: [String.t()],
          heuristic: boolean(),
          types: %{String.t() => SdmUml.Node.t()}
        }
end
