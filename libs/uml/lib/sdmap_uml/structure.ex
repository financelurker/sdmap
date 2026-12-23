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
  file records them); an enum its constants. A class that a gRPC
  `data_type` represents is that data type, with the fields of its message
  or the values of its enum. Another `data_type`, such as one of a JSON
  schema, shows the fields or values of the attribute named like its
  layer (`json_schema`). Stereotypes: `record`, `enumeration`,
  `interface`, `entity` (a JPA `@Entity`, or a class whose objects Spring
  Data Neo4j or Neo4j-OGM stores as nodes), `embeddable` (a JPA
  `@Embeddable`), `message`, and a data type's `kind`, such as `object`;
  none for a plain class.

  **Associations.** A field's type is unwrapped to the class it refers
  to, with a multiplicity: `List`, `Set`, `Collection`, `Iterable`,
  `Stream`, `Flux`, arrays and `repeated` give `0..*`; a `Map` gives its
  value type, `0..*`; `Optional` and a message field of a message give
  `0..1`; `ResponseEntity`, `HttpEntity`, `Mono`, `CompletableFuture`,
  `CompletionStage` and `Future` give their argument; anything else `1`.
  A field of another data type refers to the data type its `ref` names,
  with `0..*` if `repeated`, `1` if `required` and `0..1` otherwise.
  Only types of the map become boxes: library and JDK types and type
  variables stay the types of fields. A class whose super class is in the
  map gets a generalization to it.

  **Order and size.** Boxes come in the order they are reached, breadth
  first from the root, fields in their order in the class; so the result
  is a pure function of the elements. At most #{60} boxes; `omitted`
  counts the classes reached but left out. Type texts are parsed with
  limits on length and depth, since they come from analyzed code.
  """

  alias SdmapSdk.Element
  alias SdmapUml.{Build, Signature}

  @entities ~w(jakarta.persistence.Entity javax.persistence.Entity
               org.springframework.data.neo4j.core.schema.Node
               org.neo4j.ogm.annotation.NodeEntity)
  @max_nodes 60
  @max_type_length 4_000
  @max_type_depth 32

  defmodule Node do
    @moduledoc "A box of a structure: a class, a data type, or the parameters of a method."
    @enforce_keys [:id, :name]
    defstruct [:id, :name, :element, stereotype: nil, members: []]

    @typedoc """
    `members` are `%{name, type, visibility, result}`: `type` and
    `visibility` (`"+"`, `"-"`, `"#"`, `"~"`) may be `nil`; `result` marks
    the result of a method.
    """
    @type t :: %__MODULE__{
            id: String.t(),
            name: String.t(),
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
  defstruct [:root, :nodes, :edges, omitted: 0, chains: []]

  @typedoc """
  An edge is an association (`kind: :association`, from the box with the
  field to the box it refers to, with `role` and `multiplicity`) or a
  generalization (`kind: :generalization`, from a class to its super
  class).
  """
  @type edge :: %{
          from: String.t(),
          to: String.t(),
          kind: :association | :generalization,
          role: String.t() | nil,
          multiplicity: String.t() | nil
        }

  @typedoc """
  `chains` are the members that stand for the same data, each a list of
  `{node id, member index}` (see `SdmapUml.DataModel`); none elsewhere.
  """
  @type t :: %__MODULE__{
          root: String.t(),
          nodes: [Node.t()],
          edges: [edge()],
          omitted: non_neg_integer(),
          chains: [[{String.t(), non_neg_integer()}]]
        }

  @typedoc """
  How a structure reads the map: `{:key, key}` gives the element with that
  key (a Java class by its binary name, a gRPC `data_type` by
  `grpc <full name>`, another one by its technology and the `ref` of a
  field, such as `json_schema <$id>#/$defs/line`), `{:represented, id}`
  the `data_type` that
  represents the class with that id; `nil` where there is none.
  """
  @type resolver :: ({:key, String.t()} | {:represented, String.t()} -> Element.t() | nil)

  @doc "The most boxes of a structure."
  @spec max_nodes() :: pos_integer()
  def max_nodes, do: @max_nodes

  @doc """
  A resolver over all elements and links of a map: for a key, the element
  of type `class` or `data_type` with that key and the smallest id.
  """
  @spec resolver([Element.t()], [SdmapSdk.Link.t()]) :: resolver()
  def resolver(elements, links) do
    by_key =
      elements
      |> Enum.filter(&(&1.type in ["unit", "data_type"]))
      |> Enum.sort_by(& &1.id)
      |> Enum.reduce(%{}, fn e, acc -> Map.put_new(acc, e.key, e) end)

    by_id = Map.new(elements, &{&1.id, &1})

    represented =
      links
      |> Enum.filter(&(&1.type == "represents" and by_id[&1.from] != nil))
      |> Enum.sort_by(&{&1.to, &1.from})
      |> Enum.reduce(%{}, fn l, acc -> Map.put_new(acc, l.to, by_id[l.from]) end)

    fn
      {:key, key} -> by_key[key]
      {:represented, id} -> represented[id]
    end
  end

  @doc """
  The structure of a method, class or data type; `nil` for a method whose
  parameters and result refer to no class of the map, and for any other
  element.
  """
  @spec of(Element.t(), resolver()) :: t() | nil
  def of(%Element{type: "function"} = method, resolve) do
    root = method_node(method)
    refs = method_refs(method)

    if Enum.any?(refs, &(target(&1.type, resolve) != nil)),
      do: expand(root, refs, resolve),
      else: nil
  end

  def of(%Element{type: type} = element, resolve) when type in ["unit", "data_type"] do
    element = shown(element, resolve)
    expand(box(element), refs(element), resolve)
  end

  def of(_element, _resolve), do: nil

  ## Traversal

  # Breadth first from the root: each box once, in the order reached.
  defp expand(root, refs, resolve) do
    state = %{
      nodes: [root],
      seen: MapSet.new([root.id]),
      edges: [],
      omitted: MapSet.new(),
      queue: :queue.new()
    }

    state = follow(refs, root.id, state, resolve)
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

      {{:value, element}, queue} ->
        state = follow(refs(element), element.id, %{state | queue: queue}, resolve)
        drain(state, resolve)
    end
  end

  defp follow(refs, from, state, resolve) do
    Enum.reduce(refs, state, fn ref, state ->
      case target(ref.type, resolve) do
        nil -> state
        {element, multiplicity} -> edge(state, from, element, scalar(ref, element), multiplicity)
      end
    end)
  end

  defp edge(state, from, element, ref, multiplicity) do
    {state, added?} = visit(state, element)

    if added? do
      edge =
        case ref.kind do
          :generalization ->
            %{from: from, to: element.id, kind: :generalization, role: nil, multiplicity: nil}

          :association ->
            %{
              from: from,
              to: element.id,
              kind: :association,
              role: ref.role,
              multiplicity: combine(ref.multiplicity, multiplicity)
            }
        end

      %{state | edges: [edge | state.edges]}
    else
      state
    end
  end

  # A single enum field of a message always has a value.
  defp scalar(%{type: {:grpc, _}, multiplicity: "0..1"} = ref, element) do
    if grpc(element)["kind"] == "enum", do: %{ref | multiplicity: "1"}, else: ref
  end

  defp scalar(ref, _element), do: ref

  # Adds the element's box if there is room; whether it is (now) a box.
  defp visit(state, element) do
    cond do
      MapSet.member?(state.seen, element.id) ->
        {state, true}

      length(state.nodes) >= @max_nodes ->
        {%{state | omitted: MapSet.put(state.omitted, element.id)}, false}

      true ->
        {%{
           state
           | nodes: [box(element) | state.nodes],
             seen: MapSet.put(state.seen, element.id),
             queue: :queue.in(element, state.queue)
         }, true}
    end
  end

  # The element a type refers to, shown as the data type that represents
  # it, with the multiplicity of the containers around it.
  defp target({:grpc, name}, resolve) do
    case resolve.({:key, SdmapSdk.Grpc.data_type_key(name)}) do
      nil -> nil
      element -> {element, nil}
    end
  end

  defp target({:data_type, technology, ref}, resolve) do
    case resolve.({:key, technology <> " " <> ref}) do
      %Element{type: "data_type"} = element -> {element, nil}
      _ -> nil
    end
  end

  defp target({:java, text}, resolve) do
    with {:ok, type} <- parse(text),
         {name, multiplicity} <- unwrap(type, nil),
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
          do: association(name, {:java, type}, nil)

    case result(method) do
      nil -> params
      type -> params ++ [association("result", {:java, type}, nil)]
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
      String.contains?(method.key, "#<init>(") -> nil
      not is_binary(returns) or returns in ["void", "?"] -> nil
      is_binary(a["generic_returns"]) -> a["generic_returns"]
      true -> returns
    end
  end

  defp box(%Element{type: "data_type"} = e) do
    {technology, described} = described(e)

    %Node{
      id: e.id,
      name: e.name,
      element: e.id,
      stereotype: data_type_stereotype(technology, described["kind"]),
      members: data_type_members(technology, described)
    }
  end

  defp box(%Element{} = class) do
    a = class.attributes
    kind = a["kind"]

    members =
      if kind == "enum" do
        for f <- fields(class),
            "enum" in access(f),
            do: %{name: f["name"], type: nil, visibility: nil, result: false}
      else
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

    %Node{
      id: class.id,
      name: Build.simple_type(class.key),
      element: class.id,
      stereotype: stereotype(kind, a),
      members: members
    }
  end

  defp stereotype("record", _a), do: "record"
  defp stereotype("enum", _a), do: "enumeration"
  defp stereotype("interface", _a), do: "interface"

  defp stereotype(_kind, a) do
    types =
      for %{"type" => t} <- a |> Map.get("annotations", []) |> list(), is_binary(t), do: t

    cond do
      Enum.any?(types, &(&1 in @entities)) ->
        "entity"

      Enum.any?(
        types,
        &(&1 in ["jakarta.persistence.Embeddable", "javax.persistence.Embeddable"])
      ) ->
        "embeddable"

      true ->
        nil
    end
  end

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
            do: association(f["name"], {:java, type}, nil)
      end

    super =
      case string(class.attributes["super"]) do
        nil -> []
        "java.lang.Object" -> []
        super -> [%{kind: :generalization, role: nil, type: {:key, super}, multiplicity: nil}]
      end

    fields ++ super
  end

  defp association(role, type, multiplicity),
    do: %{kind: :association, role: role, type: type, multiplicity: multiplicity}

  defp fields(class),
    do: for(%{"name" => n} = f <- list(class.attributes["fields"]), is_binary(n), do: f)

  defp access(field), do: strings(field["access"])

  defp grpc(e) do
    case e.attributes["grpc"] do
      %{} = grpc -> grpc
      _ -> %{}
    end
  end

  # The attribute that describes a data type, named like its layer (such
  # as `grpc` or `json_schema`), with that name; `grpc` without the layer.
  defp described(e) do
    case Enum.find(List.wrap(e.layers), &is_map(e.attributes[&1])) do
      nil -> {"grpc", grpc(e)}
      technology -> {technology, e.attributes[technology]}
    end
  end

  defp data_type_members(_technology, %{"kind" => "enum", "values" => values}) do
    for %{"name" => n} <- list(values),
        is_binary(n),
        do: %{name: n, type: nil, visibility: nil, result: false}
  end

  defp data_type_members(technology, described) do
    type = if technology == "grpc", do: &grpc_type/1, else: &field_type/1

    for %{"name" => n} = f <- list(described["fields"]),
        is_binary(n),
        do: %{name: n, type: type.(f), visibility: nil, result: false}
  end

  defp data_type_stereotype(_technology, "enum"), do: "enumeration"
  defp data_type_stereotype(_technology, kind) when is_binary(kind), do: kind
  defp data_type_stereotype("grpc", _kind), do: "message"
  defp data_type_stereotype(_technology, _kind), do: nil

  # The fields of a data type that refer to another one: in gRPC by the
  # full name of its type, elsewhere by their `ref`.
  defp data_type_refs("grpc", fields) do
    for %{"name" => n, "type" => t} = f <- list(fields),
        is_binary(n) and is_binary(t) and t != "",
        do: association(n, {:grpc, t}, grpc_multiplicity(f))
  end

  defp data_type_refs(technology, fields) do
    for %{"name" => n, "ref" => ref} = f <- list(fields),
        is_binary(n) and is_binary(ref) and ref != "",
        do: association(n, {:data_type, technology, ref}, multiplicity(f))
  end

  defp field_type(%{"label" => "repeated", "type" => t}) when is_binary(t), do: "repeated " <> t
  defp field_type(%{"type" => t}) when is_binary(t), do: t
  defp field_type(_field), do: nil

  defp multiplicity(%{"label" => "repeated"}), do: "0..*"
  defp multiplicity(%{"label" => "required"}), do: "1"
  defp multiplicity(_field), do: "0..1"

  defp grpc_type(%{"label" => "map", "key_type" => k, "type" => v}),
    do: "map<#{proto_name(k)}, #{proto_name(v)}>"

  defp grpc_type(%{"label" => "repeated", "type" => t}), do: "repeated " <> proto_name(t)
  defp grpc_type(%{"type" => t}), do: proto_name(t)

  defp proto_name(name) when is_binary(name), do: name |> String.split(".") |> List.last()
  defp proto_name(_name), do: "?"

  defp grpc_multiplicity(%{"label" => label}) when label in ["repeated", "map"], do: "0..*"
  defp grpc_multiplicity(_field), do: "0..1"

  ## Types

  @many ~w(java.util.List java.util.ArrayList java.util.LinkedList java.util.Set
           java.util.HashSet java.util.LinkedHashSet java.util.TreeSet java.util.SortedSet
           java.util.NavigableSet java.util.Collection java.util.Queue java.util.Deque
           java.lang.Iterable java.util.Iterator java.util.stream.Stream
           reactor.core.publisher.Flux)
  @maps ~w(java.util.Map java.util.HashMap java.util.LinkedHashMap java.util.TreeMap
           java.util.SortedMap java.util.NavigableMap java.util.concurrent.ConcurrentMap
           java.util.concurrent.ConcurrentHashMap)
  @optional ~w(java.util.Optional)
  @wrappers ~w(org.springframework.http.ResponseEntity org.springframework.http.HttpEntity
               reactor.core.publisher.Mono java.util.concurrent.CompletableFuture
               java.util.concurrent.CompletionStage java.util.concurrent.Future)

  # The class a type refers to, with the multiplicity of the containers
  # around it.
  defp unwrap({:type, name, args, dims}, mult) when dims > 0,
    do: unwrap({:type, name, args, 0}, combine(mult, "0..*"))

  defp unwrap({:type, name, [arg], 0}, mult) when name in @many,
    do: unwrap(arg, combine(mult, "0..*"))

  defp unwrap({:type, name, [_key, value], 0}, mult) when name in @maps,
    do: unwrap(value, combine(mult, "0..*"))

  defp unwrap({:type, name, [arg], 0}, mult) when name in @optional,
    do: unwrap(arg, combine(mult, "0..1"))

  defp unwrap({:type, name, [arg], 0}, mult) when name in @wrappers, do: unwrap(arg, mult)
  defp unwrap({:type, name, _args, 0}, mult), do: {name, mult}
  defp unwrap({:wildcard, :extends, type}, mult), do: unwrap(type, mult)
  defp unwrap(_type, _mult), do: nil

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
