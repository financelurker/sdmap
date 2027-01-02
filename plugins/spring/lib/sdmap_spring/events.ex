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
      lambda or a method reference, which listens to the class that this takes if
      the return type is `ApplicationListener<?>`;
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

  A listener is synchronous (it runs in the publisher's thread: before
  publishing returns, or in its `phase`) unless it is annotated with
  `@Async`, wherever Spring finds that: on the method, its class, or the method
  or type above it, or the application gives its own `applicationEventMulticaster` an
  executor, which runs each listener without a phase. The `condition` of the annotation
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
      called on with it, what the method or one that gets it calls it with
      (`order.done(events::publishEvent)`), or, where the method stores it in a
      field of its class or returns it as an interface of the application
      (`@Bean Events events(…) { return publisher::publishEvent; }`), as a heuristic
      what the calls on that field or interface pass (`SdmapJavaFlow.handed/3`). An event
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
      that returns a value publishes it as a new event: the class of the object
      that it surely returns, or as a heuristic the declared return type; for an array, or a `Collection`, `List` or
      `Set` with a type argument (`generic_returns`), the element type, as
      Spring publishes each element; for a `CompletableFuture`, a
      `CompletionStage`, a `Mono` or a `Flux`, what it yields. Where that
      type says nothing (`Object`, `List<Object>`), the classes of the
      objects, or of the elements, that the code of the method creates and
      returns (`SdmapJavaFlow.returned/3`). An `@Async` method publishes only
      what its `CompletableFuture` yields, as Spring gets no other value of it. Other generic
      containers, `void` and `Void` publish nothing;
    * Spring Data publishes the domain events of an aggregate when it is
      saved or deleted through its repository: the methods of the
      repository whose name starts with `save` or is `delete`, `deleteAll`,
      `deleteInBatch` or `deleteAllInBatch`, with one parameter (as
      `EventPublishingRepositoryProxyPostProcessor` decides), publish the
      classes that the aggregate class, or a class above it, hands to
      `registerEvent` or `andEvent` (found as for `publishEvent`), and the
      return or element type of its method with `@DomainEvents`, or the classes
      of the objects that this creates. A heuristic, unless that method always
      returns the object, or every caller of the repository has called on the
      aggregate what registers the event (`repository.save(new Order().paid())`);
    * Spring Data JDBC publishes the lifecycle events of an aggregate when
      a repository saves, deletes or reads it (`lifecycle/3`), each with
      the aggregate, `AfterSaveEvent<X>`. A listener that names the
      aggregate, also below `AbstractRelationalEventListener<X>`, listens
      to that event, and so does the method of an entity callback of the
      same name (`AfterSaveCallback<X>`).

  Nothing is executed.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.{CallPlaces, Classes, Generics}
  alias SdmapReach.EveryWay

  alias SdmapSpring.{
    AnnotationCode,
    Aspects,
    Beans,
    Data,
    EventThreads,
    Java,
    Libraries,
    Registrations,
    ToldTypes
  }

  @event_listener "org.springframework.context.event.EventListener"
  @transactional "org.springframework.transaction.event.TransactionalEventListener"
  @module_listener "org.springframework.modulith.events.ApplicationModuleListener"
  @application_listener "org.springframework.context.ApplicationListener"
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
  @publishing ~w(publishEvent multicastEvent)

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
  @future "java.util.concurrent.CompletableFuture"
  @yielding [
    @future | ~w(java.util.concurrent.CompletionStage reactor.core.publisher.Flux
                 reactor.core.publisher.Mono)
  ]

  @payload "org.springframework.context.PayloadApplicationEvent"
  # An event that the code wraps itself stands for its payload:
  # `new PayloadApplicationEvent<>(source, payload)`.
  @wrappers %{@payload => 1}
  @relational "org.springframework.data.relational.core.mapping.event."
  @relational_listener @relational <> "AbstractRelationalEventListener"
  @jdbc_query "org.springframework.data.jdbc.repository.query.Query"
  @deleting ~w(delete deleteById deleteAll deleteAllById)

  @typedoc """
  What a listener asks of an event beside its class: the `type` with type arguments that it
  declares (`Placed<Order>`), or the `payload` that it declares (`PayloadApplicationEvent<Order>`).
  With `by: :method`, an annotated method declares it, not an `ApplicationListener`.
  """
  @type takes :: %{optional(:type | :payload) => String.t(), optional(:by) => :method} | nil

  @typedoc """
  What `hears/2` needs to know of an event: its class, the type arguments that it gives the
  types above it, whether those that are open are surely forgotten at run time, and whether
  it is an `ApplicationEvent`.
  """
  @type heard :: %{
          class: String.t(),
          generic: %{String.t() => [Generics.given()]},
          forgotten?: boolean(),
          application?: boolean()
        }

  @typedoc """
  A listener: the event class it listens to, the method, whether it runs
  in the publisher's thread before publishing returns, the transaction
  phase it runs in (lower case, such as `after_commit`) and the condition
  as written. `precedence` is its `@Order`, that of the method, or of the class of
  an `ApplicationListener`, or what its `getOrder` gives. `callback` marks an entity callback of Spring Data, which
  hears an event but publishes nothing that it returns. `beans` are the
  classes of the beans the method runs on, where it is inherited. `takes` is what it asks of
  an event beside its class (`hears/2`). `lane` and `contained` tell of its thread and
  its errors (`SdmapSpring.EventThreads`). With `runs`, a multicaster of the application may
  keep the event from it.
  """
  @type listener :: %{
          optional(:takes) => takes(),
          optional(:precedence) => integer() | nil,
          required(:event) => String.t(),
          required(:method) => SdmapSdk.Element.t(),
          required(:synchronous) => boolean(),
          required(:phase) => String.t() | nil,
          required(:condition) => String.t() | nil,
          required(:heuristic) => boolean(),
          optional(:callback) => true,
          optional(:runs) => String.t(),
          optional(:beans) => [String.t()] | nil,
          optional(:lane) => String.t() | nil,
          optional(:contained) => boolean()
        }

  @typedoc """
  A publisher: the event class, the publishing method, whether the class
  was found by a heuristic, whether it is a declared type, so that the
  event may be of a class below it, and the source line of the call and its
  node in the `control_flow` (`nil` for a listener's return value, which
  has the `phase` after which it is published, or where they are not known). With
  `possible`, a method between the call and `publishEvent` publishes the event only sometimes.
  """
  @type publisher :: %{
          required(:event) => String.t(),
          required(:method) => SdmapSdk.Element.t(),
          required(:heuristic) => boolean(),
          required(:below) => boolean(),
          required(:line) => pos_integer() | nil,
          required(:node) => non_neg_integer() | nil,
          optional(:phase) => String.t(),
          optional(:possible) => true
        }

  @typedoc "A call of `publishEvent` whose event class is not known: the method and the line."
  @type unresolved :: {SdmapSdk.Element.t(), pos_integer() | nil}

  @doc """
  The links from the methods that the `condition` of a listener calls to
  the listener, which runs only if the condition holds, and the warnings
  of those not found (`SdmapSpring.AnnotationCode`).
  """
  @spec asked(AnnotationCode.context(), listener()) ::
          {[SdmapSdk.Link.t()], [SdmapSdk.Diagnostic.t()]}
  def asked(called, %{method: method, condition: text}) do
    run = %{what: {:expression, text, :event}, phase: "before", order: nil, possible: false}

    AnnotationCode.links(called, method, [run],
      mechanism: "pipeline",
      stage: "dispatch",
      binding: "annotation",
      proceeds: "possible"
    )
  end

  @doc "The event listeners among the methods of `classes`, sorted by event class and method key."
  @spec listeners(Java.t(), [SdmapSdk.Element.t()]) :: [listener()]
  def listeners(java, classes) do
    below = Beans.below(java)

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
    |> Enum.uniq_by(&{&1.event, &1[:takes], &1.method.id})
    |> Enum.sort_by(&{&1.event, &1.method.key, &1[:takes]})
    |> Enum.map(fn l ->
      beans = beans(java, below, l.method)
      classes = beans || [java.by_id[l.method.parent].key]
      conditional? = Enum.all?(classes, &(&1 in java.conditional))
      Map.merge(l, %{beans: beans, heuristic: l.heuristic or conditional?})
    end)
    |> EventThreads.settled(java)
    |> multicast(java)
  end

  # The multicaster that the application makes of an own class may keep an event from its
  # listeners.
  defp multicast(listeners, java) do
    made =
      for {_class, methods} <- java.methods_of,
          m <- methods,
          Beans.bean_method?(java, m) and
            Registrations.bean_name(m) == "applicationEventMulticaster",
          %{"kind" => "create", "class" => class} <- nodes(m),
          uniq: true,
          do: class

    if Enum.any?(made, &filters?(java, &1)),
      do: Enum.map(listeners, &Map.put(&1, :runs, "possible")),
      else: listeners
  end

  # Whether the class has a way through its `multicastEvent` that does not go on to Spring's.
  defp filters?(java, name) do
    with %{} = class <- java.types[name], true <- own_publisher?(java, name) do
      for(c <- Java.hierarchy(java, class), m <- Java.methods(java, c), do: m)
      |> Enum.any?(&(Java.method_name(&1) == "multicastEvent" and not goes_on?(&1)))
    end || false
  end

  defp goes_on?(method) do
    on =
      for {%{"kind" => "call", "method" => key} = node, i} <- Enum.with_index(nodes(method)),
          [owner, "multicastEvent(" <> _] <- [String.split(key, "#", parts: 2)],
          owner in @multicasters or node["this"] == true,
          do: i

    on != [] and EveryWay.passes?(method.attributes["control_flow"], on)
  end

  defp nodes(method), do: get_in(method.attributes, ["control_flow", "nodes"]) || []

  # None for a class with type parameters, whose beans may each hear another
  # event.
  defp beans(java, below, m) do
    class = java.by_id[m.parent]

    if Map.get(class.attributes, "type_parameters", []) == [],
      do: Beans.running(java, below, m)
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

  defp annotated_listener(java, class, m, {a, phase, module?}) do
    async? = module? or Aspects.async?(java, class, m)
    precedence = method_order(java, class, m)

    for {event, takes} <- annotation_events(java, class, a, m) do
      %{
        event: event,
        takes: takes && Map.put(takes, :by, :method),
        method: m,
        synchronous: not async?,
        precedence: precedence,
        phase: phase,
        condition: Java.string(a, "condition"),
        heuristic: false
      }
    end
  end

  @order ~w(org.springframework.core.annotation.Order jakarta.annotation.Priority
            javax.annotation.Priority)
  @ordered ~w(org.springframework.core.Ordered org.springframework.core.PriorityOrdered
              org.springframework.context.event.GenericApplicationListener
              org.springframework.context.event.SmartApplicationListener)

  # Which of several listeners of an event comes first: the smaller number. For the method
  # of a bean, only its own `@Order` counts, or that of the method above.
  defp method_order(java, class, m) do
    signature = Java.signature(m)

    Enum.find_value(Java.hierarchy(java, class), fn type ->
      declared = Enum.find(Java.methods(java, type), &(Java.signature(&1) == signature))
      declared && order(java, declared, Enum.take(@order, 1))
    end)
  end

  defp class_order(java, class) do
    types = Java.hierarchy(java, class)

    ordered? =
      Enum.any?(types, &Enum.any?(&1.attributes["interfaces"] || [], fn i -> i in @ordered end))

    if ordered?,
      do: java |> Classes.runs(class.key, "getOrder()I", :all) |> constant(),
      else: Enum.find_value(types, &order(java, &1, @order))
  end

  defp order(java, element, annotations) do
    annotations
    |> Enum.flat_map(&Java.find(java, Java.annotations(element), &1))
    |> Enum.take(1)
    |> Enum.flat_map(&Java.values(&1, "value"))
    |> Enum.find(&is_integer/1)
  end

  defp constant(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}) do
    with [%{"value" => %{"constant" => text}}] <- Enum.filter(nodes, &(&1["kind"] == "return")),
         {order, ""} <- Integer.parse(text),
         do: order,
         else: (_ -> nil)
  end

  defp constant(_method), do: nil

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
  # implies (nil for a plain event listener), and whether it is that of Spring Modulith.
  defp listener_annotation(java, annotations) do
    case Java.find(java, annotations, @event_listener) do
      [] ->
        nil

      [listener | _] ->
        phase =
          java |> Java.find(annotations, @transactional) |> Enum.map(&phase/1) |> List.first()

        {listener, phase, Java.has?(java, annotations, @module_listener)}
    end
  end

  defp phase(annotation) do
    case get_in(annotation, ["values", "phase"]) do
      %{"constant" => constant} when is_binary(constant) -> String.downcase(constant)
      _ -> "after_commit"
    end
  end

  defp annotation_events(java, class, annotation, m) do
    named =
      for name <- ["classes", "value"],
          %{"class" => class} <- Java.values(annotation, name),
          is_binary(class),
          do: class

    case named do
      [] -> parameter_events(java, class, m)
      named -> for class <- Enum.uniq(named), do: {class, nil}
    end
  end

  # The event of a listener's only parameter: its type; for a
  # `PayloadApplicationEvent<X>`, the payload class `X`; for a type
  # parameter of the listener's class, also as the payload, what binds it.
  # Each with the type arguments that it asks for.
  defp parameter_events(java, class, m) do
    with [generic] when is_binary(generic) <- m.attributes["generic_parameters"],
         [_ | _] = events <- List.wrap(asked_for(generic)) ++ bound_events(java, class, generic) do
      events
    else
      _ -> for event <- plain_event(m), do: {event, nil}
    end
  end

  # The event class of a type as written with type arguments, and what it asks of an
  # event beside that class: these arguments, or to be the payload itself.
  defp asked_for(generic) do
    case Java.type_arguments(generic) do
      {_raw, []} ->
        nil

      {@payload, [argument]} ->
        with(class when class != nil <- payload(generic), do: {class, %{payload: argument}})

      {@relational <> _, [_]} ->
        with(class when class != nil <- payload(generic), do: {class, nil})

      {raw, _arguments} ->
        {raw, %{type: generic}}
    end
  end

  # The same for the type that binds the type parameter in `generic`.
  defp bound_event(argument, generic) do
    with class when class != nil <- class_argument(argument) do
      if String.starts_with?(generic, @payload),
        do: {class, %{payload: argument}},
        else: asked_for(argument) || {class, nil}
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
          event = bound_event(bound[variable], generic),
          uniq: true do
        event
      end
      |> Enum.concat(bean_events(java, class, variable, generic))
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
  defp bean_events(java, class, variable, generic) do
    index = Enum.find_index(class.attributes["type_parameters"], &(&1 == variable))

    for {_key, type} <- java.types,
        m <- Java.methods(java, type),
        Java.has?(java, Java.annotations(m), @bean),
        returned = Java.type_arguments(m.attributes["generic_returns"] || ""),
        event = bean_event(returned, class, {index, generic}, m),
        do: event
  end

  defp bean_event({raw, arguments}, %{key: raw}, {index, generic}, _m),
    do: bound_event(Enum.at(arguments, index) || "?", generic)

  defp bean_event({@application_listener, [argument]}, class, _bound, m) do
    nodes = nodes(m)

    created =
      for %{"kind" => "return", "value" => %{"node" => i}} <- nodes,
          do: Enum.at(nodes, i)["class"]

    if class.key in created, do: asked_for(argument) || bound_event(argument, "")
  end

  defp bean_event(_returned, _class, _bound, _m), do: nil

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
        for({event, _takes} <- parameter_events(java, class, m), do: called(m, event, false))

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
      for {event, takes} <- parameter_events(java, class, m) do
        %{
          event: event,
          takes: takes,
          method: m,
          synchronous: not Aspects.async?(java, class, m),
          precedence: class_order(java, class),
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
    returns = m.attributes["generic_returns"] || elem(parameters(m), 1)

    with true <- Java.has?(java, Java.annotations(m), @bean),
         {@application_listener, arguments} <- Java.type_arguments(returns),
         %{"nodes" => nodes} <- m.attributes["control_flow"] do
      named = Enum.find_value(arguments, &(asked_for(&1) || bound_event(&1, "")))

      for %{"kind" => "return", "value" => %{"node" => i} = value} <- nodes,
          node = Enum.at(nodes, i),
          target <- behind(java, nodes, unwrapped(node, value)),
          {event, takes} <- List.wrap(named || payload_of(node, target)),
          uniq: true,
          do: event |> lambda_listener(target) |> Map.put(:takes, takes)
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

  # `ApplicationListener<?>` names no event, but the function given to `forPayload` takes it.
  defp payload_of(%{"method" => @for_payload <> _}, target),
    do: for(event <- taken(target), do: {event, nil})

  defp payload_of(_node, _target), do: []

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
    nodes = nodes(m)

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
          synchronous: not Aspects.async?(java, class, m),
          precedence: class_order(java, class),
          phase: nil,
          condition: nil,
          heuristic: true
        }
      end

    unresolved = for {_class, m, []} <- found, do: m

    {listeners
     |> Enum.sort_by(&{&1.event, &1.method.key})
     |> EventThreads.settled(java)
     |> multicast(java), Enum.sort_by(unresolved, & &1.key)}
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
    returns = returning(java, classes)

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
      for({:ok, p} <- found, do: %{p | event: ToldTypes.event(flow, p.event, p.method, p.node)})
      |> Enum.uniq_by(&{&1.event, &1.method.id, &1.heuristic, &1.below, &1.line, &1.node})
      |> Enum.sort_by(&{&1.event, &1.method.key, &1.heuristic, &1.below, &1.line || 0, &1.node})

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
        {_lambda?, sites} <- Enum.group_by(m.arguments, & &1.lambda),
        {site, node} <- CallPlaces.nodes(element, sites, &publisher?(flow.java, &1, &2)),
        # That class publishes the event, or not: it is asked itself.
        node == nil or not own_publisher?(flow.java, owner(elem(node, 1))),
        found <- published(flow, element, site, node),
        do: found
  end

  defp line(%{"line" => line}) when is_integer(line) and line > 0, do: line
  defp line(_node), do: nil

  defp owner(%{"method" => key}), do: key |> String.split("#") |> hd()

  defp publisher?(java, class, name),
    do: {class, name} in @targets or (name in @publishing and own_publisher?(java, class))

  # Whether a class of the source publishes in the place of Spring.
  defp own_publisher?(java, name) do
    with %{} = class <- java.types[name] do
      Enum.any?(Java.hierarchy(java, class), fn %{attributes: a} ->
        Enum.any?(
          [a["super"] | a["interfaces"] || []],
          &(&1 in @publishers or &1 in @multicasters)
        )
      end)
    end || false
  end

  defp followed(sites) do
    for %{class: class} = s <- sites, class != nil and class not in @unspecific do
      {:ok,
       %{
         event: class,
         method: s.method,
         heuristic: not s.sure,
         below: false,
         line: s.line,
         node: s.node
       }
       |> Map.merge(Map.take(s, [:possible]))}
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
        registered = registered(flow, methods),
        declared = declared_events(flow, methods),
        m <- saving,
        {event, sure, below} <- declared ++ held(flow, m, registered) do
      {:ok, %{event: event, method: m, heuristic: not sure, below: below, line: nil, node: nil}}
    end
  end

  # The events that the methods of an aggregate register, each with the method if this
  # surely does.
  defp registered(flow, methods) do
    for m <- methods,
        {%{"kind" => "call", "method" => key} = node, at} <-
          Enum.with_index(nodes(m)),
        key =~ ~r/#(registerEvent|andEvent)\(Ljava\/lang\/Object;\)/,
        sites = SdmapJavaFlow.sites(flow, m, node, 0),
        %{class: class, sure: sure} <- sites,
        class != nil and class not in @unspecific,
        do: {class, if(sure and SdmapJavaFlow.always?(m, at), do: m.key)}
  end

  # The aggregate that `saving` gets holds an event for sure if every caller has called, on
  # that object, a method which registers it.
  defp held(flow, saving, registered) do
    for {event, by} <- Enum.group_by(registered, &elem(&1, 0), &elem(&1, 1)) do
      by = Enum.reject(by, &is_nil/1)
      {event, by != [] and SdmapJavaFlow.called_before?(flow, saving, 0, by), false}
    end
  end

  defp declared_events(flow, methods) do
    for m <- methods,
        Java.has?(flow.java, Java.annotations(m), @domain_events),
        returned = returned(m),
        found <- objects(flow, m, returned),
        do: found
  end

  # What a call publishes: the classes of its argument where it comes from,
  # each at the method that passes it. If that leaves a place open, also
  # what the bytecode before the call says about the argument; and if that
  # says nothing either, the classes that the open places guess.
  defp published(flow, element, argument, place) do
    node = with {at, node} <- place, do: Map.put(node, "at", at)
    sites = if node, do: SdmapJavaFlow.given(flow, element, node), else: []
    followed = followed(sites)

    if followed != [] and length(followed) == length(sites),
      do: followed,
      else: followed ++ guessed(declared(element, argument, node, sites != []), sites)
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
  defp declared(element, %{call: {_class, _name, descriptor}} = argument, node, flow?) do
    line = line(node)

    case {argument.type, Descriptor.method(descriptor)} do
      {{kind, event}, {:ok, {[_], _}}} when event not in @unspecific ->
        below = kind != :exact

        {:ok,
         %{
           event: event,
           method: element,
           heuristic: below or flow?,
           below: below,
           line: line,
           node: node["at"]
         }}

      _ ->
        {:unresolved, element, line}
    end
  end

  # What the value a method returns publishes: the event class that its
  # declared type names (`{:event, class, elements?}`: the type itself, the element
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

  # The listeners that answer with an event, each with what it returns.
  defp returning(java, classes) do
    for %{method: m} = l <- listeners(java, classes),
        not is_map_key(l, :callback),
        l.synchronous or future?(m),
        r = returned(m),
        uniq: true,
        do: {m, r}
  end

  # The caller of an `@Async` method gets no value, unless it is this future.
  defp future?(m), do: elem(parameters(m), 1) == @future

  defp named("java.lang.Void", _elements?), do: nil
  defp named(type, elements?) when type == nil or type in @unspecific, do: {:open, elements?}
  defp named(type, elements?), do: {:event, type, elements?}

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

  defp returned_events(flow, {m, returned}) do
    for {event, sure, below} <- objects(flow, m, returned) do
      found = %{event: event, method: m, heuristic: not sure, below: below, line: nil, node: nil}
      {:ok, Map.put(found, :phase, "after_returning")}
    end
  end

  # The classes of the objects or elements that the code of a method returns, each with
  # whether it surely does and whether that is only a declared type: the classes that it
  # creates, and the type that it declares.
  defp objects(flow, m, {:open, elements?}) do
    for {class, sure} <- SdmapJavaFlow.returned(flow, m, elements?),
        class not in @unspecific,
        do: {class, sure, false}
  end

  defp objects(flow, m, {:event, type, elements?}) do
    sure = for {class, true, _} <- objects(flow, m, {:open, elements?}), do: {class, true, false}
    # The one object that a method returns is all that it publishes; a list may have more.
    all? = List.keymember?(sure, type, 0) or (sure != [] and not elements?)
    if all?, do: sure, else: sure ++ [{type, false, true}]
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
        %{event: event, method: m, heuristic: false, below: false, line: nil, node: nil}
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
  # Types outside the map that say nothing about the type arguments of an event.
  @plain @roots ++ [@application_event, "java.util.EventObject", "java.io.Serializable"]

  @doc """
  What listeners hear an event by that has the super types `above`
  (`super_types/2`), as `asking/1` gives it: an event is heard by its class
  and by every class above it. Spring wraps an event that is no
  `ApplicationEvent` (a payload) into a `PayloadApplicationEvent`, so a
  listener of `ApplicationEvent` hears every event, as one of `Object` does,
  and a listener of `PayloadApplicationEvent` without a payload class hears
  every payload: a class whose super types the map knows up to `Object`,
  with no `ApplicationEvent` among them. One that is `{:only, class}` hears
  its class and those below.
  """
  @spec heard_by([String.t()]) :: [String.t() | {:only, String.t()}]
  def heard_by(above) do
    only = for class <- above, class in [@application_event, @payload], do: {:only, class}
    payload? = @application_event not in above and Enum.any?(above, &(&1 in @roots))
    Enum.uniq(above ++ only ++ @every ++ if(payload?, do: [@payload], else: []))
  end

  # What a listener hears by (`heard_by/1`): its event class. Where that
  # class is only what is left of a type parameter (`E` or
  # `PayloadApplicationEvent<E>` that no class below binds), Spring hands
  # the listener what its bean is declared for, which the map does not
  # know: `{:only, class}`, so that it is no listener of every event.
  defp hearing(%{event: event, method: m}) when event in [@application_event, @payload] do
    {raw, arguments} =
      Java.type_arguments(List.last(m.attributes["generic_parameters"] || []) || "")

    if Enum.any?([raw | arguments], &variable?/1), do: {:only, event}, else: event
  end

  defp hearing(l), do: l.event

  defp variable?(type), do: type != "" and not String.contains?(type, ".") and type != "?"

  @doc """
  The event of a listener as it declares it: its class, with the type arguments that it
  asks for, if any.
  """
  @spec own_event(listener()) :: String.t()
  def own_event(%{takes: %{} = takes, event: event}) do
    type = takes[:type] || takes[:payload]
    {_raw, arguments} = Java.type_arguments(type)
    named? = Enum.any?(arguments, &(&1 != "?" and not Generics.variable?(&1)))
    if named? and not String.starts_with?(type, "?"), do: type, else: event
  end

  def own_event(listener), do: listener.event

  @doc """
  What `hears/2` needs to know of a published event with the super types `above`; `open?`
  tells that its class is only a declared type, so that the object may be one of a class below.
  """
  @spec heard(Java.t(), String.t(), [String.t()], boolean()) :: heard()
  def heard(java, event, above, open?) do
    {raw, _} = Java.type_arguments(event)

    # A class of a library may tell its type arguments at run time.
    known? = &(java.types[&1] != nil or &1 in @plain or &1 == event)

    %{
      class: raw,
      generic: Generics.above(java, event),
      forgotten?: not open? and Enum.all?(above, known?),
      application?: @application_event in above
    }
  end

  @doc """
  What listeners that ask for type arguments, or for the payload itself, find an event by
  (`asking/1`), beside `heard_by/1`. So a listener is only compared with events that it may hear.
  """
  @spec typed(heard()) :: [tuple()]
  def typed(event) do
    told = for {raw, [_ | _] = given} <- event.generic, do: told(event, raw, given)
    lost = if forgotten?(event), do: Enum.map(event.generic, &{:forgotten, elem(&1, 0)}), else: []
    [{:payload, event.class} | told ++ lost]
  end

  defp told(event, raw, given) do
    if nil in given and (event.application? or not event.forgotten?),
      do: {:untold, raw},
      else: {:typed, raw, Enum.map(given, &raw(elem(&1 || Generics.object(), 0)))}
  end

  @doc "What a listener finds the events by that it may hear (`heard_by/1`, `typed/1`)."
  @spec asking(listener()) :: [String.t() | tuple()]
  def asking(%{takes: %{payload: type} = takes}) when binary_part(type, 0, 1) != "?" do
    raw = raw(type)
    [{:payload, raw} | if(takes[:by] == :method, do: [{:forgotten, raw}], else: [])]
  end

  def asking(%{takes: %{type: type}} = listener) do
    {raw, arguments} = Java.type_arguments(type)

    if Enum.any?(arguments, &(String.starts_with?(&1, "?") or Generics.variable?(&1))),
      do: [hearing(listener)],
      else: [{:typed, raw, Enum.map(arguments, &raw/1)}, {:untold, raw}]
  end

  def asking(listener), do: [hearing(listener)]

  defp raw(type), do: type |> Java.type_arguments() |> elem(0)

  @doc """
  Whether a listener that asks for `takes` hears an event, one of its class or of a class below it.
  Spring compares the type arguments of both. An object of `new Placed<>(order)` has forgotten
  its own, which counts as `Placed<Object>`, unless it tells them (`ResolvableTypeProvider`).
  An annotated method hears an `ApplicationEvent` that has forgotten them in any case. A
  listener of `PayloadApplicationEvent<X>` hears `X`, but no class below it.
  """
  @spec hears(takes(), heard()) :: Generics.holds()
  def hears(nil, _event), do: :sure
  def hears(%{payload: "?" <> _}, _event), do: :sure

  def hears(%{payload: type} = takes, event) do
    {raw, arguments} = Java.type_arguments(type)

    # Newer versions of Spring do not look at the payload of such an event.
    forgotten? = takes[:by] == :method and forgotten?(event)

    cond do
      forgotten? and (raw != event.class or arguments != []) -> :possible
      raw != event.class -> :never
      true -> fit(arguments, event, raw)
    end
  end

  def hears(%{type: type} = takes, event) do
    {raw, arguments} = Java.type_arguments(type)

    if takes[:by] == :method and event.application? and event.forgotten? and forgotten?(event),
      do: :sure,
      else: fit(arguments, event, raw)
  end

  # Spring looks at the type arguments of all types above the class at once.
  defp forgotten?(event), do: Enum.any?(event.generic, fn {_type, given} -> nil in given end)

  defp fit(arguments, event, raw) do
    given = event.generic[raw] || []
    forgotten = if event.forgotten?, do: Generics.object()

    Generics.all_fit(
      arguments,
      for({_, i} <- Enum.with_index(arguments), do: Enum.at(given, i) || forgotten)
    )
  end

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
