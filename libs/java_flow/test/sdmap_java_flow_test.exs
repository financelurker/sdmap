# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlowTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  import StreamData, only: [shuffle: 1]

  alias SdmapJavaArchive.Hierarchy
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @p "io.sdmap.flow."
  @publish "org.springframework.context.ApplicationEventPublisher#publishEvent(Ljava/lang/Object;)V"
  @wrapper "org.springframework.context.PayloadApplicationEvent"
  @get "java.util.function.Supplier#get()Ljava/lang/Object;"

  # The classes and methods among the elements, as an analyzer indexes them.
  defp index(elements) do
    Classes.index(
      Enum.filter(elements, &(&1.type == "unit")),
      Enum.filter(elements, &(&1.type == "function"))
    )
  end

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
  # The call that publishes, with its number as `at`.
  defp published(method) do
    nodes = method.attributes["control_flow"]["nodes"]
    at = Enum.find_index(nodes, &(&1["method"] == @publish))
    nodes |> Enum.at(at) |> Map.put("at", at)
  end

  defp sites(elements, publisher) do
    java = index(elements)
    by_key = Map.new(elements, &{&1.key, &1})

    callers =
      for %Element{type: "function"} = m <- elements,
          %{"method" => key} <- m.attributes["control_flow"]["nodes"],
          callee = by_key[key],
          callee != nil,
          reduce: %{} do
        acc -> Map.update(acc, callee.id, [m.id], &[m.id | &1])
      end

    call = published(publisher)
    ctx = SdmapJavaFlow.context(java, callers, %{@wrapper => 1})

    # A method reference to `publishEvent` is asked what it is handed.
    found =
      if call["lambda"],
        do: SdmapJavaFlow.handed(ctx, publisher, call),
        else: SdmapJavaFlow.sites(ctx, publisher, call, 0)

    for s <- found do
      {String.replace(s.method.key, @p, ""), s.line, s.class && String.replace(s.class, @p, ""),
       s.sure}
    end
  end

  test "a constructor's parameter ends in the fields that it and those it calls store it in" do
    [base, sub] = [class("Base"), class("Sub", %{"super" => @p <> "Base"})]
    init = &(&1.key <> "#<init>" <> &2)
    to = &call(&1, &2, %{"constructor" => true})

    constructor = fn owner, descriptor, nodes, stores ->
      m = method(owner, "<init>" <> descriptor, nodes)
      %{m | attributes: Map.put(m.attributes, "stores", stores)}
    end

    above =
      constructor.(base, "(II)V", [], [
        %{"parameter" => 0, "name" => "id"},
        %{"parameter" => 1, "name" => "port"}
      ])

    all = [%{"constant" => "1"}, parameter()]
    own = constructor.(sub, "(I)V", [to.(init.(base, "(II)V"), all)], [])
    # this(…) after a parameter of its own, which it also keeps.
    kept = [%{"parameter" => 1, "name" => "mine"}]
    this = constructor.(sub, "(II)V", [to.(init.(sub, "(I)V"), [parameter(1)])], kept)
    # One that calls itself ends.
    loop = constructor.(sub, "(J)V", [to.(init.(sub, "(J)V"), [parameter()])], [])
    java = index([base, sub, above, own, this, loop])

    assert SdmapJavaFlow.Classes.stored(java, above, 0) == ["id"]
    assert SdmapJavaFlow.Classes.stored(java, own, 0) == ["port"]
    assert SdmapJavaFlow.Classes.stored(java, this, 1) == ["mine", "port"]
    assert SdmapJavaFlow.Classes.stored(java, this, 0) == []
    assert SdmapJavaFlow.Classes.stored(java, loop, 0) == []
  end

  test "the elements of an argument are those built in place, those added, or the argument" do
    a = class("A")
    add = &call("java.util.List#add(Ljava/lang/Object;)Z", [at(&1)], %{"on" => at(&2)})
    list = %{"kind" => "create", "class" => "java.util.ArrayList"}
    nodes = [create("Placed"), create("Paid"), list, add.(0, 2), add.(1, 2)]
    m = method(a, "all()V", nodes)
    ctx = [a, m] |> index() |> SdmapJavaFlow.context(%{})

    elements = fn origin ->
      node = @publish |> call([origin], %{"line" => 7}) |> Map.put("at", 9)
      for sites <- SdmapJavaFlow.elements(ctx, m, node, 0), do: Enum.map(sites, & &1.class)
    end

    both = [[@p <> "Placed"], [@p <> "Paid"]]
    assert elements.(%{"computed" => [at(0), at(1)]}) == both
    assert elements.(at(2)) == both
    assert elements.(at(1)) == [[@p <> "Paid"]]
    assert elements.(parameter()) == [[nil]]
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

  test "a PayloadApplicationEvent that the method creates stands for its payload" do
    a = class("A")
    wrapper = @wrapper
    wrap = &%{"kind" => "create", "class" => wrapper, "from" => [%{"this" => true} | &1]}

    one = method(a, "one()V", [wrap.([at(1)]), create("Placed"), call(@publish, [at(0)], %{})])
    assert sites([a, one], one) == [{"A#one()V", nil, "Placed", true}]

    # With the type of the payload as a third argument; and a payload that is a parameter.
    typed =
      method(a, "typed()V", [wrap.([at(1), nil]), create("Paid"), call(@publish, [at(0)], %{})])

    assert sites([a, typed], typed) == [{"A#typed()V", nil, "Paid", true}]

    open =
      method(a, "open(Ljava/lang/Object;)V", [wrap.([parameter()]), call(@publish, [at(0)], %{})])

    assert [{"A#open(Ljava/lang/Object;)V", nil, nil, false}] = sites([a, open], open)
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
    assert sites(elements, virtual) == [{"A#virtual()V", 3, "Placed", true}]
    assert sites(elements, loaded) == [{"A#loaded()V", 3, nil, false}]
    assert sites(elements, outside) == [{"A#outside()V", 3, nil, false}]

    # A class below may give another object.
    other = class("Other", %{"super" => factory.key})
    below = [other, method(other, "make()L#{@p}Base;", [create("Paid"), returns(at(0))])]
    assert sites(elements ++ below, virtual) == [{"A#virtual()V", 3, "Placed", false}]
  end

  test "a string constant is a String" do
    a = class("A")
    text = method(a, "text()V", [call(@publish, [%{"constant" => "\"paid\""}], %{"line" => 4})])
    null = method(a, "null()V", [call(@publish, [%{"constant" => "null"}], %{"line" => 5})])

    assert sites([a, text], text) == [{"A#text()V", 4, "java.lang.String", true}]
    assert sites([a, null], null) == [{"A#null()V", 5, nil, false}]
  end

  test "the result of a method without code is what the methods below it return" do
    base = class("Base", %{"access" => ["abstract"]})
    port = class("Port", %{"kind" => "interface", "access" => ["abstract"]})
    make = method(base, "make()Ljava/lang/Object;", [])
    load = method(port, "load()Ljava/lang/Object;", [])
    one = class("One", %{"super" => base.key, "interfaces" => [port.key]})
    two = class("Two", %{"super" => one.key})
    a = class("A")
    from = fn key, more -> [call(key, [], more), call(@publish, [at(0)], %{"line" => 3})] end
    made = method(a, "made()V", from.(make.key, %{}))
    loaded = method(a, "loaded()V", from.(load.key, %{"dispatch" => true}))

    elements = [
      base,
      port,
      make,
      load,
      one,
      method(one, "make()Ljava/lang/Object;", [create("Placed"), returns(at(0))]),
      method(one, "load()Ljava/lang/Object;", [create("Paid"), returns(at(0))]),
      method(one, "make(I)Ljava/lang/Object;", [create("Other"), returns(at(0))]),
      two,
      a,
      made,
      loaded
    ]

    assert sites(elements, made) == [{"A#made()V", 3, "Placed", true}]
    assert sites(elements, loaded) == [{"A#loaded()V", 3, "Paid", true}]

    # Another class, which could not be read, may implement it, too: if nothing tells what is above
    # it or if that is this type.
    lost = fn above ->
      unread = Map.put(above, "unread", "not_a_class_file")
      [Element.new("unit", "app", @p <> "Lost", attributes: unread) | elements]
    end

    object = %{"super" => "java.lang.Object"}
    above = &Map.put(object, "interfaces", [&1])
    unsure = [{"A#loaded()V", 3, "Paid", false}]
    assert sites(lost.(%{}), loaded) == unsure
    assert sites(lost.(above.(port.key)), loaded) == unsure
    assert sites(lost.(object), loaded) == [{"A#loaded()V", 3, "Paid", true}]
    assert sites(lost.(above.("lib.Other")), loaded) == [{"A#loaded()V", 3, "Paid", true}]
    # Of what is above a type of a library nothing is known: that may be another one of it.
    below? = fn above ->
      java = index(lost.(above))
      Hierarchy.more_below?(Classes.unread(java), "lib.Some", java.types)
    end

    assert {below?.(above.("lib.Other")), below?.(above.(port.key))} == {true, false}

    # Two classes below return different objects: each may be it.
    more = elements ++ [method(two, "make()Ljava/lang/Object;", [create("Sent"), returns(at(0))])]
    expected = [{"A#made()V", 3, "Placed", false}, {"A#made()V", 3, "Sent", false}]
    assert sites(more, made) == expected
    assert sites(Enum.reverse(more), made) == expected
    # No class below implements it.
    assert sites([base, make, a, made], made) == [{"A#made()V", 3, nil, false}]
  end

  test "an object made from a class object is a guess, where one class has that name" do
    a = class("A")
    mapper = class("Mapper")
    map = method(mapper, "map(Ljava/lang/Class;)Ljava/lang/Object;", [returns(%{"field" => "x"})])
    with_class = &%{"arguments" => [nil, &1 <> ".class"]}
    from = fn key, more -> [call(key, [], more), call(@publish, [at(0)], %{"line" => 3})] end
    inner = class("Outer$Inner")

    guesses = fn name, key, more ->
      m = method(a, "run()V", from.(key, with_class.(name)))
      java = index([a, mapper, map, class("Placed"), inner, m | more])

      for s <- SdmapJavaFlow.sites(SdmapJavaFlow.context(java, %{}), m, published(m), 0),
          do: {s.class, s[:guess]}
    end

    assert guesses.("Placed", map.key, []) == [{nil, @p <> "Placed"}]

    assert guesses.("Outer.Inner", "org.x.Mapper#map(Ljava/lang/Class;)Ljava/lang/Object;", []) ==
             [{nil, inner.key}]

    # A class outside the map, and a name that two classes of the map have.
    assert guesses.("String", map.key, []) == [{nil, nil}]
    other = Element.new("unit", "app", "io.sdmap.other.Placed", attributes: %{"kind" => "class"})
    assert guesses.("Placed", map.key, [other]) == [{nil, nil}]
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

    assert sites(elements, publish) == expected
    assert sites(Enum.reverse(elements), publish) == expected
    # Without a caller in the map, the method itself is the place.
    assert sites([bus, publish], publish) == [{"Bus#publish(Ljava/lang/Object;)V", 1, nil, false}]
  end

  test "a step that never runs leaves the object that the caller passes its number" do
    bus = class("Bus")
    publish = publisher(bus)
    a = class("A")
    pays = [%{"kind" => "initial"}, create("Lost"), create("Paid")]
    pay = method(a, "pay()V", pays ++ [call(publish.key, [at(2)], %{"line" => 11})])
    edges = for {from, to} <- [{0, 2}, {2, 3}], do: %{"from" => from, "to" => to}
    flow = Map.merge(pay.attributes["control_flow"], %{"edges" => edges, "regions" => []})
    pay = put_in(pay.attributes["control_flow"], flow)

    ctx = SdmapJavaFlow.context(index([bus, publish, a, pay]), %{publish.id => [pay.id]}, %{})
    found = SdmapJavaFlow.sites(ctx, publish, published(publish), 0)

    assert [{3, 11, @p <> "Paid"}] ==
             for(%{method: ^pay} = s <- found, do: {s.node, s.line, s.class})
  end

  test "what a caller passes to a method that calls only sometimes is marked as possible" do
    bus = class("Bus")
    a = class("A")
    ends = [%{"kind" => "return"}, %{"kind" => "final"}]

    possible = fn ways ->
      nodes = [%{"kind" => "initial"}, call(@publish, [parameter()], %{"line" => 1}) | ends]
      publish = method(bus, "publish(Ljava/lang/Object;)V", nodes)
      edges = for {from, to} <- ways, do: %{"from" => from, "to" => to}
      flow = Map.merge(publish.attributes["control_flow"], %{"edges" => edges, "regions" => []})
      publish = put_in(publish.attributes["control_flow"], flow)
      pay = passing(a, "pay()V", publish, "Paid", 11)
      ctx = SdmapJavaFlow.context(index([bus, publish, a, pay]), %{publish.id => [pay.id]}, %{})

      for %{method: ^pay} = s <- SdmapJavaFlow.sites(ctx, publish, published(publish), 0),
          do: {s.sure, s[:possible]}
    end

    assert possible.([{0, 1}, {1, 2}, {2, 3}]) == [{true, nil}]
    assert possible.([{0, 1}, {0, 2}, {1, 2}, {2, 3}]) == [{true, true}]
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

  test "callers are followed 20 levels up, past a method that calls itself" do
    bus = class("Bus")
    publish = publisher(bus)
    a = class("A")

    relay = fn name, callee, more ->
      method(a, name <> "(Ljava/lang/Object;)V", [
        call(callee.key, [parameter()], %{"line" => 2}) | more
      ])
    end

    # `m2` also calls itself with its parameter.
    again = [call(a.key <> "#m2(Ljava/lang/Object;)V", [parameter()], %{"line" => 3})]

    relays =
      Enum.scan(1..19, publish, fn i, callee ->
        relay.("m#{i}", callee, if(i == 2, do: again, else: []))
      end)

    last = List.last(relays)
    near = passing(a, "near()V", last, "Paid", 4)
    far = relay.("far", last, [])
    beyond = passing(a, "beyond()V", far, "Placed", 5)

    assert sites([bus, publish, a, near, far, beyond | relays], publish) == [
             {"A#far(Ljava/lang/Object;)V", 2, nil, false},
             {"A#near()V", 4, "Paid", true}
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

  @for_each "java.util.List#forEach(Ljava/util/function/Consumer;)V"
  @list_of "java.util.List#of(Ljava/lang/Object;)Ljava/util/List;"

  # A flow through all nodes; before each of those in `skipped`, a way leads past it.
  defp run(owner, signature, nodes, skipped \\ []) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    next = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
    past = for i <- skipped, do: %{"from" => i - 1, "to" => i + 1}
    m = method(owner, signature, nodes)
    put_in(m.attributes["control_flow"]["edges"], next ++ past)
  end

  @list_add "java.util.List#add(Ljava/lang/Object;)Z"

  # `var l = new ArrayList<Object>(); l.add(new E());` of each of `events`, from node 1 on: the
  # list, then for each event its object and the call.
  defp filled(events) do
    count = length(events)
    objects = for i <- 1..count, do: at(2 * i)
    list = %{"kind" => "create", "class" => "java.util.ArrayList", "objects" => objects}

    added =
      for {event, i} <- Enum.with_index(events, 1),
          node <- [create(event), call(@list_add, [at(2 * i)], %{"on" => at(1)})],
          do: node

    [list | added]
  end

  test "an object taken out of a list that the method fills is one of those it puts in" do
    a = class("A")
    iterator = call("java.util.List#iterator()Ljava/util/Iterator;", [], %{"on" => at(1)})
    next = call("java.util.Iterator#next()Ljava/lang/Object;", [], %{"on" => at(6)})
    publish = call(@publish, [at(7)], %{"line" => 9})
    nodes = filled(["Placed", "Paid"]) ++ [iterator, next, publish]
    loop = run(a, "loop()V", nodes)
    # `if (…) l.add(new Paid())`
    maybe = run(a, "maybe()V", nodes, [5])

    assert sites([a, loop], loop) == [
             {"A#loop()V", 9, "Paid", true},
             {"A#loop()V", 9, "Placed", true}
           ]

    assert sites([a, maybe], maybe) == [
             {"A#maybe()V", 9, "Paid", false},
             {"A#maybe()V", 9, "Placed", true}
           ]

    # `l.forEach(events::publishEvent)`
    reference = call(@publish, [], %{"lambda" => true})
    each = call(@for_each, [at(4)], %{"on" => at(1), "line" => 4})
    each = run(a, "each()V", filled(["Placed"]) ++ [reference, each])
    assert sites([a, each], each) == [{"A#each()V", 4, "Placed", true}]
  end

  test "a lambda is handed what the analyzer knows that it receives" do
    a = class("A")
    body = publisher(a, "lambda$run$0(Ljava/lang/Object;)V")
    lambda = %{"lambda" => true, "receives" => [at(1)], "line" => 5, "on" => %{"this" => true}}
    lambda = call(body.key, [], lambda)
    accept = "java.util.concurrent.CompletableFuture#thenAccept(Ljava/util/function/Consumer;)V"
    future = "java.util.concurrent.CompletableFuture#supplyAsync(L;)L;"
    made = call(future, [], %{"objects" => [%{"class" => @p <> "Paid"}]})
    start = run(a, "start()V", [made, lambda, call(accept, [at(2)], %{"on" => at(1)})])
    direct = run(a, "direct()V", [create("Sent"), lambda, call("x.Y#later(L;)V", [at(2)], %{})])

    assert sites([a, body, start, direct], body) == [
             {"A#direct()V", 5, "Sent", true},
             {"A#start()V", 5, "Paid", true}
           ]
  end

  test "what a method returns in a list, in a future or in a field of its class" do
    a = class("A")
    ctx = &SdmapJavaFlow.context(index([a | &1]), %{})
    returned = &SdmapJavaFlow.returned(ctx.([&1 | &2]), &1, true)

    list = run(a, "list()L;", filled(["Placed"]) ++ [returns(at(1))])
    assert returned.(list, []) == [{@p <> "Placed", true}]
    maybe = run(a, "maybe()L;", filled(["Placed"]) ++ [returns(at(1))], [3])
    assert returned.(maybe, []) == [{@p <> "Placed", false}]

    objects = %{"objects" => [%{"class" => @p <> "Paid"}]}
    supplied = call("java.util.concurrent.CompletableFuture#supplyAsync(L;)L;", [], objects)
    future = run(a, "future()L;", [supplied, returns(at(1))])
    assert returned.(future, []) == [{@p <> "Paid", true}]

    # Who has put what into the field before is not known.
    events = %{"field" => "events", "of" => %{"this" => true}}
    pay = run(a, "pay()V", [create("Paid"), call(@list_add, [at(1)], %{"on" => events})])
    field = run(a, "events()L;", [returns(events)])
    assert returned.(field, [pay]) == [{@p <> "Paid", false}]
  end

  test "whether every caller has called a method on the object that it passes" do
    order = class("Order")
    this = %{"this" => true}
    pay = run(order, "pay()L;", [returns(this)])
    init = @p <> "Order#<init>()V"
    save = method(class("Orders"), "save(L;)V", [])
    a = class("A")
    paid = call(pay.key, [], %{"on" => at(1)})
    saving = &call(save.key, [at(&1)], %{})

    before? = fn callers, keys ->
      ctx = SdmapJavaFlow.context(index([order, pay, save, a | callers]), %{})
      ctx = %{ctx | callers: %{save.id => Enum.map(callers, & &1.id)}}
      SdmapJavaFlow.called_before?(ctx, save, 0, keys)
    end

    # `Order o = new Order(); o.pay(); save(o);` and `save(new Order().pay())`
    apart = run(a, "apart()V", [create("Order"), paid, saving.(1)])
    chained = run(a, "chained()V", [create("Order"), paid, saving.(2)])
    assert before?.([apart, chained], [pay.key])
    assert before?.([run(a, "made()V", [create("Order"), saving.(1)])], [init])

    refute before?.([], [pay.key])
    refute before?.([apart, run(a, "never()V", [create("Order"), saving.(1)])], [pay.key])
    refute before?.([run(a, "later()V", [create("Order"), saving.(1), paid])], [pay.key])
    refute before?.([run(a, "if()V", [create("Order"), paid, saving.(1)], [2])], [pay.key])
    # On another object, and one that the caller only gets.
    other = [create("Order"), create("Order"), paid, saving.(2)]
    refute before?.([run(a, "other()V", other)], [pay.key])
    refute before?.([run(a, "given(L;)V", [call(save.key, [parameter()], %{})])], [pay.key])
  end

  test "the work grows with the objects in a list" do
    a = class("A")
    next = call("java.util.Iterator#next()Ljava/lang/Object;", [], %{"on" => at(1)})

    calls = fn n ->
      nodes = filled(List.duplicate("Placed", n))
      nodes = nodes ++ [next, call(@publish, [at(2 * n + 2)], %{"line" => 9})]
      loop = run(a, "loop()V", nodes)

      SdmapTest.CallCount.total(
        [SdmapJavaFlow, SdmapReach.Dominators, Enum, Map, :lists, :maps],
        fn -> assert [_] = sites([a, loop], loop) end
      )
    end

    assert calls.(200) / calls.(100) < 2.3
  end

  test "a method reference to publishEvent is handed the elements of what is iterated" do
    a = class("A")
    reference = call(@publish, [], %{"lambda" => true, "on" => %{"this" => true}})
    each = fn on, line -> call(@for_each, [at(2)], %{"on" => on, "line" => line}) end
    in_place = fn key, from -> [create("Placed"), call(key, from, %{}), reference] end

    list = method(a, "list()V", in_place.(@list_of, [at(0)]) ++ [each.(at(1), 4)])
    assert sites([a, list], list) == [{"A#list()V", 4, "Placed", true}]

    present = "java.util.Optional#ifPresent(Ljava/util/function/Consumer;)V"
    optional = "java.util.Optional#of(Ljava/lang/Object;)Ljava/util/Optional;"
    if_present = call(present, [at(2)], %{"on" => at(1), "line" => 5})
    maybe = method(a, "maybe()V", in_place.(optional, [at(0)]) ++ [if_present])
    assert sites([a, maybe], maybe) == [{"A#maybe()V", 5, "Placed", true}]

    # The list is a parameter: what the callers pass, here two elements as one array.
    all = method(a, "all(Ljava/util/List;)V", [nil, nil, reference, each.(parameter(), 6)])
    as_list = "java.util.Arrays#asList([Ljava/lang/Object;)Ljava/util/List;"

    caller =
      method(a, "caller()V", [
        create("Placed"),
        create("Paid"),
        call(as_list, [%{"computed" => [at(0), at(1)]}], %{}),
        call(all.key, [at(2)], %{"line" => 7})
      ])

    assert sites([a, all, caller], all) == [
             {"A#caller()V", 7, "Paid", true},
             {"A#caller()V", 7, "Placed", true}
           ]

    # At the end of a chain, or handed to another call, the class is not known.
    stream = "java.util.List#stream()Ljava/util/stream/Stream;"
    chain = method(a, "chain()V", in_place.(stream, []) ++ [each.(at(1), 8)])
    assert sites([a, chain], chain) == [{"A#chain()V", 8, nil, false}]

    other = call("x.Other#run(Ljava/util/function/Consumer;)V", [at(2)], %{"line" => 9})
    kept = method(a, "kept()V", in_place.(@list_of, [at(0)]) ++ [other])
    assert sites([a, kept], kept) == [{"A#kept()V", nil, nil, false}]
  end

  test "objects of the classes that count, by what the code creates or declares" do
    a = class("A")
    store = publisher(a, "store(Ljava/lang/Object;)V")
    first = passing(a, "first()V", store, "Placed", 3)
    other = passing(a, "other()V", store, "Other", 4)

    typed = method(a, "typed(Lio/sdmap/flow/Paid;)V", [call(store.key, [parameter()], %{})])
    typed = put_in(typed.attributes["parameters"], [@p <> "Paid"])

    objects = fn elements, type ->
      java = index(elements)
      callers = %{store.id => for(%{type: "function"} = m <- elements, m != store, do: m.id)}
      [node] = store.attributes["control_flow"]["nodes"]
      known? = &(&1 in [@p <> "Placed", @p <> "Paid"])

      {found, all?} =
        java
        |> SdmapJavaFlow.context(callers)
        |> SdmapJavaFlow.objects(store, node, type, known?)

      {for(s <- found, do: {s.method, s.class, s.sure}), all?}
    end

    placed = {first, @p <> "Placed", true}
    paid = {typed, @p <> "Paid", false}
    assert objects.([a, store, first, typed], nil) == {[placed, paid], true}
    assert objects.([a, store, first, other], nil) == {[placed], false}

    # Where the code before the call shows such a class, callers do not add to it.
    assert objects.([a, store, first], {:declared, @p <> "Paid"}) ==
             {[{store, @p <> "Paid", false}], true}
  end

  test "a lambda that publishes its parameter gets the elements, or the value it captures" do
    a = class("A")
    this = %{"this" => true}
    lambda = method(a, "lambda$each$0(Ljava/lang/Object;)V", [call(@publish, [parameter()], %{})])
    hand = fn m, from -> call(m.key, from, %{"lambda" => true}) end

    each =
      method(a, "each(Ljava/util/List;)V", [
        hand.(lambda, [this]),
        call(@for_each, [at(0)], %{"on" => parameter(), "line" => 3})
      ])

    caller =
      method(a, "caller()V", [
        create("Placed"),
        call(@list_of, [at(0)], %{}),
        call(each.key, [at(1)], %{"line" => 4})
      ])

    assert sites([a, lambda, each, caller], lambda) == [{"A#caller()V", 4, "Placed", true}]

    # The lambda captures the parameter of the method around it.
    later = method(a, "later(Ljava/lang/Object;)V", [hand.(lambda, [this, parameter()])])
    passes = passing(a, "passes()V", later, "Paid", 5)
    assert sites([a, lambda, later, passes], lambda) == [{"A#passes()V", 5, "Paid", true}]

    # A method reference to a method of the map, on a list built in place.
    publish = publisher(a)

    by_reference =
      method(a, "byReference()V", [
        create("Sent"),
        call(@list_of, [at(0)], %{}),
        call(publish.key, [], %{"lambda" => true, "on" => this}),
        call(@for_each, [at(2)], %{"on" => at(1), "line" => 6})
      ])

    assert sites([a, publish, by_reference], publish) == [{"A#byReference()V", 6, "Sent", true}]

    # Handed to something that does not iterate: the lambda is the place.
    kept = method(a, "kept()V", [hand.(lambda, [this])])

    assert sites([a, lambda, kept], lambda) == [
             {"A#lambda$each$0(Ljava/lang/Object;)V", nil, nil, false}
           ]
  end

  @field %{"field" => "waiting", "of" => %{"this" => true}}
  @add "java.util.List#add(Ljava/lang/Object;)Z"
  @next "java.util.Iterator#next()Ljava/lang/Object;"
  @iterator "java.util.List#iterator()Ljava/util/Iterator;"

  # A method that publishes what the call `key` takes out of `from`.
  defp taking(owner, signature, key, from, before \\ []) do
    n = length(before)

    method(
      owner,
      signature,
      before ++ [call(key, [], %{"on" => from}), call(@publish, [at(n)], %{"line" => 9})]
    )
  end

  test "an object taken out of a field has what the class puts into the field, not for sure" do
    box = class("Box")
    add = method(box, "add(Ljava/lang/Object;)V", [call(@add, [parameter()], %{"on" => @field})])
    own = method(box, "own()V", [create("Placed"), call(@add, [at(0)], %{"on" => @field})])
    a = class("A")
    passes = passing(a, "passes()V", add, "Paid", 3)

    several =
      method(box, "several()V", [
        create("Sent"),
        call(@list_of, [at(0)], %{}),
        call("java.util.List#addAll(Ljava/util/Collection;)Z", [at(1)], %{"on" => @field})
      ])

    # Another field, and a call that puts nothing in.
    other = %{@field | "field" => "other"}

    elsewhere =
      method(box, "elsewhere()V", [create("Lost"), call(@add, [at(0)], %{"on" => other})])

    reads =
      method(box, "reads()V", [
        create("Lost"),
        call("java.util.List#contains(Ljava/lang/Object;)Z", [at(0)], %{"on" => @field})
      ])

    all = [box, add, own, several, elsewhere, reads, a, passes]

    for key <- [
          "java.util.Queue#poll()Ljava/lang/Object;",
          "java.util.List#get(I)Ljava/lang/Object;"
        ] do
      flush = taking(box, "flush()V", key, @field)

      assert sites([flush | all], flush) == [
               {"Box#flush()V", 9, "Paid", false},
               {"Box#flush()V", 9, "Placed", false},
               {"Box#flush()V", 9, "Sent", false}
             ]
    end

    # Nothing is put into the field, or the call takes nothing out.
    empty = taking(box, "empty()V", @next, other)
    assert sites([box, empty], empty) == [{"Box#empty()V", 9, nil, false}]
    size = taking(box, "size()V", "java.util.List#size()I", @field)
    assert sites([size | all], size) == [{"Box#size()V", 9, nil, false}]
  end

  test "an object read from a field has what the methods of the class store there, not for sure" do
    box = class("Box")
    pending = %{"field" => "pending", "of" => %{"this" => true}}

    write = fn origin ->
      %{"kind" => "write", "class" => box.key, "field" => "pending", "value" => origin}
    end

    prepare = method(box, "prepare()V", [create("Placed"), write.(at(0))])
    set = method(box, "set(Ljava/lang/Object;)V", [write.(parameter())])

    list =
      method(box, "list()V", [
        %{"kind" => "create", "class" => "java.util.ArrayList"},
        write.(at(0))
      ])

    other = method(box, "other()V", [create("Paid"), %{write.(at(0)) | "field" => "other"}])
    flush = method(box, "flush()V", [call(@publish, [pending], %{"line" => 9})])
    all = [box, class("Placed"), class("Paid"), set, list, other, flush]

    assert sites([prepare | all], flush) == [{"Box#flush()V", 9, "Placed", false}]
    # Only a parameter and an object of a library class are stored there.
    assert sites(all, flush) == [{"Box#flush()V", 9, nil, false}]
  end

  test "a method reference to publishEvent in a field is handed what the calls on the field pass" do
    a = class("A")
    reference = call(@publish, [], %{"lambda" => true, "on" => %{"this" => true}})
    emit = %{"field" => "emit", "of" => %{"this" => true}}
    stores = %{"kind" => "write", "class" => a.key, "field" => "emit", "value" => at(0)}
    init = method(a, "<init>()V", [reference, stores])
    accept = "java.util.function.Consumer#accept(Ljava/lang/Object;)V"

    send =
      method(a, "send()V", [create("Placed"), call(accept, [at(0)], %{"on" => emit, "line" => 4})])

    other =
      method(a, "other()V", [
        create("Paid"),
        call(accept, [at(0)], %{"on" => %{emit | "field" => "other"}, "line" => 5})
      ])

    assert sites([a, init, send, other], init) == [{"A#send()V", 4, "Placed", false}]
  end

  @accept "java.util.function.Consumer#accept(Ljava/lang/Object;)V"
  @for_each "java.util.List#forEach(Ljava/util/function/Consumer;)V"

  # A method that hands `publishEvent` out as its node 0.
  defp handing(owner, signature, nodes, attributes \\ %{}) do
    lambda = call(@publish, [], %{"lambda" => true, "line" => 1})
    m = method(owner, signature, [lambda | nodes])
    %{m | attributes: Map.merge(m.attributes, attributes)}
  end

  test "a method reference is handed what the method, or one that it passes it to, calls it with" do
    [a, b] = [class("A"), class("B")]
    line = &%{"line" => &1}

    # `Consumer<Object> sink = events::publishEvent; sink.accept(new Placed());`
    own =
      handing(a, "own()V", [
        create("Placed"),
        call(@accept, [at(1)], Map.put(line.(2), "on", at(0)))
      ])

    assert sites([a, own], own) == [{"A#own()V", 2, "Placed", true}]

    # `sink.andThen(other)` calls nothing.
    then = "java.util.function.Consumer#andThen(Ljava/util/function/Consumer;)V"
    chained = handing(a, "chained()V", [create("Placed"), call(then, [at(1)], %{"on" => at(0)})])
    assert sites([a, chained], chained) == [{"A#chained()V", 1, nil, false}]

    # `order.done(events::publishEvent)`: what `done`, and `deeper` behind it, pass.
    on = %{"on" => parameter()}

    deeper =
      method(b, "deeper(LC;LE;)V", [
        call(@accept, [parameter(1)], on),
        create("Paid"),
        call(@accept, [at(1)], on)
      ])

    done = method(b, "done(LC;LE;)V", [call(deeper.key, [parameter(), parameter(1)], %{})])
    outer = handing(a, "outer()V", [create("Placed"), call(done.key, [at(0), at(1)], line.(3))])
    found = sites([a, b, deeper, done, outer], outer)

    assert Enum.map(found, &Tuple.delete_at(&1, 3)) == [
             {"A#outer()V", 3, "Paid"},
             {"A#outer()V", 3, "Placed"}
           ]
  end

  test "a method reference returned as an interface of the source is handed what its calls pass" do
    [config, a] = [class("Config"), class("A")]
    port = class("Port", %{"kind" => "interface"})
    raise_ = method(port, "raise(Ljava/lang/Object;)V", [])
    raise_ = %{raise_ | attributes: Map.put(raise_.attributes, "access", ["abstract"])}
    bean = handing(config, "port()LPort;", [returns(at(0))], %{"returns" => port.key})
    caller = passing(a, "order()V", raise_, "Placed", 4)

    assert sites([config, a, port, raise_, bean, caller], bean) == [
             {"A#order()V", 4, "Placed", false}
           ]
  end

  test "a method reference is handed what is in the list of the object that gets it" do
    [a, order] = [class("A"), class("Order")]
    field = %{"field" => "events", "of" => %{"this" => true}}
    add = "java.util.List#add(Ljava/lang/Object;)Z"
    done = method(order, "done()V", [create("Placed"), call(add, [at(0)], %{"on" => field})])
    next = call("java.util.Iterator#next()Ljava/lang/Object;", [], %{"on" => field})

    each = method(order, "each(LC;)V", [call(@for_each, [parameter()], %{"on" => field})])

    loop =
      method(order, "loop(LC;)V", [next, call(@accept, [at(0)], %{"on" => parameter()})])

    for tell <- [each, loop] do
      outer = handing(a, "outer()V", [call(tell.key, [at(0)], %{"line" => 3})])
      found = sites([a, order, done, tell, outer], outer)
      assert found == [{"A#outer()V", 3, "Placed", false}]
    end
  end

  test "a stream of a list has its elements, also of one that a method fills and returns" do
    [a, order] = [class("A"), class("Order")]

    list = %{
      "kind" => "create",
      "class" => "java.util.ArrayList",
      "method" => "java.util.ArrayList#<init>()V"
    }

    add = call("java.util.List#add(Ljava/lang/Object;)Z", [at(1)], %{"on" => at(0)})
    make = method(order, "make()LL;", [list, create("Placed"), add, returns(at(0))])
    stream = call("java.util.List#stream()Ljava/util/stream/Stream;", [], %{"on" => at(1)})
    each = call("java.util.stream.Stream#forEach(LC;)V", [at(0)], %{"on" => at(2), "line" => 4})
    all = handing(a, "all()V", [call(make.key, [], %{}), stream, each])
    assert [{"A#all()V", 4, "Placed", false}] = sites([a, order, make, all], all)
  end

  test "forEach on what a method of the map returns hands on what is in its field or list" do
    [a, order] = [class("A"), class("Order")]
    field = %{"field" => "events", "of" => %{"this" => true}}

    list =
      call("java.util.List#of(Ljava/lang/Object;)Ljava/util/List;", [at(0)], %{
        "objects" => [at(0)]
      })

    # A record gets the list in its constructor.
    write = %{"kind" => "write", "field" => "events", "value" => parameter()}
    init = method(order, "<init>(LL;)V", [write])
    events = method(order, "events()LL;", [returns(field)])

    make =
      method(a, "make()V", [
        create("Placed"),
        list,
        Map.merge(create("Order"), %{"method" => init.key, "from" => [at(1)]})
      ])

    fresh = method(order, "fresh()LL;", [create("Paid"), list, returns(at(1))])

    for {of, expected} <- [{events, "Placed"}, {fresh, "Paid"}] do
      nodes = [call(of.key, [], %{}), call(@for_each, [at(0)], %{"on" => at(1), "line" => 5})]
      all = handing(a, "all()V", nodes)

      assert [{"A#all()V", 5, ^expected, _}] =
               sites([a, order, init, events, make, fresh, all], all)
    end
  end

  test "a loop publishes the elements of what a method of the map returns, or of a parameter" do
    order = class("Order")
    place = method(order, "place()V", [create("Placed"), call(@add, [at(0)], %{"on" => @field})])
    copy = %{"kind" => "create", "class" => "java.util.ArrayList", "from" => [@field]}
    events = method(order, "events()Ljava/util/List;", [copy, returns(at(0))])
    a = class("A")

    loop = fn name, from, before ->
      iterator = call(@iterator, [], %{"on" => from})
      taking(a, name, @next, at(length(before)), before ++ [iterator])
    end

    pulled = loop.("pulled()V", at(0), [call(events.key, [], %{"on" => parameter()})])

    assert sites([order, place, events, a, pulled], pulled) == [
             {"A#pulled()V", 9, "Placed", false}
           ]

    # The method returns a view of the field, or a list it builds itself.
    view =
      call(
        "java.util.Collections#unmodifiableList(Ljava/util/List;)Ljava/util/List;",
        [@field],
        %{"standard_library" => true}
      )

    viewed = method(order, "events()Ljava/util/List;", [view, returns(at(0))])

    assert sites([order, place, viewed, a, pulled], pulled) == [
             {"A#pulled()V", 9, "Placed", false}
           ]

    built =
      method(order, "events()Ljava/util/List;", [
        create("Paid"),
        call(@list_of, [at(0)], %{}),
        returns(at(1))
      ])

    assert sites([order, built, a, pulled], pulled) == [{"A#pulled()V", 9, "Paid", false}]

    # A list that is a parameter: what the callers pass, as for `forEach`.
    each = loop.("each(Ljava/util/List;)V", parameter(), [])

    caller =
      method(a, "caller()V", [
        create("Sent"),
        call(@list_of, [at(0)], %{}),
        call(each.key, [at(1)], %{"line" => 4})
      ])

    assert sites([a, each, caller], each) == [{"A#caller()V", 4, "Sent", true}]
  end

  # What `returned/3` finds for a method with these nodes, without the package.
  defp returned(nodes, elements?, more \\ []) do
    a = class("A")
    m = method(a, "next()Ljava/lang/Object;", nodes)
    java = index([a, m | more])

    for {class, sure} <- SdmapJavaFlow.returned(SdmapJavaFlow.context(java, %{}), m, elements?),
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

  test "a lambda is an object only where the context says so" do
    a = class("A")
    code = method(a, "lambda$next$0()V", [])
    lambda = %{"kind" => "call", "lambda" => true, "method" => code.key}
    m = method(a, "next()Ljava/lang/Object;", [lambda, returns(at(0))])
    flow = SdmapJavaFlow.context(index([a, m, code]), %{})

    assert SdmapJavaFlow.returned(flow, m, false) == []

    assert flow |> SdmapJavaFlow.with_lambdas() |> SdmapJavaFlow.returned(m, false) ==
             [{code.key, true}]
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

    other = of.("java.util.Collections#nCopies(ILjava/lang/Object;)Ljava/util/List;", [at(0)])
    assert returned(other, true) == []
  end

  test "the order of the classes, methods and callers does not matter" do
    port = class("Port")
    go = method(port, "go(Ljava/lang/Object;)V", [])
    a = class("A", %{"interfaces" => [port.key]})
    own = method(a, "go(Ljava/lang/Object;)V", [call(@publish, [parameter()], %{"line" => 1})])
    b = class("B")

    callers =
      for {event, line} <- [{"Placed", 3}, {"Paid", 4}, {"Sent", 5}],
          do: passing(b, "m#{line}()V", if(line == 4, do: go, else: own), event, line)

    elements = [port, go, a, own, b | callers]
    found = sites(elements, own)
    assert length(found) == 3

    check all(shuffled <- shuffle(elements), max_runs: 25) do
      assert sites(shuffled, own) == found
    end
  end
end
