# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  @golden Path.expand("golden/events-app.jsonl", __DIR__)
  @o "io.sdmap.events.order."
  @n "io.sdmap.events.notify."

  defp analyze(elements \\ events_elements()) do
    {:ok, c} = Analyzer.analyze(input(events(), elements))
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  defp links(c, n, type) do
    for l <- c.links, l.type == type, do: {n[l.from], n[l.to], l.attributes}
  end

  defp channel(class), do: "spring_event " <> class

  test "creates a channel per event class in the namespace of the application" do
    {c, _n} = analyze()

    channels =
      for e <- c.elements, e.attributes["contract"]["technology"] == "spring_event", do: e

    assert Enum.map(channels, & &1.name) |> Enum.sort() ==
             Enum.sort([
               channel(@o <> "OrderCancelled"),
               channel(@o <> "OrderEvent"),
               channel(@o <> "OrderPlaced"),
               channel(@o <> "OrderShipped"),
               channel("org.springframework.boot.context.event.ApplicationReadyEvent")
             ])

    placed = Enum.find(channels, &(&1.name == channel(@o <> "OrderPlaced")))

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
          do: {from, to, Map.delete(attrs, "lines")}

    assert {@o <> "OrderService#place(J)V", channel(@o <> "OrderPlaced"), %{}} in publishes

    assert {@o <> "OrderService#cancel(J)V", channel(@o <> "OrderCancelled"),
            %{"heuristic" => true}} in publishes

    assert {@o <> "OrderService#ship(Lio/sdmap/events/order/OrderShipped;)V",
            channel(@o <> "OrderShipped"), %{"heuristic" => true}} in publishes

    assert {@n <>
              "Notifications#shipOnPlace(Lio/sdmap/events/order/OrderPlaced;)Lio/sdmap/events/order/OrderShipped;",
            channel(@o <> "OrderShipped"), %{"heuristic" => true}} in publishes

    refute Enum.any?(publishes, fn {from, _, _} -> String.contains?(from, "#forward(") end)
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

  test "finds listeners with when they run" do
    {c, n} = analyze()
    listens = links(c, n, "listens")

    expected = [
      {@n <> "Notifications#placed(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"), %{"synchronous" => true}},
      {@n <> "Notifications#cancelled()V", channel(@o <> "OrderCancelled"),
       %{"synchronous" => true, "condition" => "#root.event.id > 0"}},
      {@n <> "Notifications#rolledBack(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"), %{"phase" => "after_rollback"}},
      {@n <> "Notifications#inModule(Lio/sdmap/events/order/OrderPlaced;)V",
       channel(@o <> "OrderPlaced"), %{"phase" => "after_commit"}},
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

  test "a listener of a super class listens on the channels of its published subclasses" do
    {c, n} = analyze()
    any = @n <> "Notifications#any(Lio/sdmap/events/order/OrderEvent;)V"

    assert Enum.sort(for {^any, to, attrs} <- links(c, n, "listens"), do: {to, attrs}) == [
             {channel(@o <> "OrderCancelled"), %{}},
             {channel(@o <> "OrderEvent"), %{}},
             {channel(@o <> "OrderPlaced"), %{}}
           ]
  end

  test "reads generic types: elements of a returned list, the payload of an event" do
    {c, n} = analyze()

    ship_all =
      @n <> "Notifications#shipAll(Lio/sdmap/events/order/OrderCancelled;)Ljava/util/List;"

    payload =
      @n <> "Notifications#payload(Lorg/springframework/context/PayloadApplicationEvent;)V"

    assert {ship_all, channel(@o <> "OrderShipped"), %{"heuristic" => true}} in links(
             c,
             n,
             "publishes"
           )

    assert for({^payload, to, _} <- links(c, n, "listens"), do: to) == [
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

  property "does not depend on the order of the classes" do
    elements = events_elements()
    {expected, _} = analyze(elements)

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 5
          ) do
      {c, _} = analyze(shuffled)
      assert canonical(c) == canonical(expected)
    end
  end
end
