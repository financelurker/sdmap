# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Implied do
  @moduledoc """
  The methods that Java runs without a call in the code.

    * `"" + order`, `String.valueOf(order)`, `out.println(order)`: its
      `toString`;
    * `orders.contains(order)`, `prices.get(order)`: `equals` and
      `hashCode`;
    * `Collections.sort(orders)`, `new TreeSet<>().add(order)`, `new TreeSet<>(orders)`:
      `compareTo`;
    * `out.writeObject(order)`, `(Order) in.readObject()`: `writeObject`,
      `readObject` and the other methods that serialization looks for;
    * `e.getMessage()` in a `catch`: the method of each exception of the
      source that may arrive there;
    * `(Money) conversions.convert(text, Money.class)` of Spring: `convert` of the
      converters to that class;
    * the first use of a class, by `new`, a static method or a static
      field, read or written: its static initializer and those of its super classes.

  The class of a value comes from what creates it, a cast, or the declared
  type of the parameter, field or result. Only methods that lead to a call
  with an effect count: to code outside the source, other than the parts
  of the platform and of common libraries that work on values in memory.
  A `toString` that only joins texts would tell nothing.
  """

  alias SdmapJavaArchive.{Descriptor, Exceptions, Hierarchy, Outside}
  alias SdmapSdk.Parallel

  @max_depth 5

  # Code outside the source whose calls have no effect outside the program.
  @quiet_packages Outside.quiet_packages()
  @effects ~w(java.lang.Process java.lang.Runtime#exec java.lang.Runtime#addShutdownHook
              java.lang.Runtime#load java.lang.System#load java.lang.System#exit
              java.lang.Thread#start java.lang.ref.Cleaner java.nio.channels. java.nio.file.Files#
              java.util.concurrent.Executor java.util.jar.JarFile java.util.zip.ZipFile
              java.util.prefs. java.util.logging.FileHandler java.io.RandomAccessFile#
              java.io.File#create java.io.File#delete java.io.File#mkdir java.io.File#renameTo)
  # An exception, a value or the log of a driver, or the end of a stream.
  @quiet ~r/^([\w.$]+(Exception|Error)#|java\.sql\.(Date|Time|Timestamp|DriverManager)#(?!getConnection)|[\w.$]+#close\(\))/
  # Creating an object of a library alone has no effect, but for these.
  @opens ~r/^java\.(io\.(File|RandomAccess)\w+|net\.\w*Socket|util\.(zip\.Zip|jar\.Jar)File)#<init>/

  @text ~r/^java\.(lang\.(String#(valueOf|format|formatted)|(StringBuilder|StringBuffer)#(append|insert)|AbstractStringBuilder#append)|io\.Print(Stream|Writer)#(print|println|printf|format)|util\.Objects#toString)\(/
  @hashed ~r/^java\.util\.(concurrent\.)?((Linked|Concurrent)?(Hash)?Map#(put|get|containsKey|remove|putIfAbsent|computeIfAbsent|computeIfPresent|compute|merge|getOrDefault|replace)|Map#(of|entry)|(Linked)?(Hash)?Set#(add|contains|remove)|Hashtable#(put|get|containsKey|remove))\(/
  @equal ~r/^java\.util\.(Objects#equals|((Abstract)?(Collection|List|Set)|ArrayList|LinkedList|Vector|ArrayDeque|Queue|Deque|concurrent\.CopyOnWriteArray(List|Set))#(contains|indexOf|lastIndexOf|remove))\(/
  @sorted ~r/^java\.util\.(TreeMap|SortedMap|NavigableMap|concurrent\.ConcurrentSkipListMap)#(put|get|containsKey|remove|putIfAbsent|computeIfAbsent|floorKey|ceilingKey)\(|^java\.util\.(TreeSet|SortedSet|NavigableSet|PriorityQueue|concurrent\.(ConcurrentSkipListSet|PriorityBlockingQueue))#(add|offer|contains|remove)\(/
  @sorts ~r/^java\.util\.(Collections#(sort|min|max)\(Ljava\/util\/(List|Collection);\)|Arrays#(sort|parallelSort)\(\[Ljava\/lang\/Object;\)|stream\.Stream#sorted\(\)|(TreeSet|PriorityQueue|concurrent\.(ConcurrentSkipListSet|PriorityBlockingQueue))#<init>\(Ljava\/util\/Collection;\))/
  @converts "org.springframework.core.convert.ConversionService#convert("
  @converter ~r/^org\.springframework\.core\.convert\.converter\.Converter<.+, ([\w.$]+)>$/

  # What the analyzer for Spring reads.
  @spring ["org.springframework.", "org.aopalliance.", "feign.RequestInterceptor"]
  @messages ~w(getMessage getLocalizedMessage toString printStackTrace)

  @to_string [{"toString", "()Ljava/lang/String;"}]
  @equals [{"equals", "(Ljava/lang/Object;)Z"}]
  @hash [{"hashCode", "()I"}]
  @compare [{"compareTo", nil}]
  @writes [
    {"writeObject", "(Ljava/io/ObjectOutputStream;)V"},
    {"writeExternal", "(Ljava/io/ObjectOutput;)V"},
    {"writeReplace", "()Ljava/lang/Object;"}
  ]
  @reads [
    {"readObject", "(Ljava/io/ObjectInputStream;)V"},
    {"readExternal", "(Ljava/io/ObjectInput;)V"},
    {"readResolve", "()Ljava/lang/Object;"}
  ]

  # What calls of the platform run, and on which of the objects they get.
  @runs [
    {@text, :all, @to_string},
    {@hashed, :first, @hash ++ @equals},
    {@equal, :first, @equals},
    {~r/^java\.util\.Objects#hash/, :all, @hash},
    {@sorts, :elements, @compare},
    {~r/^java\.io\.Object(Output|OutputStream)#writeObject\(/, :first, @writes},
    {~r/^java\.io\.Object(Input|InputStream)#readObject\(/, :result, @reads}
  ]

  @typedoc """
  A method that Java runs at a node, and whether a method that overrides
  it may run instead.
  """
  @type implied :: {Hierarchy.ref(), dispatch? :: boolean()}

  @doc """
  The classes with the methods that Java runs at the nodes of their control
  flows, as `"implied"` (`t:implied/0`). `resolved` has what each reference
  resolves to, as `SdmapJavaArchive.Hierarchy.resolve/2` gives it, `overriding` what
  `SdmapJavaArchive.Hierarchy.overrides/1` gives. Nodes
  lose their `"cast"` (see `SdmapJavaArchive.ControlFlow`).

  A class that a library may call back has `:called_back`: its `types`, the super class and
  interfaces outside the source of which nothing is known (`SdmapJavaArchive.Outside.unknown?/1`;
  an analyzer reads Spring),
  and its public `methods` with an effect that nothing in the source calls and that
  have no annotation, which would say who does.
  """
  @spec mark([class], %{Hierarchy.ref() => term()}, Hierarchy.t(), [Hierarchy.overriding()]) ::
          [class]
        when class: %{:name => String.t(), :methods => [map()], optional(atom()) => term()}
  def mark(classes, resolved, hierarchy, overriding) do
    by_name = Map.new(classes, &{&1.name, &1})
    methods = for c <- classes, m <- c.methods, into: %{}, do: {{c.name, m.name, m.descriptor}, m}

    ctx = %{
      classes: by_name,
      methods: methods,
      hierarchy: hierarchy,
      resolved: resolved,
      supers: Map.new(classes, &{&1.name, &1.super}),
      fields: for(c <- classes, f <- c.fields, into: MapSet.new(), do: {c.name, f.name}),
      converters: converters(classes)
    }

    ctx = Map.put(ctx, :called, all_called(classes, ctx))
    ran = classes |> Parallel.map(ctx, &ran/2) |> Enum.concat() |> Map.new()
    acts = for {ref, %{acts?: true}} <- ran, do: ref
    calls = for {from, %{calls: calls}} <- ran, to <- calls, do: {to, from}
    callers = callers(calls ++ overrides(overriding))
    # The two differ for static initializers only (see `overrides/1`).
    acting = acts |> reaching(callers) |> Map.reject(&initializer?(elem(&1, 0)))
    starts = acts |> reaching(callers(calls)) |> Map.filter(&initializer?(elem(&1, 0)))
    acting = Map.merge(acting, starts)
    messages = messages(acting, callers, ctx)

    for class <- classes do
      back = called_back(class, acting, callers, by_name)

      methods =
        for m <- class.methods do
          ref = {class.name, m.name, m.descriptor}
          with_implied(m, ran[ref], caught(m, messages, ctx), acting)
        end

      class = %{class | methods: methods}
      if back == nil, do: class, else: Map.put(class, :called_back, back)
    end
  end

  defp called_back(class, acting, callers, by_name) do
    types =
      for type <- [class.super | class.interfaces],
          is_binary(type) and not is_map_key(by_name, type),
          not String.starts_with?(type, @spring),
          Outside.unknown?(type <> "#call()V"),
          do: type

    methods =
      for %{name: name, descriptor: descriptor, access: access} = m <- class.methods,
          ref = {class.name, name, descriptor},
          types != [] and is_map_key(acting, ref),
          name != "<init>" and not is_map_key(callers, ref) and Map.get(m, :annotations, []) == [],
          "public" in access and Enum.all?(~w(static bridge synthetic), &(&1 not in access)),
          do: ref

    if methods != [], do: %{types: types, methods: methods}
  end

  defp with_implied(method, %{at: at, casts?: false}, caught, _acting)
       when at == %{} and caught == %{},
       do: method

  defp with_implied(%{control_flow: %{"nodes" => nodes} = flow} = method, ran, caught, acting) do
    {nodes, _seen} =
      nodes
      |> Enum.with_index()
      |> Enum.map_reduce(MapSet.new(), fn {node, i}, seen ->
        found =
          for {ref, _dispatch?} = to <- Map.get(ran.at, i, []) ++ Map.get(caught, i, []),
              is_map_key(acting, ref),
              not initializer?(ref) or ref not in seen,
              uniq: true,
              do: to

        node = Map.delete(node, "cast")

        {if(found == [], do: node, else: Map.put(node, "implied", found)),
         for({ref, _} <- found, initializer?(ref), into: seen, do: ref)}
      end)

    %{method | control_flow: %{flow | "nodes" => nodes}}
  end

  defp with_implied(method, _ran, _caught, _acting), do: method

  defp initializer?({_class, name, _descriptor}), do: name == "<clinit>"

  defp nodes(%{control_flow: %{"nodes" => nodes}}), do: nodes
  defp nodes(_method), do: []

  ## The methods that nodes name

  # What only the key of a method says, once for each that a node names:
  # code calls the same few methods over and over.
  defp all_called(classes, ctx) do
    keys = fn class, _ ->
      for m <- class.methods,
          %{"method" => key} when is_binary(key) <- nodes(m),
          uniq: true,
          do: key
    end

    classes
    |> Parallel.map(nil, keys)
    |> Enum.concat()
    |> Enum.uniq()
    |> Parallel.map(ctx, &{&1, called_method(&1, &2)})
    |> Map.new()
  end

  # What it resolves to, whether a call of it has an effect, the types of
  # its parameters and its result, whether it sorts, and what it runs.
  defp called_method(key, ctx) do
    ref = ref(key)
    {parameters, returns} = descriptor(key)

    %{
      ref: ref,
      to: ctx.resolved[ref],
      effect: if(outside?(ref, ctx), do: effect(key), else: :no),
      parameters: parameters,
      returns: returns,
      sorts?: key =~ @sorted,
      runs: Enum.find(@runs, fn {calls, _gets, _methods} -> key =~ calls end)
    }
  end

  defp outside?(nil, _ctx), do: false

  defp outside?({class, _, _} = ref, ctx),
    do: not is_map_key(ctx.classes, class) or not match?({:ok, _}, ctx.resolved[ref])

  @doc "Whether a call of a method outside the source, by its key, has an effect."
  @spec effect?(String.t()) :: boolean()
  def effect?(key), do: effect(key) != :no

  # `:direct`: only if the code names the method plainly.
  defp effect(key) do
    cond do
      String.contains?(key, "#<init>") -> if(key =~ @opens, do: :yes, else: :no)
      String.starts_with?(key, @effects) -> :yes
      String.starts_with?(key, @quiet_packages) or key =~ @quiet -> :no
      true -> :direct
    end
  end

  ## What has an effect

  # Whether a node calls code outside the source that has an effect.
  defp acts?(%{"method" => key} = node, ctx) when is_binary(key) do
    case ctx.called[key].effect do
      :direct -> node["indirect"] != true
      effect -> effect == :yes
    end
  end

  defp acts?(_node, _ctx), do: false

  # What is asked of the methods of a class, each looked at once: `at` has what
  # Java runs, by node, `acts?` whether a node has an effect, `casts?` whether
  # one has a cast, and `calls` the methods called and those that Java runs. Of
  # static initializers, only another one counts as a caller: which code is the
  # first to use a class is chance.
  defp ran(class, ctx) do
    for m <- class.methods do
      ref = {class.name, m.name, m.descriptor}
      nodes = nodes(m)
      at = implied(ref, m, ctx)

      called =
        for %{"method" => key} when is_binary(key) <- nodes,
            {:ok, to} <- [ctx.called[key].to],
            do: to

      implied =
        for {_i, all} <- at,
            {to, _dispatch?} <- all,
            initializer?(ref) or not initializer?(to),
            do: to

      {ref,
       %{
         at: at,
         acts?: Enum.any?(nodes, &acts?(&1, ctx)),
         casts?: Enum.any?(nodes, &is_map_key(&1, "cast")),
         calls: Enum.uniq(called ++ implied)
       }}
    end
  end

  # A call may run each method that overrides the one it names. For static
  # initializers this does not count: they work on objects that they make.
  defp overrides(overriding),
    do: for({over, base, _via, _kind} <- overriding, do: {over, base})

  defp callers(calls), do: Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1))

  defp reaching(from, callers), do: reaching(from, callers, %{})

  defp reaching([], _callers, seen), do: seen

  defp reaching([ref | rest], callers, seen) do
    if is_map_key(seen, ref),
      do: reaching(rest, callers, seen),
      else: reaching(Map.get(callers, ref, []) ++ rest, callers, Map.put(seen, ref, true))
  end

  ## What Java runs at each node

  defp implied({class, _, _} = self, method, ctx) do
    nodes = nodes(method)
    at = %{self: self, class: class, nodes: List.to_tuple(nodes), ctx: ctx}
    statics = Enum.group_by(method.control_flow["statics"] || [], & &1["node"], & &1["field"])

    for {node, i} <- Enum.with_index(nodes),
        found = initialized(node, statics[i] || [], at) ++ joined(node, at) ++ called(node, at),
        found != [],
        into: %{},
        do: {i, found |> Enum.uniq() |> Enum.reject(&(elem(&1, 0) == self))}
  end

  # The static initializers of the classes that a node uses, and those of
  # the static `fields` read or written there or right before: a field
  # initializes the class that declares it, also where the code names one
  # below.
  defp initialized(node, fields, at) do
    named = if node["kind"] == "create", do: [node["class"]], else: static_call(node, at.ctx)

    for class <- named ++ Enum.map(fields, &owner(&1, at.ctx)),
        super <- chain(class, at.ctx),
        super not in chain(at.class, at.ctx),
        ref = {super, "<clinit>", "()V"},
        is_map_key(at.ctx.methods, ref),
        do: {ref, false}
  end

  defp static_call(%{"method" => key}, ctx) when is_binary(key) do
    with {:ok, {class, _, _} = to} <- ctx.called[key].to,
         %{access: access} <- ctx.methods[to],
         true <- "static" in access,
         do: [class],
         else: (_ -> [])
  end

  defp static_call(_node, _ctx), do: []

  defp owner(key, ctx) do
    [class, name] = String.split(key, "#", parts: 2)
    class |> chain(ctx) |> Enum.find(class, &MapSet.member?(ctx.fields, {&1, name}))
  end

  # `"" + order`: a text that the code computes from objects.
  defp joined(node, at) do
    texts =
      for {%{"computed" => values}, type} <- typed(node, at),
          type in ["java.lang.String", "java.lang.CharSequence", "java.lang.Object"],
          do: values

    texts |> List.flatten() |> run(@to_string, at)
  end

  # The values that a node takes, each with the type that is declared for it.
  defp typed(%{"kind" => "return", "value" => value}, %{self: {_, _, descriptor}}),
    do: [{value, returns(descriptor)}]

  defp typed(%{"kind" => "write", "value" => value} = node, at),
    do: [{value, field(node["class"], node["field"], at.ctx)}]

  defp typed(%{"method" => key, "from" => from}, at) when is_binary(key) and is_list(from),
    do: Enum.zip(from, at.ctx.called[key].parameters)

  defp typed(_node, _at), do: []

  # The `convert` methods of Spring's converters, by the class that they give.
  defp converters(classes) do
    for %{signature: %{interfaces: interfaces}} = class <- classes,
        interface <- interfaces,
        [_, to] <- [Regex.run(@converter, interface)],
        %{name: "convert"} = m <- class.methods,
        "bridge" not in m.access do
      {to, {{class.name, m.name, m.descriptor}, false}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # What a call of the platform runs on the objects that it gets.
  defp called(%{"kind" => kind, "method" => "java." <> _ = key} = node, at)
       when kind in ["call", "create"] and not is_map_key(node, "lambda") do
    values =
      Enum.flat_map(typed(node, at), fn
        {%{"computed" => values}, type} -> if String.ends_with?(type, "[]"), do: values, else: []
        {value, _type} -> [value]
      end)

    compared = compared?(key, node["on"], at)

    case at.ctx.called[key].runs do
      _ when compared -> values |> Enum.take(1) |> run(@compare, at)
      {_calls, gets, methods} -> node |> objects(gets, values, at) |> run(methods, at)
      nil -> []
    end
  end

  defp called(%{"kind" => "call", "method" => @converts <> _, "cast" => type}, at),
    do: at.ctx.converters[type] || []

  defp called(_node, _at), do: []

  defp objects(_node, :all, values, _at), do: values
  defp objects(_node, :first, values, _at), do: Enum.take(values, 1)
  defp objects(node, :result, _values, _at), do: [node]

  defp objects(node, :elements, values, at),
    do: Enum.flat_map([node["on"] | Enum.take(values, 1)], &elements(&1, at))

  # A sorted collection, also in a variable of a wider type. One that the
  # method makes with a `Comparator` or from another collection does not count.
  defp compared?(key, %{"node" => i}, at) do
    case elem(at.nodes, i) do
      %{"kind" => "create", "class" => class} = made ->
        not is_map_key(made, "from") and String.replace(key, ~r/^[^#]+/, class) =~ @sorted

      _ ->
        at.ctx.called[key].sorts?
    end
  end

  defp compared?(key, _on, at), do: at.ctx.called[key].sorts?

  defp run(values, methods, at) do
    for value <- values,
        {type, exact?} <- types(value, at, @max_depth),
        {name, descriptor} <- methods,
        ref = found(chain(erased(type), at.ctx), name, descriptor, at.ctx),
        ref != nil,
        do: {ref, not exact? and Hierarchy.overridable?(at.ctx.hierarchy, ref)}
  end

  # The nearest method of the name in a class and those above it.
  defp found(chain, name, descriptor, ctx) do
    methods = for class <- chain, m <- ctx.classes[class].methods, m.name == name, do: {class, m}

    with {class, m} <-
           Enum.find(methods, fn {_, m} ->
             m.descriptor == descriptor or compares?(m, descriptor)
           end),
         do: {class, name, m.descriptor}
  end

  # `compareTo` of any class.
  defp compares?(method, descriptor),
    do:
      descriptor == nil and method.descriptor =~ ~r/^\([^;]+;\)I$/ and
        "bridge" not in method.access

  # A class of the source and its super classes there.
  defp chain(class, ctx, depth \\ 0) do
    case ctx.classes[class] do
      %{super: super} when depth < 64 -> [class | chain(super, ctx, depth + 1)]
      _ -> []
    end
  end

  ## The types of values

  # The types that a value may have, each with whether it is exactly that.
  defp types(_value, _at, 0), do: []
  defp types(%{"this" => true}, at, _depth), do: [{at.class, false}]
  defp types(%{"one_of" => values}, at, d), do: Enum.flat_map(values, &types(&1, at, d - 1))
  defp types(%{"node" => i}, at, depth), do: types(elem(at.nodes, i), at, depth - 1)
  defp types(%{"kind" => "create", "class" => class}, _at, _depth), do: [{class, true}]
  defp types(%{"cast" => type}, _at, _depth), do: [{type, false}]

  defp types(%{"parameter" => n}, at, _depth) do
    {_, _, descriptor} = at.self
    parameters = parameters(descriptor)

    generic =
      case at.ctx.methods[at.self] do
        %{signature: %{parameters: g}} when length(g) == length(parameters) -> g
        _ -> parameters
      end

    for type <- [Enum.at(generic, n)], type != nil, do: {type, false}
  end

  defp types(%{"kind" => "call", "method" => key} = node, at, depth) when is_binary(key) do
    with {:ok, to} <- at.ctx.called[key].to,
         %{signature: %{returns: type}} when is_binary(type) <- at.ctx.methods[to],
         do: [{type, false}],
         else: (_ -> given(at.ctx.called[key].returns, node["on"], at, depth - 1))
  end

  defp types(%{"static" => key}, at, _depth) do
    [class, name] = String.split(key, "#", parts: 2)
    [{field(class, name, at.ctx), false}]
  end

  defp types(%{"field" => name, "in" => class}, at, _depth),
    do: [{field(class, name, at.ctx), false}]

  defp types(%{"field" => name, "of" => of}, at, depth) do
    for {type, _exact?} <- types(of, at, depth - 1),
        do: {field(erased(type), name, at.ctx), false}
  end

  defp types(_value, _at, _depth), do: []

  # `orders.get(0)`: what the declared type of `orders` says.
  defp given("java.lang.Object", on, at, depth) do
    for {type, _exact?} <- types(on, at, depth), element = element(type), do: {element, false}
  end

  defp given(type, _on, _at, _depth), do: [{type, false}]

  # The objects in a collection, an array or a stream: those that the
  # method puts there, else one of the declared type.
  defp elements(%{"node" => i} = value, at) do
    node = elem(at.nodes, i)

    given =
      case node do
        %{"kind" => "create", "from" => from} ->
          Enum.flat_map(from, &elements(&1, at))

        %{"objects" => objects} ->
          objects

        %{"method" => "java.util.Arrays#asList(" <> _, "from" => from} ->
          parts(from)

        %{"method" => "java.util." <> _, "on" => on} ->
          if on != value, do: elements(on, at), else: []

        _ ->
          []
      end

    added =
      for %{"on" => ^value, "method" => key, "from" => [object]} <- Tuple.to_list(at.nodes),
          key =~ ~r/^java\.util\.\w+#(add|addFirst|addLast|offer|push)\(/,
          do: object

    given ++ added ++ declared(value, at)
  end

  defp elements(%{"computed" => values}, _at), do: values
  defp elements(value, at), do: declared(value, at)

  defp declared(value, at) do
    for {type, _exact?} <- types(value, at, @max_depth),
        element = element(type),
        do: %{"cast" => element}
  end

  defp element(type) do
    case Regex.run(
           ~r/^java\.util\.[\w.]+<(?:.*, )?(?:\? extends )?([^,<>? ]+)>$|^(.+)\[\]$/,
           type || ""
         ) do
      [_, element] -> element
      [_, "", element] -> element
      nil -> nil
    end
  end

  defp parts(values), do: Enum.flat_map(values, &(&1["computed"] || [&1]))

  defp erased(nil), do: nil
  defp erased(type), do: type |> String.split("<", parts: 2) |> hd()

  defp field(class, name, ctx) do
    fields = for owner <- chain(class, ctx), f <- ctx.classes[owner].fields, f.name == name, do: f

    case fields do
      [f | _] -> f.signature || field_type(f.descriptor)
      [] -> nil
    end
  end

  defp field_type(descriptor) do
    case Descriptor.field(descriptor) do
      {:ok, type} -> type
      :error -> nil
    end
  end

  defp parameters(key), do: elem(descriptor(key), 0)
  defp returns(key), do: elem(descriptor(key), 1)

  defp descriptor(key) do
    [_, rest] = String.split(key, "(", parts: 2)

    case Descriptor.method("(" <> rest) do
      {:ok, types} -> types
      :error -> {[], nil}
    end
  end

  defp ref(key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, args] <- String.split(rest, "(", parts: 2),
         do: {class, name, "(" <> args},
         else: (_ -> nil)
  end

  ## Exceptions

  # The exceptions of the source whose message has an effect: each with the
  # method and with the methods that may throw one.
  defp messages(acting, callers, ctx) do
    for {class, name, _} = ref <- acting |> Map.keys() |> Enum.sort(),
        name in @messages,
        exception?(class, ctx) do
      creators =
        for {from, m} <- ctx.methods, Enum.any?(nodes(m), &creates?(&1, class, ctx)), do: from

      {ref, reaching(creators, callers)}
    end
  end

  # A library names its exceptions like that. Of a type of a library whose method
  # the source overrides, no super class is known.
  defp exception?(class, ctx) do
    above = ctx.supers[class |> chain(ctx) |> List.last()]
    above != nil and above =~ ~r/(Exception|Error|Throwable)$/
  end

  defp creates?(node, class, ctx),
    do: node["kind"] == "create" and class in chain(node["class"], ctx)

  # The messages that a handler asks for of what it caught.
  defp caught(
         %{control_flow: %{"nodes" => nodes, "regions" => [_ | _] = regions}},
         [_ | _] = all,
         ctx
       ) do
    at = List.to_tuple(nodes)

    for {%{"on" => nil, "method" => key}, i} when is_binary(key) <- Enum.with_index(nodes),
        {type, asked, _} <- [ctx.called[key].ref],
        asked in @messages,
        found =
          for(
            {{class, name, _} = ref, throwers} <- all,
            name in [asked, "getMessage"],
            %{"exception" => ^type, "nodes" => inside} <- regions,
            Exceptions.caught({:exactly, class}, type, ctx.supers) == :yes,
            Enum.any?(inside, &throws?(elem(at, &1), class, throwers, ctx)),
            uniq: true,
            do: {ref, false}
          ),
        found != [],
        into: %{},
        do: {i, found}
  end

  defp caught(_method, _messages, _ctx), do: %{}

  defp throws?(node, class, throwers, ctx) do
    creates?(node, class, ctx) or
      (is_binary(node["method"]) and
         match?({:ok, to} when is_map_key(throwers, to), ctx.called[node["method"]].to))
  end
end
