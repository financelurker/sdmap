# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Events do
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
      parameter.

  Listeners that decide in code (`SmartApplicationListener`,
  `GenericApplicationListener`) come from `deciding_listeners/3`.

  A parameter `PayloadApplicationEvent<X>` (its generic type, see the
  method attribute `generic_parameters`) listens to the payload class `X`.

  Any class can be an event type, also `Object` or `ApplicationEvent`,
  which receive every event.

  A listener is synchronous (it runs in the publisher's thread, before
  publishing returns) unless it is transactional or annotated with
  `@Async`, on the method or its class. The `condition` of the annotation
  is kept as written.

  Publishers (`publishers/3`):

    * a call of `publishEvent` on an `ApplicationEventPublisher` or an
      application context publishes its argument. The event class comes from
      the bytecode before the call (`SdmJavaArchive.ClassFile`, option
      `arguments`): exact for `publishEvent(new OrderPlaced(...))`, a
      heuristic for the declared type of a value from a call, a field, a
      variable or a parameter. A call whose argument has no type, or only
      `Object`, `ApplicationEvent` or `ApplicationEvent`'s own super types,
      is returned as unresolved, with its line;
    * a method with `@EventListener` (or the other listener annotations)
      that returns a value publishes it as a new event: a heuristic for the
      declared return type; for an array, or a `Collection`, `List` or
      `Set` with a type argument (`generic_returns`), the element type, as
      Spring publishes each element. Other generic containers and `void`
      publish nothing.

  Nothing is executed.
  """

  alias SdmJavaArchive.{ClassFile, Descriptor}
  alias SdmSpring.Java

  @event_listener "org.springframework.context.event.EventListener"
  @transactional "org.springframework.transaction.event.TransactionalEventListener"
  @module_listener "org.springframework.modulith.events.ApplicationModuleListener"
  @async "org.springframework.scheduling.annotation.Async"
  @application_listener "org.springframework.context.ApplicationListener"

  @publishers [
    "org.springframework.context.ApplicationEventPublisher",
    "org.springframework.context.ApplicationContext",
    "org.springframework.context.ConfigurableApplicationContext",
    "org.springframework.context.support.AbstractApplicationContext",
    "org.springframework.context.support.GenericApplicationContext",
    "org.springframework.web.context.WebApplicationContext",
    "org.springframework.web.context.ConfigurableWebApplicationContext"
  ]
  @targets for p <- @publishers, do: {p, "publishEvent"}

  # Types that say nothing about which event is published.
  @unspecific [
    "java.lang.Object",
    "org.springframework.context.ApplicationEvent",
    "java.util.EventObject",
    "java.io.Serializable"
  ]

  @primitives ~w(boolean byte char short int long float double void)

  # Spring publishes each element of a returned array or collection.
  @collections ~w(java.util.Collection java.util.List java.util.Set)

  @payload "org.springframework.context.PayloadApplicationEvent"

  @typedoc """
  A listener: the event class it listens to, the method, whether it runs
  in the publisher's thread before publishing returns, the transaction
  phase it runs in (lower case, such as `after_commit`) and the condition
  as written.
  """
  @type listener :: %{
          event: String.t(),
          method: SdmSdk.Element.t(),
          synchronous: boolean(),
          phase: String.t() | nil,
          condition: String.t() | nil,
          heuristic: boolean()
        }

  @typedoc """
  A publisher: the event class, the publishing method, whether the class
  was found by a heuristic, and the source line of the call (`nil` for a
  listener's return value, or where the line is not known).
  """
  @type publisher :: %{
          event: String.t(),
          method: SdmSdk.Element.t(),
          heuristic: boolean(),
          line: pos_integer() | nil
        }

  @typedoc "A call of `publishEvent` whose event class is not known: the method and the line."
  @type unresolved :: {SdmSdk.Element.t(), pos_integer() | nil}

  @doc "The event listeners among the methods of `classes`, sorted by event class and method key."
  @spec listeners(Java.t(), [SdmSdk.Element.t()]) :: [listener()]
  def listeners(java, classes) do
    for class <- classes,
        m <- Java.methods(java, class),
        listener <- annotated(java, class, m) ++ implemented(java, class, m),
        uniq: true do
      listener
    end
    |> Enum.uniq_by(&{&1.event, &1.method.id})
    |> Enum.sort_by(&{&1.event, &1.method.key})
  end

  defp annotated(java, class, m) do
    annotations = Java.annotations(m)

    case listener_annotation(java, annotations) do
      nil ->
        []

      {a, phase} ->
        async? = phase != nil or async?(java, class, m)

        for event <- annotation_events(a, m) do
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
  end

  # The listener annotation of a method and the transaction phase it
  # implies (nil for a plain event listener).
  defp listener_annotation(java, annotations) do
    module = Java.find(java, annotations, @module_listener)
    transactional = Java.find(java, annotations, @transactional)
    plain = Java.find(java, annotations, @event_listener)

    cond do
      module != [] -> {hd(module), "after_commit"}
      transactional != [] -> {hd(transactional), phase(hd(transactional))}
      plain != [] -> {hd(plain), nil}
      true -> nil
    end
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

  defp annotation_events(annotation, m) do
    named =
      for name <- ["classes", "value"],
          %{"class" => class} <- Java.values(annotation, name),
          is_binary(class),
          do: class

    case named do
      [] -> parameter_events(m)
      named -> Enum.uniq(named)
    end
  end

  # The event of a listener's only parameter: its type, or for a
  # `PayloadApplicationEvent<X>`, the payload class `X`.
  defp parameter_events(m) do
    payload =
      case m.attributes["generic_parameters"] do
        [generic] when is_binary(generic) -> payload(generic)
        _ -> nil
      end

    if payload, do: [payload], else: plain_event(m)
  end

  defp plain_event(m) do
    case parameters(m) do
      {[type], _return} -> if listened?(type), do: [type], else: []
      _ -> []
    end
  end

  defp payload(generic) do
    case type_arguments(generic) do
      {@payload, [argument]} -> class_argument(argument)
      _ -> nil
    end
  end

  # Any class can be listened to, also `Object` (every event).
  defp listened?(type), do: type not in @primitives and not String.ends_with?(type, "[]")

  defp implemented(java, class, m) do
    if Java.method_name(m) == "onApplicationEvent" and
         "bridge" not in Map.get(m.attributes, "access", []) and
         application_listener?(java, class) do
      for event <- parameter_events(m) do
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
  @spec deciding_listeners(Java.t(), [SdmSdk.Element.t()], (SdmSdk.Element.t() ->
                                                              {:ok, binary()}
                                                              | {:error, term()})) ::
          {[listener()], [SdmSdk.Element.t()]}
  def deciding_listeners(java, classes, read) do
    found =
      for class <- classes,
          deciding?(java, class),
          m <- Java.methods(java, class),
          Java.method_name(m) == "onApplicationEvent",
          "bridge" not in Map.get(m.attributes, "access", []),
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
  The event publishers among the methods of `classes`, sorted, and the
  calls of `publishEvent` whose event class is not known; `read` gives a
  class's class file bytes.
  """
  @spec publishers(Java.t(), [SdmSdk.Element.t()], (SdmSdk.Element.t() ->
                                                      {:ok, binary()} | {:error, term()})) ::
          {[publisher()], [unresolved()]}
  def publishers(java, classes, read) do
    returns =
      for %{method: m} <- listeners(java, classes),
          {_params, return} <- [parameters(m)],
          event = returned(return, m.attributes["generic_returns"]),
          uniq: true,
          do: {:ok, %{event: event, method: m, heuristic: true, line: nil}}

    calls =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, "publishEvent") != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, arguments: @targets)],
          found <- calls(java, class, parsed),
          do: found

    found = returns ++ calls

    publishers =
      for({:ok, p} <- found, do: p)
      |> Enum.uniq_by(&{&1.event, &1.method.id, &1.heuristic, &1.line})
      |> Enum.sort_by(&{&1.event, &1.method.key, &1.heuristic, &1.line || 0})

    unresolved =
      for({:unresolved, m, line} <- found, do: {m, line})
      |> Enum.uniq_by(fn {m, line} -> {m.id, line} end)
      |> Enum.sort_by(fn {m, line} -> {m.key, line || 0} end)

    {publishers, unresolved}
  end

  defp calls(java, class, parsed) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        argument <- m.arguments do
      line = Java.call_line(element, argument)

      case argument.type do
        {kind, event} when event not in @unspecific ->
          {:ok, %{event: event, method: element, heuristic: kind != :exact, line: line}}

        _ ->
          {:unresolved, element, line}
      end
    end
  end

  # The event a listener's return value publishes: its class, or the
  # element class of an array or of a collection with its type argument.
  defp returned(return, generic) do
    type = String.replace_suffix(return, "[]", "")

    cond do
      String.ends_with?(type, "[]") -> nil
      type in @collections -> element(generic)
      true -> reference(type)
    end
  end

  defp element(generic) when is_binary(generic) do
    case type_arguments(generic) do
      {raw, [argument]} when raw in @collections ->
        argument |> class_argument() |> then(&(&1 && reference(&1)))

      _ ->
        nil
    end
  end

  defp element(_generic), do: nil

  # A generic type `Raw<A, B<C>>` as its raw class and its type arguments
  # as written; a type without arguments has none.
  defp type_arguments(type) do
    case String.split(type, "<", parts: 2) do
      [raw, rest] ->
        if String.ends_with?(rest, ">"),
          do: {raw, split_arguments(String.slice(rest, 0..-2//1))},
          else: {raw, []}

      [raw] ->
        {raw, []}
    end
  end

  defp split_arguments(text) do
    {parts, current, _depth} =
      text
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<", {parts, current, d} -> {parts, current <> "<", d + 1}
        ">", {parts, current, d} -> {parts, current <> ">", d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    [current | parts] |> Enum.reverse() |> Enum.map(&String.trim/1)
  end

  # The class a type argument names: `X`, `X<...>` or `? extends X`;
  # nil for a type variable, `?` or `? super X`.
  defp class_argument("? extends " <> bound), do: class_argument(bound)
  defp class_argument("?" <> _), do: nil

  defp class_argument(argument) do
    {raw, _} = type_arguments(argument)
    if String.contains?(raw, "."), do: raw, else: nil
  end

  defp parameters(m) do
    case Descriptor.method("(" <> (m.key |> String.split("(", parts: 2) |> List.last())) do
      {:ok, {params, return}} -> {params, return}
      :error -> {[], "void"}
    end
  end

  defp reference(type) do
    if type in @primitives or String.ends_with?(type, "[]") or type in @unspecific,
      do: nil,
      else: type
  end

  @doc """
  The super types of an event class as far as the map knows them: the
  class itself, the classes and interfaces of the map above it, and the
  super types they name, also from outside the map.
  """
  @spec super_types(Java.t(), String.t()) :: [String.t()]
  def super_types(java, event) do
    case java.types[event] do
      nil ->
        [event]

      class ->
        for c <- Java.hierarchy(java, class),
            name <- [
              c.key | List.wrap(c.attributes["super"]) ++ Map.get(c.attributes, "interfaces", [])
            ],
            uniq: true,
            do: name
    end
  end
end
