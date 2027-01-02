# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Hierarchy do
  @moduledoc """
  The type hierarchy of a set of parsed classes (see
  `SdmapJavaArchive.ClassFile`), and the resolution of method references
  against it, as the JVM resolves them (JVM specification, 5.4.3.3 and
  5.4.3.4).

  A call in bytecode names a class, a method name and a descriptor. The
  method may be declared in that class, in one of its super classes, or,
  as a default method, in one of its super interfaces. `resolve/2` finds
  the declaration:

    1. For a class: the class itself, then its super classes, nearest first.
    2. For an interface: the interface itself.
    3. Otherwise the super interfaces of all classes and interfaces seen in
       step 1 or 2, transitively: among the methods declared there that are
       neither `private` nor `static`, the **maximally specific** ones (those
       whose interface is no super interface of another one's). If exactly
       one of them has code (a default method), it is the result. If more
       than one has code, the reference is ambiguous, which javac never
       produces. Otherwise the result is the first abstract one, by class
       name.

  `overrides/1` lists which method overrides or implements which.

  Only the classes given are known. A super type that is not among them
  (a library or the JDK) ends the search on its path: its own methods and
  super types are unknown. A reference that no known class declares, but
  that a library type may declare (see `resolve/2`), is **inherited**:
  `inherit/2` adds it as a method of the class it names, so that methods
  of the known classes can override or implement it. A reference that
  names an **external** type (see `new/2`) is inherited, too: `inherit/2`
  adds the type with that method. The search through super classes ends after
  #{64} steps, so that a cycle in malformed bytecode cannot hang it.

  Everything is a pure function of the classes given; the result does not
  depend on their order.
  """

  alias SdmapJavaArchive.ClassFile

  @object "java.lang.Object"

  # The methods of java.lang.Object that a class may override.
  @object_methods [
    {"equals", "(Ljava/lang/Object;)Z"},
    {"hashCode", "()I"},
    {"toString", "()Ljava/lang/String;"},
    {"clone", "()Ljava/lang/Object;"},
    {"finalize", "()V"}
  ]

  # Annotations that make no library call the method of an object that it gets: those of Java
  # itself, and of callbacks that hang where the framework triggers them (`SdmapJpa.Callbacks`,
  # `SdmapSpring.Startup`, `SdmapSpring.Events`).
  @no_call ~w(java. jakarta.persistence. javax.persistence. jakarta.annotation.PostConstruct
              javax.annotation.PostConstruct org.springframework.context.event.EventListener
              org.springframework.transaction.event.TransactionalEventListener)

  # A method that a library may take for one that reads or sets a property, and those that it
  # calls where it serializes an object.
  @property ~r/^((get|is|set)[A-Z]|writeReplace$|writeObject$)/

  # Types above a class that declare no method, or none that counts here.
  @empty [@object, "java.io.Serializable", "java.lang.Cloneable"]

  # What some types of the platform declare that code often implements.
  @declared %{
    "java.lang.CharSequence" => ~w(charAt chars codePoints isEmpty length subSequence),
    "java.lang.Runnable" => ~w(run),
    "java.nio.channels.ReadableByteChannel" => ~w(close isOpen read),
    "java.nio.channels.WritableByteChannel" => ~w(close isOpen write),
    "java.util.Comparator" => ~w(compare reversed thenComparing),
    "java.util.concurrent.Callable" => ~w(call),
    "java.util.concurrent.Executor" => ~w(execute),
    "java.util.concurrent.ExecutorService" =>
      ~w(awaitTermination close execute invokeAll invokeAny isShutdown isTerminated shutdown
         shutdownNow submit)
  }

  @typedoc "A method reference: class (dotted), method name, descriptor."
  @type ref :: {String.t(), String.t(), String.t()}

  @typedoc "The hierarchy of a set of classes."
  @opaque t :: %{
            classes: %{String.t() => map()},
            methods: %{ref() => map()},
            external: %{String.t() => String.t()},
            unread: unread(),
            libraries: libraries()
          }

  @typedoc """
  The library types above the classes that could be read: the types directly above each, and the
  methods it declares (see `SdmapJavaArchive.ClassFile.declares/1`).
  """
  @type libraries :: %{
          String.t() => %{
            above: [String.t()],
            methods: MapSet.t({String.t(), non_neg_integer()})
          }
        }

  @typedoc """
  The types above the classes that could not be read, and whether one of them is of a library.
  `:any` if not all of these types are known, `nil` if all classes were read.
  """
  @type unread :: {MapSet.t(String.t()), boolean()} | :any | nil

  @doc """
  The hierarchy of the given classes. Classes are keyed by name; the last
  of a name wins.

  `external` names types whose code is not among the classes but is known
  to exist elsewhere (such as in a bundled library). Of these, the ones
  that a class extends or implements directly are **external** types: a
  call that names one of them is inherited (see `resolve/2`), so that the
  methods that implement it are found. `above` are the types above the classes that could not be
  read: `:any` if not all are known, `nil` if there is no such class.
  `libraries` tell which methods the library types declare (see `handed/3`).
  """
  @spec new([ClassFile.t()], [String.t()], MapSet.t(String.t()) | :any | nil, libraries()) :: t()
  def new(classes, external \\ [], above \\ nil, libraries \\ %{}) do
    by_name = Map.new(classes, &{&1.name, declared(&1)})

    methods =
      for {name, class} <- by_name, method <- class.methods, into: %{} do
        {{name, method.name, method.descriptor}, method}
      end

    known = MapSet.new(external)

    external =
      for {_, class} <- Enum.sort(by_name),
          {type, kind} <- [
            {class.super, "class"} | Enum.map(class.interfaces, &{&1, "interface"})
          ],
          type in known and not Map.has_key?(by_name, type),
          into: %{},
          do: {type, kind}

    %{
      classes: by_name,
      methods: methods,
      external: external,
      unread: unread(above, by_name),
      libraries: libraries
    }
  end

  @doc """
  What a class and its methods declare, without their code: all that `new/4`
  needs. The hierarchy lives as long as the classes, whose code is replaced meanwhile.
  """
  @spec declared(ClassFile.t() | map()) :: map()
  def declared(class) do
    methods =
      for method <- class.methods do
        declared = Map.take(method, [:name, :descriptor, :access, :property, :reflective])
        if reflective?(method), do: Map.put(declared, :reflective, true), else: declared
      end

    class
    |> Map.take([:name, :kind, :access, :super, :interfaces])
    |> Map.put(:methods, methods)
  end

  # Whether a library may look for the method by its annotations.
  defp reflective?(%{annotations: annotations}),
    do: Enum.any?(annotations, &(not String.starts_with?(&1["type"], @no_call)))

  defp reflective?(_method), do: false

  @doc """
  Resolves a method reference to the method it names: `{:ok, ref}` with
  the declaring class, `{:inherited, ref}` if no known class declares it
  but a library type may (see below), `:unresolved` if neither, or
  `{:ambiguous, refs}` (sorted) if several default methods of super
  interfaces are equally specific.

  A reference is inherited if it names a known class and the search ends
  at a type that is not known: a super class other than
  `java.lang.Object`, or a super interface. A method of `java.lang.Object`
  that may be overridden (`equals`, `hashCode`, `toString`, `clone`,
  `finalize`) is inherited from it, too. `library_types/2` names the
  types.

      iex> classes = [
      ...>   %{name: "a.Api", kind: "interface", access: ["abstract"], super: "java.lang.Object",
      ...>     interfaces: [], methods: [%{name: "hello", descriptor: "()V", access: ["public"]}]},
      ...>   %{name: "a.Impl", kind: "class", access: ["public"], super: "java.lang.Object",
      ...>     interfaces: ["a.Api"], methods: []}
      ...> ]
      iex> hierarchy = SdmapJavaArchive.Hierarchy.new(classes)
      iex> SdmapJavaArchive.Hierarchy.resolve(hierarchy, {"a.Impl", "hello", "()V"})
      {:ok, {"a.Api", "hello", "()V"}}
  """
  @spec resolve(t(), ref()) ::
          {:ok, ref()} | {:inherited, ref()} | :unresolved | {:ambiguous, [ref()]}
  def resolve(hierarchy, ref) do
    case declared(hierarchy, ref) do
      :unresolved -> if library_types(hierarchy, ref), do: {:inherited, ref}, else: :unresolved
      result -> result
    end
  end

  defp declared(hierarchy, {class, name, descriptor} = ref) do
    case hierarchy.classes[class] do
      nil ->
        :unresolved

      %{kind: "interface"} ->
        if Map.has_key?(hierarchy.methods, ref),
          do: {:ok, ref},
          else: in_interfaces(hierarchy, [class], name, descriptor)

      _class ->
        case in_classes(hierarchy, class, name, descriptor, []) do
          {:ok, found} -> {:ok, found}
          {:not_found, seen} -> in_interfaces(hierarchy, seen, name, descriptor)
        end
    end
  end

  @doc """
  The library types that may declare an inherited method reference (see
  `resolve/2`), and whether the method is overridden (`:overrides`, a
  super class declares it, which may have code) or implemented
  (`:implements`, only super interfaces may declare it); nil if the
  reference is not inherited. The types are the first unknown super class
  (if it is not `java.lang.Object`), then the unknown super interfaces,
  sorted; or `java.lang.Object` alone for one of its methods.

      iex> classes = [
      ...>   %{name: "a.MyConsumer", kind: "interface", access: ["abstract"], super: "java.lang.Object",
      ...>     interfaces: ["java.util.function.Consumer"], methods: []}
      ...> ]
      iex> hierarchy = SdmapJavaArchive.Hierarchy.new(classes)
      iex> ref = {"a.MyConsumer", "accept", "(Ljava/lang/Object;)V"}
      iex> SdmapJavaArchive.Hierarchy.resolve(hierarchy, ref)
      {:inherited, {"a.MyConsumer", "accept", "(Ljava/lang/Object;)V"}}
      iex> SdmapJavaArchive.Hierarchy.library_types(hierarchy, ref)
      {:implements, ["java.util.function.Consumer"]}
  """
  @spec library_types(t(), ref()) :: {:overrides | :implements, [String.t(), ...]} | nil
  def library_types(hierarchy, {class, _name, _descriptor} = ref) do
    case hierarchy.external[class] do
      nil -> known_library_types(hierarchy, ref)
      "interface" -> if hierarchy.classes[class], do: nil, else: {:implements, [class]}
      "class" -> if hierarchy.classes[class], do: nil, else: {:overrides, [class]}
    end
  end

  defp known_library_types(hierarchy, {class, name, descriptor} = ref) do
    with %{} <- hierarchy.classes[class],
         :unresolved <- declared(hierarchy, ref) do
      chain =
        if hierarchy.classes[class].kind == "interface",
          do: [class],
          else: [class | super_classes(hierarchy, class)]

      known = chain ++ super_interfaces(hierarchy, chain)

      unknown_super = library_super(hierarchy, hierarchy.classes[List.last(chain)])

      interfaces =
        known
        |> Enum.flat_map(&direct_interfaces(hierarchy, &1))
        |> Enum.reject(&Map.has_key?(hierarchy.classes, &1))
        |> Enum.uniq()
        |> Enum.sort()

      cond do
        unknown_super != nil -> {:overrides, [unknown_super | interfaces]}
        {name, descriptor} in @object_methods -> {:overrides, [@object]}
        interfaces != [] -> {:implements, interfaces}
        true -> nil
      end
    else
      _ -> nil
    end
  end

  # The super class of the last known class of a chain, if it is not known
  # and not java.lang.Object.
  defp library_super(_hierarchy, %{kind: "interface"}), do: nil

  defp library_super(hierarchy, %{super: super}) do
    if is_binary(super) and super != @object and not Map.has_key?(hierarchy.classes, super),
      do: super
  end

  @doc """
  The hierarchy with the given inherited method references (see
  `resolve/2`) added as methods of the classes they name, so that
  `overridable?/2` and `overrides/1` know them. Such a method is `public`,
  and also `abstract` if it is implemented (see `library_types/2`). It
  overrides or implements the nearest inherited method of a super type, if
  any (as `Sub#get` an inherited `Base#get`, where `Sub` extends `Base`). References that are not inherited are
  left out.
  """
  @spec inherit(t(), [ref()]) :: t()
  def inherit(hierarchy, refs) do
    added =
      for ref <- refs |> Enum.uniq() |> Enum.sort(),
          {kind, types} = library_types(hierarchy, ref) || {nil, nil},
          kind != nil do
        {_class, name, descriptor} = ref
        access = if kind == :implements, do: ["public", "abstract"], else: ["public"]
        {ref, %{name: name, descriptor: descriptor, access: access, inherited: types}}
      end

    classes =
      Enum.reduce(added, hierarchy.classes, fn {{class, _, _}, method}, classes ->
        stub = %{
          name: class,
          kind: hierarchy.external[class],
          access: [],
          super: nil,
          interfaces: [],
          methods: [method]
        }

        Map.update(classes, class, stub, &%{&1 | methods: &1.methods ++ [method]})
      end)

    %{hierarchy | classes: classes, methods: Map.merge(hierarchy.methods, Map.new(added))}
  end

  @doc """
  Whether an object of exactly the class is an instance of the type:
  `:maybe` where the classes known do not tell.
  """
  @spec instance?(t(), String.t(), String.t()) :: :yes | :no | :maybe
  def instance?(hierarchy, class, type) do
    above = above(hierarchy, [class], %{})

    cond do
      type in above or type == "java.lang.Object" -> :yes
      # No library extends a class of the artifact.
      is_map_key(hierarchy.classes, type) and not is_map_key(hierarchy.external, type) -> :no
      Enum.all?(above, &(&1 == "java.lang.Object" or is_map_key(hierarchy.classes, &1))) -> :no
      true -> :maybe
    end
  end

  @doc "What `more_below?/3` asks, of the types above the classes that could not be read (see `new/3`)."
  @spec unread(MapSet.t(String.t()) | :any | nil, %{String.t() => term()}) :: unread()
  def unread(%MapSet{} = above, known) do
    {above, Enum.any?(above, &(&1 != "java.lang.Object" and not is_map_key(known, &1)))}
  end

  def unread(above, _known), do: above

  @doc """
  Whether a class that could not be read may be below the type. What is above the types of a
  library is not known: a class below one of them may be below any other that is not `known`.
  """
  @spec more_below?(unread(), String.t(), %{String.t() => term()}) :: boolean()
  def more_below?(nil, _type, _known), do: false
  def more_below?(:any, _type, _known), do: true

  def more_below?({above, library?}, type, known),
    do: MapSet.member?(above, type) or (library? and not is_map_key(known, type))

  @doc "The same, of a type and the classes of the hierarchy."
  @spec more_below?(t(), String.t()) :: boolean()
  def more_below?(hierarchy, type), do: more_below?(hierarchy.unread, type, hierarchy.classes)

  @doc "The classes that may have objects, by each of the `types` that these objects have."
  @spec objects(t(), Enumerable.t(String.t())) :: %{String.t() => [String.t()]}
  def objects(hierarchy, types) do
    types = MapSet.new(types)

    if MapSet.size(types) == 0 do
      %{}
    else
      for {name, %{kind: kind} = class} <- hierarchy.classes,
          kind != "interface" and "abstract" not in class.access,
          type <- above(hierarchy, [name], %{}),
          type in types do
        {type, name}
      end
      |> Enum.sort()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end
  end

  defp above(_hierarchy, [], seen), do: Map.keys(seen)

  defp above(hierarchy, [type | rest], seen) do
    if is_map_key(seen, type) do
      above(hierarchy, rest, seen)
    else
      more =
        case hierarchy.classes[type] do
          nil -> []
          class -> List.wrap(class.super) ++ class.interfaces
        end

      above(hierarchy, more ++ rest, Map.put(seen, type, true))
    end
  end

  @doc "The external types (see `new/2`), each with its kind: class or interface."
  @spec external(t()) :: %{String.t() => String.t()}
  def external(hierarchy), do: hierarchy.external

  @doc """
  The library types an inherited method that `inherit/2` added may come
  from (see `library_types/2`); nil for any other method.
  """
  @spec inherited(t(), ref()) :: [String.t()] | nil
  def inherited(hierarchy, ref) do
    case hierarchy.methods[ref] do
      %{inherited: types} -> types
      _ -> nil
    end
  end

  @doc """
  Whether a call of the method may reach another method by overriding:
  the method is neither a constructor, `private`, `static` nor `final`,
  and its class is not `final`. Unknown methods are not overridable.
  """
  @spec overridable?(t(), ref()) :: boolean()
  def overridable?(hierarchy, {class, name, _descriptor} = ref) do
    case hierarchy.methods[ref] do
      nil ->
        false

      method ->
        not String.starts_with?(name, "<") and
          not Enum.any?(~w(private static final), &(&1 in method.access)) and
          "final" not in hierarchy.classes[class].access
    end
  end

  @doc "Whether a known method is `protected`: there for sub classes to override."
  @spec protected?(t(), ref()) :: boolean()
  def protected?(hierarchy, ref),
    do: is_map_key(hierarchy.methods, ref) and "protected" in hierarchy.methods[ref].access

  @doc """
  The methods that code outside the known classes may call on an object
  of `class` that it gets as type `as`, sorted: none if `as` is
  `java.lang.Object` or a known class. Else the instance methods with
  code that the class declares or inherits from a known super class,
  `public` or `protected`, that may override or implement a method of a
  library type. A method may do so if it overrides or implements an
  inherited method (see `inherit/2`), or if the top-most known methods it
  overrides or implements, or it alone, belong to a type with a library
  type above it (see `library_types/2`). A bridge method stands back for
  the method of its name that it calls. The methods of
  `java.lang.Object` do not count, and neither does a plain getter or
  setter (`property`), which causes nothing.

  Where all library types above the class are known (see `new/4`), only a
  method that one of them declares counts, and one that a library may find by
  reflection: a getter or setter with code of its own, or one with an
  annotation that does not belong to a callback SDMap reads by itself.

  Else, whether a library type declares the method is known only for some
  types of the platform (`java.util.Comparator`, `java.lang.Runnable`), so
  for the others, and if the class inherits what the type declares from a
  library, this is what such code may call, not what it calls.

      iex> classes = [
      ...>   %{name: "a.Api", kind: "interface", access: ["abstract"], super: "java.lang.Object",
      ...>     interfaces: [], methods: [%{name: "list", descriptor: "()V", access: ["public", "abstract"]}]},
      ...>   %{name: "a.Task", kind: "class", access: [], super: "java.lang.Object",
      ...>     interfaces: ["a.Api", "java.lang.Runnable"], methods: [
      ...>       %{name: "list", descriptor: "()V", access: ["public"]},
      ...>       %{name: "run", descriptor: "()V", access: ["public"]},
      ...>       %{name: "toString", descriptor: "()Ljava/lang/String;", access: ["public"]}]}
      ...> ]
      iex> hierarchy = SdmapJavaArchive.Hierarchy.new(classes)
      iex> SdmapJavaArchive.Hierarchy.handed(hierarchy, "a.Task", "java.lang.Runnable")
      [{"a.Task", "run", "()V"}]
      iex> SdmapJavaArchive.Hierarchy.handed(hierarchy, "a.Task", "java.lang.Object")
      []
  """
  @spec handed(t(), String.t(), String.t()) :: [ref()]
  def handed(hierarchy, class, as) do
    case hierarchy.classes[class] do
      %{kind: kind} when kind != "interface" and as != @object ->
        if library?(hierarchy, as),
          do: hierarchy |> handed(class) |> known_of(as),
          else: []

      _ ->
        []
    end
  end

  @doc "The library class that a class extends, directly or through others, if any."
  @spec base(t(), String.t()) :: String.t() | nil
  def base(hierarchy, class) do
    last = List.last([class | super_classes(hierarchy, class)])
    with %{} = known <- hierarchy.classes[last], do: library_super(hierarchy, known)
  end

  @doc """
  Whether code outside the known classes may call a method of an object of
  `class` that it gets (see `handed/3`): one that a library type above it may
  declare, which `java.io.Serializable` and `java.lang.Cloneable` do not.
  """
  @spec handed?(t(), String.t()) :: boolean()
  def handed?(hierarchy, class) do
    is_map_key(hierarchy.classes, class) and
      Enum.any?(above(hierarchy, [class], %{}), &(&1 not in @empty and library?(hierarchy, &1))) and
      handed(hierarchy, class) != []
  end

  # The methods that a common type of the platform declares. If the class
  # has none, it inherits them from a library, which may call the others.
  defp known_of(methods, as) do
    names = Map.get(@declared, as, [])

    case Enum.filter(methods, &(elem(&1, 1) in names)) do
      [] -> methods
      declared -> declared
    end
  end

  # An interface declares no protected method, so only a library class can call one.
  defp handed(hierarchy, class) do
    supers = super_classes(hierarchy, class)
    extends? = Enum.any?(supers, &library?(hierarchy, &1)) or base(hierarchy, class) != nil
    access = if extends?, do: ["public", "protected"], else: ["public"]

    for type <- [class | supers],
        method <- hierarchy.classes[type].methods,
        callable?(method, access),
        reduce: %{} do
      nearest -> Map.put_new(nearest, {method.name, method.descriptor}, type)
    end
    |> Enum.map(fn {{name, descriptor}, type} -> {type, name, descriptor} end)
    |> Enum.filter(&library_method?(hierarchy, class, bridge(hierarchy, &1)))
    |> reachable(hierarchy, library_types_above(hierarchy, [class], %{}, []))
    |> Enum.sort()
  end

  # The library types above, `:unknown` if what one of them declares is not known.
  defp library_types_above(_hierarchy, [], _seen, found), do: found

  defp library_types_above(hierarchy, [type | rest], seen, found) when is_map_key(seen, type),
    do: library_types_above(hierarchy, rest, seen, found)

  defp library_types_above(hierarchy, [type | rest], seen, found) do
    seen = Map.put(seen, type, true)

    cond do
      not library?(hierarchy, type) ->
        %{super: super, interfaces: interfaces} = hierarchy.classes[type]
        library_types_above(hierarchy, List.wrap(super) ++ interfaces ++ rest, seen, found)

      known = hierarchy.libraries[type] ->
        library_types_above(hierarchy, known.above ++ rest, seen, [type | found])

      type in @empty ->
        library_types_above(hierarchy, rest, seen, found)

      is_map_key(@declared, type) ->
        library_types_above(hierarchy, rest, seen, [type | found])

      true ->
        :unknown
    end
  end

  defp reachable(methods, _hierarchy, :unknown), do: methods

  defp reachable(methods, hierarchy, types) do
    for {_, name, descriptor} = ref <- methods,
        is_map_key(hierarchy.methods[ref], :reflective) or name =~ @property or
          Enum.any?(types, &declares?(hierarchy, &1, {name, arity(descriptor)})),
        do: ref
  end

  defp declares?(hierarchy, type, {name, _} = method) do
    case hierarchy.libraries do
      %{^type => %{methods: methods}} -> method in methods
      _ -> name in @declared[type]
    end
  end

  # A type whose code is not among the classes.
  defp library?(hierarchy, type),
    do: not is_map_key(hierarchy.classes, type) or is_map_key(hierarchy.external, type)

  defp callable?(method, access) do
    overrider?(method) and not is_map_key(method, :inherited) and
      "abstract" not in method.access and "bridge" not in method.access and
      Enum.any?(access, &(&1 in method.access)) and
      {method.name, method.descriptor} not in @object_methods and
      Map.get(method, :property) == nil
  end

  # The bridge method that javac adds for a method which implements a
  # generic method, if its class has one of the name with as many
  # parameters: what the bridge overrides is what the method overrides.
  defp bridge(hierarchy, {type, name, descriptor} = ref) do
    arity = arity(descriptor)

    Enum.find_value(hierarchy.classes[type].methods, ref, fn m ->
      if m.name == name and "bridge" in m.access and arity(m.descriptor) == arity,
        do: {type, name, m.descriptor}
    end)
  end

  defp arity(descriptor) do
    case SdmapJavaArchive.Descriptor.method(descriptor) do
      {:ok, {parameters, _returns}} -> length(parameters)
      :error -> nil
    end
  end

  # Whether the method of an object of `class` may override or implement
  # a method of a library type.
  defp library_method?(hierarchy, class, ref), do: library_method?(hierarchy, class, [ref], [])

  defp library_method?(_hierarchy, _class, [], _seen), do: false

  defp library_method?(hierarchy, class, [{type, _, _} = ref | rest], seen) do
    declaring = hierarchy.classes[type]

    targets =
      if ref in seen, do: nil, else: overridden(hierarchy, declaring, hierarchy.methods[ref])

    cond do
      targets == nil ->
        library_method?(hierarchy, class, rest, seen)

      targets == [] ->
        library_above?(hierarchy, if(declaring.kind == "interface", do: type, else: class)) or
          library_method?(hierarchy, class, rest, [ref | seen])

      true ->
        Enum.any?(targets, &is_map_key(hierarchy.methods[&1], :inherited)) or
          library_method?(hierarchy, class, targets ++ rest, [ref | seen])
    end
  end

  # Whether a known type has a library type among its super types, other
  # than java.lang.Object.
  defp library_above?(hierarchy, type) do
    chain =
      if hierarchy.classes[type].kind == "interface",
        do: [type],
        else: [type | super_classes(hierarchy, type)]

    Enum.any?(chain ++ super_interfaces(hierarchy, chain), fn known ->
      %{super: super, interfaces: interfaces} = hierarchy.classes[known]

      library?(hierarchy, known) or
        Enum.any?(
          [super | interfaces],
          &(is_binary(&1) and &1 != @object and library?(hierarchy, &1))
        )
    end)
  end

  @typedoc """
  An overriding: the method, the method it overrides or implements, the
  classes through which it implements an interface method it inherits
  (empty if it overrides directly), and whether it `:implements` the
  method (one without code: abstract, or an interface method without a
  default) or `:overrides` it (one with code).
  """
  @type overriding :: {ref(), ref(), [String.t()], :overrides | :implements}

  @doc """
  Which method overrides or implements which, among the known classes,
  sorted.

  A method overrides the **nearest** methods with the same name and
  descriptor: the first one in its class's chain of super classes that it
  may override, and the most specific ones in its super interfaces
  (including those of its super classes). It may override a method that
  is neither `private` nor `static`, if that method is `public` or
  `protected`, or package-private in the same package. Constructors,
  static initializers, and `private` and `static` methods override
  nothing.

  A class may implement a method of an interface it introduces (one that
  its super classes do not implement) with a method that it inherits from
  a super class: then that method implements the interface method
  **via** the class. Its `via` lists all such classes, sorted.

  A method **implements** a method without code (abstract, or an
  interface method without a default) and **overrides** one with code
  (a concrete method or a default method).

      iex> classes = [
      ...>   %{name: "a.Api", kind: "interface", access: ["abstract"], super: "java.lang.Object",
      ...>     interfaces: [], methods: [%{name: "run", descriptor: "()V", access: ["public", "abstract"]}]},
      ...>   %{name: "a.Impl", kind: "class", access: ["public"], super: "java.lang.Object",
      ...>     interfaces: ["a.Api"], methods: [%{name: "run", descriptor: "()V", access: ["public"]}]}
      ...> ]
      iex> SdmapJavaArchive.Hierarchy.overrides(SdmapJavaArchive.Hierarchy.new(classes))
      [{{"a.Impl", "run", "()V"}, {"a.Api", "run", "()V"}, [], :implements}]
  """
  @spec overrides(t()) :: [overriding()]
  def overrides(hierarchy) do
    direct =
      for {name, class} <- hierarchy.classes,
          method <- class.methods,
          overrider?(method),
          target <- overridden(hierarchy, class, method),
          do: {{name, method.name, method.descriptor}, target, []}

    inherited =
      for {name, %{kind: kind}} <- hierarchy.classes,
          kind != "interface",
          entry <- inherited_implementations(hierarchy, name),
          do: entry

    via =
      inherited
      |> Enum.group_by(fn {from, to, _} -> {from, to} end, fn {_, _, class} -> class end)
      |> Enum.map(fn {{from, to}, classes} ->
        {from, to, classes |> Enum.uniq() |> Enum.sort()}
      end)

    (direct ++ via)
    |> Enum.map(fn {from, to, classes} -> {from, to, classes, kind(hierarchy, to)} end)
    |> Enum.sort()
  end

  defp kind(hierarchy, ref) do
    if "abstract" in hierarchy.methods[ref].access, do: :implements, else: :overrides
  end

  defp overrider?(method) do
    not String.starts_with?(method.name, "<") and "static" not in method.access and
      "private" not in method.access
  end

  # The nearest methods that a method of a class overrides.
  defp overridden(hierarchy, class, method) do
    supers = if class.kind == "interface", do: [], else: super_classes(hierarchy, class.name)

    in_super =
      Enum.find_value(supers, [], fn super ->
        target = hierarchy.methods[{super, method.name, method.descriptor}]

        if target && may_override?(class.name, super, target),
          do: [{super, method.name, method.descriptor}]
      end)

    in_interfaces =
      for {interface, _} <-
            most_specific(
              hierarchy,
              super_interfaces(hierarchy, [class.name | supers]),
              method.name,
              method.descriptor
            ),
          do: {interface, method.name, method.descriptor}

    in_super ++ in_interfaces
  end

  defp may_override?(class, super, target) do
    cond do
      "private" in target.access or "static" in target.access -> false
      "public" in target.access or "protected" in target.access -> true
      true -> package(class) == package(super)
    end
  end

  defp package(class) do
    case String.split(class, ".") |> Enum.drop(-1) do
      [] -> ""
      parts -> Enum.join(parts, ".")
    end
  end

  # Interface methods that a class implements with a method it inherits,
  # each as {inherited method, interface method, class}.
  defp inherited_implementations(hierarchy, class) do
    supers = super_classes(hierarchy, class)
    introduced = super_interfaces(hierarchy, [class]) -- super_interfaces(hierarchy, supers)

    signatures =
      for interface <- introduced,
          method <- hierarchy.classes[interface].methods,
          overrider?(method),
          not Map.has_key?(hierarchy.methods, {class, method.name, method.descriptor}),
          uniq: true,
          do: {method.name, method.descriptor}

    for {name, descriptor} <- Enum.sort(signatures),
        impl = inherited(hierarchy, supers, name, descriptor),
        impl != nil,
        {interface, _} <- most_specific(hierarchy, introduced, name, descriptor),
        do: {impl, {interface, name, descriptor}, class}
  end

  # The first concrete instance method with the name and descriptor in the
  # super classes, if it is not private.
  defp inherited(hierarchy, supers, name, descriptor) do
    Enum.find_value(supers, fn super ->
      if concrete?(hierarchy.methods[{super, name, descriptor}]),
        do: {super, name, descriptor}
    end)
  end

  defp concrete?(nil), do: false
  defp concrete?(method), do: overrider?(method) and "abstract" not in method.access

  # The class and its super classes, nearest first; the classes seen so
  # far, if none declares the method.
  defp in_classes(hierarchy, class, name, descriptor, seen) do
    ref = {class, name, descriptor}

    cond do
      class in seen ->
        {:not_found, seen}

      not Map.has_key?(hierarchy.classes, class) ->
        {:not_found, seen}

      Map.has_key?(hierarchy.methods, ref) ->
        {:ok, ref}

      true ->
        case hierarchy.classes[class].super do
          super when is_binary(super) ->
            in_classes(hierarchy, super, name, descriptor, [class | seen])

          nil ->
            {:not_found, [class | seen]}
        end
    end
  end

  defp in_interfaces(hierarchy, types, name, descriptor) do
    specific = most_specific(hierarchy, super_interfaces(hierarchy, types), name, descriptor)

    case Enum.reject(specific, fn {_, m} -> "abstract" in m.access end) do
      [{interface, _}] ->
        {:ok, {interface, name, descriptor}}

      [_, _ | _] = defaults ->
        {:ambiguous, Enum.map(defaults, fn {interface, _} -> {interface, name, descriptor} end)}

      [] ->
        case specific do
          [{interface, _} | _] -> {:ok, {interface, name, descriptor}}
          [] -> :unresolved
        end
    end
  end

  # The instance methods of the given interfaces with the name and
  # descriptor that no more specific one among them declares again, as
  # {interface, method}, sorted by interface.
  defp most_specific(hierarchy, interfaces, name, descriptor) do
    candidates =
      for interface <- interfaces,
          method = hierarchy.methods[{interface, name, descriptor}],
          method != nil,
          "private" not in method.access and "static" not in method.access,
          do: {interface, method}

    names = Enum.map(candidates, &elem(&1, 0))

    Enum.reject(candidates, fn {interface, _} ->
      Enum.any?(names, &(&1 != interface and interface in super_interfaces(hierarchy, [&1])))
    end)
  end

  @doc "The known super classes of a class, nearest first."
  @spec super_classes(t(), String.t()) :: [String.t()]
  def super_classes(hierarchy, class), do: super_classes(hierarchy, class, [class])

  defp super_classes(hierarchy, class, seen) do
    with %{super: super} when is_binary(super) <- hierarchy.classes[class],
         true <- Map.has_key?(hierarchy.classes, super) and super not in seen do
      [super | super_classes(hierarchy, super, [super | seen])]
    else
      _ -> []
    end
  end

  # The known interfaces that the given types implement or extend,
  # transitively, without the types themselves, sorted.
  defp super_interfaces(hierarchy, types) do
    types
    |> Enum.flat_map(&direct_interfaces(hierarchy, &1))
    |> collect(hierarchy, %{})
    |> Map.drop(types)
    |> Map.keys()
    |> Enum.sort()
  end

  # The interfaces reached from the given ones, as the keys of a map.
  defp collect([], _hierarchy, seen), do: seen

  defp collect([interface | rest], hierarchy, seen) do
    if Map.has_key?(seen, interface) or not Map.has_key?(hierarchy.classes, interface) do
      collect(rest, hierarchy, seen)
    else
      collect(
        direct_interfaces(hierarchy, interface) ++ rest,
        hierarchy,
        Map.put(seen, interface, true)
      )
    end
  end

  defp direct_interfaces(hierarchy, type) do
    case hierarchy.classes[type] do
      nil -> []
      class -> class.interfaces
    end
  end
end
