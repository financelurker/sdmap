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
    java = Java.index(artifact, [artifact | elements])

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
end
