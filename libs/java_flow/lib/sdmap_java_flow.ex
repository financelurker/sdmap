# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow do
  @moduledoc """
  Finds the class of an object that Java code passes to a call, such as
  the event of Spring's `publishEvent`, where it is not created right at
  the call. It knows plain Java only: what a call does with the object is
  up to the analyzer that asks.

  The `jar` analyzer keeps, in the `control_flow` of each method, where
  the arguments of its calls come from (`from`) and what it returns
  (`value`). `sites/4` follows that for one argument:

    * an object the method creates (`new OrderPlaced(...)`) has its class;
      a string constant is a `String`; an object of one of the `wrappers`
      of the context stands for what its constructor is given;
    * one of several values (`ok ? new A() : new B()`) has each of their
      classes, none of them for sure;
    * the result of a call of a method of the map has the classes of the
      objects that method creates and returns, for sure unless the call may reach
      another method below; of a method without code (abstract, or of an interface),
      those that the methods which implement it in the classes below return;
    * a parameter of the method has what each caller passes. The place is
      then the caller's call, also where it names a method further up that
      the method overrides or implements (not for sure then), and in other
      `jar` sources;
    * the result of a call on a parameter (`supplier.get()`) has what the
      lambda or the method reference that a caller passes returns;
    * a parameter of a method that is handed out as a lambda or a method
      reference has the value the lambda captures, or, as the parameter
      after those, each element of what `forEach` or `ifPresent` is called
      on with it: of a collection built in place (`List.of(...)`), or of
      one that is a parameter, by what the callers pass;
    * an object taken out of a collection (`iterator.next()`, `poll()`,
      `remove()`, `pop()`, `get(i)`) is an element of it in the same way.
      Of a collection that is a field of the class, it has, never for
      sure, the classes of what the methods of the class put into the
      field (`add`, `addAll`, `offer`, `push`) or store there as the whole
      collection (a record), also what their callers pass; of what a method of the map returns, those of the field that
      it returns, also as a copy (`new ArrayList<>(events)`). Of any other, such as
      one that the method fills with `add`, it has the `objects` that the
      `jar` analyzer knows to be in it: for sure if it is always put in before;
    * a parameter of a lambda has what the call that gets the lambda hands it
      (`receives`), such as the result of a future.

  Callers are followed 20 levels up. All callers of the method itself
  count; above them, the numbers of callers of the levels, multiplied,
  must stay within 2500 (two levels of 50 callers each, or more levels of
  fewer). A called method is followed one level down. Where that ends,
  the place has no class. A place without a class has a `guess` where the
  object is the result of a call that is given one class object
  (`mapper.map(source, OrderPlaced.class)`) and one class of the map has
  that name: the caller decides whether it counts.

  `handed/3` finds the same for a method reference (`events::publishEvent`)
  by what it is handed: by `forEach` or `ifPresent`, by the calls that the method
  makes on it, by a method of the map that it passes it to and that calls it
  (`order.done(events::publishEvent)`, the place is then that call), and, never for
  sure, by the calls on a field that keeps it and those of the one method of an
  interface of the source as which it is returned. `returned/3` finds it for what a method returns,
  without its callers: the class of the object, or of the elements of an
  array or a collection that the method builds in place. Nothing is
  executed. `SdmapJavaFlow.Texts` does the same for texts.
  """

  alias SdmapJavaArchive.{Descriptor, Hierarchy}
  alias SdmapJavaFlow.Classes
  alias SdmapReach.Dominators
  alias SdmapSdk.{ClassName, ControlFlow, Element}

  @max_callers 20
  @max_wide 2_500
  # Calls on the result of each other that are followed to the class that one is given.
  @max_steps 10

  # Classes below that of a call which are looked at for a method that overrides the called one.
  @max_below 20

  # Calls that build a collection, or a future or a stream of values, from
  # their arguments.
  @collecting [
    "java.util.Arrays#asList",
    "java.util.Collections#singleton",
    "java.util.Collections#singletonList",
    "java.util.List#of",
    "java.util.Optional#of",
    "java.util.Optional#ofNullable",
    "java.util.Set#of",
    "java.util.concurrent.CompletableFuture#completedFuture",
    "java.util.stream.Stream#of",
    "reactor.core.publisher.Flux#just",
    "reactor.core.publisher.Mono#just"
  ]

  # Calls that build a future or a stream of what the function given to them returns.
  @supplying [
    "java.util.concurrent.CompletableFuture#supplyAsync",
    "reactor.core.publisher.Mono#fromCallable",
    "reactor.core.publisher.Mono#fromSupplier"
  ]

  # Calls of the JDK that take an element out of a collection, that put
  # one or several in, and that copy a collection.
  @taking ~r/^java\.util\.[\w.]+#((next|poll|pop|remove)\(\)|(get|remove)\(I\))/
  @putting ~r/^java\.util\.[\w.]+#(add|addAll|offer|push)\(/
  @copying ~r/^java\.util\.[\w.]+#(copyOf|unmodifiable\w+|iterator|stream|parallelStream|filter|sorted|distinct|limit|skip|peek|toList)\(/

  # Calls on a function that make another one of it.
  @combining ~r/#(and|andThen|compose|negate|or)$/

  # Calls that hand the elements of what they are made on to a function.
  @iterating ~r/#(forEach|ifPresent)\(/

  @typedoc """
  What `sites/4` reads: the classes and their methods, the ids of the
  methods that call each method, the methods of all `jar` sources by id,
  the `wrappers`: classes whose objects stand for the argument of their
  constructor at the given position (from 0), whether `lambdas` count
  as objects, the classes `below` each one that objects are of, the index of all
  `types_below` each one (`SdmapJavaFlow.Classes.below/2`), and the types above the `unread` ones.
  """
  @type context :: %{
          java: Classes.t(),
          callers: %{String.t() => [String.t()]},
          methods: %{String.t() => Element.t()},
          wrappers: %{String.t() => non_neg_integer()},
          lambdas: boolean(),
          below: %{String.t() => [String.t()]},
          types_below: Classes.below(),
          unread: Hierarchy.unread()
        }

  @typedoc """
  A place where the object is passed: the method, the `node` of its call in
  the `control_flow` and the line, and the class of the object with whether it is sure, or `nil` if the
  class is not known. There, `guess` is the class that a call names which
  makes the object from a class object (`mapper.map(source, X.class)`), and
  `declared` the types that the parameters, results and loop variables it
  goes through declare, from there to the call. With `possible`, a method on the way runs the
  call, or the one that passes the object on, only sometimes.
  """
  @type site :: %{
          optional(:possible) => true,
          optional(:guess) => String.t(),
          optional(:declared) => [String.t()],
          method: Element.t(),
          node: non_neg_integer() | nil,
          line: pos_integer() | nil,
          class: String.t() | nil,
          sure: boolean()
        }

  @doc "The context of `sites/4`."
  @spec context(Classes.t(), %{String.t() => [String.t()]}, %{String.t() => non_neg_integer()}) ::
          context()
  def context(java, callers, wrappers \\ %{}) do
    methods = for {_class, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}

    %{
      java: java,
      callers: callers,
      methods: methods,
      wrappers: wrappers,
      lambdas: false,
      below: Classes.concrete(java, :all),
      types_below: Classes.index_below(java),
      unread: Classes.unread(java)
    }
  end

  @doc """
  The context where a lambda or method reference counts as an object, too,
  whose class is given as the key of its function (`com.shop.Config#lambda$keys$0(…)…`).
  """
  @spec with_lambdas(context()) :: context()
  def with_lambdas(ctx), do: %{ctx | lambdas: true}

  @doc """
  The places where the argument at `index` of the call `node` (a `call`
  node of the `control_flow` of `method`, with its number as `at`) gets
  its object, sorted.
  """
  @spec sites(context(), Element.t(), map(), non_neg_integer()) :: [site()]
  def sites(ctx, method, node, index),
    do:
      ctx |> passed(method, node, index, {@max_callers, nil}, MapSet.new([method.id])) |> sorted()

  @doc """
  The objects in the array or collection that the call `node` of `method`
  is given as the argument at `index`, where the method builds it: in place
  (`List.of(new A(), new B())`, or the arguments of a method with a
  variable number of them) or with calls of `add`. For each, the places
  where it comes from (`sites/4`). An argument that is no such array or
  collection counts as one object.
  """
  @spec elements(context(), Element.t(), map(), non_neg_integer()) :: [[site()]]
  def elements(ctx, method, node, index) do
    given = origin(node, index)

    for origin <-
          with([] <- elements(given, method), [] <- added(given, method), do: [given]),
        do: sites(ctx, method, Map.put(node, "from", [origin]), 0)
  end

  # What the method adds one by one to the collection that it creates.
  defp added(%{"node" => _} = collection, method) do
    for %{"kind" => "call", "method" => "java.util." <> _ = key, "from" => [origin]} = call <-
          nodes(method),
        call["on"] == collection and String.contains?(key, "#add("),
        do: origin
  end

  defp added(_origin, _method), do: []

  @doc """
  The places where the call or method reference `node` of `method` gets the
  object that it takes as its first parameter: `sites/4` or `handed/3`.
  """
  @spec given(context(), Element.t(), map()) :: [site()]
  def given(ctx, method, %{"lambda" => true} = node), do: handed(ctx, method, node)
  def given(ctx, method, node), do: sites(ctx, method, node, 0)

  @doc """
  The objects that the call or method reference `node` of `method` is given
  (`given/3`), of the classes that count (`known?`), each at the place that
  decides it; and whether these are all.

      void store(Object o) { em.persist(o); }
      void order() { store(new Order()); }

  `type` is what the code before the call shows (`t:SdmapJavaArchive.ClassFile.argument/0`).
  If its class counts, the method decides it, and callers do not add to it.
  Else a place without a class has the first that counts of the types that
  the code declares, or else its `guess`.
  """
  @spec objects(
          context(),
          Element.t(),
          map() | nil,
          {:exact | :declared, String.t()} | nil,
          (String.t() -> as_boolean(term()))
        ) :: {[site()], boolean()}
  def objects(ctx, method, node, type, known?) do
    own =
      for {kind, class} <- [type], known?.(class), do: site(method, node, class, kind == :exact)

    given = if node, do: given(ctx, method, node), else: []

    found =
      for s <- given,
          own == [] or s.method.id == method.id,
          classes = [s.class | s[:declared] || []] ++ [s[:guess]],
          class = Enum.find(classes, &(&1 && known?.(&1))),
          do: %{s | class: class}

    all? = own != [] or (found != [] and length(found) == length(given))
    {Enum.uniq_by(own ++ found, &{&1.method.id, &1.line, &1.node, &1.class}), all?}
  end

  @doc """
  The places where the objects come from that the method reference `node`
  (a `call` node with `lambda` of `method`) is handed as its parameter:
  the elements of what `forEach` or `ifPresent` is called on with it.
  """
  @spec handed(context(), Element.t(), map()) :: [site()]
  def handed(ctx, method, node) do
    case received(ctx, method, node, 0, {@max_callers, nil}, MapSet.new([method.id])) ++
           kept(ctx, method, node) ++ ported(ctx, method, node) do
      [] -> [site(method, node, nil, false)]
      sites -> sorted(sites)
    end
  end

  # What the calls on a field hand the method reference `lambda` that
  # `method` stores there: their argument, where the call is made. Not
  # for sure: the field may hold something else by then.
  defp kept(ctx, method, lambda) do
    n = lambda["at"]

    for %{"kind" => "write", "field" => field, "value" => %{"node" => ^n}} <- nodes(method),
        m <- siblings(ctx, method),
        {%{"kind" => "call", "on" => %{"field" => ^field, "of" => %{"this" => true}} = on} = call,
         at} <- Enum.with_index(nodes(m)),
        not is_map_key(on, "in"),
        match?([_], call["from"]),
        site <- sites(ctx, m, Map.put(call, "at", at), 0),
        do: %{site | sure: false}
  end

  # The same where `method` returns it as an object of an interface of the source with this
  # one method: what the calls of that method pass. Another object may be behind them.
  defp ported(ctx, method, lambda) do
    n = lambda["at"]

    for %{"kind" => "return", "value" => %{"node" => ^n}} <- nodes(method),
        %{attributes: %{"kind" => "interface"}} = port <- [
          ctx.java.types[method.attributes["returns"]]
        ],
        [asked] <- [
          for(m <- Classes.methods(ctx.java, port), "abstract" in m.attributes["access"], do: m)
        ],
        {caller, %{} = call, _sure?} <- calls_of(ctx, [{asked, true}], MapSet.new()),
        site <- sites(ctx, caller, call, 0),
        do: %{site | sure: false}
  end

  # The methods of the class of `method`, or of the class above it that the
  # field of `this` names.
  defp siblings(ctx, method, field \\ %{}) do
    class = ctx.java.types[field["in"] || hd(String.split(method.key, "#"))]
    (class && Classes.methods(ctx.java, class)) || []
  end

  defp sorted(sites) do
    sites
    |> Enum.uniq()
    |> Enum.sort_by(&{&1.method.key, &1.line || 0, &1.class || "", &1.sure, &1.node})
  end

  @doc """
  The classes of the objects that `method` returns, as far as its code
  creates them, each with whether it is sure, sorted. With `elements?`,
  the classes of the elements of the array or collection it returns,
  where the method fills the array or the collection itself, builds it from
  its arguments (`List.of(new OrderPlaced())`), or returns a field that the class fills.
  """
  @spec returned(context(), Element.t(), boolean()) :: [{String.t(), boolean()}]
  def returned(ctx, %Element{} = method, elements?) do
    returns = for %{"kind" => "return", "value" => origin} <- nodes(method), do: origin
    one? = match?([origin] when not is_map_key(origin, "one_of"), returns)

    found =
      for origin <- returns,
          {origin, always?} <-
            if(elements?, do: held(ctx, origin, method), else: [{origin, true}]),
          values = values(origin, ctx, method, true),
          {:class, class, sure} <- values,
          do: {class, one? and always? and sure and match?([_], values)}

    fields =
      for origin <- returns,
          elements?,
          %{"field" => _, "of" => %{"this" => true}} = field <- [collection(origin, method)],
          class <- put(ctx, method, field, {{@max_callers, nil}, MapSet.new([method.id])}),
          do: {class, false}

    (found ++ fields)
    |> Enum.sort_by(fn {class, sure} -> {class, not sure} end)
    |> Enum.dedup_by(&elem(&1, 0))
  end

  @doc "Whether the node `at` of `method` runs whenever the method returns."
  @spec always?(Element.t(), non_neg_integer()) :: boolean()
  def always?(method, at),
    do: Dominators.dominates?(before(method), at, length(nodes(method)) - 1)

  @doc """
  Whether each call of `method` in the map passes as its argument at `index` an object on
  which one of the methods `keys` has surely been called before, where the caller holds it:

      Order o = new Order(); o.pay(); orders.save(o);
      orders.save(new Order().paid());   // `paid` returns `this`

  A constructor among the `keys` counts where the caller creates the object.
  """
  @spec called_before?(context(), Element.t(), non_neg_integer(), [String.t()]) :: boolean()
  def called_before?(ctx, method, index, keys) do
    calls = calls_of(ctx, [{method, true}], MapSet.new())

    calls != [] and
      Enum.all?(calls, fn {caller, call, _sure?} ->
        call != nil and called_on?(ctx, caller, call["at"], origin(call, index), keys)
      end)
  end

  defp called_on?(ctx, caller, at, %{"node" => _} = object, keys) do
    nodes = List.to_tuple(nodes(caller))
    object = itself(ctx, object, nodes, @max_steps)

    ready =
      for {%{"method" => key} = node, i} <- Enum.with_index(Tuple.to_list(nodes)),
          key in keys,
          (node["kind"] == "create" and object == %{"node" => i}) or
            (node["on"] != nil and itself(ctx, node["on"], nodes, @max_steps) == object),
          do: i

    before = if ready != [], do: before(caller)
    Enum.any?(ready, &Dominators.dominates?(before, &1, at))
  end

  defp called_on?(_ctx, _caller, _at, _origin, _keys), do: false

  # The object that a chain of calls which return `this` is made on.
  defp itself(ctx, %{"node" => n} = origin, nodes, steps) when steps > 0 do
    with %{"kind" => "call", "method" => key, "on" => %{} = on} <- elem(nodes, n),
         %Element{} = called <- Classes.method(ctx.java, key),
         [_ | _] = returned <- for(%{"kind" => "return"} = r <- nodes(called), do: r["value"]),
         true <- Enum.all?(returned, &(&1 == %{"this" => true})),
         do: itself(ctx, on, nodes, steps - 1),
         else: (_ -> origin)
  end

  defp itself(_ctx, origin, _nodes, _steps), do: origin

  # Where the elements of an array or a collection come from, each with whether it is always
  # among them once the method returns.
  defp held(ctx, origin, method) do
    case elements(origin, method) do
      [] -> filled(ctx, origin, method, length(nodes(method)) - 1)
      origins -> Enum.map(origins, &{&1, true})
    end
  end

  # The objects that the `jar` analyzer knows to be in what the node of `origin` gives, each
  # with whether a call that puts it in runs on every way to the node `at`.
  defp filled(ctx, %{"node" => n}, method, at) do
    nodes = List.to_tuple(nodes(method))

    case n < tuple_size(nodes) and elem(nodes, n) do
      %{"objects" => [object | _] = objects} = node when not is_map_key(object, "at") ->
        always? = always_put(node, objects, method, at)
        Enum.map(objects, &{made(ctx, &1, nodes), always?.(&1)})

      _ ->
        []
    end
  end

  defp filled(_ctx, _origin, _method, _at), do: []

  # The class of an object that the method creates: looked up once for all in a list.
  defp made(%{wrappers: wrappers}, %{"node" => n} = object, nodes) do
    case elem(nodes, n) do
      %{"kind" => "create", "class" => class} when not is_map_key(wrappers, class) ->
        %{"class" => class}

      _ ->
        object
    end
  end

  defp made(_ctx, object, _nodes), do: object

  defp always_put(node, objects, method, at) do
    if called(node["method"] || "") in @supplying do
      fn _object -> match?([_], objects) end
    else
      puts =
        for {%{"kind" => "call", "method" => key, "from" => [_ | _] = from}, i} <-
              Enum.with_index(nodes(method)),
            key =~ @putting,
            do: {List.last(from), i}

      puts = Enum.group_by(puts, &elem(&1, 0), &elem(&1, 1))
      before = if puts != %{}, do: before(method)
      fn object -> Enum.any?(puts[object] || [], &Dominators.dominates?(before, &1, at)) end
    end
  end

  # What runs before each node of a method on every way to it.
  defp before(method) do
    flow = method.attributes["control_flow"]
    steps = for %{"from" => from, "to" => to} <- flow["edges"] || [], do: {from, to}

    caught =
      for %{"nodes" => nodes, "handler" => handler} <- flow["regions"] || [],
          i <- nodes,
          do: {i, handler}

    (steps ++ caught) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Dominators.tree(0)
  end

  defp called(key), do: key |> String.split("(", parts: 2) |> hd()

  # Where the elements of an array or a collection come from, if the
  # method builds it in place.
  defp elements(%{"computed" => origins}, _method), do: origins

  defp elements(%{"one_of" => origins}, method),
    do: Enum.flat_map(origins, &elements(&1, method))

  defp elements(%{"node" => n}, method) do
    with %{"kind" => "call", "method" => key, "from" => from} <- Enum.at(nodes(method), n),
         true <- called(key) in @collecting do
      # Many arguments reach the call as one array.
      Enum.flat_map(from, &Map.get(&1 || %{}, "computed", [&1]))
    else
      _ -> []
    end
  end

  defp elements(_origin, _method), do: []

  defp passed(ctx, method, node, index, depth, seen),
    do: node |> origin(index) |> placed(ctx, method, node, depth, seen)

  defp placed(origin, ctx, method, node, depth, seen) do
    values = values(origin, ctx, method, true)
    sure = match?([{:class, _, true}], values)

    Enum.flat_map(values, fn
      {:class, class, _} -> [site(method, node, class, sure)]
      {:guess, class} -> [method |> site(node, nil, false) |> Map.put(:guess, class)]
      {:parameter, i} -> from_callers(ctx, method, node, i, depth, seen, &passed/6)
      {:supplied, i} -> from_callers(ctx, method, node, i, depth, seen, &supplied/6)
      {:taken, from} -> taken(ctx, method, node, from, depth, seen)
      :unknown -> [site(method, node, nil, false)]
    end)
    |> declared(declared_type(origin, method))
  end

  # An object taken out of the collection `from`: an element of it. Of a
  # field, and of what a method of the map returns, the code shows what
  # may be in it, never for sure.
  defp taken(ctx, method, node, from, depth, seen) do
    case held(ctx, method, from, {depth, seen}, true) do
      nil -> elements_placed(collection(from, method), ctx, method, node, depth, seen)
      [] -> [site(method, node, nil, false)]
      classes -> for class <- classes, do: site(method, node, class, false)
    end
  end

  # The classes of the objects that the collection `origin` of `method`
  # may hold: for a field of the class, what its methods put into it; for
  # the result of a method of the map (one level down), what the field
  # that it returns may hold and what it builds in place. `nil` for any
  # other collection.
  defp held(ctx, method, origin, limits, deeper?) do
    case collection(origin, method) do
      %{"field" => _, "of" => %{"this" => true}} = field ->
        put(ctx, method, field, limits)

      %{"node" => n} = made ->
        held_by(ctx, method, {made, Enum.at(nodes(method), n)}, limits, deeper?)

      _ ->
        nil
    end
  end

  # What the method puts into a collection that it makes, or what a method of the map gives.
  defp held_by(
         ctx,
         method,
         {made, %{"kind" => "create", "class" => "java.util." <> _} = node},
         limits,
         _
       )
       when not is_map_key(node, "objects"),
       do: put_in_it(ctx, [method], made, limits)

  defp held_by(ctx, _method, {_made, node}, limits, true), do: handed_out(ctx, node, limits)
  defp held_by(_ctx, _method, _made, _limits, false), do: nil

  defp handed_out(ctx, %{"kind" => "call", "method" => key}, limits) do
    with %Element{} = callee <- Classes.method(ctx.java, key) do
      fields =
        for %{"kind" => "return", "value" => value} <- nodes(callee),
            class <- held(ctx, callee, value, limits, false) || [],
            do: class

      Enum.uniq(fields ++ for({class, _} <- returned(ctx, callee, true), do: class))
    end
  end

  defp handed_out(_ctx, _node, _limits), do: nil

  # The classes of what surely is in the collection that a call of a method of the map gives.
  defp surely_returned(ctx, method, %{"node" => n}) do
    with %{"kind" => "call", "method" => key} = call <- Enum.at(nodes(method), n),
         %Element{} = callee <- Classes.method(ctx.java, key),
         false <- other_run?(ctx, call),
         do: for({class, true} <- returned(ctx, callee, true), do: class),
         else: (_ -> [])
  end

  defp surely_returned(_ctx, _method, _origin), do: []

  # What the methods of the class of `method` put into its field.
  defp put(ctx, method, field, limits),
    do: put_in_it(ctx, siblings(ctx, method, field), Map.delete(field, "in"), limits)

  defp put_in_it(ctx, methods, own, {depth, seen}) do
    for m <- methods,
        {node, at} <- Enum.with_index(nodes(m)),
        {next, value} <- putting(node, own),
        node = Map.put(node, "at", at),
        %{class: class} <- next.(value, ctx, m, node, depth, MapSet.put(seen, m.id)),
        class != nil,
        uniq: true,
        do: class
  end

  # The value that a node puts into the collection in `field`, or writes there as one.
  defp putting(
         %{"kind" => "call", "on" => field, "method" => key, "from" => [_ | _] = from},
         field
       ) do
    cond do
      key =~ "#addAll(" -> [{&elements_placed/6, List.last(from)}]
      key =~ @putting -> [{&placed/6, List.last(from)}]
      true -> []
    end
  end

  defp putting(%{"kind" => "write", "field" => name, "value" => %{"parameter" => _} = value}, %{
         "field" => name
       }),
       do: [{&elements_placed/6, value}]

  defp putting(_node, _field), do: []

  # The collection behind an iterator or a copy of it.
  defp collection(%{"node" => n} = origin, method) do
    case Enum.at(nodes(method), n) do
      %{"kind" => "create", "class" => "java.util." <> _, "from" => [copied]} ->
        collection(copied, method)

      %{"kind" => "call", "method" => key} = call ->
        if key =~ @copying,
          do: collection(call["on"] || List.first(call["from"] || []), method),
          else: origin

      _ ->
        origin
    end
  end

  defp collection(origin, _method), do: origin

  # The same for an argument whose elements count (a collection that is
  # iterated): where they come from, each of them for sure.
  defp contained(ctx, method, node, index, depth, seen),
    do: node |> origin(index) |> elements_placed(ctx, method, node, depth, seen)

  defp elements_placed(%{"parameter" => i}, ctx, method, node, depth, seen),
    do:
      ctx
      |> from_callers(method, node, i, depth, seen, &contained/6)
      |> declared(element_type(%{"parameter" => i}, ctx, method))

  defp elements_placed(%{"one_of" => origins}, ctx, method, node, depth, seen) do
    origins
    |> Enum.flat_map(&elements_placed(&1, ctx, method, node, depth, seen))
    |> Enum.map(&%{&1 | sure: false})
  end

  defp elements_placed(origin, ctx, method, node, depth, seen) do
    case elements(origin, method) do
      [] -> filled_placed(origin, ctx, method, node, depth, seen)
      origins -> Enum.flat_map(origins, &placed(&1, ctx, method, node, depth, seen))
    end
  end

  defp filled_placed(origin, ctx, method, node, depth, seen) do
    case filled(ctx, origin, method, node["at"]) do
      [] ->
        classes = held(ctx, method, origin, {depth, seen}, true) || []
        sure = surely_returned(ctx, method, collection(origin, method))
        found = for class <- classes, do: site(method, node, class, class in sure)
        found = if found == [], do: [site(method, node, nil, false)], else: found
        declared(found, element_type(origin, ctx, method))

      found ->
        for {object, always?} <- found,
            site <- placed(object, ctx, method, node, depth, seen),
            do: %{site | sure: site.sure and always?}
    end
  end

  # What the lambda or method reference `lambda` of `method` is handed by
  # the calls that iterate with it: the elements of what they are called on.
  defp iterations(ctx, method, lambda, depth, seen) do
    n = lambda["at"]

    for {%{"kind" => "call", "method" => key, "from" => [%{"node" => ^n}], "on" => on} = call, at} <-
          Enum.with_index(nodes(method)),
        key =~ @iterating,
        site <- elements_placed(on, ctx, method, Map.put(call, "at", at), depth, seen),
        do: site
  end

  # What `method` passes where it calls the lambda itself (`sink.accept(event)`), and what
  # a method of the map passes that gets it as a parameter. The place is the call in `method`.
  defp applied(ctx, method, lambda, index, depth, seen) do
    given = %{"node" => lambda["at"]}

    for {%{"kind" => "call"} = call, at} <- Enum.with_index(nodes(method)),
        call = Map.put(call, "at", at),
        site <- calling(ctx, method, call, {given, index}, depth, seen),
        do: site
  end

  defp calling(ctx, method, %{"on" => on} = call, {on, index}, depth, seen) do
    if length(call["from"] || []) > index and not (called(call["method"] || "") =~ @combining),
      do: passed(ctx, method, call, index, depth, seen),
      else: []
  end

  defp calling(
         ctx,
         method,
         %{"method" => key, "from" => from} = call,
         {given, index},
         depth,
         seen
       )
       when is_binary(key) and not is_map_key(call, "lambda") do
    for i <- positions(from, given),
        %Element{} = callee <- [Classes.method(ctx.java, key)],
        value <- run_with(ctx, callee, {i, index}, [method.id]),
        site <- told(value, ctx, method, call, depth, seen),
        do: site
  end

  defp calling(_ctx, _method, _call, _lambda, _depth, _seen), do: []

  defp positions(from, given), do: for({^given, i} <- Enum.with_index(from), do: i)

  # What a method passes at `index` where it calls its parameter `i`, or passes that on,
  # each with whether it always does.
  defp run_with(ctx, callee, {i, index}, seen) do
    if callee.id in seen or length(seen) > @max_steps do
      []
    else
      given = %{"parameter" => i}

      for {%{"kind" => "call"} = call, at} <- Enum.with_index(nodes(callee)),
          {value, sure?} <- ran(ctx, call, {given, index}, [callee.id | seen]),
          do: {value, sure? and always?(callee, at)}
    end
  end

  defp ran(ctx, %{"on" => on, "from" => [_ | _]} = call, {on, index}, seen) do
    callee = ctx.methods[hd(seen)]

    call
    |> origin(index)
    |> values(ctx, callee, true)
    |> Enum.flat_map(fn
      {:taken, from} -> ran_with_elements(ctx, callee, from)
      value -> [{value, true}]
    end)
  end

  defp ran(
         ctx,
         %{"method" => "java.util." <> _ = key, "from" => [given], "on" => on},
         {given, 0},
         seen
       ) do
    callee = ctx.methods[hd(seen)]
    if key =~ @iterating, do: ran_with_elements(ctx, callee, on), else: []
  end

  defp ran(ctx, %{"method" => key, "from" => from} = call, {given, index}, seen)
       when is_binary(key) and not is_map_key(call, "lambda") do
    for at <- positions(from, given),
        %Element{} = next <- [Classes.method(ctx.java, key)],
        {value, sure?} <- run_with(ctx, next, {at, index}, seen),
        do: {passed_back(value, call), sure? and not other_run?(ctx, call)}
  end

  defp ran(_ctx, _call, _lambda, _seen), do: []

  # What may be in a collection of the method: nothing tells that it surely is.
  defp ran_with_elements(ctx, callee, collection) do
    case held(ctx, callee, collection, {{@max_callers, nil}, MapSet.new([callee.id])}, true) do
      [_ | _] = classes -> for class <- classes, do: {{:class, class, false}, false}
      _ -> [{:unknown, false}]
    end
  end

  # A parameter of the called method is what the call passes for it.
  defp passed_back({:parameter, i}, call) do
    case origin(call, i) do
      %{"parameter" => outer} -> {:parameter, outer}
      _ -> :unknown
    end
  end

  defp passed_back(value, _call), do: value

  defp told({{:class, class, sure}, sure?}, ctx, method, call, _depth, _seen),
    do: [site(method, call, class, sure and sure? and not other_run?(ctx, call))]

  defp told({{:parameter, i}, sure?}, ctx, method, call, depth, seen) do
    for s <- passed(ctx, method, call, i, depth, seen),
        do: %{s | sure: s.sure and sure? and not other_run?(ctx, call)}
  end

  defp told(_value, _ctx, method, call, _depth, _seen), do: [site(method, call, nil, false)]

  defp other_run?(ctx, call), do: call["dispatch"] == true and other?(ctx, call["method"])

  # What the parameter `index` of a method gets where `caller` hands the
  # method out as `lambda`: a value the lambda captures (the first
  # parameters; `this` is none of them), or, as the parameter after those,
  # what the lambda is handed.
  defp behind(ctx, caller, lambda, {method, index}, depth, seen, next) do
    static? = "static" in Map.get(method.attributes, "access", [])
    this = if is_map_key(lambda, "on") or static?, do: 0, else: 1
    captured = length(Map.get(lambda, "from", [])) - this

    if index < captured,
      do: next.(ctx, caller, lambda, index + this, depth, seen),
      else: received(ctx, caller, lambda, index - captured, depth, seen)
  end

  # What the call that gets the lambda hands it as its parameter `index`: an element of what
  # `forEach` is called on, or a value that the `jar` analyzer knows.
  defp received(ctx, method, lambda, index, depth, seen) do
    iterated =
      if(index == 0, do: iterations(ctx, method, lambda, depth, seen), else: []) ++
        applied(ctx, method, lambda, index, depth, seen)

    case {iterated, Enum.at(lambda["receives"] || [], index)} do
      {[], %{} = value} ->
        case filled(ctx, value, method, lambda["at"]) do
          [] -> placed(value, ctx, method, lambda, depth, seen)
          _ -> filled_placed(value, ctx, method, lambda, depth, seen)
        end

      _ ->
        iterated
    end
  end

  # The same for an argument that is called (`supplier.get()`): what the
  # lambda or method reference passed there returns.
  defp supplied(ctx, method, node, index, depth, seen) do
    case origin(node, index) do
      %{"parameter" => i} ->
        from_callers(ctx, method, node, i, depth, seen, &supplied/6)

      %{"node" => n} ->
        values = method |> nodes() |> Enum.at(n) |> lambda(ctx)
        for value <- values, do: site(method, node, class_of(value), match?([_], values))

      _ ->
        [site(method, node, nil, false)]
    end
  end

  defp class_of({:class, class, _}), do: class
  defp class_of(_value), do: nil

  defp lambda(%{"kind" => "call", "lambda" => true, "method" => key}, ctx) do
    case String.split(key, "#<init>(", parts: 2) do
      [class, _] -> [{:class, class, true}]
      _ -> returned(ctx, key)
    end
  end

  defp lambda(_node, _ctx), do: [:unknown]

  # What the callers of `method` pass as its parameter `index`, found by
  # `next`. Without a caller in the map, the method is the place.
  defp from_callers(ctx, method, node, index, {levels, room}, seen, next) do
    # The method, and those further up, which a call may name instead.
    targets = [{method, true} | Enum.map(Classes.overridden(ctx.java, method), &{&1, false})]
    calls = if levels > 0, do: calls_of(ctx, targets, seen), else: []
    open = [site(method, node, nil, false)]
    # What is left of `@max_wide` for the levels above these callers; the
    # callers of the method itself (no `room` yet) do not count.
    left = if room, do: div(room, max(length(calls), 1)), else: @max_wide

    if calls == [] or left == 0 do
      open
    else
      at = {method, index, open}

      calls
      |> Enum.flat_map(&from_caller(ctx, &1, at, {levels - 1, left}, seen, next))
      |> sometimes(method, node)
    end
  end

  # What callers pass is `possible` where the method runs the node only sometimes.
  defp sometimes(found, method, %{"at" => at}) do
    if always?(method, at), do: found, else: Enum.map(found, &possible(&1, method))
  end

  defp sometimes(found, _method, _node), do: found

  defp possible(%{method: %{id: id}} = site, %{id: id}), do: site
  defp possible(site, _method), do: Map.put(site, :possible, true)

  # What one caller passes at one call: found by `next`, or, where the
  # caller hands the method out as a lambda or a method reference, by what
  # that is handed. The method stays the place where that finds nothing.
  defp from_caller(_ctx, {_caller, nil, _sure?}, {_method, _index, open}, _depth, _seen, _next),
    do: open

  defp from_caller(ctx, {caller, call, sure?}, {method, index, open}, depth, seen, next) do
    seen = MapSet.put(seen, caller.id)

    found =
      if call["lambda"],
        do: behind(ctx, caller, call, {method, index}, depth, seen, next),
        else: next.(ctx, caller, call, index, depth, seen)

    if found == [], do: open, else: Enum.map(found, &%{&1 | sure: &1.sure and sure?})
  end

  # The calls of the targets by the methods that the map has as their
  # callers: the calling method, its call node and whether the call surely
  # reaches the method (it names the method itself, or no other is above).
  # The node is `nil` where the caller's control flow shows no call: a
  # call behind its cut, or no code.
  defp calls_of(ctx, targets, seen) do
    own = Map.new(targets, fn {m, own?} -> {m.key, own? or tl(targets) == []} end)
    ids = Enum.flat_map(targets, fn {m, _} -> Map.get(ctx.callers, m.id, []) end)

    for id <- ids |> Enum.uniq() |> Enum.sort(),
        not MapSet.member?(seen, id),
        caller = ctx.methods[id],
        call <- calls_in(caller, own),
        do: {caller, call, call != nil and own[call["method"]]}
  end

  defp calls_in(caller, keys) do
    found =
      for {%{"kind" => kind, "method" => key} = call, at} <-
            ControlFlow.numbered(caller.attributes["control_flow"]),
          kind in ["call", "create"] and is_map_key(keys, key),
          do: Map.put(call, "at", at)

    if found == [], do: [nil], else: found
  end

  # What a value of a method is: classes of objects, each with whether it
  # is sure, parameters, results of calls on parameters, objects taken
  # out of a collection, or unknown.
  defp values(%{"one_of" => origins}, ctx, method, deeper?),
    do: origins |> Enum.flat_map(&values(&1, ctx, method, deeper?)) |> Enum.uniq()

  defp values(%{"parameter" => i}, _ctx, _method, _deeper?), do: [{:parameter, i}]

  # An object that another method makes (`objects`).
  defp values(%{"class" => class}, _ctx, _method, _deeper?), do: [{:class, class, true}]

  # A string constant is a `String`.
  defp values(%{"constant" => "\"" <> _}, _ctx, _method, _deeper?),
    do: [{:class, "java.lang.String", true}]

  # A field of the object holds, as a heuristic, the objects of classes of
  # the map that the methods of its class create and store there.
  defp values(%{"field" => field, "of" => %{"this" => true}} = value, ctx, method, deeper?)
       when deeper? in [true, :fields] do
    stored =
      for m <- siblings(ctx, method, value),
          %{"kind" => "write", "field" => ^field, "value" => value} <- nodes(m),
          {:class, class, _sure} <- values(value, ctx, m, false),
          is_map_key(ctx.java.types, class),
          uniq: true,
          do: {:class, class, false}

    if stored == [], do: [:unknown], else: stored
  end

  # An object of a wrapper stands for what its constructor is given.
  defp values(%{"node" => n}, ctx, method, deeper?) do
    node = method |> nodes() |> Enum.at(n)

    with %{"kind" => "create", "class" => class, "from" => from} <- node,
         {:ok, index} <- Map.fetch(ctx.wrappers, class),
         {:ok, wrapped} <- Enum.fetch(from, index) do
      values(wrapped, ctx, method, deeper?)
    else
      _ -> produced(node, ctx, method, deeper?)
    end
  end

  defp values(_origin, _ctx, _method, _deeper?), do: [:unknown]

  defp produced(%{"kind" => "create", "class" => class}, _ctx, _method, _deeper?),
    do: [{:class, class, true}]

  defp produced(%{"kind" => "call", "lambda" => true, "method" => key}, %{lambdas: true}, _, _),
    do: [{:class, key, true}]

  defp produced(%{"kind" => "call", "method" => key} = call, ctx, method, deeper?)
       when not is_map_key(call, "lambda") do
    case {Classes.method(ctx.java, key), call["on"], key =~ @taking} do
      {nil, on, true} when on != nil ->
        [{:taken, on}]

      {nil, %{"parameter" => i}, _taking?} ->
        [{:supplied, i}]

      {%Element{}, _on, _taking?} when deeper? == true ->
        ctx |> returned(key) |> Enum.map(&unsure(&1, call["dispatch"] && other?(ctx, key)))

      _ ->
        [:unknown]
    end
    |> guessed(call, ctx, method)
  end

  defp produced(_node, _ctx, _method, _deeper?), do: [:unknown]

  # A result that the code says nothing about, of a call that is given one
  # class object (`mapper.map(source, OrderPlaced.class)`), or that is made on what
  # such a call gives (`em.createQuery(text, Order.class).getSingleResult()`): a guess,
  # where one class of the map has the name that the source writes there.
  defp guessed([:unknown], call, ctx, method) do
    with name when name != nil <- named_class(call, method, @max_steps),
         [class] <- for({key, _} <- ctx.java.types, simple(key) <> ".class" == name, do: key) do
      [{:guess, class}]
    else
      _ -> [:unknown]
    end
  end

  defp guessed(values, _call, _ctx, _method), do: values

  defp named_class(call, method, steps) do
    names =
      for a when is_binary(a) <- call["arguments"] || [], String.ends_with?(a, ".class"), do: a

    case {names, call} do
      {[name], _} ->
        name

      {[], %{"on" => %{"node" => n}, "method" => key}} when steps > 0 ->
        with %{"kind" => "call"} = before <- method |> nodes() |> Enum.at(n),
             true <- steps < @max_steps or String.ends_with?(key, ")Ljava/lang/Object;"),
             do: named_class(before, method, steps - 1),
             else: (_ -> nil)

      _ ->
        nil
    end
  end

  defp simple(key), do: ClassName.short(key)

  # Whether a dispatched call may reach another method than the one it names, or, of one
  # without code, more than one.
  defp other?(ctx, key) do
    [owner, signature] = String.split(key, "#", parts: 2)
    below = Map.get(ctx.below, owner, [])
    run = &Classes.runs(ctx.java, &1, signature, :all)

    Hierarchy.more_below?(ctx.unread, owner, ctx.java.types) or
      match?([_, _ | _], Enum.take(below, @max_below + 1) |> Enum.uniq_by(run)) or
      length(below) > @max_below
  end

  defp unsure({:class, class, _}, true), do: {:class, class, false}
  defp unsure(value, _dispatch?), do: value

  # What a method of the map returns, as far as it creates it; a method
  # without code (abstract, or of an interface), what the methods that
  # implement it in the classes below return.
  defp returned(ctx, key) do
    with %Element{} = method <- Classes.method(ctx.java, key),
         [_ | _] = found <-
           for(
             m <- Classes.bodies(ctx.java, ctx.types_below, method),
             %{"kind" => "return", "value" => origin} <- nodes(m),
             value <- values(origin, ctx, m, :fields),
             uniq: true,
             do: if(match?({:class, _, _}, value), do: value, else: :unknown)
           ) do
      found
    else
      _ -> [:unknown]
    end
  end

  # The places without a class, with one more type that the code declares
  # for what is passed.
  defp declared(sites, nil), do: sites

  defp declared(sites, type) do
    for s <- sites do
      if s.class, do: s, else: Map.update(s, :declared, [type], &Enum.uniq(&1 ++ [type]))
    end
  end

  defp declared_type(%{"parameter" => i}, method),
    do: Enum.at(method.attributes["parameters"] || [], i)

  defp declared_type(%{"node" => n}, method) do
    nodes = nodes(method)

    case {Enum.at(nodes, n), n > 0 && Enum.at(nodes, n - 1)} do
      # `for (Order o : orders)`: the loop, then the `next()` of its iterator.
      {_next, %{"for_each" => %{"element" => type}}} -> type
      {%{"kind" => "call", "method" => key}, _} -> returns(key)
      _ -> nil
    end
  end

  defp declared_type(_origin, _method), do: nil

  # The type of the elements that the code declares for a collection: the
  # one argument of its generic type (`List<Order>`).
  defp element_type(origin, ctx, method) do
    with type when is_binary(type) <- generic_type(origin, ctx, method),
         [_, element] <- Regex.run(~r/<(?:\? extends )?([\w.$]+)(?:<.*>)?>$/, type),
         do: element,
         else: (_ -> nil)
  end

  defp generic_type(%{"parameter" => i}, _ctx, method),
    do: Enum.at(method.attributes["generic_parameters"] || [], i)

  defp generic_type(%{"field" => name, "of" => %{"this" => true}} = value, ctx, method) do
    class = ctx.java.types[value["in"] || hd(String.split(method.key, "#"))]
    fields = (class && class.attributes["fields"]) || []
    Enum.find_value(fields, &if(&1["name"] == name, do: &1["generic_type"]))
  end

  defp generic_type(%{"node" => n}, ctx, method) do
    with %{"kind" => "call", "method" => key} <- Enum.at(nodes(method), n),
         %Element{} = callee <- Classes.method(ctx.java, key),
         do: callee.attributes["generic_returns"],
         else: (_ -> nil)
  end

  defp generic_type(_origin, _ctx, _method), do: nil

  defp returns(key) do
    with [_, descriptor] <- String.split(key, ")", parts: 2),
         [class] <- Descriptor.classes(descriptor),
         do: class,
         else: (_ -> nil)
  end

  defp origin(node, index), do: node |> Map.get("from", []) |> Enum.at(index)

  defp nodes(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}) when is_list(nodes),
    do: nodes

  defp nodes(_method), do: []

  defp site(method, node, class, sure) do
    line = if is_integer(node["line"]) and node["line"] > 0, do: node["line"]
    %{method: method, node: node["at"], line: line, class: class, sure: sure and class != nil}
  end
end
