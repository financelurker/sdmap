# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Events do
  @moduledoc """
  Spring application events: the methods that listen to them and the
  methods that publish them, each with the event class.

  Listeners (`listeners/2`):

    * a method annotated with `@EventListener` listens to the classes of its
      `classes` (or `value`) attribute, or else to the type of its only
      parameter;
    * so does a method annotated with `@TransactionalEventListener`, which
      runs in the `phase` of the publisher's transaction (`AFTER_COMMIT` if
      none is given), and with Spring Modulith's `@ApplicationModuleListener`,
      which runs after the commit, asynchronously;
    * `onApplicationEvent` of a class that implements `ApplicationListener`
      (not the bridge method the compiler adds) listens to the type of its
      parameter;
    * as in Spring, the annotation may sit on the method that the listener
      overrides or implements, in a super class or an interface: the
      listener is the method that runs, never an abstract one. Where the
      method above takes a type parameter of its class, the compiler adds
      a bridge method below; the listener is the method it stands for;
    * a `@Bean` method whose generic return type is `ApplicationListener<X>`
      and that returns a lambda or a method reference (the `lambda` node
      that its `control_flow` returns) makes the method behind it, the
      body of the lambda or the referenced method, a listener of `X`; so
      does one that returns `ApplicationListener.forPayload(...)` of a
      lambda or a method reference;
    * a lambda or a method reference that the code hands to
      `addApplicationListener` (of a context or a multicaster) makes the
      method behind it a listener of the class of its last parameter;
    * an annotation of the application's own that is composed of one of
      the listener annotations hands on the classes of its attributes
      with `@AliasFor(annotation = ..., attribute = "classes")` (or
      `value`; without `attribute`, the attribute's own name counts).

  Listeners that decide in code (`SmartApplicationListener`,
  `GenericApplicationListener`) come from `deciding_listeners/3`.

  A parameter `PayloadApplicationEvent<X>` (its generic type, see the
  method attribute `generic_parameters`) listens to the payload class `X`.
  A parameter that is a type parameter of the listener's class
  (`Handler<T>` with `handle(T)`, also as `PayloadApplicationEvent<T>`)
  listens to the classes that bind it: the concrete classes below
  (`OrderHandler extends Handler<OrderPlaced>`) and the `@Bean` methods
  that declare the listener (by the return type `Handler<OrderPlaced>`,
  or by `ApplicationListener<OrderPlaced>` where the method creates the
  class); or to its bound if nothing does.

  Any class can be an event type, also `Object` or `ApplicationEvent`,
  which receive every event.

  A listener is synchronous (it runs in the publisher's thread, before
  publishing returns) unless it is transactional or annotated with
  `@Async`, on the method or its class. The `condition` of the annotation
  is kept as written.

  Publishers (`publishers/4`):

    * a call of `publishEvent` on an `ApplicationEventPublisher` or an
      application context, or of `multicastEvent` on an
      `ApplicationEventMulticaster`, publishes its first argument. The
      event class is the class of the object where it comes from
      (`SdmapJavaFlow`): exact for
      `publishEvent(new OrderPlaced(...))`, a heuristic for one of several
      classes. A method that publishes its parameter (a publisher of the
      application's own) publishes nothing itself: each method that calls
      it publishes what it passes, at the line of its call. A method
      reference to a publishing method (`events::publishEvent`) publishes
      what it is handed: the elements of what `forEach` or `ifPresent` is
      called on with it, or, where the method stores it in a field of
      its class, as a heuristic what the calls on that field pass
      (`SdmapJavaFlow.handed/3`). An event
      taken out of a collection in a field has, as a heuristic, the
      classes of what the class puts into the field, and an event read
      from a field the classes of the map that the methods of the class
      create and store there. Where that
      gives no class, the event class is, as a heuristic, the declared type
      of the argument from the bytecode before the call
      (`SdmapJavaArchive.ClassFile`, option `arguments`), which an event of
      a class below it may have too (`below`). A call whose argument has no
      type, or only `Object`, `ApplicationEvent` or `ApplicationEvent`'s
      own super types, is returned as unresolved, with its line;
    * a method with `@EventListener` (or the other listener annotations)
      that returns a value publishes it as a new event: a heuristic for the
      declared return type; for an array, or a `Collection`, `List` or
      `Set` with a type argument (`generic_returns`), the element type, as
      Spring publishes each element; for a `CompletableFuture`, a
      `CompletionStage`, a `Mono` or a `Flux`, what it yields. Where that
      type says nothing (`Object`, `List<Object>`), the classes of the
      objects, or of the elements, that the code of the method creates and
      returns (`SdmapJavaFlow.returned/3`). Other generic
      containers, `void` and `Void` publish nothing;
    * Spring Data publishes the domain events of an aggregate when it is
      saved or deleted through its repository: the methods of the
      repository whose name starts with `save` or is `delete`, `deleteAll`,
      `deleteInBatch` or `deleteAllInBatch`, with one parameter (as
      `EventPublishingRepositoryProxyPostProcessor` decides), publish the
      classes that the aggregate class, or a class above it, hands to
      `registerEvent` or `andEvent` (found as for `publishEvent`), and the
      return or element type of its method with `@DomainEvents`. Always a
      heuristic: which events an instance holds depends on what was called
      on it before;
    * Spring Data JDBC publishes the lifecycle events of an aggregate when
      a repository saves, deletes or reads it (`lifecycle/3`), each with
      the aggregate, `AfterSaveEvent<X>`. A listener that names the
      aggregate, also below `AbstractRelationalEventListener<X>`, listens
      to that event, and so does the method of an entity callback of the
      same name (`AfterSaveCallback<X>`).

  Nothing is executed.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapSpring.{Beans, Data, Java, Libraries}

  @event_listener "org.springframework.context.event.EventListener"
  @transactional "org.springframework.transaction.event.TransactionalEventListener"
  @module_listener "org.springframework.modulith.events.ApplicationModuleListener"
  @listener_annotations [@event_listener, @transactional, @module_listener]
  @async "org.springframework.scheduling.annotation.Async"
  @application_listener "org.springframework.context.ApplicationListener"
  @alias_for "org.springframework.core.annotation.AliasFor"
  @bean "org.springframework.context.annotation.Bean"
  @aggregate_root "org.springframework.data.domain.AbstractAggregateRoot"
  @domain_events "org.springframework.data.domain.DomainEvents"

  @publishers [
    "org.springframework.context.ApplicationEventPublisher",
    "org.springframework.context.ApplicationContext",
    "org.springframework.context.ConfigurableApplicationContext",
    "org.springframework.context.support.AbstractApplicationContext",
    "org.springframework.context.support.GenericApplicationContext",
    "org.springframework.web.context.WebApplicationContext",
    "org.springframework.web.context.ConfigurableWebApplicationContext"
  ]
  @multicasters [
    "org.springframework.context.event.ApplicationEventMulticaster",
    "org.springframework.context.event.AbstractApplicationEventMulticaster",
    "org.springframework.context.event.SimpleApplicationEventMulticaster"
  ]
  @targets for(p <- @publishers, do: {p, "publishEvent"}) ++
             for(m <- @multicasters, do: {m, "multicastEvent"})

  # Types that say nothing about which event is published.
  @unspecific [
    "java.lang.Object",
    "org.springframework.context.ApplicationEvent",
    "java.util.EventObject",
    "java.io.Serializable"
  ]

  @primitives ~w(boolean byte char short int long float double void)

  # Spring publishes each element of a returned array or collection, and
  # what a returned future or reactive type yields.
  @collections ~w(java.util.Collection java.util.List java.util.Set)
  @yielding ~w(java.util.concurrent.CompletableFuture java.util.concurrent.CompletionStage
               reactor.core.publisher.Flux reactor.core.publisher.Mono)

  @payload "org.springframework.context.PayloadApplicationEvent"
  # An event that the code wraps itself stands for its payload:
  # `new PayloadApplicationEvent<>(source, payload)`.
  @wrappers %{@payload => 1}
  @relational "org.springframework.data.relational.core.mapping.event."
  @relational_listener @relational <> "AbstractRelationalEventListener"
  @jdbc_query "org.springframework.data.jdbc.repository.query.Query"
  @deleting ~w(delete deleteById deleteAll deleteAllById)

  @typedoc """
  A listener: the event class it listens to, the method, whether it runs
  in the publisher's thread before publishing returns, the transaction
  phase it runs in (lower case, such as `after_commit`) and the condition
  as written. `callback` marks an entity callback of Spring Data, which
  hears an event but publishes nothing that it returns. `beans` are the
  classes of the beans the method runs on, where it is inherited.
  """
  @type listener :: %{
          required(:event) => String.t(),
          required(:method) => SdmapSdk.Element.t(),
          required(:synchronous) => boolean(),
          required(:phase) => String.t() | nil,
          required(:condition) => String.t() | nil,
          required(:heuristic) => boolean(),
          optional(:callback) => true,
          optional(:beans) => [String.t()] | nil
        }

  @typedoc """
  A publisher: the event class, the publishing method, whether the class
  was found by a heuristic, whether it is a declared type, so that the
  event may be of a class below it, and the source line of the call (`nil`
  for a listener's return value, or where the line is not known).
  """
  @type publisher :: %{
          event: String.t(),
          method: SdmapSdk.Element.t(),
          heuristic: boolean(),
          below: boolean(),
          line: pos_integer() | nil
        }

  @typedoc "A call of `publishEvent` whose event class is not known: the method and the line."
  @type unresolved :: {SdmapSdk.Element.t(), pos_integer() | nil}

  @doc "The event listeners among the methods of `classes`, sorted by event class and method key."
  @spec listeners(Java.t(), [SdmapSdk.Element.t()]) :: [listener()]
  def listeners(java, classes) do
    below = below(java)

    for class <- classes,
        above = annotated_above(java, class),
        m <- Java.methods(java, class),
        "abstract" not in access(m),
        listener <-
          annotated(java, class, m, above) ++
            implemented(java, class, m) ++
            handed_out(java, m) ++ added(java, m) ++ relational(java, class, m),
        uniq: true do
      listener
    end
    |> Enum.uniq_by(&{&1.event, &1.method.id})
    |> Enum.sort_by(&{&1.event, &1.method.key})
    |> Enum.map(&Map.put(&1, :beans, beans(java, below, &1.method)))
  end

  # The classes at or below each class, by its key, each as the list of the
  # class and its super classes.
  defp below(java) do
    chains = for class <- Java.classes(java), do: Java.super_classes(java, class)

    for(chain <- chains, base <- chain, do: {base.key, chain})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The keys of the classes of the beans that a listener method runs on,
  # sorted, where they are not just its own class: the classes with a
  # stereotype at or below its class that inherit the method. None for a
  # class with type parameters, whose beans may each hear another event.
  defp beans(java, below, m) do
    [own, signature] = String.split(m.key, "#", parts: 2)
    declares? = fn c -> Enum.any?(Java.methods(java, c), &(Java.signature(&1) == signature)) end

    keys =
      for [class | _] = above <- Map.get(below, own, []),
          base = Enum.find(above, &(&1.key == own)),
          Map.get(base.attributes, "type_parameters", []) == [],
          match?(%{key: ^own}, Enum.find(above, declares?)),
          "abstract" not in access(class) and Beans.stereotypes(java, class) != [],
          do: class.key

    if keys in [[], [own]] or "private" in access(m) or "static" in access(m), do: nil, else: keys
  end

  # The listener annotations of the methods of the types above a class,
  # by signature; of several with one signature, that of the nearest type.
  defp annotated_above(java, class) do
    for type <- java |> Java.hierarchy(class) |> tl() |> Enum.reverse(),
        m <- Java.methods(java, type),
        found = listener_annotation(java, Java.annotations(m)),
        into: %{},
        do: {Java.signature(m), found}
  end

  # A method listens by its own annotation, or by that of the method above
  # that it overrides or implements. A bridge method only leads to the
  # method it stands for, which has the same annotation if it has one.
  defp annotated(java, class, m, above) do
    own = listener_annotation(java, Java.annotations(m))
    inherited = above[Java.signature(m)]
    access = access(m)

    cond do
      "bridge" in access ->
        for target <- bridged(java, class, m),
            inherited != nil and listener_annotation(java, Java.annotations(target)) == nil,
            listener <- annotated_listener(java, class, target, inherited),
            do: listener

      own != nil ->
        annotated_listener(java, class, m, own)

      inherited != nil and "static" not in access and "private" not in access ->
        annotated_listener(java, class, m, inherited)

      true ->
        []
    end
  end

  defp annotated_listener(java, class, m, {a, phase}) do
    async? = phase != nil or async?(java, class, m)

    for event <- annotation_events(java, class, a, m) do
      %{
        event: event,
        method: m,
        synchronous: not async?,
        phase: phase,
        condition: Java.string(a, "condition"),
        heuristic: false
      }
    end
  end

  # The method a bridge method stands for: the only other method of the
  # class with its name and its number of parameters.
  defp bridged(java, class, bridge) do
    shape = &{Java.method_name(&1), &1 |> parameters() |> elem(0) |> length()}

    case for m <- Java.methods(java, class),
             "bridge" not in access(m) and shape.(m) == shape.(bridge),
             do: m do
      [target] -> [target]
      _ -> []
    end
  end

  defp access(method), do: Map.get(method.attributes, "access", [])

  # The listener annotation of a method and the transaction phase it
  # implies (nil for a plain event listener).
  defp listener_annotation(java, annotations) do
    module = Java.find(java, annotations, @module_listener)
    transactional = Java.find(java, annotations, @transactional)
    plain = Java.find(java, annotations, @event_listener)

    found =
      cond do
        module != [] -> {hd(module), "after_commit"}
        transactional != [] -> {hd(transactional), phase(hd(transactional))}
        plain != [] -> {hd(plain), nil}
        true -> nil
      end

    with {a, phase} <- found, [_ | _] = classes <- aliased(java, annotations) do
      {Map.put(a, "values", Map.put(a["values"] || %{}, "classes", classes)), phase}
    else
      _ -> found
    end
  end

  # The event classes that an annotation of the application's own hands to
  # the listener annotation it is composed of: the values of its
  # attributes with `@AliasFor` to `classes` or `value` of that one.
  defp aliased(java, annotations) do
    for a <- annotations,
        type = java.types[a["type"]],
        attribute <- Java.methods(java, type),
        %{"type" => @alias_for} = to <- Java.annotations(attribute),
        get_in(to, ["values", "annotation", "class"]) in @listener_annotations,
        (Java.string(to, "attribute") || Java.string(to, "value") || Java.method_name(attribute)) in [
          "classes",
          "value"
        ],
        value <- Java.values(a, Java.method_name(attribute)),
        do: value
  end

  defp phase(annotation) do
    case get_in(annotation, ["values", "phase"]) do
      %{"constant" => constant} when is_binary(constant) -> String.downcase(constant)
      _ -> "after_commit"
    end
  end

  defp async?(java, class, m),
    do:
      Java.has?(java, Java.annotations(m), @async) or
        Java.has?(java, Java.annotations(class), @async)

  defp annotation_events(java, class, annotation, m) do
    named =
      for name <- ["classes", "value"],
          %{"class" => class} <- Java.values(annotation, name),
          is_binary(class),
          do: class

    case named do
      [] -> parameter_events(java, class, m)
      named -> Enum.uniq(named)
    end
  end

  # The event of a listener's only parameter: its type; for a
  # `PayloadApplicationEvent<X>`, the payload class `X`; for a type
  # parameter of the listener's class, also as the payload, what binds it.
  defp parameter_events(java, class, m) do
    with [generic] when is_binary(generic) <- m.attributes["generic_parameters"],
         [_ | _] = events <- List.wrap(payload(generic)) ++ bound_events(java, class, generic) do
      events
    else
      _ -> plain_event(m)
    end
  end

  # The classes that the type parameter of `class` in `generic` (`E` or
  # `PayloadApplicationEvent<E>`) is bound to, sorted: by the concrete
  # classes below, and by the `@Bean` methods that declare the listener.
  defp bound_events(java, class, generic) do
    variable =
      case Java.type_arguments(generic) do
        {@payload, [argument]} -> argument
        _ -> generic
      end

    if variable in Map.get(class.attributes, "type_parameters", []) do
      for {_key, sub} <- java.types,
          "abstract" not in access(sub),
          {%{key: key}, bound} <- Java.lineage(java, sub.key),
          key == class.key,
          is_binary(bound[variable]),
          event = class_argument(bound[variable]),
          uniq: true do
        event
      end
      |> Enum.concat(bean_events(java, class, variable))
      |> Enum.uniq()
      |> Enum.sort()
    else
      []
    end
  end

  # The events that the `@Bean` methods give a listener class with a type
  # parameter: `Adapter<X>` as the return type binds the parameter to `X`,
  # and a method that returns `ApplicationListener<X>` and creates the
  # class there makes it a listener of `X`.
  defp bean_events(java, class, variable) do
    index = Enum.find_index(class.attributes["type_parameters"], &(&1 == variable))

    for {_key, type} <- java.types,
        m <- Java.methods(java, type),
        Java.has?(java, Java.annotations(m), @bean),
        event =
          bean_event(Java.type_arguments(m.attributes["generic_returns"] || ""), class, index, m),
        do: event
  end

  defp bean_event({raw, arguments}, %{key: raw}, index, _m),
    do: class_argument(Enum.at(arguments, index) || "?")

  defp bean_event({@application_listener, [argument]}, class, _index, m) do
    nodes = get_in(m.attributes, ["control_flow", "nodes"]) || []

    created =
      for %{"kind" => "return", "value" => %{"node" => i}} <- nodes,
          do: Enum.at(nodes, i)["class"]

    if class.key in created, do: payload(argument) || class_argument(argument)
  end

  defp bean_event(_returned, _class, _index, _m), do: nil

  defp plain_event(m) do
    case parameters(m) do
      {[type], _return} -> if listened?(type), do: [type], else: []
      _ -> []
    end
  end

  defp payload(generic) do
    case Java.type_arguments(generic) do
      {@payload, [argument]} -> class_argument(argument)
      {@relational <> _ = event, [argument]} -> of(event, class_argument(argument))
      _ -> nil
    end
  end

  # A lifecycle event of Spring Data JDBC with its aggregate:
  # `AfterSaveEvent<X>`. Spring hands it to the listeners of that aggregate.
  defp of(_event, nil), do: nil
  defp of(event, aggregate), do: "#{event}<#{aggregate}>"

  # The methods that Spring Data JDBC calls in a class for the lifecycle
  # of an aggregate: `onAfterSave(X)` of an entity callback
  # (`AfterSaveCallback<X>`), which hears the event of the same name, and
  # `onAfterSave(AfterSaveEvent<X>)` of a class directly below
  # `AbstractRelationalEventListener<X>`. A callback of deleting is not
  # called where only the id is at hand (`deleteById`): a heuristic.
  defp relational(java, class, m) do
    with "on" <> kind <- Java.method_name(m),
         {[first | _], _return} <- parameters(m),
         false <- "bridge" in access(m) or first == "java.lang.Object" do
      relational(java, class, m, {kind, first})
    else
      _ -> []
    end
  end

  defp relational(java, class, m, {kind, first}) do
    cond do
      (@relational <> kind <> "Callback") in Map.get(class.attributes, "interfaces", []) ->
        event = of(@relational <> kind <> "Event", first)
        [m |> called(event, kind =~ "Delete") |> Map.put(:callback, true)]

      class.attributes["super"] == @relational_listener and first =~ @relational ->
        Enum.map(parameter_events(java, class, m), &called(m, &1, false))

      true ->
        []
    end
  end

  defp called(m, event, heuristic) do
    %{
      event: event,
      method: m,
      synchronous: true,
      phase: nil,
      condition: nil,
      heuristic: heuristic
    }
  end

  # Any class can be listened to, also `Object` (every event).
  defp listened?(type), do: type not in @primitives and not String.ends_with?(type, "[]")

  defp implemented(java, class, m) do
    if Java.method_name(m) == "onApplicationEvent" and "bridge" not in access(m) and
         application_listener?(java, class) do
      for event <- parameter_events(java, class, m) do
        %{
          event: event,
          method: m,
          synchronous: not async?(java, class, m),
          phase: nil,
          condition: nil,
          heuristic: false
        }
      end
    else
      []
    end
  end

  # A `@Bean` method that returns its `ApplicationListener<X>` as a lambda
  # or a method reference, also inside `ApplicationListener.forPayload`:
  # the method behind that listens to `X`.
  defp handed_out(java, m) do
    with true <- Java.has?(java, Java.annotations(m), @bean),
         {@application_listener, [argument]} <-
           Java.type_arguments(m.attributes["generic_returns"] || ""),
         event when is_binary(event) <- payload(argument) || class_argument(argument),
         %{"nodes" => nodes} <- m.attributes["control_flow"] do
      for %{"kind" => "return", "value" => %{"node" => i} = value} <- nodes,
          target <- behind(java, nodes, unwrapped(Enum.at(nodes, i), value)),
          uniq: true,
          do: lambda_listener(event, target)
    else
      _ -> []
    end
  end

  @for_payload @application_listener <> "#forPayload("
  @adding "#addApplicationListener(L#{String.replace(@application_listener, ".", "/")};)V"

  # The values that a returned node hands on as the listener: itself, of
  # `forPayload(x)` what it wraps.
  defp unwrapped(%{"method" => @for_payload <> _, "from" => from}, _value), do: from
  defp unwrapped(_node, value), do: [value]

  # The methods of the map behind the lambdas among `values`.
  defp behind(java, nodes, values) do
    for %{"node" => i} <- values,
        %{"lambda" => true, "method" => key} <- [Enum.at(nodes, i)],
        target = Java.method(java, key),
        target != nil,
        do: target
  end

  defp lambda_listener(event, method) do
    %{
      event: event,
      method: method,
      synchronous: true,
      phase: nil,
      condition: nil,
      heuristic: false
    }
  end

  # A lambda or a method reference that the code adds as a listener
  # (`addApplicationListener` of a context or a multicaster): the method
  # behind it listens to the class of its last parameter. Spring hands it
  # every event and drops those that are not of that class.
  defp added(java, m) do
    nodes = get_in(m.attributes, ["control_flow", "nodes"]) || []

    for %{"kind" => "call", "method" => called, "from" => from} <- nodes,
        String.ends_with?(called, @adding),
        target <- behind(java, nodes, from),
        event <- taken(target),
        uniq: true,
        do: lambda_listener(event, target)
  end

  defp taken(m) do
    generic = List.last(m.attributes["generic_parameters"] || [])
    event = (is_binary(generic) && payload(generic)) || List.last(elem(parameters(m), 0))
    if event != nil and listened?(event), do: [event], else: []
  end

  @deciding [
    "org.springframework.context.event.SmartApplicationListener",
    "org.springframework.context.event.GenericApplicationListener"
  ]

  @doc """
  The listeners that decide in code which events they take: the
  `onApplicationEvent` of a class that implements `SmartApplicationListener`
  or `GenericApplicationListener` listens to each class that its
  `supportsEventType` names as a class constant (`X.class`), as in
  `X.class.isAssignableFrom(type)` or `type.isAssignableFrom(X.class)`; a
  heuristic, as the method's logic is not evaluated. Also returns the
  `onApplicationEvent` methods of such classes whose `supportsEventType`
  names no class. `read` gives a class's class file bytes.
  """
  @spec deciding_listeners(Java.t(), [SdmapSdk.Element.t()], (SdmapSdk.Element.t() ->
                                                                {:ok, binary()}
                                                                | {:error, term()})) ::
          {[listener()], [SdmapSdk.Element.t()]}
  def deciding_listeners(java, classes, read) do
    found =
      for class <- classes,
          deciding?(java, class),
          m <- Java.methods(java, class),
          Java.method_name(m) == "onApplicationEvent",
          "bridge" not in access(m),
          do: {class, m, supported(java, class, read)}

    listeners =
      for {class, m, events} <- found, event <- events do
        %{
          event: event,
          method: m,
          synchronous: not async?(java, class, m),
          phase: nil,
          condition: nil,
          heuristic: true
        }
      end

    unresolved = for {_class, m, []} <- found, do: m

    {Enum.sort_by(listeners, &{&1.event, &1.method.key}), Enum.sort_by(unresolved, & &1.key)}
  end

  defp deciding?(java, class) do
    Enum.any?(Java.hierarchy(java, class), fn c ->
      Enum.any?(Map.get(c.attributes, "interfaces", []), &(&1 in @deciding))
    end)
  end

  # The classes that `supportsEventType` names, in the class or the
  # nearest class above it that declares it.
  defp supported(java, class, read) do
    java
    |> Java.hierarchy(class)
    |> Enum.find_value([], &declared_support(&1, read))
  end

  defp declared_support(class, read) do
    with {:ok, bytes} <- read.(class),
         true <- :binary.match(bytes, "supportsEventType") != :nomatch,
         {:ok, parsed} <- ClassFile.parse(bytes),
         [_ | _] = methods <- Enum.filter(parsed.methods, &(&1.name == "supportsEventType")) do
      methods |> Enum.flat_map(& &1.classes) |> Enum.uniq()
    else
      _ -> nil
    end
  end

  defp application_listener?(java, class) do
    Enum.any?(Java.hierarchy(java, class), fn c ->
      @application_listener in Map.get(c.attributes, "interfaces", [])
    end)
  end

  @doc """
  The event publishers for the calls in the methods of `classes`, sorted,
  and the calls of `publishEvent` whose event class is not known; `read`
  gives a class's class file bytes, `callers` the ids of the methods that
  call each method (`SdmapSpring.CodeValues.callers_of/1`).
  """
  @spec publishers(
          Java.t(),
          [SdmapSdk.Element.t()],
          (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()}),
          %{String.t() => [String.t()]}
        ) :: {[publisher()], [unresolved()]}
  def publishers(java, classes, read, callers) do
    returns =
      for %{method: m} = l <- listeners(java, classes),
          not is_map_key(l, :callback),
          r = returned(m),
          uniq: true,
          do: {m, r}

    parsed =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, ["publishEvent", "multicastEvent"]) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, arguments: @targets)],
          do: {class, parsed}

    aggregates = aggregates(java, classes)

    flow =
      if parsed ++ aggregates ++ returns != [],
        do: SdmapJavaFlow.context(java, callers, @wrappers)

    found =
      Enum.flat_map(returns, &returned_events(flow, &1)) ++
        for({class, parsed} <- parsed, f <- calls(flow, class, parsed), do: f) ++
        domain_events(flow, aggregates)

    publishers =
      for({:ok, p} <- found, do: p)
      |> Enum.uniq_by(&{&1.event, &1.method.id, &1.heuristic, &1.below, &1.line})
      |> Enum.sort_by(&{&1.event, &1.method.key, &1.heuristic, &1.below, &1.line || 0})

    unresolved =
      for({:unresolved, m, line} <- found, do: {m, line})
      |> Enum.uniq_by(fn {m, line} -> {m.id, line} end)
      |> Enum.sort_by(fn {m, line} -> {m.key, line || 0} end)

    {publishers, unresolved}
  end

  defp calls(flow, class, parsed) do
    methods = Map.new(Java.methods(flow.java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        found <-
          Enum.flat_map(m.arguments, &published(flow, element, &1)) ++ referenced(flow, element),
        do: found
  end

  # A method reference to a publishing method (`events::publishEvent`)
  # publishes what it is handed. Where that is not known, it is unresolved.
  defp referenced(flow, element) do
    for %{"kind" => "call", "lambda" => true, "method" => key} = node <-
          get_in(element.attributes, ["control_flow", "nodes"]) || [],
        [owner, rest] = String.split(key, "#", parts: 2),
        {node["receiver"] || owner, hd(String.split(rest, "("))} in @targets,
        sites = SdmapJavaFlow.handed(flow, element, node),
        found <- handed(element, sites, followed(sites)),
        do: found
  end

  defp handed(_element, sites, followed) when length(followed) == length(sites), do: followed
  defp handed(element, sites, followed), do: followed ++ [{:unresolved, element, hd(sites).line}]

  defp followed(sites) do
    for %{class: class} = s <- sites, class != nil and class not in @unspecific do
      {:ok, %{event: class, method: s.method, heuristic: not s.sure, below: false, line: s.line}}
    end
  end

  # The repositories of aggregates with domain events: the methods of each
  # that publish them, and the methods of the aggregate class and of the
  # classes above it.
  defp aggregates(java, classes) do
    for %{attributes: %{"kind" => "interface"}} = class <- classes,
        {_data, entity} = Data.repository_type(java, class),
        root = entity && java.types[entity],
        root != nil,
        above = Java.hierarchy(java, root),
        methods = Enum.flat_map(above, &Java.methods(java, &1)),
        Enum.any?(above, &(&1.attributes["super"] == @aggregate_root)) or
          Enum.any?(methods, &Java.has?(java, Java.annotations(&1), @domain_events)),
        saving = Enum.filter(Java.methods(java, class), &publishing?/1),
        saving != [],
        do: {saving, methods}
  end

  defp publishing?(m) do
    name = Java.method_name(m)

    match?({[_], _}, parameters(m)) and
      (String.starts_with?(name, "save") or
         name in ~w(delete deleteAll deleteInBatch deleteAllInBatch))
  end

  defp domain_events(flow, aggregates) do
    for {saving, methods} <- aggregates,
        {event, below} <- registered(flow, methods) ++ declared_events(flow.java, methods),
        m <- saving,
        do: {:ok, %{event: event, method: m, heuristic: true, below: below, line: nil}}
  end

  defp registered(flow, methods) do
    for m <- methods,
        %{"kind" => "call", "method" => key} = node <-
          get_in(m.attributes, ["control_flow", "nodes"]) || [],
        key =~ ~r/#(registerEvent|andEvent)\(Ljava\/lang\/Object;\)/,
        %{class: class} <- SdmapJavaFlow.sites(flow, m, node, 0),
        class != nil and class not in @unspecific,
        do: {class, false}
  end

  defp declared_events(java, methods) do
    for m <- methods,
        Java.has?(java, Java.annotations(m), @domain_events),
        {:event, event} <- [returned(m)],
        do: {event, true}
  end

  # What a call publishes: the classes of its argument where it comes from,
  # each at the method that passes it. If that leaves a place open, also
  # what the bytecode before the call says about the argument; and if that
  # says nothing either, the classes that the open places guess.
  defp published(flow, element, argument) do
    node = Java.call_node(element, argument)
    sites = if node, do: SdmapJavaFlow.sites(flow, element, node, 0), else: []
    followed = followed(sites)

    if followed != [] and length(followed) == length(sites),
      do: followed,
      else: followed ++ guessed(declared(element, argument, sites != []), sites)
  end

  defp guessed({:unresolved, _method, _line} = open, sites) do
    blank = Enum.filter(sites, &(&1.class == nil))
    found = followed(for %{guess: class} = s <- blank, do: %{s | class: class})
    if found != [] and length(found) == length(blank), do: found, else: found ++ [open]
  end

  defp guessed(found, _sites), do: [found]

  # The bytecode shows the type of the last argument, which is the event
  # of a call with one parameter. It reads the instructions in order, so
  # it is not exact where the flow of the values says otherwise.
  defp declared(element, %{call: {_class, _name, descriptor}} = argument, flow?) do
    line = Java.call_line(element, argument)

    case {argument.type, Descriptor.method(descriptor)} do
      {{kind, event}, {:ok, {[_], _}}} when event not in @unspecific ->
        below = kind != :exact

        {:ok,
         %{event: event, method: element, heuristic: below or flow?, below: below, line: line}}

      _ ->
        {:unresolved, element, line}
    end
  end

  # What the value a method returns publishes: the event class that its
  # declared type names (`{:event, class}`: the type itself, the element
  # type of an array or a collection, what a future or a reactive type
  # yields), or `{:open, elements?}` where that type says nothing and the
  # object, or the elements of the array or collection, tell; nil for none.
  defp returned(m) do
    {_params, return} = parameters(m)
    type = String.replace_suffix(return, "[]", "")

    cond do
      String.ends_with?(type, "[]") or type in @primitives -> nil
      type in (@collections ++ @yielding) -> named(argument(m, type), true)
      true -> named(type, type != return)
    end
  end

  defp named("java.lang.Void", _elements?), do: nil
  defp named(type, elements?) when type == nil or type in @unspecific, do: {:open, elements?}
  defp named(type, _elements?), do: {:event, type}

  # The type argument of the generic return type `raw<X>`, if it is a class.
  defp argument(m, raw) do
    with generic when is_binary(generic) <- m.attributes["generic_returns"],
         {^raw, [argument]} <- Java.type_arguments(generic),
         class when is_binary(class) <- class_argument(argument),
         false <- String.ends_with?(class, "[]") do
      class
    else
      _ -> nil
    end
  end

  # What a listener publishes by what it returns: its declared type as a
  # heuristic, or the classes of the objects or elements its code returns.
  defp returned_events(_flow, {m, {:event, event}}),
    do: [{:ok, %{event: event, method: m, heuristic: true, below: true, line: nil}}]

  defp returned_events(flow, {m, {:open, elements?}}) do
    for {class, sure} <- SdmapJavaFlow.returned(flow, m, elements?), class not in @unspecific do
      {:ok, %{event: class, method: m, heuristic: not sure, below: false, line: nil}}
    end
  end

  # The class a type argument names: `X`, `X<...>` or `? extends X`;
  # nil for a type variable, `?` or `? super X`.
  defp class_argument("? extends " <> bound), do: class_argument(bound)
  defp class_argument("?" <> _), do: nil

  defp class_argument(argument) do
    {raw, _} = Java.type_arguments(argument)
    if String.contains?(raw, "."), do: raw, else: nil
  end

  defp parameters(m) do
    case Descriptor.method("(" <> (m.key |> String.split("(", parts: 2) |> List.last())) do
      {:ok, {params, return}} -> {params, return}
      :error -> {[], "void"}
    end
  end

  @doc """
  The lifecycle events of Spring Data JDBC as publishers: each method of
  a repository of the store publishes the events of its aggregate that
  the store sets off for it, `AfterSaveEvent<X>` for `save`. None unless
  a listener takes one of these events; the caller keeps those that a
  listener hears.
  """
  @spec lifecycle(Java.t(), [SdmapSdk.Element.t()], [listener()]) :: [publisher()]
  def lifecycle(java, classes, listeners) do
    if Enum.any?(listeners, &String.starts_with?(&1.event, @relational)) do
      for %{entity: entity, methods: methods} <-
            Data.store_repositories(java, classes, "Spring Data JDBC"),
          m <- methods,
          kind <- set_off(java, m, entity) do
        event = of(@relational <> kind <> "Event", entity)
        %{event: event, method: m, heuristic: false, below: false, line: nil}
      end
      |> Enum.sort_by(&{&1.event, &1.method.key})
    else
      []
    end
  end

  # The events that Spring Data JDBC sets off for a method of a
  # repository (`JdbcAggregateTemplate`): three for saving, two for
  # deleting an aggregate or by its id, one for each aggregate read; none
  # for `deleteAll()`, a derived delete, a count or a modifying query.
  defp set_off(java, m, entity) do
    {params, return} = parameters(m)
    name = Java.method_name(m)

    cond do
      length(params) == 1 and name =~ ~r/^save/ -> ~w(BeforeConvert BeforeSave AfterSave)
      length(params) == 1 and name in @deleting -> ~w(BeforeDelete AfterDelete)
      reads?(java, m, entity, {name, return}) -> ~w(AfterConvert)
      true -> []
    end
  end

  # A derived query reads aggregates, whatever it returns them as; a query
  # with its own SQL does where it returns the aggregate.
  defp reads?(java, m, entity, {name, return}) do
    typed = [return | List.wrap(m.attributes["generic_returns"])]
    own_sql? = Java.has?(java, Java.annotations(m), @jdbc_query)

    return not in @primitives and not (name =~ ~r/^(count|delete|exists|remove)/) and
      (not own_sql? or Enum.any?(typed, &String.contains?(&1, entity)))
  end

  @doc """
  Adds to the super types of published classes (`super_types/2`, by
  class) what only the libraries show, read by `above` for the types
  outside the map (`SdmapSpring.Libraries.above/2`). That is read only if
  it can matter: a listener takes a type outside the map, and a published
  class ends at one that says something.
  """
  @spec with_libraries(
          %{String.t() => [String.t()]},
          Java.t(),
          [listener()],
          ([String.t()] -> %{String.t() => [String.t()]})
        ) :: %{String.t() => [String.t()]}
  def with_libraries(supers, java, listeners, above) do
    outside? = &(java.types[&1] == nil and Libraries.library?(&1) and &1 not in @unspecific)
    ends = for {_event, types} <- supers, t <- types, outside?.(t), uniq: true, do: t

    if ends != [] and Enum.any?(listeners, &outside?.(&1.event)) do
      found = above.(Enum.sort(ends))
      more = fn types -> Enum.uniq(types ++ Enum.flat_map(types, &Map.get(found, &1, []))) end
      Map.new(supers, fn {event, types} -> {event, more.(types)} end)
    else
      supers
    end
  end

  @application_event "org.springframework.context.ApplicationEvent"
  @every [@application_event, "java.lang.Object"]
  @roots ~w(java.lang.Object java.lang.Record java.lang.Enum)

  @doc """
  Whether a listener of the class `listener` hears an event with the
  super types `above` (`super_types/2`): an event of its class or of a
  class below it. Spring wraps an event that is no `ApplicationEvent` (a
  payload) into a `PayloadApplicationEvent`, so a listener of
  `ApplicationEvent` hears every event, as one of `Object` does, and a
  listener of `PayloadApplicationEvent` without a payload class hears
  every payload: a class whose super types the map knows up to `Object`,
  with no `ApplicationEvent` among them. `listener` is what `hearing/1`
  gives; one that is `{:only, class}` hears its class and those below.
  """
  @spec heard?(String.t() | {:only, String.t()}, [String.t()]) :: boolean()
  def heard?({:only, class}, above), do: class in above

  def heard?(listener, above) do
    listener in above or listener in @every or
      (listener == @payload and @application_event not in above and
         Enum.any?(above, &(&1 in @roots)))
  end

  @doc """
  What a listener hears by (`heard?/2`): its event class. Where that
  class is only what is left of a type parameter (`E` or
  `PayloadApplicationEvent<E>` that no class below binds), Spring hands
  the listener what its bean is declared for, which the map does not
  know: `{:only, class}`, so that it is no listener of every event.
  """
  @spec hearing(map()) :: String.t() | {:only, String.t()}
  def hearing(%{event: event, method: m}) when event in [@application_event, @payload] do
    {raw, arguments} =
      Java.type_arguments(List.last(m.attributes["generic_parameters"] || []) || "")

    if Enum.any?([raw | arguments], &variable?/1), do: {:only, event}, else: event
  end

  def hearing(l), do: l.event

  defp variable?(type), do: type != "" and not String.contains?(type, ".") and type != "?"

  @doc """
  The super types of an event class as far as the map knows them: the
  class itself, the classes and interfaces of the map above it, and the
  super types they name, also from outside the map. An event with its
  aggregate (`AfterSaveEvent<X>`) has its class above it.
  """
  @spec super_types(Java.t(), String.t()) :: [String.t()]
  def super_types(java, event) do
    case {java.types[event], String.split(event, "<", parts: 2)} do
      {nil, [raw, _aggregate]} ->
        [event | super_types(java, raw)]

      {nil, _plain} ->
        [event]

      {class, _} ->
        for c <- Java.hierarchy(java, class),
            name <- [
              c.key | List.wrap(c.attributes["super"]) ++ Map.get(c.attributes, "interfaces", [])
            ],
            uniq: true,
            do: name
    end
  end
end
