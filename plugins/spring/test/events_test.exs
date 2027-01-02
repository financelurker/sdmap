# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.{Analyzer, Events}

  @golden Path.expand("golden/events-app.jsonl", __DIR__)
  @o "io.sdmap.events.order."
  @n "io.sdmap.events.notify."
  @stored "org.springframework.modulith.events.IncompleteEventPublications"

  defp analyze(elements \\ events_elements(), links \\ events_links()) do
    {:ok, c} = Analyzer.analyze(%{input(events(), elements) | links: links})
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  # Without the `nodes`, which a test of their own reads.
  defp links(c, n, type) do
    for l <- c.links, l.type == type, do: {n[l.from], n[l.to], Map.delete(l.attributes, "nodes")}
  end

  test "a publication names the calls that make it" do
    {c, n} = analyze()
    flows = Map.new(events_elements(), &{&1.id, &1.attributes["control_flow"]})

    found =
      for l <- c.links, l.type == "publishes", nodes = l.attributes["nodes"], nodes != nil do
        calls = for i <- nodes, do: Enum.at(flows[l.from]["nodes"], i)
        assert Enum.uniq(for %{"line" => line} <- calls, do: line) == l.attributes["lines"]
        {n[l.from], n[l.to], for(%{"method" => key} <- calls, do: key)}
      end

    pay = {@o <> "Checkout#pay(J)V", channel(@o <> "OrderPlaced")}
    bus = @o <> "OrderBus#publish(Lio/sdmap/events/order/OrderEvent;)V"
    assert {elem(pay, 0), elem(pay, 1), [bus]} in found
  end

  defp channel(class), do: class |> String.split(".") |> List.last()

  test "creates a channel per event class in the namespace of the application" do
    {c, _n} = analyze()

    channels =
      for e <- c.elements, e.attributes["contract"]["technology"] == "spring_event", do: e

    assert Enum.map(channels, & &1.name) |> Enum.sort() ==
             Enum.sort([
               "Changes.Changed",
               "Changes.Changed<Changes.Invoice>",
               "Changes.Changed<Changes.Item>",
               "Changes.Created",
               "Changes.Created<Changes.Invoice>",
               "Changes.Created<Changes.Item>",
               "Changes.Item",
               "Changes.ItemChanged",
               "Changes.SpecialItem",
               "Invoices.Billed",
               "Invoices.Drafted",
               "Invoices.Refused",
               "Outside.Computed",
               "Outside.Inside",
               "Outside.Own",
               "Outside.Placed",
               "Outside.Special",
               "Outside.Unnamed",
               "Routes.First",
               "Routes.Old",
               "Routes.Passed",
               "Routes.Routed",
               "Routes.Second",
               "Steps.Checked",
               "Steps.Dropped",
               "Steps.Ordered",
               "Steps.Paid",
               "Steps.Sent",
               "Stops.Pulled",
               "Stops.Raised",
               "Stops.Returned",
               "Stops.Told",
               channel(@stored),
               channel(@o <> "OrderCancelled"),
               channel(@o <> "OrderEvent"),
               channel(@o <> "OrderPlaced"),
               channel(@o <> "OrderShipped"),
               channel("org.springframework.boot.context.event.ApplicationReadyEvent")
             ])

    # The name is the class without its package; the key holds the package.
    placed = Enum.find(channels, &(&1.name == "OrderPlaced"))
    assert String.ends_with?(placed.key, @o <> "OrderPlaced")

    assert placed.attributes["contract"] ==
             SdmapSpec.Contract.attribute(
               "message",
               "spring_event",
               "io.sdmap:events-app",
               @o <> "OrderPlaced"
             )

    assert placed.attributes["spring_event"] == %{"class" => @o <> "OrderPlaced"}
  end

  test "finds publishers by the class of what they publish" do
    {c, n} = analyze()

    publishes =
      for {from, to, attrs} <- links(c, n, "publishes"),
          do: {from, to, Map.drop(attrs, ["lines", "nodes"])}

    assert {@o <> "OrderService#place(J)V", channel(@o <> "OrderPlaced"), %{}} in publishes

    # From a factory method of the map: the class of what that one creates.
    assert {@o <> "OrderService#cancel(J)V", channel(@o <> "OrderCancelled"), %{}} in publishes

    assert {@o <> "OrderService#ship(Lio/sdmap/events/order/OrderShipped;)V",
            channel(@o <> "OrderShipped"), %{"heuristic" => true}} in publishes

    assert {@n <>
              "Notifications#shipOnPlace(Lio/sdmap/events/order/OrderPlaced;)Lio/sdmap/events/order/OrderShipped;",
            channel(@o <> "OrderShipped"), %{"phase" => "after_returning"}} in publishes

    refute Enum.any?(publishes, fn {from, _, _} -> String.contains?(from, "#forward(") end)

    # Of an asynchronous listener, only what its future yields.
    assert [{later, channel, %{"phase" => "after_returning"}}] =
             Enum.filter(publishes, &(elem(&1, 0) =~ ~r/#ship(Unheard|Later)/))

    assert later =~ "#shipLater("
    assert channel == channel(@o <> "OrderShipped")
  end

  test "a listens link names the beans that inherit its listener method" do
    annotation = &%{"type" => "org.springframework." <> &1, "values" => %{}}

    unit = fn name, attributes ->
      defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
      Element.new("unit", "app", @n <> name, attributes: Map.merge(defaults, attributes))
    end

    base = unit.("Base", %{"access" => ["abstract"]})
    bean = %{"super" => base.key, "annotations" => [annotation.("stereotype.Component")]}

    on =
      Element.new("function", "app", base.key <> "#on(Lio/sdmap/events/order/OrderPlaced;)V",
        parent: base.id,
        attributes: %{
          "kind" => "method",
          "access" => [],
          "annotations" => [annotation.("context.event.EventListener")]
        }
      )

    more = [base, on, unit.("First", bean), unit.("Second", bean)]
    {c, n} = analyze(events_elements() ++ more)

    assert {on.key, channel(@o <> "OrderPlaced"),
            %{"synchronous" => true, "beans" => [@n <> "First", @n <> "Second"]}} in links(
             c,
             n,
             "listens"
           )

    # A listener of its own class alone names none.
    refute Enum.any?(links(c, n, "listens"), fn {from, _to, attributes} ->
             from != on.key and is_map_key(attributes, "beans")
           end)
  end

  test "a method that publishes its parameter leaves the event to its callers" do
    {c, n} = analyze()
    publishes = links(c, n, "publishes")
    placed = channel(@o <> "OrderPlaced")
    cancelled = channel(@o <> "OrderCancelled")

    assert {@o <> "Checkout#pay(J)V", placed, %{"lines" => [19]}} in publishes

    # One of two classes: both, neither for sure.
    for event <- [placed, cancelled] do
      assert {@o <> "Checkout#close(JZ)V", event, %{"heuristic" => true, "lines" => [24]}} in publishes
    end

    # A lambda handed to the bus: what it creates.
    assert {@o <> "Checkout#refund(J)V", cancelled, %{"lines" => [29]}} in publishes

    refute Enum.any?(publishes, fn {from, _, _} -> from =~ "OrderBus#publish" end)
    refute Enum.any?(c.diagnostics, &(&1.message =~ "OrderBus#publishLater"))
  end

  test "without the calls of the map, the publisher keeps the declared type of its parameter" do
    {c, n} = analyze(events_elements(), [])
    publishes = links(c, n, "publishes")

    assert {@o <> "OrderBus#publish(Lio/sdmap/events/order/OrderEvent;)V",
            channel(@o <> "OrderEvent"), %{"heuristic" => true, "lines" => [25]}} in publishes

    refute Enum.any?(publishes, fn {from, _, _} -> from =~ "Checkout#" end)
    assert Enum.any?(c.diagnostics, &(&1.message =~ "OrderBus#publishLater"))
  end

  test "multicastEvent publishes like publishEvent" do
    {c, n} = analyze()

    assert {@o <> "OrderBus#multicast(Ljava/lang/Object;)V", channel(@o <> "OrderShipped"),
            %{"lines" => [42]}} in links(c, n, "publishes")
  end

  test "listeners of the classes below hear an event published as a declared type" do
    {c, n} = analyze()
    base = channel(@o <> "OrderEvent")

    assert {@o <> "OrderBus#flush(Ljava/util/List;)V", base,
            %{"heuristic" => true, "lines" => [36]}} in links(c, n, "publishes")

    below =
      for {from, ^base, %{"heuristic" => true}} <- links(c, n, "listens"),
          do:
            from |> String.replace_prefix(@n <> "Notifications#", "") |> String.split("(") |> hd()

    assert Enum.sort(below) ==
             ~w(cancelled inModule payload placed rolledBack shipAll shipLater shipOnPlace shipUnheard)

    # A listener of a class that is published exactly hears nothing more.
    shipping = @n <> "ShippingListener#onApplicationEvent(Lio/sdmap/events/order/OrderShipped;)V"

    assert [channel(@o <> "OrderShipped")] ==
             for({^shipping, to, _} <- links(c, n, "listens"), do: to)
  end

  test "gives the line of each publishEvent call" do
    {c, n} = analyze()

    [{_, _, attrs}] =
      for {from, _, _} = l <- links(c, n, "publishes"),
          from == @o <> "OrderService#place(J)V",
          do: l

    assert [line] = attrs["lines"]
    assert is_integer(line)
  end

  test "warns about a publishEvent whose event class is not known" do
    {c, _n} = analyze()
    warnings = for d <- c.diagnostics, d.code == :unresolved_event_type, do: d.message
    assert Enum.any?(warnings, &(&1 =~ "OrderService#forward(Ljava/lang/Object;)V"))
  end

  test "an event made from its class object is published as that class" do
    {c, n} = analyze()
    restore = @o <> "OrderService#restore()V"

    # Its class is the one that the only caller passes: no guess.
    assert [{^restore, to, %{"lines" => [_]} = attributes}] =
             for({from, _, _} = l <- links(c, n, "publishes"), from == restore, do: l)

    refute Map.has_key?(attributes, "heuristic")
    assert to == channel(@o <> "OrderShipped")
    warnings = for d <- c.diagnostics, d.code == :unresolved_event_type, do: d.message
    refute Enum.any?(warnings, &(&1 =~ "OrderService#restore"))
  end

  test "a method reference to publishEvent publishes the elements it is handed" do
    {c, n} = analyze()
    all = @o <> "OrderService#placeAll(JJ)V"

    assert [{^all, to, %{"lines" => [_]}}] =
             for({from, _, _} = l <- links(c, n, "publishes"), from == all, do: l)

    assert to == channel(@o <> "OrderPlaced")

    # A list that is a parameter without a caller in the map.
    warnings = for d <- c.diagnostics, d.code == :unresolved_event_type, do: d.message
    assert Enum.any?(warnings, &(&1 =~ "OrderService#forwardAll(Ljava/util/List;)V"))
  end

  test "finds events that go over a stop before they are published" do
    {c, n} = analyze()
    stops = "io.sdmap.events.stop.Stops"

    found =
      for {from, to, a} <- links(c, n, "publishes"),
          String.starts_with?(from, stops),
          into: %{} do
        {from |> String.split(["#", "("]) |> Enum.at(1), {to, a["heuristic"]}}
      end

    # Out of the list of an aggregate, by a method that gets the publisher, in a record
    # that a method returns, and through an interface of the application.
    assert found == %{
             "pull" => {"Stops.Pulled", true},
             "tell" => {"Stops.Told", nil},
             "results" => {"Stops.Returned", true},
             "raise" => {"Stops.Raised", true}
           }
  end

  test "a publisher of the application's own decides whether an event is published" do
    {c, n} = analyze()

    found =
      for %{type: "publishes"} = l <- c.links,
          ["io.sdmap.events.route.Routes", rest] <- [String.split(n[l.from], "#")],
          [name, _] = String.split(rest, "(") do
        {name, n[l.to], Map.delete(l.attributes, "lines")}
      end

    assert Enum.sort(found) == [
             # The router may drop it, also where the same method publishes through Spring.
             {"both", "Routes.First", %{"nodes" => [3], "runs" => "possible"}},
             {"both", "Routes.Second", %{"nodes" => [6]}},
             # Spring's interface itself calls the method for any object.
             {"old", "Routes.Old", %{"nodes" => [3], "runs" => "possible"}},
             {"pass", "Routes.Passed", %{"nodes" => [3]}},
             {"route", "Routes.Routed", %{"nodes" => [3], "runs" => "possible"}}
           ]
  end

  test "finds listeners with when they run" do
    {c, n} = analyze()
    listens = links(c, n, "listens")

    expected = [
      {@n <> "Notifications#placed(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"), %{"synchronous" => true}},
      {@n <> "Notifications#cancelled()V", channel(@o <> "OrderCancelled"),
       %{"synchronous" => true, "condition" => "#root.event.id > 0"}},
      {@n <> "Notifications#rolledBack(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"),
       %{"phase" => "after_rollback", "runs" => "possible", "synchronous" => true}},
      {@n <> "Notifications#inModule(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"),
       %{"phase" => "after_commit", "runs" => "possible", "synchronous" => false}},
      {@n <>
         "Notifications#ready(Lorg/springframework/boot/context/event/ApplicationReadyEvent;)V",
       channel("org.springframework.boot.context.event.ApplicationReadyEvent"),
       %{"synchronous" => true}},
      {@n <> "ShippingListener#onApplicationEvent(Lio/sdmap/events/order/OrderShipped;)V",
       channel(@o <> "OrderShipped"), %{"synchronous" => true}}
    ]

    for l <- expected, do: assert(l in listens, inspect(l))

    bridge =
      @n <> "ShippingListener#onApplicationEvent(Lorg/springframework/context/ApplicationEvent;)V"

    refute Enum.any?(listens, fn {from, _, _} -> from == bridge end)
  end

  # `@ApplicationModuleListener` begins a transaction in its own thread, so the next one hears
  # what it publishes. Of the others, only an event of an unknown class may be this one.
  test "module listeners hear each other, one after another" do
    {c, n} = analyze()
    steps = "io.sdmap.events.module.Steps#"
    own = &String.starts_with?(&1, steps)
    name = &(&1 |> String.replace_prefix(steps, "") |> String.split("(") |> hd())

    heard =
      for {from, "Steps." <> event, a} <- links(c, n, "listens"), own.(from), into: %{} do
        assert %{"phase" => "after_commit", "synchronous" => false} = a
        {name.(from), {event, a["runs"]}}
      end

    assert heard == %{
             "pay" => {"Ordered", nil},
             "send" => {"Paid", nil},
             "close" => {"Sent", nil},
             "check" => {"Ordered", nil},
             "report" => {"Checked", "possible"},
             "drop" => {"Ordered", nil},
             "miss" => {"Dropped", "possible"}
           }
  end

  # Checked with Spring 6.2 and 7.1.
  test "a listener hears an event only if the type arguments fit" do
    {c, n} = analyze()
    changes = "io.sdmap.events.change.Changes#"
    name = &(&1 |> String.replace_prefix(changes, "") |> String.split("(") |> hd())

    published =
      for {^changes <> _ = from, to, _} <- links(c, n, "publishes"),
          into: %{},
          do: {name.(from), to}

    heard =
      for {^changes <> _ = from, to, a} <- links(c, n, "listens"),
          do: {to, {name.(from), a["heuristic"]}}

    heard = Enum.group_by(heard, &elem(&1, 0), &elem(&1, 1))

    assert Map.new(published, fn {method, event} -> {method, Enum.sort(heard[event])} end) == %{
             "change" => [{"anyChanged", nil}],
             "changeItem" => [{"anyChanged", nil}, {"itemChanged", nil}],
             "createItem" => [{"itemCreated", nil}],
             "createInvoice" => [{"invoiceCreated", nil}],
             # The code does not show what it is created with.
             "create" => [{"invoiceCreated", true}, {"itemCreated", true}],
             "special" => [{"someItem", nil}]
           }
  end

  test "a listener with a phase surely runs only for events of a transaction that ends so" do
    {c, n} = analyze()

    runs =
      for {@n <> "InvoiceMails#" <> method, _to, %{"phase" => _} = a} <- links(c, n, "listens"),
          into: %{},
          do: {method |> String.split("(") |> hd(), a["runs"] || "always"}

    assert runs == %{
             "billed" => "always",
             "notBilled" => "possible",
             "drafted" => "possible",
             "draftedAnyway" => "always",
             "refused" => "possible",
             "refusedOrNot" => "always"
           }
  end

  test "a listener of a super class listens on the channels of its published subclasses" do
    {c, n} = analyze()
    any = @n <> "Notifications#any(Lio/sdmap/events/order/OrderEvent;)V"
    # It is `@Async`.
    async = %{"synchronous" => false}

    assert Enum.sort(for {^any, to, attrs} <- links(c, n, "listens"), do: {to, attrs}) == [
             {channel(@o <> "OrderCancelled"), async},
             {channel(@o <> "OrderEvent"), async},
             {channel(@o <> "OrderPlaced"), async}
           ]
  end

  test "reads generic types: elements of a returned list, the payload of an event" do
    {c, n} = analyze()

    ship_all =
      @n <> "Notifications#shipAll(Lio/sdmap/events/order/OrderCancelled;)Ljava/util/List;"

    payload =
      @n <> "Notifications#payload(Lorg/springframework/context/PayloadApplicationEvent;)V"

    # Spring publishes what the listener returns, once it has returned.
    returned = %{"phase" => "after_returning"}

    assert {ship_all, channel(@o <> "OrderShipped"), returned} in links(
             c,
             n,
             "publishes"
           )

    assert for({^payload, to, a} <- links(c, n, "listens"), a["heuristic"] != true, do: to) == [
             channel(@o <> "OrderPlaced")
           ]
  end

  test "listeners that decide in code listen to the classes supportsEventType names" do
    {c, n} = analyze()
    listens = links(c, n, "listens")
    on = "#onApplicationEvent(Lorg/springframework/context/ApplicationEvent;)V"

    for listener <- ["AuditListener", "TypedListener"] do
      assert {@n <> listener <> on, channel(@o <> "OrderShipped"),
              %{"heuristic" => true, "synchronous" => true}} in listens
    end

    refute Enum.any?(listens, fn {from, _, _} -> from == @n <> "OpaqueListener" <> on end)

    assert Enum.any?(
             c.diagnostics,
             &(&1.code == :unresolved_event_type and &1.message =~ "OpaqueListener")
           )
  end

  test "a lambda that the code adds as a listener listens on the channel of its event" do
    elements = events_elements()
    owner = Enum.find(elements, &(&1.key == @n <> "Notifications"))
    lambda = owner.key <> "#lambda$register$0(Lio/sdmap/events/order/OrderShipped;)V"

    add =
      "org.springframework.context.ConfigurableApplicationContext" <>
        "#addApplicationListener(Lorg/springframework/context/ApplicationListener;)V"

    nodes = [
      %{"kind" => "call", "lambda" => true, "method" => lambda},
      %{"kind" => "call", "method" => add, "from" => [%{"node" => 0}]}
    ]

    function = fn key, attributes ->
      attributes = Map.merge(%{"kind" => "method", "access" => []}, attributes)
      Element.new("function", owner.source, key, parent: owner.id, attributes: attributes)
    end

    added = [
      function.(lambda, %{}),
      function.(owner.key <> "#register()V", %{"control_flow" => %{"nodes" => nodes}})
    ]

    {c, n} = analyze(elements ++ added, events_links())

    assert {lambda, channel(@o <> "OrderShipped"), %{"synchronous" => true}} in links(
             c,
             n,
             "listens"
           )
  end

  test "a listener of every event hears payloads, one of every payload no ApplicationEvent" do
    every = "org.springframework.context.ApplicationEvent"
    payloads = "org.springframework.context.PayloadApplicationEvent"
    record = [@o <> "Placed", "java.lang.Record"]
    plain = [@o <> "Paid", @o <> "Base", "java.lang.Object"]
    own = [@o <> "Sent", every]
    library = ["x.Library"]
    heard? = &(&1 in Events.heard_by(&2))

    assert heard?.(@o <> "Base", plain)
    refute heard?.(@o <> "Base", record)
    for above <- [record, plain, own, library], do: assert(heard?.(every, above))

    for above <- [record, plain, own, library],
        do: assert(heard?.("java.lang.Object", above))

    for above <- [record, plain], do: assert(heard?.(payloads, above))
    for above <- [own, library], do: refute(heard?.(payloads, above))

    assert heard?.({:only, every}, own)
    for above <- [record, plain], do: refute(heard?.({:only, every}, above))
    for above <- [record, plain], do: refute(heard?.({:only, payloads}, above))
  end

  test "a listener of a type parameter that nothing binds is no listener of every event" do
    every = "org.springframework.context.ApplicationEvent"
    payloads = "org.springframework.context.PayloadApplicationEvent"
    taking = &%{event: &1, method: %{attributes: %{"generic_parameters" => &2}}}

    assert Events.asking(taking.(every, ["E"])) == [{:only, every}]
    assert Events.asking(taking.(payloads, [payloads <> "<E>"])) == [{:only, payloads}]
    assert Events.asking(taking.(payloads, [payloads <> "<?>"])) == [payloads]
    assert Events.asking(taking.(payloads, [nil])) == [payloads]
    assert Events.asking(taking.(every, nil)) == [every]
    assert Events.asking(taking.(@o <> "Placed", ["E"])) == [@o <> "Placed"]
  end

  test "listeners of every event and of every payload listen on the channels of payloads" do
    elements = events_elements()
    near = Enum.find(elements, &(&1.key == @n <> "Notifications"))
    listener = "org.springframework.context.ApplicationListener"

    catching = fn name, parameter, attributes ->
      class =
        Element.new("unit", near.source, @n <> name,
          parent: near.parent,
          attributes: %{"kind" => "class", "access" => [], "interfaces" => [listener]}
        )

      key = "#{class.key}#onApplicationEvent(L#{String.replace(parameter, ".", "/")};)V"
      attributes = Map.merge(%{"kind" => "method", "access" => []}, attributes)
      [class, Element.new("function", near.source, key, parent: class.id, attributes: attributes)]
    end

    every = "org.springframework.context.ApplicationEvent"
    payloads = "org.springframework.context.PayloadApplicationEvent"

    added =
      catching.("EveryEvent", every, %{}) ++
        catching.("EveryPayload", payloads, %{"generic_parameters" => [payloads <> "<?>"]}) ++
        catching.("TypedPayload", payloads, %{"generic_parameters" => [payloads <> "<E>"]})

    {c, n} = analyze(elements ++ added, events_links())
    heard = fn name -> for {from, to, _} <- links(c, n, "listens"), from =~ name, do: to end
    published = for {_from, to, _} <- links(c, n, "publishes"), uniq: true, do: to

    # What Spring Modulith has stored is no event of its own.
    assert published -- heard.("EveryEvent#") == [channel(@stored)]
    assert channel(@o <> "OrderPlaced") in heard.("EveryPayload#")
    refute channel(@o <> "OrderShipped") in heard.("EveryPayload#")
    assert heard.("TypedPayload#") == [channel(payloads)]
  end

  test "gives event listeners the role listener" do
    {c, n} = analyze()

    roles =
      for e <- c.enrichments,
          r = get_in(e.attributes, ["spring", "roles"]),
          into: %{},
          do: {n[e.element], r}

    assert "listener" in roles[@n <> "Notifications#cancelled()V"]

    assert "listener" in roles[
             @n <> "ShippingListener#onApplicationEvent(Lio/sdmap/events/order/OrderShipped;)V"
           ]
  end

  # The contribution in a canonical, diff-friendly form, as in the
  # analyzer's golden tests.
  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          do: %{"code" => Atom.to_string(d.code), "message" => d.message}

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  test "matches the golden file" do
    {c, _n} = analyze()
    actual = canonical(c)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "does not depend on the order of the classes and of the calls" do
    elements = events_elements()
    {expected, _} = analyze(elements)

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 5
          ) do
      {c, _} = analyze(shuffled, Enum.shuffle(events_links()))
      assert canonical(c) == canonical(expected)
    end
  end
end
