# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Structure do
  @moduledoc """
  The data structure that a method takes and gives, or that a type
  holds, as one flat class diagram: every class of the map it reaches,
  once, with its fields, and an association for each field that refers to
  another one.

  **Root.** For a method, a box with the stereotype `parameters` that
  lists its parameters (`name : Type`) and its result (`→ result : Type`;
  none for `void` and constructors), each with an association to the class
  it refers to (role: the parameter's name, else `arg0`, `arg1`, …; or
  `result`). A method whose parameters and result refer to no class of the
  map has no structure (`nil`). For a class or a data type, the root is
  its own box.

  **Boxes.** A Java class shows its fields that are neither static nor
  synthetic, with visibility and type (with type arguments where the class
  file records them); an enum its constants. A class that a `data_type`
  represents is that data type. A `data_type` shows the fields or values
  of the attribute named like its layer (such as `grpc` or
  `json_schema`). Stereotypes: `record`, `enumeration`, `interface`,
  `entity` and `embeddable` (a class whose attribute `stored_as` is
  `entity` or `embedded`), and a data type's `kind`, such as `message` or
  `object`; none for a plain class.

  **Associations.** A field's type is unwrapped to the class it refers
  to, with a multiplicity. What a generic type holds is in the attribute
  `containers` of the artifacts and libraries of the map: `many`, as a
  list, gives `0..*`, `optional` `0..1`, and `one`, as a wrapper, its
  argument as it is. An array gives `0..*`, anything else `1`.
  A field of a data type refers to the data type its `ref` names, with
  `0..*` if `repeated` or a `map`, `1` if `required` or `always_set` and
  `0..1` otherwise.
  Only types of the map become boxes: library and JDK types and type
  variables stay the types of fields. A class whose super class is in the
  map gets a generalization to it.

  **Order and size.** Boxes come in the order they are reached, breadth
  first from the root, fields in their order in the class; so the result
  is a pure function of the elements. At most #{400} boxes; `omitted`
  counts the classes that these refer to but that are left out, which may
  lead to more. Type texts are parsed with
  limits on length and depth, since they come from analyzed code.
  """

  alias SdmapSdk.{ClassName, Element}
  alias SdmapUml.{Build, Signature}

  @max_nodes 400
  @max_type_length 4_000
  @max_type_depth 32

  defmodule Node do
    @moduledoc "A box of a structure: a class, a data type, or the parameters of a method."
    @enforce_keys [:id, :name]
    defstruct [:id, :name, :element, whole: nil, stereotype: nil, members: []]

    @typedoc """
    `members` are `%{name, type, visibility, result}`: `type` and
    `visibility` (`"+"`, `"-"`, `"#"`, `"~"`) may be `nil`; `result` marks
    the result of a method. `whole` is the name of a class or data type with
    its package, for a diagram with two of the same `name`.
    """
    @type t :: %__MODULE__{
            id: String.t(),
            name: String.t(),
            whole: String.t() | nil,
            element: String.t() | nil,
            stereotype: String.t() | nil,
            members: [
              %{
                name: String.t(),
                type: String.t() | nil,
                visibility: String.t() | nil,
                result: boolean()
              }
            ]
          }
  end

  @enforce_keys [:root, :nodes, :edges]
  defstruct [:root, :nodes, :edges, omitted: 0, chains: [], sides: nil, maps: []]

  @typedoc """
  An edge is an association (`kind: :association`, from the box with the
  field to the box it refers to, with `role` and `multiplicity`) or a
  generalization (`kind: :generalization`, from a class to its super
  class). In a data model, `reverse` says that an edge points from `to` to
  `from`.
  """
  @type edge :: %{
          optional(:reverse) => boolean(),
          required(:from) => String.t(),
          required(:to) => String.t(),
          required(:kind) => :association | :generalization,
          required(:member) => non_neg_integer() | nil,
          required(:role) => String.t() | nil,
          required(:multiplicity) => String.t() | nil
        }

  @typedoc """
  `chains` are the members that stand for the same data, each a list of
  `{node id, member index}`, `sides` how many of the nodes are tables or
  kinds of graph data, before the classes, and `maps` the pairs of a class
  and its table (see `SdmapUml.DataModel`); none elsewhere.
  """
  @type t :: %__MODULE__{
          root: String.t(),
          nodes: [Node.t()],
          edges: [edge()],
          omitted: non_neg_integer(),
          chains: [[{String.t(), non_neg_integer()}]],
          sides: {pos_integer(), :tables | :graph} | nil,
          maps: [{String.t(), String.t()}]
        }

  @typedoc """
  The box of a class or data type, and each element it refers to with the
  edge to it, still without its start.
  """
  @type part :: {Node.t(), [{Element.t(), map()}]}

  @typedoc """
  How a structure reads the map: `{:key, key}` gives the element with that
  key (a Java class by its binary name, a `data_type` by its technology
  and the `ref` of a field, such as `grpc <full name>` or
  `json_schema <$id>#/$defs/line`), `{:represented, id}` the `data_type`
  or bean that represents the class with that id, `{:represents, id}` the classes
  that a bean represents, by key, `{:container, name}` what the generic
  type `name` holds, an entry of an attribute `containers`; `nil` where
  there is none. `{:part, id}` gives what the class or data type with that
  id adds to a structure, if the resolver knows it (see `with_parts/2`).
  """
  @type resolver ::
          ({:key, String.t()}
           | {:represented, String.t()}
           | {:represents, String.t()}
           | {:container, String.t()}
           | {:part, String.t()} ->
             Element.t() | [Element.t()] | map() | part() | nil)

  @doc """
  The text of a member line, as the boxes show it: `name: Type`, an enum
  constant alone, the result of a method as `→ result: Type`, with its
  visibility before it.
  """
  @spec member_text(map()) :: String.t()
  def member_text(%{result: true, type: type}), do: "→ result: " <> (type || "?")
  def member_text(%{name: name, type: nil} = m), do: (m.visibility || "") <> name
  def member_text(%{name: name, type: t} = m), do: (m.visibility || "") <> name <> ": " <> t

  @doc "The most boxes of a structure."
  @spec max_nodes() :: pos_integer()
  def max_nodes, do: @max_nodes

  @doc """
  A resolver over all elements and links of a map: for a key, the element
  of type `class` or `data_type` with that key and the smallest id; for a
  generic type, what the element with the smallest id says it holds.
  """
  @spec resolver([Element.t()], [SdmapSdk.Link.t()]) :: resolver()
  def resolver(elements, links) do
    by_key =
      elements
      |> Enum.filter(&(&1.type in ["unit", "data_type"]))
      |> Enum.sort_by(& &1.id)
      |> Enum.reduce(%{}, fn e, acc -> Map.put_new(acc, e.key, e) end)

    by_id = Map.new(elements, &{&1.id, &1})

    represents = Enum.filter(links, &(&1.type == "represents" and by_id[&1.from] != nil))
    classes = for l <- represents, %{type: "unit"} = c <- [by_id[l.to]], do: {l.from, c}

    classes =
      classes
      |> Enum.sort_by(fn {_, c} -> {c.key, c.id} end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    represented =
      represents
      |> Enum.sort_by(&{&1.to, &1.from})
      |> Enum.reduce(%{}, fn l, acc -> Map.put_new(acc, l.to, by_id[l.from]) end)

    containers = SdmapSdk.Containers.all(elements)

    fn
      {:key, key} -> by_key[key]
      {:container, name} -> containers[name]
      {:represented, id} -> represented[id]
      {:represents, id} -> Map.get(classes, id, [])
      {:part, _id} -> nil
    end
  end

  @doc """
  What a class, data type or bean adds to every structure it is in: its box and
  what it refers to. A bean's box has the fields of the classes it represents. See `with_parts/2`.
  """
  @spec part(Element.t(), resolver()) :: part()
  def part(element, resolve) do
    described = describing(element, resolve)
    box = box(element, described)
    {box, described |> Enum.flat_map(&refs/1) |> targets(resolve) |> from_members(box)}
  end

  # The elements with the fields of a box: a bean's are those of its classes.
  defp describing(%Element{type: type} = element, _resolve) when type in ["unit", "data_type"],
    do: [element]

  defp describing(element, resolve), do: resolve.({:represents, element.id})

  @doc """
  The resolver that also knows parts, by the id of their element, so that
  many structures share them: `of/2` makes those it does not know anew for
  each structure.
  """
  @spec with_parts(resolver(), %{String.t() => part()}) :: resolver()
  def with_parts(resolve, parts) do
    fn
      {:part, id} -> parts[id]
      query -> resolve.(query)
    end
  end

  @doc """
  The structure of a method, class, data type or bean; `nil` for a method whose
  parameters and result refer to no class of the map, and for any other
  element.
  """
  @spec of(Element.t(), resolver()) :: t() | nil
  def of(element, resolve) do
    case root(element, resolve) do
      nil -> nil
      root -> expand(root, resolve)
    end
  end

  @doc """
  The first box of the structure of an element with what it refers to, from
  which `of/2` goes on; `nil` where that is.
  """
  @spec root(Element.t(), resolver()) :: part() | nil
  def root(%Element{type: "function"} = method, resolve) do
    case method |> method_refs() |> targets(resolve) do
      [] ->
        nil

      targets ->
        node = method_node(method)
        {node, from_members(targets, node)}
    end
  end

  def root(%Element{type: type} = element, resolve) when type in ["unit", "data_type"],
    do: element |> shown(resolve) |> known_part(resolve)

  def root(element, resolve) do
    if describing(element, resolve) != [], do: known_part(element, resolve)
  end

  defp known_part(element, resolve),
    do: resolve.({:part, element.id}) || part(element, resolve)

  ## Traversal

  # The targets, each with the member of the box that refers to it.
  defp from_members([], _box), do: []

  defp from_members(targets, box) do
    places = member_places(box)
    for {element, edge} <- targets, do: {element, Map.put(edge, :member, places[edge.role])}
  end

  @doc "The place of each member of a box by its name, the first of several."
  @spec member_places(Node.t()) :: %{String.t() => non_neg_integer()}
  def member_places(box) do
    for {m, i} <- Enum.with_index(box.members), reduce: %{} do
      places -> Map.put_new(places, m.name, i)
    end
  end

  # Breadth first from the root: each box once, in the order reached.
  defp expand({root, _targets} = part, resolve) do
    state = %{
      nodes: [root],
      seen: MapSet.new([root.id]),
      edges: [],
      omitted: MapSet.new(),
      queue: :queue.from_list([part])
    }

    state = drain(state, resolve)

    %__MODULE__{
      root: root.id,
      nodes: Enum.reverse(state.nodes),
      edges: Enum.reverse(state.edges),
      omitted: MapSet.size(state.omitted)
    }
  end

  defp drain(state, resolve) do
    case :queue.out(state.queue) do
      {:empty, _} ->
        state

      {{:value, {box, targets}}, queue} ->
        targets
        |> Enum.reduce(%{state | queue: queue}, &follow(&1, box.id, &2, resolve))
        |> drain(resolve)
    end
  end

  defp follow({element, edge}, from, state, resolve) do
    case visit(state, element, resolve) do
      {state, true} -> %{state | edges: [Map.put(edge, :from, from) | state.edges]}
      {state, false} -> state
    end
  end

  defp targets(refs, resolve) do
    for ref <- refs, {element, multiplicity} <- [target(ref.type, resolve)] do
      multiplicity =
        if ref.kind == :association, do: combine(ref.multiplicity, multiplicity)

      {element, %{to: element.id, kind: ref.kind, role: ref.role, multiplicity: multiplicity}}
    end
  end

  # Adds the element's box if there is room; whether it is (now) a box.
  defp visit(state, element, resolve) do
    cond do
      MapSet.member?(state.seen, element.id) ->
        {state, true}

      MapSet.size(state.seen) >= @max_nodes ->
        {%{state | omitted: MapSet.put(state.omitted, element.id)}, false}

      true ->
        {box, _targets} = part = known_part(element, resolve)

        {%{
           state
           | nodes: [box | state.nodes],
             seen: MapSet.put(state.seen, element.id),
             queue: :queue.in(part, state.queue)
         }, true}
    end
  end

  # The element a type refers to, shown as the data type that represents
  # it, with the multiplicity of the containers around it.
  defp target({:data_type, technology, ref}, resolve) do
    case resolve.({:key, technology <> " " <> ref}) do
      %Element{type: "data_type"} = element -> {element, nil}
      _ -> nil
    end
  end

  defp target({:text, text}, resolve) do
    with {:ok, type} <- parse(text),
         {name, multiplicity} <- unwrap(type, nil, resolve),
         %Element{type: "unit"} = class <- resolve.({:key, name}) do
      {shown(class, resolve), multiplicity}
    else
      _ -> nil
    end
  end

  defp target({:key, key}, resolve) do
    case resolve.({:key, key}) do
      %Element{type: "unit"} = class -> {shown(class, resolve), nil}
      _ -> nil
    end
  end

  defp shown(%Element{type: "unit"} = class, resolve),
    do: resolve.({:represented, class.id}) || class

  defp shown(element, _resolve), do: element

  ## Boxes

  defp method_node(method) do
    members =
      method
      |> parameters()
      |> Enum.map(fn {name, type} ->
        %{name: name, type: Build.simple_type(type), visibility: nil, result: false}
      end)

    members =
      case result(method) do
        nil -> members
        type -> members ++ [result_member(type)]
      end

    name = method.name |> String.split("(", parts: 2) |> hd()

    %Node{
      id: "parameters " <> method.id,
      name: name,
      element: method.id,
      stereotype: "parameters",
      members: members
    }
  end

  defp result_member(type),
    do: %{name: "result", type: Build.simple_type(type), visibility: nil, result: true}

  defp method_refs(method) do
    params =
      for {name, type} <- parameters(method),
          do: association(name, {:text, type}, nil)

    case result(method) do
      nil -> params
      type -> params ++ [association("result", {:text, type}, nil)]
    end
  end

  # The parameters of a method: names (else `argN`) and types, with type
  # arguments where known.
  defp parameters(method) do
    a = method.attributes
    erased = strings(a["parameters"])
    generic = strings(a["generic_parameters"])
    names = strings(a["parameter_names"])
    types = if length(generic) == length(erased), do: generic, else: erased
    names = if length(names) == length(erased), do: names, else: []

    types
    |> Enum.with_index()
    |> Enum.map(fn {type, i} -> {Enum.at(names, i) || "arg#{i}", type} end)
  end

  defp result(method) do
    a = method.attributes
    returns = a["returns"]

    cond do
      a["kind"] == "constructor" -> nil
      not is_binary(returns) or returns in ["void", "?"] -> nil
      is_binary(a["generic_returns"]) -> a["generic_returns"]
      true -> returns
    end
  end

  defp box(%Element{type: "data_type"} = e, _described) do
    {_technology, described} = described(e)

    %Node{
      id: e.id,
      name: e.name,
      whole: ClassName.dotted(e.key),
      element: e.id,
      stereotype: data_type_stereotype(described["kind"]),
      members: data_type_members(described)
    }
  end

  defp box(%Element{attributes: a} = e, described) do
    %Node{
      id: e.id,
      name: Build.simple_type(e.key),
      whole: ClassName.dotted(e.key),
      element: e.id,
      stereotype: stereotype(a["kind"], a),
      members: Enum.flat_map(described, &members/1)
    }
  end

  defp members(%Element{attributes: %{"kind" => "enum"}} = class) do
    for f <- fields(class),
        "enum" in access(f),
        do: %{name: f["name"], type: nil, visibility: nil, result: false}
  end

  defp members(class) do
    for f <- fields(class),
        access = access(f),
        "static" not in access and "synthetic" not in access,
        do: %{
          name: f["name"],
          type: Build.simple_type(string(f["generic_type"]) || string(f["type"])),
          visibility: visibility(access),
          result: false
        }
  end

  defp stereotype("record", _a), do: "record"
  defp stereotype("enum", _a), do: "enumeration"
  defp stereotype("interface", _a), do: "interface"

  defp stereotype(_kind, %{"stored_as" => "entity"}), do: "entity"
  defp stereotype(_kind, %{"stored_as" => "embedded"}), do: "embeddable"
  defp stereotype(_kind, _a), do: nil

  defp visibility(access) do
    cond do
      "public" in access -> "+"
      "private" in access -> "-"
      "protected" in access -> "#"
      true -> "~"
    end
  end

  # The references of a box: its fields, then its super class.
  defp refs(%Element{type: "data_type"} = e) do
    {technology, described} = described(e)
    if described["kind"] == "enum", do: [], else: data_type_refs(technology, described["fields"])
  end

  defp refs(%Element{} = class) do
    fields =
      if class.attributes["kind"] == "enum" do
        []
      else
        for f <- fields(class),
            access = access(f),
            "static" not in access and "synthetic" not in access,
            type = string(f["generic_type"]) || string(f["type"]),
            type != nil,
            do: association(f["name"], {:text, type}, nil)
      end

    super =
      case string(class.attributes["super"]) do
        nil -> []
        super -> [%{kind: :generalization, role: nil, type: {:key, super}, multiplicity: nil}]
      end

    fields ++ super
  end

  defp association(role, type, multiplicity),
    do: %{kind: :association, role: role, type: type, multiplicity: multiplicity}

  defp fields(class),
    do: for(%{"name" => n} = f <- list(class.attributes["fields"]), is_binary(n), do: f)

  defp access(field), do: strings(field["access"])

  # The attribute that describes a data type, named like its layer (such
  # as `grpc` or `json_schema`), with that name.
  defp described(e) do
    case Enum.find(List.wrap(e.layers), &is_map(e.attributes[&1])) do
      nil -> {nil, %{}}
      technology -> {technology, e.attributes[technology]}
    end
  end

  defp data_type_members(%{"kind" => "enum", "values" => values}) do
    for %{"name" => n} <- list(values),
        is_binary(n),
        do: %{name: n, type: nil, visibility: nil, result: false}
  end

  defp data_type_members(described) do
    for %{"name" => n} = f <- list(described["fields"]),
        is_binary(n),
        do: %{name: n, type: field_type(f), visibility: nil, result: false}
  end

  defp data_type_stereotype("enum"), do: "enumeration"
  defp data_type_stereotype(kind), do: string(kind)

  # The fields of a data type that refer to another one, by their `ref`.
  defp data_type_refs(technology, fields) do
    for %{"name" => n, "ref" => ref} = f <- list(fields),
        is_binary(n) and is_binary(ref) and ref != "",
        do: association(n, {:data_type, technology, ref}, multiplicity(f))
  end

  defp field_type(f) do
    case {single_type(f), f} do
      {nil, _} -> nil
      {type, %{"label" => "map", "key_type" => k}} when is_binary(k) -> "map<#{k}, #{type}>"
      {type, %{"label" => "repeated"}} -> "repeated " <> type
      {type, _} -> type
    end
  end

  # A type that is the full name of a data type, by its last part.
  defp single_type(%{"type" => t, "ref" => t}) when is_binary(t),
    do: t |> String.split(".") |> List.last()

  defp single_type(%{"type" => t}) when is_binary(t), do: t
  defp single_type(_field), do: nil

  defp multiplicity(%{"label" => label}) when label in ["repeated", "map"], do: "0..*"
  defp multiplicity(%{"label" => "required"}), do: "1"
  defp multiplicity(%{"always_set" => true}), do: "1"
  defp multiplicity(_field), do: "0..1"

  ## Types

  # The class a type refers to, with the multiplicity of the containers
  # around it.
  defp unwrap({:type, name, args, dims}, mult, resolve) when dims > 0,
    do: unwrap({:type, name, args, 0}, combine(mult, "0..*"), resolve)

  defp unwrap({:type, name, args, 0}, mult, resolve) do
    with [_ | _] <- args,
         %{"holds" => holds} = container <- resolve.({:container, name}),
         arg when arg != nil <- Enum.at(args, container["argument"] || 0) do
      unwrap(arg, held(holds, mult), resolve)
    else
      _ -> {name, mult}
    end
  end

  defp unwrap({:wildcard, :extends, type}, mult, resolve), do: unwrap(type, mult, resolve)
  defp unwrap(_type, _mult, _resolve), do: nil

  defp held("many", mult), do: combine(mult, "0..*")
  defp held("optional", mult), do: combine(mult, "0..1")
  defp held(_one, mult), do: mult

  # Multiplicities of containers inside each other: many wins, then
  # optional; none is exactly one.
  defp combine(a, b) do
    cond do
      "0..*" in [a, b] -> "0..*"
      "0..1" in [a, b] -> "0..1"
      true -> "1"
    end
  end

  @doc """
  Parses a Java type as the analyzers write it (binary names, type
  arguments, wildcards, array brackets; an inner class of a generic class
  as `Outer<T>$Inner<U>`) into `{:type, name, arguments, dimensions}` or
  `{:wildcard, :extends | :super | nil, type}`. `:error` for anything
  else, and for texts longer than #{4_000} characters or nested deeper
  than #{32} levels.

      iex> SdmapUml.Structure.parse("java.util.Map<java.lang.String, ? extends a.Pet[]>")
      {:ok, {:type, "java.util.Map", [{:type, "java.lang.String", [], 0},
        {:wildcard, :extends, {:type, "a.Pet", [], 1}}], 0}}

      iex> SdmapUml.Structure.parse("a.Outer<T>$Inner<a.B>")
      {:ok, {:type, "a.Outer$Inner", [{:type, "a.B", [], 0}], 0}}
  """
  @spec parse(String.t()) :: {:ok, term()} | :error
  def parse(text) when is_binary(text) and byte_size(text) <= @max_type_length do
    case type(String.trim(text), 0) do
      {:ok, type, ""} -> {:ok, type}
      _ -> :error
    end
  end

  def parse(_text), do: :error

  defp type(_rest, depth) when depth > @max_type_depth, do: :error

  defp type("?" <> rest, depth) do
    rest = String.trim_leading(rest)

    cond do
      String.starts_with?(rest, "extends ") ->
        bounded(:extends, String.replace_prefix(rest, "extends ", ""), depth)

      String.starts_with?(rest, "super ") ->
        bounded(:super, String.replace_prefix(rest, "super ", ""), depth)

      true ->
        {:ok, {:wildcard, nil, nil}, rest}
    end
  end

  defp type(text, depth) do
    with {:ok, name, args, rest} <- named(text, depth, "") do
      {dims, rest} = dimensions(rest, 0)
      {:ok, {:type, name, args, dims}, rest}
    end
  end

  defp bounded(kind, text, depth) do
    with {:ok, bound, rest} <- type(String.trim_leading(text), depth + 1),
         do: {:ok, {:wildcard, kind, bound}, rest}
  end

  # A name with its type arguments; after `>`, `$Inner` continues it.
  defp named(text, depth, prefix) do
    case Regex.run(~r/\A[\p{L}\p{N}_$.]+/u, text) do
      [name] ->
        rest = binary_part(text, byte_size(name), byte_size(text) - byte_size(name))
        arguments_of(prefix <> name, rest, depth)

      nil ->
        :error
    end
  end

  defp arguments_of(name, "<" <> rest, depth) do
    case arguments(rest, depth + 1, []) do
      {:ok, _args, "$" <> inner} -> named(inner, depth, name <> "$")
      {:ok, args, rest} -> {:ok, name, args, rest}
      :error -> :error
    end
  end

  defp arguments_of(name, rest, _depth), do: {:ok, name, [], rest}

  defp arguments(text, depth, acc) do
    with {:ok, arg, rest} <- type(String.trim_leading(text), depth) do
      case String.trim_leading(rest) do
        "," <> rest -> arguments(rest, depth, [arg | acc])
        ">" <> rest -> {:ok, Enum.reverse([arg | acc]), rest}
        _ -> :error
      end
    end
  end

  defp dimensions("[]" <> rest, n), do: dimensions(rest, n + 1)
  defp dimensions(rest, n), do: {n, rest}

  ## Values from analyzed attributes

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp strings(value), do: for(v <- list(value), is_binary(v), do: v)

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil

  @doc """
  The title of a structure's root: for a method its class and signature,
  such as `OwnerRepository.findById(id: long): Optional<Owner>`, else the
  name of the box.
  """
  @spec title(Element.t(), Element.t() | nil) :: String.t()
  def title(%Element{type: "function"} = method, %Element{} = class),
    do: Build.simple_type(class.key) <> "." <> Signature.label(method)

  def title(%Element{type: "function"} = method, nil), do: Signature.label(method)
  def title(%Element{type: "unit"} = class, _parent), do: Build.simple_type(class.key)
  def title(element, _parent), do: element.name
end
