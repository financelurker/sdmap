# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventFlowTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{EventFlow, Java}

  @p "io.sdmap.flow."
  @publish "org.springframework.context.ApplicationEventPublisher#publishEvent(Ljava/lang/Object;)V"
  @get "java.util.function.Supplier#get()Ljava/lang/Object;"

  defp class(name, attributes \\ %{}, source \\ "app") do
    defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
    Element.new("unit", source, @p <> name, attributes: Map.merge(defaults, attributes))
  end

  # A method with the nodes of its control flow.
  defp method(owner, signature, nodes) do
    attributes = %{"kind" => "method", "access" => [], "control_flow" => %{"nodes" => nodes}}

    Element.new("function", owner.source, owner.key <> "#" <> signature,
      parent: owner.id,
      attributes: attributes
    )
  end

  defp create(name),
    do: %{"kind" => "create", "class" => @p <> name, "method" => @p <> name <> "#<init>()V"}

  defp call(key, from, more),
    do: Map.merge(%{"kind" => "call", "method" => key, "from" => from}, more)

  defp returns(origin), do: %{"kind" => "return", "value" => origin}
  defp parameter(index \\ 0), do: %{"parameter" => index}
  defp at(index), do: %{"node" => index}

  # A method that publishes its parameter, and one that passes a new
  # object of `event` to `callee` in the line `line`.
  defp publisher(owner, signature \\ "publish(Ljava/lang/Object;)V"),
    do: method(owner, signature, [call(@publish, [parameter()], %{"line" => 1})])

  defp passing(owner, signature, callee, event, line),
    do: method(owner, signature, [create(event), call(callee.key, [at(0)], %{"line" => line})])

  # The places as {method, line, class, sure}, without the package.
  defp sites(elements, publisher, sources \\ ["app"]) do
    artifact = Element.new("artifact", "app", "app")
    java = Java.index(artifact, [artifact | elements], sources)
    by_key = Map.new(elements, &{&1.key, &1})

    callers =
      for %Element{type: "function"} = m <- elements,
          %{"kind" => "call", "method" => key} <- m.attributes["control_flow"]["nodes"],
          callee = by_key[key],
          callee != nil,
          reduce: %{} do
        acc -> Map.update(acc, callee.id, [m.id], &[m.id | &1])
      end

    nodes = publisher.attributes["control_flow"]["nodes"]
    call = Enum.find(nodes, &(&1["method"] == @publish))

    for s <- EventFlow.sites(EventFlow.context(java, callers), publisher, call, 0) do
      {String.replace(s.method.key, @p, ""), s.line, s.class && String.replace(s.class, @p, ""),
       s.sure}
    end
  end

  test "an object created in the method has its class; one of two has each, not for sure" do
    a = class("A")
    one = method(a, "one()V", [create("Placed"), call(@publish, [at(0)], %{"line" => 7})])
    either = %{"one_of" => [at(0), at(1)]}

    two =
      method(a, "two()V", [
        create("Placed"),
        create("Paid"),
        call(@publish, [either], %{"line" => 9})
      ])

    assert sites([a, one, two], one) == [{"A#one()V", 7, "Placed", true}]

    assert sites([a, one, two], two) == [
             {"A#two()V", 9, "Paid", false},
             {"A#two()V", 9, "Placed", false}
           ]
  end

  test "the result of a method of the map has the classes that method creates and returns" do
    factory = class("Factory")
    make = method(factory, "make()L#{@p}Base;", [create("Placed"), returns(at(0))])
    load = method(factory, "load()L#{@p}Base;", [returns(%{"field" => "last"})])
    a = class("A")
    from = fn key, more -> [call(key, [], more), call(@publish, [at(0)], %{"line" => 3})] end
    static = method(a, "static()V", from.(make.key, %{}))
    virtual = method(a, "virtual()V", from.(make.key, %{"dispatch" => true}))
    loaded = method(a, "loaded()V", from.(load.key, %{}))
    outside = method(a, "outside()V", from.("java.util.Optional#get()Ljava/lang/Object;", %{}))
    elements = [factory, make, load, a, static, virtual, loaded, outside]

    assert sites(elements, static) == [{"A#static()V", 3, "Placed", true}]
    assert sites(elements, virtual) == [{"A#virtual()V", 3, "Placed", false}]
    assert sites(elements, loaded) == [{"A#loaded()V", 3, nil, false}]
    assert sites(elements, outside) == [{"A#outside()V", 3, nil, false}]
  end

  test "a parameter has what each caller passes, at the caller's call" do
    bus = class("Bus")
    publish = publisher(bus)
    a = class("A")
    lib = class("Lib", %{}, "lib")
    pay = passing(a, "pay()V", publish, "Paid", 11)
    place = passing(lib, "place()V", publish, "Placed", 12)

    unknown =
      method(a, "unknown()V", [call(publish.key, [%{"field" => "last"}], %{"line" => 13})])

    # A method reference to the publisher passes what the code does not show.
    refers = method(a, "refers()V", [call(publish.key, [], %{"lambda" => true})])
    elements = [bus, publish, a, pay, unknown, refers, lib, place]

    expected = [
      {"A#pay()V", 11, "Paid", true},
      {"A#unknown()V", 13, nil, false},
      {"Bus#publish(Ljava/lang/Object;)V", 1, nil, false},
      {"Lib#place()V", 12, "Placed", true}
    ]

    assert sites(elements, publish, ["app", "lib"]) == expected
    assert sites(Enum.reverse(elements), publish, ["lib", "app"]) == expected
    # Without a caller in the map, the method itself is the place.
    assert sites([bus, publish], publish) == [{"Bus#publish(Ljava/lang/Object;)V", 1, nil, false}]
  end

  test "a call that names the method of an interface is a place, not for sure" do
    port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
    declared = method(port, "publish(Ljava/lang/Object;)V", [])
    bus = class("Bus", %{"interfaces" => [port.key]})
    publish = publisher(bus)
    a = class("A")
    by_port = passing(a, "byPort()V", declared, "Paid", 5)
    by_bus = passing(a, "byBus()V", publish, "Placed", 6)

    assert sites([port, declared, bus, publish, a, by_port, by_bus], publish) == [
             {"A#byBus()V", 6, "Placed", true},
             {"A#byPort()V", 5, "Paid", false}
           ]
  end

  test "callers are followed five levels up, past a method that calls itself" do
    bus = class("Bus")
    publish = publisher(bus)
    a = class("A")

    relay = fn name, callee, more ->
      method(a, name <> "(Ljava/lang/Object;)V", [
        call(callee.key, [parameter()], %{"line" => 2}) | more
      ])
    end

    one = relay.("one", publish, [])
    # `two` also calls itself with its parameter.
    two_key = a.key <> "#two(Ljava/lang/Object;)V"
    two = relay.("two", one, [call(two_key, [parameter()], %{"line" => 3})])
    three = relay.("three", two, [])
    four = relay.("four", three, [])
    five = passing(a, "five()V", four, "Paid", 4)
    far = relay.("far", four, [])
    six = passing(a, "six()V", far, "Placed", 5)

    assert sites([bus, publish, a, one, two, three, four, five, far, six], publish) == [
             {"A#far(Ljava/lang/Object;)V", 2, nil, false},
             {"A#five()V", 4, "Paid", true}
           ]
  end

  test "above the first level, the callers of all levels together are bounded" do
    bus = class("Bus")
    publish = publisher(bus)

    relay = fn name, callee ->
      method(bus, name <> "(Ljava/lang/Object;)V", [
        call(callee.key, [parameter()], %{"line" => 2})
      ])
    end

    first = relay.("first", publish)
    a = class("A")
    direct = for i <- 1..51, do: passing(a, "direct#{i}()V", publish, "Paid", i)
    # 51 methods call `first` and 50 methods call each of them: 2550 ways.
    second = for i <- 1..51, do: relay.("second#{i}", first)

    third =
      for {callee, i} <- Enum.with_index(second),
          j <- 1..50,
          do: passing(a, "third#{i}x#{j}()V", callee, "Placed", j)

    found = sites([bus, publish, first, a] ++ direct ++ second ++ third, publish)

    assert length(found) == 102
    assert Enum.count(found, &match?({_, _, "Paid", true}, &1)) == 51
    assert Enum.count(found, &match?({"Bus#second" <> _, 2, nil, false}, &1)) == 51

    # With one caller of `first` less, there are 2500 ways.
    found = sites([bus, publish, first, a] ++ direct ++ tl(second) ++ third, publish)
    assert Enum.count(found, &match?({"A#third" <> _, _, "Placed", true}, &1)) == 2500
  end

  test "the result of a call on a parameter is what the lambda of the caller returns" do
    bus = class("Bus")

    later =
      method(bus, "later(Ljava/util/function/Supplier;)V", [
        call(@get, [], %{"on" => parameter()}),
        call(@publish, [at(0)], %{"line" => 1})
      ])

    a = class("A")
    body = method(a, "lambda$byLambda$0()Ljava/lang/Object;", [create("Paid"), returns(at(0))])

    handed = fn key, line ->
      [call(key, [], %{"lambda" => true}), call(later.key, [at(0)], %{"line" => line})]
    end

    by_lambda = method(a, "byLambda()V", handed.(body.key, 4))
    by_reference = method(a, "byReference()V", handed.(@p <> "Placed#<init>()V", 5))
    # A supplier that the caller got as a parameter itself.
    relay =
      method(a, "relay(Ljava/util/function/Supplier;)V", [
        call(later.key, [parameter()], %{"line" => 6})
      ])

    by_relay =
      method(
        a,
        "byRelay()V",
        handed.(@p <> "Sent#<init>()V", 7)
        |> List.replace_at(1, call(relay.key, [at(0)], %{"line" => 7}))
      )

    value = method(a, "value()V", [create("Paid"), call(later.key, [at(0)], %{"line" => 8})])

    assert sites([bus, later, a, body, by_lambda, by_reference, relay, by_relay, value], later) ==
             [
               {"A#byLambda()V", 4, "Paid", true},
               {"A#byReference()V", 5, "Placed", true},
               {"A#byRelay()V", 7, "Sent", true},
               {"A#value()V", 8, nil, false}
             ]
  end

  # What `returned/3` finds for a method with these nodes, without the package.
  defp returned(nodes, elements?, more \\ []) do
    a = class("A")
    m = method(a, "next()Ljava/lang/Object;", nodes)
    artifact = Element.new("artifact", "app", "app")
    java = Java.index(artifact, [artifact, a, m | more])

    for {class, sure} <- EventFlow.returned(EventFlow.context(java, %{}), m, elements?),
        do: {String.replace(class, @p, ""), sure}
  end

  test "a method returns the objects it creates, or gets from a method of the map" do
    assert returned([create("Placed"), returns(at(0))], false) == [{"Placed", true}]
    assert returned([create("Placed"), returns(at(0))], true) == []
    assert returned([returns(parameter())], false) == []

    either = [create("Placed"), create("Paid"), returns(%{"one_of" => [at(0), at(1)]})]
    assert returned(either, false) == [{"Paid", false}, {"Placed", false}]

    two = [create("Placed"), returns(at(0)), create("Paid"), returns(at(2))]
    assert returned(two, false) == [{"Paid", false}, {"Placed", false}]

    b = class("B")
    make = method(b, "make()Ljava/lang/Object;", [create("Sent"), returns(at(0))])
    called = [call(make.key, [], %{}), returns(at(0))]
    assert returned(called, false, [b, make]) == [{"Sent", true}]
  end

  test "the elements of an array or of a collection built in place are returned" do
    filled = [create("Placed"), create("Paid"), returns(%{"computed" => [at(0), at(1)]})]
    assert returned(filled, true) == [{"Paid", true}, {"Placed", true}]
    assert returned(filled, false) == []

    of = fn key, from ->
      [create("Placed"), create("Paid"), call(key, from, %{}), returns(at(2))]
    end

    list =
      of.("java.util.List#of(Ljava/lang/Object;Ljava/lang/Object;)Ljava/util/List;", [
        at(0),
        at(1)
      ])

    assert returned(list, true) == [{"Paid", true}, {"Placed", true}]

    many =
      of.("java.util.Arrays#asList([Ljava/lang/Object;)Ljava/util/List;", [
        %{"computed" => [at(0), at(1)]}
      ])

    assert returned(many, true) == [{"Paid", true}, {"Placed", true}]

    mono =
      of.("reactor.core.publisher.Mono#just(Ljava/lang/Object;)Lreactor/core/publisher/Mono;", [
        %{"one_of" => [at(0), at(1)]}
      ])

    assert returned(mono, true) == [{"Paid", false}, {"Placed", false}]

    other = of.("java.util.Optional#of(Ljava/lang/Object;)Ljava/util/Optional;", [at(0)])
    assert returned(other, true) == []
  end
end
