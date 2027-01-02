# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventListenersTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{Events, Java}

  @p "io.sdmap.listen."
  @listener %{"type" => "org.springframework.context.event.EventListener", "values" => %{}}
  @application_listener "org.springframework.context.ApplicationListener"

  defp class(name, attributes) do
    defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
    Element.new("unit", "app", @p <> name, attributes: Map.merge(defaults, attributes))
  end

  defp method(owner, signature, attributes \\ %{}) do
    defaults = %{"kind" => "method", "access" => [], "annotations" => []}

    Element.new("function", "app", owner.key <> "#" <> signature,
      parent: owner.id,
      attributes: Map.merge(defaults, attributes)
    )
  end

  defp on(event), do: "on(L#{String.replace(@p <> event, ".", "/")};)V"

  # The listeners as {method, event class}, both without the package.
  defp listeners(elements) do
    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)

    for l <- Events.listeners(java, Java.classes(java)),
        do: {String.replace(l.method.key, @p, ""), String.replace(l.event, @p, "")}
  end

  test "the method that implements an annotated method of an interface is the listener" do
    port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
    adapter = class("Adapter", %{"interfaces" => [port.key]})

    elements = [
      port,
      method(port, on("Placed"), %{"access" => ["abstract"], "annotations" => [@listener]}),
      adapter,
      method(adapter, on("Placed")),
      method(adapter, on("Other"))
    ]

    assert listeners(elements) == [{"Adapter#" <> on("Placed"), "Placed"}]
  end

  test "@Async on the method of the interface holds for the listener of the class" do
    async = %{"type" => "org.springframework.scheduling.annotation.Async", "values" => %{}}

    synchronous = fn on_method, on_class ->
      port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
      base = class("Base", %{"annotations" => on_class})
      adapter = class("Adapter", %{"interfaces" => [port.key], "super" => base.key})
      declared = %{"access" => ["abstract"], "annotations" => [@listener | on_method]}
      methods = [method(port, on("Placed"), declared), method(adapter, on("Placed"))]
      artifact = Element.new("artifact", "app", "app")
      java = Java.of(Java.base([artifact, port, base, adapter | methods]), artifact)
      for l <- Events.listeners(java, Java.classes(java)), do: l.synchronous
    end

    assert synchronous.([], []) == [true]
    assert synchronous.([async], []) == [false]
    assert synchronous.([], [async]) == [false]
  end

  test "a multicaster of the application with an executor runs listeners without a phase aside" do
    bean = %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}
    late = "org.springframework.transaction.event.TransactionalEventListener"
    config = class("Config", %{})
    shop = class("Shop", %{})
    set = "org.springframework.context.event.SimpleApplicationEventMulticaster#setTaskExecutor("
    task = "org.springframework.core.task."

    synchronous = fn name, executor ->
      nodes = [
        %{"kind" => "create", "class" => executor},
        %{"kind" => "call", "method" => set <> "L;)V", "from" => [%{"node" => 0}]}
      ]

      elements = [
        method(config, name <> "()V", %{
          "annotations" => [bean],
          "control_flow" => %{"nodes" => nodes}
        }),
        method(shop, on("Placed"), %{"annotations" => [@listener]}),
        method(shop, on("Paid"), %{"annotations" => [%{"type" => late, "values" => %{}}]})
      ]

      artifact = Element.new("artifact", "app", "app")
      java = Java.of(Java.base([artifact, config, shop | elements]), artifact)

      for l <- Events.listeners(java, Java.classes(java)),
          into: %{},
          do: {String.replace(l.event, @p, ""), l.synchronous}
    end

    name = "applicationEventMulticaster"
    plain = synchronous.("other", task <> "SimpleAsyncTaskExecutor")
    assert plain["Placed"]
    assert synchronous.(name, task <> "SyncTaskExecutor") == plain
    assert synchronous.(name, task <> "SimpleAsyncTaskExecutor") == %{plain | "Placed" => false}
  end

  test "a multicaster of an own class that may keep an event makes its listeners possible" do
    bean = %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}
    above = "org.springframework.context.event.SimpleApplicationEventMulticaster"
    event = "(Lorg/springframework/context/ApplicationEvent;)V"
    config = class("Config", %{})
    shop = class("Shop", %{})
    own = class("Own", %{"super" => above})

    runs = fn ways ->
      made = [%{"kind" => "create", "class" => own.key}]
      on = %{"kind" => "call", "method" => above <> "#multicastEvent" <> event}
      nodes = [%{"kind" => "initial"}, on, %{"kind" => "return"}, %{"kind" => "final"}]
      edges = for {from, to} <- ways, do: %{"from" => from, "to" => to}
      flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}

      elements = [
        config,
        method(config, "applicationEventMulticaster()V", %{
          "annotations" => [bean],
          "control_flow" => %{"nodes" => made}
        }),
        own,
        method(own, "multicastEvent" <> event, %{"control_flow" => flow}),
        shop,
        method(shop, on("Placed"), %{"annotations" => [@listener]})
      ]

      artifact = Element.new("artifact", "app", "app")
      java = Java.of(Java.base([artifact | elements]), artifact)
      for l <- Events.listeners(java, Java.classes(java)), do: l[:runs]
    end

    assert runs.([{0, 1}, {1, 2}, {2, 3}]) == [nil]
    assert runs.([{0, 1}, {0, 2}, {1, 2}, {2, 3}]) == ["possible"]
  end

  test "which of several listeners comes first is the number of its @Order" do
    order =
      &%{"type" => "org.springframework.core.annotation.Order", "values" => %{"value" => &1}}

    precedence = fn elements ->
      artifact = Element.new("artifact", "app", "app")
      java = Java.of(Java.base([artifact | elements]), artifact)
      for l <- Events.listeners(java, Java.classes(java)), do: l[:precedence]
    end

    # Of the method, or of the one above that it implements, not of the class.
    port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
    declared = %{"access" => ["abstract"], "annotations" => [@listener, order.(7)]}
    bean = class("Bean", %{"interfaces" => [port.key], "annotations" => [order.(1)]})
    by_method = [bean, method(bean, on("Paid"), %{"annotations" => [@listener, order.(-5)]})]
    assert precedence.(by_method) == [-5]
    above = [port, method(port, on("Placed"), declared), bean, method(bean, on("Placed"))]
    assert precedence.(above) == [7]
    assert precedence.([bean, method(bean, on("Sent"), %{"annotations" => [@listener]})]) == [nil]

    # Of the class of an `ApplicationListener`, or what its `getOrder()` gives.
    listener = &class("Listens", Map.put(&2, "interfaces", [@application_listener | &1]))
    hears = &method(&1, "onApplicationEvent(L#{String.replace(@p, ".", "/")}Paid;)V")
    plain = listener.([], %{"annotations" => [order.(3)]})
    assert precedence.([plain, hears.(plain)]) == [3]

    ordered = listener.(["org.springframework.core.Ordered"], %{})

    gives = fn value ->
      nodes = [%{"kind" => "return", "value" => value}]
      code = method(ordered, "getOrder()I", %{"control_flow" => %{"nodes" => nodes}})
      precedence.([ordered, hears.(ordered), code])
    end

    assert gives.(%{"constant" => "10"}) == [10]
    assert gives.(%{"field" => "order", "of" => %{"this" => true}}) == [nil]
  end

  test "an override listens by the annotation above; an abstract method never listens" do
    base = class("Base", %{"access" => ["abstract"]})
    sub = class("Sub", %{"super" => base.key})
    deep = class("Deep", %{"super" => sub.key})

    elements = [
      base,
      method(base, on("Placed"), %{"access" => ["abstract"], "annotations" => [@listener]}),
      method(base, on("Paid"), %{"annotations" => [@listener]}),
      sub,
      method(sub, on("Placed")),
      method(sub, on("Paid"), %{"access" => ["private"]}),
      deep,
      method(deep, on("Paid")),
      method(deep, "on(L#{String.replace(@p, ".", "/")}Paid;I)V")
    ]

    assert listeners(elements) == [
             {"Base#" <> on("Paid"), "Paid"},
             {"Deep#" <> on("Paid"), "Paid"},
             {"Sub#" <> on("Placed"), "Placed"}
           ]
  end

  test "a listener method that beans inherit names the classes of these beans" do
    component = %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
    base = class("Base", %{"access" => ["abstract"]})
    bean = &class(&1, %{"super" => base.key, "annotations" => [component]})
    [first, second, own] = Enum.map(["First", "Second", "Own"], bean)
    alone = class("Alone", %{"annotations" => [component]})
    # The beans below a class with a type parameter may each hear another event.
    {generic, handle} = handler()
    bound = &extending(&1, generic, @p <> &2, %{"annotations" => [component]})

    elements = [
      generic,
      handle,
      bound.("OnPlaced", "Placed"),
      bound.("OnPaid", "Paid"),
      base,
      method(base, on("Placed"), %{"annotations" => [@listener]}),
      first,
      second,
      # No bean, and a bean that overrides the method: a listener of its own.
      class("Plain", %{"super" => base.key}),
      own,
      method(own, on("Placed")),
      alone,
      method(alone, on("Paid"), %{"annotations" => [@listener]})
    ]

    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)

    beans =
      for l <- Events.listeners(java, Java.classes(java)),
          into: %{},
          do: {String.replace(l.method.key, @p, ""), l.beans}

    assert beans == %{
             ("Base#" <> on("Placed")) => [@p <> "First", @p <> "Second"],
             ("Own#" <> on("Placed")) => nil,
             ("Alone#" <> on("Paid")) => nil,
             "Handler#handle(Ljava/lang/Object;)V" => nil
           }
  end

  # A handler whose listener method takes the type parameter of its class,
  # which the compiler erases to `Object`.
  defp handler do
    base = class("Handler", %{"access" => ["abstract"], "type_parameters" => ["T"]})

    handle =
      method(base, "handle(Ljava/lang/Object;)V", %{
        "annotations" => [@listener],
        "generic_parameters" => ["T"]
      })

    {base, handle}
  end

  defp extending(name, base, argument, attributes \\ %{}) do
    bound = %{"super" => base.key, "generic_super" => "#{base.key}<#{argument}>"}
    class(name, Map.merge(bound, attributes))
  end

  test "a listener that takes a type parameter listens to what the classes below bind" do
    {base, handle} = handler()

    middle =
      extending("Middle", base, "T", %{"access" => ["abstract"], "type_parameters" => ["T"]})

    elements = [
      base,
      handle,
      extending("Orders", base, @p <> "Placed"),
      extending("Wrapped", base, "#{@p}Changed<#{@p}Placed>"),
      middle,
      extending("Refunds", middle, @p <> "Refunded"),
      extending("Open", base, "?")
    ]

    assert listeners(elements) ==
             for(
               event <- ~w(Changed Placed Refunded),
               do: {"Handler#handle(Ljava/lang/Object;)V", event}
             )

    assert listeners(Enum.shuffle(elements)) == listeners(elements)
  end

  test "a type parameter that no class binds listens to its bound" do
    {base, handle} = handler()

    assert listeners([base, handle]) == [
             {"Handler#handle(Ljava/lang/Object;)V", "java.lang.Object"}
           ]
  end

  test "an ApplicationListener through a generic base class listens to what is bound" do
    base =
      class("Typed", %{
        "access" => ["abstract"],
        "type_parameters" => ["E"],
        "interfaces" => [@application_listener],
        "generic_interfaces" => [@application_listener <> "<E>"]
      })

    receive = "onApplicationEvent(Lorg/springframework/context/ApplicationEvent;)V"

    elements = [
      base,
      method(base, receive, %{"access" => ["public"], "generic_parameters" => ["E"]}),
      extending("Shipments", base, @p <> "Shipped")
    ]

    assert listeners(elements) == [{"Typed#" <> receive, "Shipped"}]
  end

  # A generic interface and a class that implements it for `Placed`: the
  # compiler adds a bridge method with the erased signature and copies the
  # annotations of the real method to it.
  defp bridged(interface_annotations, class_annotations) do
    port = class("Handles", %{"kind" => "interface", "access" => ["abstract"]})
    impl = class("PlacedHandler", %{"interfaces" => [port.key]})

    [
      port,
      method(port, "handle(Ljava/lang/Object;)V", %{
        "access" => ["abstract", "public"],
        "annotations" => interface_annotations,
        "generic_parameters" => ["T"]
      }),
      impl,
      method(impl, "handle(L#{String.replace(@p, ".", "/")}Placed;)V", %{
        "access" => ["public"],
        "annotations" => class_annotations
      }),
      method(impl, "handle(Ljava/lang/Object;)V", %{
        "access" => ["bridge", "public", "synthetic"],
        "annotations" => class_annotations
      })
    ]
  end

  test "behind a bridge method, the method it stands for is the listener" do
    real = {"PlacedHandler#handle(L#{String.replace(@p, ".", "/")}Placed;)V", "Placed"}

    assert listeners(bridged([@listener], [])) == [real]
    assert listeners(bridged([], [@listener])) == [real]
    assert listeners(bridged([@listener], [@listener])) == [real]
    assert listeners(bridged([], [])) == []
  end

  @bean %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}

  # A method that returns node 0 of `nodes`, as an `ApplicationListener`
  # of `event`.
  defp handing_out(owner, name, event, nodes, annotations \\ [@bean]) do
    method(owner, name <> "()L#{String.replace(@application_listener, ".", "/")};", %{
      "annotations" => annotations,
      "generic_returns" => "#{@application_listener}<#{event}>",
      "control_flow" => %{"nodes" => nodes ++ [%{"kind" => "return", "value" => %{"node" => 0}}]}
    })
  end

  test "a bean method that returns a lambda or a method reference makes its target the listener" do
    config = class("Config", %{})
    handler = class("Handler", %{})
    lambda = method(config, "lambda$placed$0(L#{String.replace(@p, ".", "/")}Placed;)V")
    handle = method(handler, on("Paid"))
    hand = &%{"kind" => "call", "lambda" => true, "method" => &1.key}

    elements = [
      config,
      lambda,
      handler,
      handle,
      handing_out(config, "placed", @p <> "Placed", [hand.(lambda)]),
      handing_out(config, "paid", "? extends #{@p}Paid", [hand.(handle)]),
      handing_out(
        config,
        "wrapped",
        "org.springframework.context.PayloadApplicationEvent<#{@p}Sent>",
        [hand.(handle)]
      ),
      # Not a bean, a type variable, a target outside the map, no lambda.
      handing_out(config, "plain", @p <> "Other", [hand.(handle)], []),
      handing_out(config, "open", "E", [hand.(handle)]),
      handing_out(config, "foreign", @p <> "Other", [hand.(%{key: "x.Y#on()V"})]),
      handing_out(config, "called", @p <> "Other", [%{"kind" => "call", "method" => handle.key}])
    ]

    assert listeners(elements) == [
             {"Handler#" <> on("Paid"), "Paid"},
             {"Config#lambda$placed$0(Lio/sdmap/listen/Placed;)V", "Placed"},
             {"Handler#" <> on("Paid"), "Sent"}
           ]
  end

  test "a bean method binds the type parameter of the listener class it declares" do
    payload = "org.springframework.context.PayloadApplicationEvent"
    listening = %{"interfaces" => [@application_listener]}
    adapter = class("Adapter", Map.put(listening, "type_parameters", ["E"]))
    typed = class("Typed", Map.put(listening, "type_parameters", ["S", "E"]))
    config = class("Config", %{})
    hears = &"onApplicationEvent(L#{String.replace(&1, ".", "/")};)V"

    declaring = fn name, generic, annotations, nodes ->
      method(config, name <> "()Ljava/lang/Object;", %{
        "annotations" => annotations,
        "generic_returns" => generic,
        "control_flow" => %{"nodes" => nodes}
      })
    end

    creating = &[%{"kind" => "create", "class" => &1.key}, back(%{"node" => 0})]

    elements = [
      adapter,
      method(adapter, hears.(payload), %{"generic_parameters" => ["#{payload}<E>"]}),
      typed,
      method(typed, hears.("java.lang.Object"), %{"generic_parameters" => ["E"]}),
      config,
      # By the return type, by the listener type where the class is created, by a class below.
      declaring.("placed", "#{adapter.key}<#{@p}Placed>", [@bean], []),
      declaring.("sent", "#{typed.key}<java.lang.String, #{@p}Sent>", [@bean], []),
      declaring.(
        "paid",
        "#{@application_listener}<#{payload}<#{@p}Paid>>",
        [@bean],
        creating.(adapter)
      ),
      extending("Refunds", adapter, @p <> "Refunded"),
      # No bean, no class as the argument, another class created.
      declaring.("plain", "#{adapter.key}<#{@p}Other>", [], []),
      declaring.("open", "#{adapter.key}<?>", [@bean], []),
      declaring.("other", "#{@application_listener}<#{@p}Other>", [@bean], creating.(config))
    ]

    assert Enum.sort(listeners(elements)) == [
             {"Adapter#" <> hears.(payload), "Paid"},
             {"Adapter#" <> hears.(payload), "Placed"},
             {"Adapter#" <> hears.(payload), "Refunded"},
             {"Typed#" <> hears.("java.lang.Object"), "Sent"}
           ]

    assert listeners(Enum.shuffle(elements)) == listeners(elements)
  end

  test "a bean method that returns forPayload of a lambda makes its target the listener" do
    config = class("Config", %{})
    lambda = method(config, "lambda$sent$0(L#{String.replace(@p, ".", "/")}Sent;)V")
    wrap = @application_listener <> "#forPayload(Ljava/util/function/Consumer;)L"
    payload = "org.springframework.context.PayloadApplicationEvent<#{@p}Sent>"

    wrapped = fn name, call, payload ->
      nodes = [%{"kind" => "call", "lambda" => true, "method" => lambda.key}, call]
      bean = handing_out(config, name, payload, nodes)
      returns = %{"kind" => "return", "value" => %{"node" => 1}}
      put_in(bean.attributes["control_flow"]["nodes"], nodes ++ [returns])
    end

    for_payload = %{"kind" => "call", "method" => wrap, "from" => [%{"node" => 0}]}

    elements = [
      config,
      lambda,
      wrapped.("sent", for_payload, payload),
      # Another method wraps the lambda; forPayload of something else.
      wrapped.("other", %{for_payload | "method" => "x.Y#of()V"}, payload),
      wrapped.("open", %{for_payload | "from" => [%{"parameter" => 0}]}, payload)
    ]

    sent = [{"Config#lambda$sent$0(Lio/sdmap/listen/Sent;)V", "Sent"}]
    assert listeners(elements) == sent
    # `ApplicationListener<?>`: what the lambda takes tells the event.
    assert listeners([config, lambda, wrapped.("any", for_payload, "?")]) == sent
  end

  test "a lambda or a method reference that the code adds as a listener listens" do
    registrar = class("Registrar", %{})
    handler = class("Handler", %{})
    slashed = String.replace(@p, ".", "/")
    lambda = method(registrar, "lambda$new$0(Ljava/lang/String;L#{slashed}Placed;)V")
    handle = method(handler, on("Paid"))

    wrapped =
      method(handler, "wrapped(Lorg/springframework/context/PayloadApplicationEvent;)V", %{
        "generic_parameters" => ["org.springframework.context.PayloadApplicationEvent<#{@p}Sent>"]
      })

    add = &"#{&1}#addApplicationListener(L#{String.replace(@application_listener, ".", "/")};)V"
    hand = &%{"kind" => "call", "lambda" => true, "method" => &1}

    adding = fn name, nodes ->
      method(registrar, name <> "()V", %{"control_flow" => %{"nodes" => nodes}})
    end

    context = "org.springframework.context.ConfigurableApplicationContext"
    multicaster = "org.springframework.context.event.ApplicationEventMulticaster"

    elements = [
      registrar,
      lambda,
      handler,
      handle,
      wrapped,
      adding.("lambda", [
        hand.(lambda.key),
        %{"kind" => "call", "method" => add.(context), "from" => [%{"node" => 0}]}
      ]),
      adding.("reference", [
        hand.(handle.key),
        hand.(wrapped.key),
        %{"kind" => "call", "method" => add.(multicaster), "from" => [%{"node" => 0}]},
        %{"kind" => "call", "method" => add.(multicaster), "from" => [%{"node" => 1}]}
      ]),
      # An object of a class, a target outside the map, another method.
      adding.("object", [
        %{"kind" => "create", "class" => @p <> "Handler"},
        %{"kind" => "call", "method" => add.(context), "from" => [%{"node" => 0}]}
      ]),
      adding.("foreign", [
        hand.("x.Y#on(Lx/Event;)V"),
        %{"kind" => "call", "method" => add.(context), "from" => [%{"node" => 0}]}
      ]),
      adding.("other", [
        hand.(handle.key),
        %{"kind" => "call", "method" => "x.Bus#register(Lx/L;)V", "from" => [%{"node" => 0}]}
      ])
    ]

    assert listeners(elements) == [
             {"Handler#" <> on("Paid"), "Paid"},
             {"Registrar#lambda$new$0(Ljava/lang/String;Lio/sdmap/listen/Placed;)V", "Placed"},
             {"Handler#wrapped(Lorg/springframework/context/PayloadApplicationEvent;)V", "Sent"}
           ]
  end

  # An annotation of the application's own that is an event listener and
  # hands the attribute `name` on with `@AliasFor`.
  defp composed(name, alias) do
    type = class("On", %{"kind" => "annotation", "annotations" => [@listener]})
    to = %{"type" => "org.springframework.core.annotation.AliasFor", "values" => alias}

    [type, method(type, name <> "()[Ljava/lang/Class;", %{"annotations" => [to]})]
  end

  defp used(name, classes),
    do: %{
      "type" => @p <> "On",
      "values" => %{name => for(c <- classes, do: %{"class" => @p <> c})}
    }

  test "an attribute with @AliasFor hands its classes to the listener annotation" do
    to = %{"class" => "org.springframework.context.event.EventListener"}
    bean = class("Bean", %{})

    listening = fn name, alias, values ->
      listeners(
        composed(name, alias) ++
          [bean, method(bean, "on()V", %{"annotations" => [used(name, values)]})]
      )
    end

    both = [{"Bean#on()V", "Paid"}, {"Bean#on()V", "Placed"}]

    assert listening.("value", %{"annotation" => to, "attribute" => "classes"}, ~w(Placed Paid)) ==
             both

    assert listening.("events", %{"annotation" => to, "value" => "value"}, ~w(Placed Paid)) ==
             both

    assert listening.("classes", %{"annotation" => to}, ["Paid"]) == [{"Bean#on()V", "Paid"}]

    # Another attribute, another annotation, no alias.
    assert listening.("value", %{"annotation" => to, "attribute" => "condition"}, ["Paid"]) == []
    assert listening.("value", %{"annotation" => %{"class" => "x.Other"}}, ["Paid"]) == []
    assert listening.("value", %{}, ["Paid"]) == []
  end

  test "the classes of an alias win over the parameter, also on the method above" do
    port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
    adapter = class("Adapter", %{"interfaces" => [port.key]})
    to = %{"class" => "org.springframework.context.event.EventListener"}

    elements =
      composed("value", %{"annotation" => to, "attribute" => "classes"}) ++
        [
          port,
          method(port, on("Order"), %{
            "access" => ["abstract"],
            "annotations" => [used("value", ["Placed"])]
          }),
          adapter,
          method(adapter, on("Order"))
        ]

    assert listeners(elements) == [{"Adapter#" <> on("Order"), "Placed"}]
  end

  # What a listener with this return type, generic return type and control
  # flow publishes: {event class, heuristic, below}.
  defp returning(return, generic, nodes) do
    bean = class("Bean", %{})
    create = fn name -> %{"kind" => "create", "class" => @p <> name} end
    nodes = for node <- nodes, do: if(is_binary(node), do: create.(node), else: node)

    listener =
      method(bean, String.replace_suffix(on("Placed"), "V", return), %{
        "annotations" => [@listener],
        "generic_returns" => generic,
        "control_flow" => %{"nodes" => nodes}
      })

    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact, bean, listener]), artifact)
    none = fn _ -> {:error, :none} end
    {found, []} = Events.publishers(java, Java.classes(java), none, %{})
    for p <- found, do: {String.replace(p.event, @p, ""), p.heuristic, p.below}
  end

  defp back(origin), do: %{"kind" => "return", "value" => origin}

  test "a listener publishes the objects it returns where its return type says nothing" do
    object = "Ljava/lang/Object;"
    list = "Ljava/util/List;"
    of = %{"kind" => "call", "method" => "java.util.List#of(#{object})#{list}"}
    of = Map.put(of, "from", [%{"node" => 0}])

    assert returning(object, nil, ["Paid", back(%{"node" => 0})]) == [{"Paid", false, false}]
    assert returning(object, nil, ["Paid", back(%{"parameter" => 0})]) == []

    assert returning("[" <> object, nil, ["Paid", back(%{"computed" => [%{"node" => 0}]})]) ==
             [{"Paid", false, false}]

    for generic <- [nil, "java.util.List<java.lang.Object>", "java.util.List<?>"] do
      assert returning(list, generic, ["Paid", of, back(%{"node" => 1})]) ==
               [{"Paid", false, false}]
    end

    # The declared type names the event where the code does not create the object.
    paid = "L#{String.replace(@p, ".", "/")}Paid;"
    assert returning(paid, nil, ["Sent", back(%{"node" => 0})]) == [{"Sent", false, false}]
    assert returning(paid, nil, ["Sent", back(%{"parameter" => 0})]) == [{"Paid", true, true}]
    assert returning("[" <> paid, nil, []) == [{"Paid", true, true}]
    assert returning(list, "java.util.List<#{@p}Paid>", []) == [{"Paid", true, true}]
    assert returning("[[" <> paid, nil, []) == []
    assert returning("I", nil, []) == []
  end

  test "a returned future or reactive type publishes what it yields, not itself" do
    for type <- ~w(java.util.concurrent.CompletableFuture reactor.core.publisher.Mono) do
      return = "L#{String.replace(type, ".", "/")};"
      just = if type =~ "Mono", do: "just", else: "completedFuture"
      made = %{"kind" => "call", "method" => "#{type}##{just}(Ljava/lang/Object;)#{return}"}
      made = Map.put(made, "from", [%{"node" => 0}])

      assert returning(return, "#{type}<#{@p}Paid>", []) == [{"Paid", true, true}]
      assert returning(return, "#{type}<java.lang.Void>", []) == []

      assert returning(return, "#{type}<java.lang.Object>", ["Sent", made, back(%{"node" => 1})]) ==
               [{"Sent", false, false}]
    end

    assert returning("Ljava/lang/Void;", nil, []) == []
  end
end
