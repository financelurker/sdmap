# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.StartupTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpec.Contract
  alias SdmapSpring.Analyzer

  @e "io.sdmap.events."
  @post_construct "jakarta.annotation.PostConstruct"
  @component %{"type" => "org.springframework.stereotype.Component", "values" => %{}}

  # The start triggers and the keys of the methods that handle them.
  defp starts(input) do
    {:ok, c} = Analyzer.analyze(input)
    triggers = for e <- c.elements, e.attributes["contract"]["technology"] == "startup", do: e
    keys = Map.new(input.elements, &{&1.id, &1.key})

    handlers =
      for l <- c.links,
          l.type == "handles",
          Enum.any?(triggers, &(&1.id == l.to)),
          do: keys[l.from]

    {triggers, Enum.sort(handlers)}
  end

  defp starts_of(elements), do: starts(input(events(), elements))

  defp class(elements, name),
    do: Enum.find(elements, &(&1.type == "unit" and &1.key == @e <> name))

  # `elements` with a public method `signature` in the class `name`.
  defp with_method(elements, name, signature, annotation \\ nil, values \\ %{}, returns \\ "void") do
    class = class(elements, name)

    method =
      Element.new("function", class.source, class.key <> "#" <> signature,
        parent: class.id,
        layers: ["java"],
        attributes: %{
          "kind" => "method",
          "access" => ["public"],
          "returns" => returns,
          "annotations" =>
            for(type <- List.wrap(annotation), do: %{"type" => type, "values" => values})
        }
      )

    [method | elements]
  end

  defp change(elements, name, attribute, value) do
    key = @e <> name

    Enum.map(elements, fn
      %{type: "unit", key: ^key} = e -> put_in(e.attributes[attribute], value)
      e -> e
    end)
  end

  test "a method of a bean with @PostConstruct handles the start of its application" do
    elements =
      events_elements()
      |> with_method("notify.Notifications", "init()V", @post_construct)
      |> with_method("order.OrderService", "warm()V", "javax.annotation.PostConstruct")
      |> with_method("order.OrderService", "plain()V")

    assert {[start], handlers} = starts_of(elements)
    artifact = Enum.find(elements, &(&1.type == "artifact"))

    assert %{type: "trigger", parent: parent, layers: ["jobs", "spring"]} = start
    assert parent == artifact.id
    assert start.key == "startup io.sdmap:events-app start"
    assert start.name == "start of " <> artifact.name

    assert start.attributes == %{
             "contract" =>
               Contract.attribute("trigger", "startup", "io.sdmap:events-app", "start")
           }

    assert handlers == [
             @e <> "notify.Notifications#init()V",
             @e <> "order.OrderService#warm()V"
           ]
  end

  test "a method that beans inherit names their classes" do
    elements = with_method(events_elements(), "order.OrderEvent", "init()V", @post_construct)
    children = ["order.OrderCancelled", "order.OrderPlaced"]
    elements = Enum.reduce(children, elements, &change(&2, &1, "annotations", [@component]))

    beans = fn elements ->
      {:ok, c} = Analyzer.analyze(input(events(), elements))
      for %{type: "handles"} = l <- c.links, do: l.attributes["beans"]
    end

    assert beans.(elements) == [Enum.map(children, &(@e <> &1))]

    # A `@Bean` method that returns a type above them may make any class.
    bean = "org.springframework.context.annotation.Bean"
    above = @e <> "order.OrderEvent"
    one = change(elements, "order.OrderPlaced", "annotations", [])
    assert beans.(one) == [[@e <> "order.OrderCancelled"]]
    assert beans.(with_method(one, "order.OrderService", "made()V", bean, %{}, above)) == [nil]
  end

  test "an application without such a method has no start" do
    assert starts_of(events_elements()) == {[], []}
  end

  test "the methods that Spring calls through its interfaces handle the start" do
    callbacks = [
      {"org.springframework.beans.factory.InitializingBean", "afterPropertiesSet()V"},
      {"org.springframework.beans.factory.SmartInitializingSingleton",
       "afterSingletonsInstantiated()V"},
      {"org.springframework.boot.ApplicationRunner",
       "run(Lorg/springframework/boot/ApplicationArguments;)V"},
      {"org.springframework.boot.CommandLineRunner", "run([Ljava/lang/String;)V"}
    ]

    for {interface, signature} <- callbacks do
      elements =
        events_elements()
        |> change("order.OrderService", "interfaces", [interface])
        |> with_method("order.OrderService", signature)
        |> with_method("order.OrderService", "run()V")
        # Not a bean of that interface.
        |> with_method("notify.Notifications", signature)

      assert {[_start], [handler]} = starts_of(elements)
      assert handler == @e <> "order.OrderService#" <> signature
    end
  end

  test "a bean runs the method of its super class, a class that is no bean runs none" do
    elements = with_method(events_elements(), "order.OrderEvent", "init()V", @post_construct)
    assert starts_of(elements) == {[], []}

    bean = change(elements, "order.OrderCancelled", "annotations", [@component])
    assert {[_start], [handler]} = starts_of(bean)
    assert handler == @e <> "order.OrderEvent#init()V"

    # Its own method of that signature replaces the inherited one.
    own = with_method(bean, "order.OrderCancelled", "init()V")
    assert {[_start], [handler]} = starts_of(own)
    assert handler == @e <> "order.OrderCancelled#init()V"
  end

  test "the init method of a @Bean method handles the start, in the class it returns" do
    bean = "org.springframework.context.annotation.Bean"
    event = @e <> "order.OrderEvent"

    elements =
      events_elements()
      |> with_method("order.OrderEvent", "open()V")
      |> with_method("order.OrderEvent", "close()V")

    made = fn values ->
      signature = "made()Lio/sdmap/events/order/OrderEvent;"
      with_method(elements, "EventsApplication", signature, bean, values, event)
    end

    assert {[_start], [handler]} = starts_of(made.(%{"initMethod" => "open"}))
    assert handler == event <> "#open()V"
    assert starts_of(made.(%{})) == {[], []}
  end

  test "a @Bean method that builds a runner handles the start" do
    runner = "org.springframework.boot.CommandLineRunner"
    signature = "seed()Lorg/springframework/boot/CommandLineRunner;"

    elements =
      events_elements()
      |> with_method(
        "EventsApplication",
        signature,
        "org.springframework.context.annotation.Bean",
        %{},
        runner
      )
      |> with_method(
        "EventsApplication",
        "plain()Lorg/springframework/boot/CommandLineRunner;",
        nil,
        %{},
        runner
      )

    assert {[_start], [handler]} = starts_of(elements)
    assert handler == @e <> "EventsApplication#" <> signature
  end

  test "the beans of a module start with the application that bundles it" do
    elements = with_method(events_elements(), "notify.Notifications", "init()V", @post_construct)
    artifact = Enum.find(elements, &(&1.type == "artifact"))
    input = in_application(input(events(), elements), [artifact])
    boot = Enum.find(input.elements, &(&1.source == "boot" and &1.type == "artifact"))

    assert {[start], [handler]} = starts(input)
    assert {start.source, start.parent, start.name} == {"boot", boot.id, "start of boot"}
    assert start.key == "startup boot start"
    assert handler == @e <> "notify.Notifications#init()V"

    # The application's own beans handle the same start.
    main =
      Element.new("unit", "boot", "boot.Main",
        parent: boot.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "annotations" => [@component]}
      )

    own =
      Element.new("function", "boot", "boot.Main#init()V",
        parent: main.id,
        layers: ["java"],
        attributes: %{
          "kind" => "method",
          "access" => ["public"],
          "returns" => "void",
          "annotations" => [%{"type" => @post_construct, "values" => %{}}]
        }
      )

    both = %{input | elements: [main, own | input.elements]}
    assert {[^start], handlers} = starts(both)
    assert handlers == ["boot.Main#init()V", @e <> "notify.Notifications#init()V"]
  end
end
