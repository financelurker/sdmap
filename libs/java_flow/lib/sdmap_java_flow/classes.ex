# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Classes do
  @moduledoc """
  The classes of Java code and their methods, as the `jar` analyzer found
  them, with their super types.
  """

  alias SdmapJavaArchive.Hierarchy
  alias SdmapReach.Unread
  alias SdmapSdk.Element

  @typedoc """
  The classes by name (`types`) and their methods, sorted by key, by the
  id of their class (`methods_of`) and singly by that id and their key
  (`method_by_key`). An analyzer's own index with these keys will do.
  """
  @type t :: %{
          :types => %{String.t() => Element.t()},
          :methods_of => %{SdmapSpec.Id.t() => [Element.t()]},
          :method_by_key => %{{SdmapSpec.Id.t(), String.t()} => Element.t()},
          optional(atom()) => term()
        }

  @doc "Indexes the classes among `units`, of equal names the last, and the methods among `functions`."
  @spec index([Element.t()], [Element.t()]) :: t()
  def index(units, functions) do
    functions |> index_methods() |> Map.put(:types, Map.new(units, &{&1.key, &1}))
  end

  @doc "Indexes methods: the part of `t:t/0` about them. Of one key in a class the first counts."
  @spec index_methods([Element.t()]) :: %{methods_of: map(), method_by_key: map()}
  def index_methods(functions) do
    sorted = Enum.sort_by(functions, & &1.key)

    %{
      methods_of: Enum.group_by(sorted, & &1.parent),
      method_by_key: sorted |> Enum.reverse() |> Map.new(&{{&1.parent, &1.key}, &1})
    }
  end

  @doc """
  The class and its super types that `types` has, each once: the class, then its interfaces (each followed
  by its own super types), then its super class (followed by its own).
  Other types are left out, and so are their super types.
  """
  @spec hierarchy(t(), Element.t()) :: [Element.t()]
  def hierarchy(java, class) do
    {list, _seen} = visit(java, class, {[], %{}})
    Enum.reverse(list)
  end

  defp visit(java, class, {acc, seen}) do
    if Map.has_key?(seen, class.key) do
      {acc, seen}
    else
      class
      |> parents()
      |> Enum.map(&java.types[&1])
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce({[class | acc], Map.put(seen, class.key, true)}, &visit(java, &1, &2))
    end
  end

  defp parents(%{attributes: a}), do: Map.get(a, "interfaces", []) ++ List.wrap(a["super"])

  @doc "The class and its super classes that the index knows, nearest first."
  @spec super_classes(t(), Element.t()) :: [Element.t()]
  def super_classes(java, class), do: super_classes(java, class, %{})

  defp super_classes(java, class, seen) do
    if Map.has_key?(seen, class.key) do
      []
    else
      case java.types[class.attributes["super"]] do
        nil -> [class]
        parent -> [class | super_classes(java, parent, Map.put(seen, class.key, true))]
      end
    end
  end

  @doc """
  The super classes of a class that the index knows, nearest first,
  each with its type parameters bound to
  the type arguments the class below gives it (`generic_super`): a class
  as written there, the name of a type variable that the class itself
  leaves open, or nil for a parameter that gets no argument.
  """
  @spec lineage(t(), String.t()) :: [{Element.t(), %{String.t() => String.t() | nil}}]
  def lineage(java, key), do: lineage(java, java.types[key], %{}, [key])

  defp lineage(_java, nil, _bound, _seen), do: []

  defp lineage(java, class, bound, seen) do
    super = class.attributes["generic_super"] || class.attributes["super"]

    case super && java.types[super |> type_arguments() |> elem(0)] do
      %{key: key} = base ->
        {_raw, args} = type_arguments(super)
        args = Enum.map(args, &Map.get(bound, &1, &1))
        params = base.attributes["type_parameters"] || []
        bound = Map.new(params, &{&1, nil}) |> Map.merge(Map.new(Enum.zip(params, args)))
        if key in seen, do: [], else: [{base, bound} | lineage(java, base, bound, [key | seen])]

      _none ->
        []
    end
  end

  @doc """
  The class that a type parameter of `base` stands for in a class or interface below
  it, by its super classes and interfaces, or nil if these leave it open:
  `Order` for the `T` of `Service<T>` in `OrderService extends Service<Order>`.
  """
  @spec bound(t(), String.t(), String.t(), String.t()) :: String.t() | nil
  def bound(java, below, base, parameter) do
    case bound(java, below, %{}, {base, parameter}, []) do
      type when is_binary(type) -> if is_map_key(java.types, type), do: type
      nil -> nil
    end
  end

  defp bound(_java, base, bound, {base, parameter}, _seen), do: bound[parameter]

  defp bound(java, name, bound, wanted, seen) do
    with %{attributes: a} <- java.types[name], false <- name in seen do
      Enum.find_value(List.wrap(a["generic_super"]) ++ (a["generic_interfaces"] || []), fn type ->
        {above, arguments} = type_arguments(type)
        parameters = get_in(java.types, [above, Access.key(:attributes), "type_parameters"]) || []
        given = Enum.map(arguments, &Map.get(bound, &1, &1))
        bound(java, above, Map.new(Enum.zip(parameters, given)), wanted, [name | seen])
      end)
    else
      _ -> nil
    end
  end

  @doc """
  A generic type as written in the map (`generic_interfaces`,
  `generic_type` …), `Raw<A, B<C>>`, as its raw class and its type
  arguments as written; a type without arguments has none.

      iex> SdmapJavaFlow.Classes.type_arguments("com.x.Repo<com.x.Owner, java.util.List<java.lang.Long>>")
      {"com.x.Repo", ["com.x.Owner", "java.util.List<java.lang.Long>"]}

      iex> SdmapJavaFlow.Classes.type_arguments("java.lang.String")
      {"java.lang.String", []}
  """
  @spec type_arguments(String.t()) :: {String.t(), [String.t()]}
  def type_arguments(type) do
    case :binary.split(type, "<") do
      [raw, rest] ->
        if String.ends_with?(rest, ">"),
          do: {raw, rest |> binary_part(0, byte_size(rest) - 1) |> split_arguments()},
          else: {raw, []}

      [raw] ->
        {raw, []}
    end
  end

  # Types whose values are a sequence of their one type argument, and
  # types that hold one value of it, now or later.
  @sequences ~w(java.lang.Iterable java.util.Collection java.util.List java.util.Set
                java.util.SortedSet java.util.stream.Stream reactor.core.publisher.Flux)
  @holders ~w(java.util.Optional java.util.concurrent.Callable
              java.util.concurrent.CompletableFuture java.util.concurrent.CompletionStage
              java.util.concurrent.Future reactor.core.publisher.Mono)

  @doc """
  What a value of a type as written in the map holds: the class, and
  whether it is a sequence of them. Arrays, the collections and streams
  of the Java platform and Reactor's `Flux` are sequences of their
  element; `Optional`, futures, `Callable`, Reactor's `Mono` and the
  `holders` the caller names (such as a framework's response wrapper)
  stand for what they hold, their last type argument (the value of a
  record with a key and a value). A wildcard bound counts as its bound;
  anything else is the type itself.

      iex> SdmapJavaFlow.Classes.content("reactor.core.publisher.Mono<java.util.List<com.x.Order>>")
      {"com.x.Order", true}

      iex> SdmapJavaFlow.Classes.content("org.x.Reply<com.x.Order>", ["org.x.Reply"])
      {"com.x.Order", false}

      iex> SdmapJavaFlow.Classes.content("org.x.Record<java.lang.String, com.x.Order>", ["org.x.Record"])
      {"com.x.Order", false}

      iex> SdmapJavaFlow.Classes.content("com.x.Order[]")
      {"com.x.Order", true}
  """
  @spec content(String.t(), [String.t()]) :: {String.t(), boolean()}
  def content(type, holders \\ []) do
    type = type |> String.trim() |> String.replace_prefix("? extends ", "")

    if String.ends_with?(type, "[]") do
      {class, _many} = content(String.slice(type, 0..-3//1), holders)
      {class, true}
    else
      type |> type_arguments() |> held(holders)
    end
  end

  defp held({raw, [arg]}, holders) when raw in @sequences do
    {class, _many} = content(arg, holders)
    {class, true}
  end

  defp held({raw, [_ | _] = args}, holders) do
    if raw in @holders or raw in holders,
      do: content(List.last(args), holders),
      else: {raw, false}
  end

  defp held({raw, _args}, _holders), do: {raw, false}

  defp split_arguments(text),
    do: text |> split_arguments(text, 0, 0) |> Enum.map(&String.trim/1)

  # `length` bytes of `from` are the argument so far, within `depth` others.
  defp split_arguments(<<?,, rest::binary>>, from, length, 0),
    do: [binary_part(from, 0, length) | split_arguments(rest, rest, 0, 0)]

  defp split_arguments(<<?<, rest::binary>>, from, length, depth),
    do: split_arguments(rest, from, length + 1, depth + 1)

  defp split_arguments(<<?>, rest::binary>>, from, length, depth),
    do: split_arguments(rest, from, length + 1, depth - 1)

  defp split_arguments(<<_, rest::binary>>, from, length, depth),
    do: split_arguments(rest, from, length + 1, depth)

  defp split_arguments(<<>>, from, length, _depth), do: [binary_part(from, 0, length)]

  @doc "The method's name and descriptor, which identify it within its class hierarchy."
  @spec signature(Element.t()) :: String.t()
  def signature(method), do: method.key |> String.split("#", parts: 2) |> List.last()

  @doc "The method's name, from its key `Class#name(descriptor)`."
  @spec method_name(Element.t()) :: String.t()
  def method_name(method) do
    [_class, rest] = String.split(method.key, "#", parts: 2)
    rest |> String.split("(", parts: 2) |> hd()
  end

  @doc "The annotations of an element (class, method), as recorded by the `jar` analyzer."
  @spec annotations(Element.t()) :: [map()]
  def annotations(element), do: Map.get(element.attributes, "annotations", [])

  @doc """
  The values of an annotation attribute as a list: arrays as they are, a
  single value as a one-element list, a missing attribute as `[]`.
  """
  @spec values(map(), String.t()) :: [term()]
  def values(annotation, name) do
    case get_in(annotation, ["values", name]) do
      nil -> []
      list when is_list(list) -> list
      value -> [value]
    end
  end

  @doc "The first value of an annotation attribute that is a non-empty string, or `nil`."
  @spec string(map(), String.t()) :: String.t() | nil
  def string(annotation, name) do
    Enum.find(values(annotation, name), &(is_binary(&1) and &1 != ""))
  end

  @doc "The methods of a class, sorted by key."
  @spec methods(t(), Element.t()) :: [Element.t()]
  def methods(java, class), do: Map.get(java.methods_of, class.id, [])

  @doc """
  The methods with code that a class inherits, each once, sorted by key:
  those of its super classes, nearest first, then the `default` methods of
  its interfaces, that neither the class nor a nearer one declares.
  """
  @spec inherited(t(), Element.t()) :: [Element.t()]
  def inherited(java, class) do
    {interfaces, classes} =
      java |> hierarchy(class) |> Enum.split_with(&(&1.attributes["kind"] == "interface"))

    own = for m <- methods(java, class), into: %{}, do: {signature(m), nil}

    for(c <- classes ++ interfaces, c.id != class.id, m <- methods(java, c), do: m)
    |> Enum.reduce(own, &Map.put_new(&2, signature(&1), &1))
    |> Map.values()
    |> Enum.filter(&(&1 != nil and inherits?(&1)))
    |> Enum.sort_by(& &1.key)
  end

  defp inherits?(%Element{attributes: a} = method) do
    not String.starts_with?(signature(method), "<") and
      Enum.all?(~w(abstract private static), &(&1 not in (a["access"] || [])))
  end

  @doc "The method with the key `Class#name(descriptor)`, or `nil` if the map has none."
  @spec method(t(), String.t()) :: Element.t() | nil
  def method(java, key) do
    with [class_key, _] <- String.split(key, "#", parts: 2),
         %Element{} = class <- java.types[class_key] do
      java.method_by_key[{class.id, key}]
    else
      _ -> nil
    end
  end

  @doc "The method with the `signature/1` that the class itself declares, or `nil`."
  @spec declared(t(), Element.t(), String.t()) :: Element.t() | nil
  def declared(java, class, signature),
    do: java.method_by_key[{class.id, "#{class.key}##{signature}"}]

  @doc """
  The fields that a constructor stores its parameter `index` in as it is,
  sorted: its own (attribute `stores`), and those of the constructors that
  it hands the parameter on to with `this(…)` or `super(…)`.
  """
  @spec stored(t(), Element.t(), non_neg_integer()) :: [String.t()]
  def stored(java, constructor, index),
    do: java |> stored(constructor, index, []) |> Enum.uniq() |> Enum.sort()

  defp stored(java, %Element{attributes: a, key: own_key}, index, seen) do
    own = for %{"parameter" => ^index, "name" => name} <- a["stores"] || [], do: name

    handed =
      for %{"kind" => "call", "constructor" => true, "method" => key, "from" => from} <-
            (a["control_flow"] || %{})["nodes"] || [],
          key not in seen,
          {%{"parameter" => ^index}, i} <- Enum.with_index(from),
          %Element{} = next <- [method(java, key)],
          name <- stored(java, next, i, [own_key | seen]),
          do: name

    own ++ handed
  end

  @doc "The methods further up that the method overrides or implements, which a call may name instead."
  @spec overridden(t(), Element.t()) :: [Element.t()]
  def overridden(java, method) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    class = java.types[class_key]

    if class == nil or String.starts_with?(signature, "<init>") do
      []
    else
      for type <- tl(hierarchy(java, class)), m = declared(java, type, signature), do: m
    end
  end

  @typedoc """
  What counts as above a class: its super classes as far as `lineage/2` binds
  their type parameters, for what depends on these; or `:all` super classes,
  then the interfaces with their `default` methods.
  """
  @type above :: :lineage | :all

  @doc """
  The classes that may have objects, neither interfaces nor abstract, by
  themselves and by each type above them, sorted.
  """
  @spec concrete(t(), above()) :: %{String.t() => [String.t()]}
  def concrete(java, above \\ :lineage) do
    for(
      {key, %{attributes: %{"kind" => kind} = a}} <- java.types,
      kind not in ["interface", "annotation"] and "abstract" not in (a["access"] || []),
      type <- upwards(java, key, above),
      do: {type.key, key}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {type, keys} -> {type, Enum.sort(keys)} end)
  end

  @doc """
  The method with this name and descriptor that an object of the class runs:
  the nearest with code in the map from the class upwards, or `nil`.
  """
  @spec runs(t(), String.t(), String.t(), above()) :: Element.t() | nil
  def runs(java, class, signature, above \\ :lineage) do
    java
    |> upwards(class, above)
    |> Enum.find_value(fn c ->
      method = method(java, c.key <> "#" <> signature)
      if method && code?(method), do: method
    end)
  end

  # A method that a class inherits from a library stands in the map without
  # its code.
  defp code?(%Element{attributes: a}),
    do: "abstract" not in (a["access"] || []) and not is_map_key(a, "inherited")

  defp upwards(java, class, _above) when not is_map_key(java.types, class), do: []

  defp upwards(java, class, :lineage),
    do: [java.types[class] | Enum.map(lineage(java, class), &elem(&1, 0))]

  defp upwards(java, class, :all) do
    {interfaces, classes} =
      java
      |> hierarchy(java.types[class])
      |> Enum.split_with(&(&1.attributes["kind"] == "interface"))

    classes ++ interfaces
  end

  @typedoc "Where the object of a call comes from: `this`, a field of `this`, or created in the method."
  @type origin :: :this | {:field, String.t()} | {:created, String.t()} | nil

  @doc """
  Where the object comes from that a node of a `control_flow` calls, as far as
  the node or one of the `nodes` before it tells.
  """
  @spec called_on(map() | nil, tuple()) :: origin()
  def called_on(%{"on" => %{"node" => i}}, nodes) do
    case elem(nodes, i) do
      %{"kind" => "read", "field" => field, "of" => %{"this" => true}} -> {:field, field}
      %{"kind" => "create", "class" => class} -> {:created, class}
      _ -> nil
    end
  end

  def called_on(%{"on" => %{"field" => field, "of" => %{"this" => true}}}, _nodes),
    do: {:field, field}

  def called_on(%{"on" => %{"this" => true}}, _nodes), do: :this
  def called_on(_node, _nodes), do: nil

  @typedoc """
  The classes of the objects that a framework puts into a field, by class and
  field, and whether these are all.
  """
  @type in_fields :: %{{String.t(), String.t()} => {[String.t()], boolean()}}

  @doc """
  The classes that the object of a call in `class` has where it is created or
  a framework puts it into the field (`in_fields`), and whether these are
  all, each with the called method; `nil` if it comes from elsewhere.
  """
  @spec objects(t(), String.t(), origin(), String.t(), in_fields(), above()) ::
          {[String.t()], boolean()} | nil
  def objects(java, class, origin, signature, in_fields, above \\ :lineage)

  def objects(_java, _class, {:created, created}, _signature, _in_fields, _above),
    do: {[created], true}

  def objects(java, class, {:field, field}, signature, in_fields, above) do
    with {classes, all?} <- in_fields[{class, field}],
         do: {classes, all? and Enum.all?(classes, &runs(java, &1, signature, above))}
  end

  def objects(_java, _class, _origin, _signature, _in_fields, _above), do: nil

  @doc """
  The types above the classes of the application that could not be read, which
  `SdmapJavaArchive.Hierarchy.more_below?/3` asks.
  """
  @spec unread(t()) :: Hierarchy.unread()
  def unread(java) do
    java
    |> Map.get(:classes, java.types)
    |> Map.values()
    |> Unread.below(&above(java, &1))
    |> Hierarchy.unread(java.types)
  end

  defp above(java, key) do
    case java.types[key] do
      nil -> []
      type -> parents(type)
    end
  end

  @typedoc "What `below/2` reads: the classes that name each one as what they extend or implement."
  @opaque below :: {reference(), %{String.t() => [String.t()]}}

  @doc "The index for `below/2`. It grows with what the classes name, not with how deep they are."
  @spec index_below(t()) :: below()
  def index_below(java) do
    pairs =
      for {key, type} <- java.types,
          up <- parents(type),
          is_map_key(java.types, up),
          do: {up, key}

    {make_ref(), Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))}
  end

  @doc """
  The classes that extend or implement the class, directly or further down, sorted. A process
  looks for those of one class once.
  """
  @spec below(below(), String.t()) :: [String.t()]
  def below({ref, direct}, class) do
    key = {__MODULE__, ref, class}

    with nil <- Process.get(key) do
      found = direct |> down([class], %{}) |> Map.delete(class) |> Map.keys() |> Enum.sort()
      Process.put(key, found)
      found
    end
  end

  defp down(_direct, [], seen), do: seen

  defp down(direct, [class | rest], seen) do
    new = for key <- Map.get(direct, class, []), not is_map_key(seen, key), do: key
    down(direct, new ++ rest, Enum.reduce(new, seen, &Map.put(&2, &1, true)))
  end

  @doc """
  The methods whose code a call of `method` runs: the method, or, of one
  without code (abstract, or of an interface), those that implement it in
  the classes `below/2` it, sorted by class.
  """
  @spec bodies(t(), below(), Element.t()) :: [Element.t()]
  def bodies(java, below, method) do
    [owner, signature] = String.split(method.key, "#", parts: 2)

    if match?(%{"control_flow" => %{"nodes" => [_ | _]}}, method.attributes) do
      [method]
    else
      for key <- below(below, owner), m = declared(java, java.types[key], signature), do: m
    end
  end
end
