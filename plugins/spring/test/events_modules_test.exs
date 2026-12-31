# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventsModulesTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.Analyzer

  @o "io.sdmap.events.order."
  @listener %{"type" => "org.springframework.context.event.EventListener", "values" => %{}}

  # The events app as a module of the application `boot`, which has the
  # class `boot.Audit` with a listener for each of `events`.
  defp bundled(events) do
    elements = events_elements()
    module = Enum.find(elements, &(&1.type == "artifact"))
    input = in_application(%{input(events(), elements) | links: events_links()}, [module])
    boot = Enum.find(input.elements, &(&1.source == "boot" and &1.type == "artifact"))
    {%{input | elements: audit(boot, events) ++ input.elements}, boot}
  end

  defp audit(home, events) do
    class =
      Element.new("unit", home.source, home.source <> ".Audit",
        parent: home.id,
        attributes: %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
      )

    [class | Enum.map(events, &listener(class, &1))]
  end

  # A listener named `name` of an event with a type argument.
  defp listener(class, {name, event, argument}) do
    Element.new(
      "function",
      class.source,
      "#{class.key}##{name}(L#{String.replace(event, ".", "/")};)V",
      parent: class.id,
      attributes: %{
        "kind" => "method",
        "access" => [],
        "annotations" => [@listener],
        "generic_parameters" => ["#{event}<#{argument}>"]
      }
    )
  end

  defp listener(class, event), do: method(class, "on", event, %{"annotations" => [@listener]})

  defp method(class, name, event, attributes) do
    key = "#{class.key}##{name}(L#{String.replace(@o <> event, ".", "/")};)V"
    defaults = %{"kind" => "method", "access" => []}

    Element.new("function", class.source, key,
      parent: class.id,
      attributes: Map.merge(defaults, attributes)
    )
  end

  # The same with a second application `shop` that bundles the module.
  defp with_shop({input, boot}, events) do
    shop = Element.new("artifact", "shop", "artifact", name: "shop", attributes: boot.attributes)

    libraries =
      for %{type: "library", parent: parent} = l <- input.elements, parent == boot.id do
        Element.new("library", "shop", l.key,
          name: l.name,
          parent: shop.id,
          attributes: l.attributes
        )
      end

    %{
      input
      | sources: input.sources ++ [%{hd(input.sources) | id: "shop"}],
        elements: [shop | libraries] ++ audit(shop, events) ++ input.elements,
        read: fn
          "shop", item -> input.read.("boot", item)
          source, item -> input.read.(source, item)
        end
    }
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    channels =
      for e <- c.elements, e.attributes["contract"]["technology"] == "spring_event", do: e

    {c, channels, names}
  end

  # The links of a type as {from, namespace and event class, attributes}.
  defp links(c, names, type) do
    for l <- c.links, l.type == type do
      to = names[l.to].attributes["contract"]

      {names[l.from].key, {to["namespace"], String.replace(to["address"], @o, "")},
       Map.delete(l.attributes, "nodes")}
    end
  end

  test "the events of a module are channels of the application that bundles it" do
    {input, boot} = bundled([])
    {c, channels, names} = analyze(input)

    assert channels != []
    assert Enum.uniq(for e <- channels, do: {e.source, e.parent}) == [{"boot", boot.id}]
    assert "spring_event boot #{@o}OrderPlaced" in Enum.map(channels, & &1.key)

    assert {@o <> "OrderService#place(J)V", {"boot", "OrderPlaced"}, %{"lines" => [23]}} in links(
             c,
             names,
             "publishes"
           )
  end

  test "a listener of the application hears what the module publishes, and the other way" do
    {input, _boot} = bundled(~w(OrderPlaced OrderEvent))
    {c, channels, names} = analyze(input)

    listens =
      for {"boot.Audit#on" <> _ = from, to, a} <- links(c, names, "listens"), do: {from, to, a}

    on = &"boot.Audit#on(Lio/sdmap/events/order/#{&1};)V"

    # One channel per event class, though both sources name it.
    assert length(channels) == length(Enum.uniq_by(channels, & &1.key))

    # Its own class, and the published classes below it.
    for event <- ~w(OrderEvent OrderPlaced OrderCancelled) do
      assert {on.("OrderEvent"), {"boot", event}, %{"synchronous" => true}} in listens
    end

    assert {on.("OrderPlaced"), {"boot", "OrderPlaced"}, %{"synchronous" => true}} in listens

    # As a heuristic the declared type above it that the module publishes.
    assert {on.("OrderPlaced"), {"boot", "OrderEvent"},
            %{"heuristic" => true, "synchronous" => true}} in listens

    refute Enum.any?(listens, &match?({_, {"boot", "OrderShipped"}, _}, &1))

    # The module's listener of the base class is on the same channels.
    any = "io.sdmap.events.notify.Notifications#any(Lio/sdmap/events/order/OrderEvent;)V"
    assert {any, {"boot", "OrderPlaced"}, %{"synchronous" => false}} in links(c, names, "listens")
  end

  test "a listener of the application hears what a module publishes if the type arguments fit" do
    changes = &("io.sdmap.events.change.Changes$" <> &1)
    names = for type <- ~w(Item Invoice), do: {"on" <> type, changes.("Changed"), changes.(type)}
    created = {"created", changes.("Created"), changes.("Item")}
    {input, _boot} = bundled([created | names])
    {c, _channels, names} = analyze(input)

    heard =
      for {"boot.Audit#" <> from, {"boot", to}, a} <- links(c, names, "listens"),
          do:
            {from |> String.split("(") |> hd(),
             to |> String.split("Changes$", parts: 2) |> List.last(), a["heuristic"]}

    item = "<io.sdmap.events.change.Changes$Item>"

    assert Enum.sort(heard) == [
             {"created", "Created", true},
             {"created", "Created" <> item, nil},
             {"onInvoice", "Changed<io.sdmap.events.change.Changes$Invoice>", nil},
             {"onItem", "Changed" <> item, nil},
             {"onItem", "ItemChanged", nil}
           ]
  end

  test "a module of two applications has its channels in each; listeners hear only their own" do
    input = with_shop(bundled(["OrderPlaced"]), ["OrderCancelled"])
    {c, channels, names} = analyze(input)
    listens = links(c, names, "listens")

    for home <- ["boot", "shop"] do
      assert "spring_event #{home} #{@o}OrderPlaced" in Enum.map(channels, & &1.key)
    end

    assert [{"boot", "OrderPlaced"}, {"boot", "OrderEvent"}] --
             for({"boot.Audit#on" <> _, to, _} <- listens, do: to) == []

    assert Enum.all?(listens, fn {from, {namespace, _}, _} ->
             not String.starts_with?(from, "boot.") or namespace == "boot"
           end)

    assert Enum.all?(listens, fn {from, {namespace, _}, _} ->
             not String.starts_with?(from, "shop.") or namespace == "shop"
           end)
  end

  # `input` with the method `pay` in the class `<source>.Audit`, which hands
  # a new event of a class that nothing else names to the module's bus.
  defp paying(input, source) do
    publish = @o <> "OrderBus#publish(L#{String.replace(@o, ".", "/")}OrderEvent;)V"
    bus = Enum.find(input.elements, &(&1.key == publish))
    class = Enum.find(input.elements, &(&1.key == source <> ".Audit"))

    flow = %{
      "nodes" => [
        %{"kind" => "create", "class" => @o <> "OrderArchived"},
        %{"kind" => "call", "method" => bus.key, "from" => [%{"node" => 0}], "line" => 7}
      ]
    }

    pay = method(class, "pay", "OrderArchived", %{"control_flow" => flow})

    %{
      input
      | elements: [pay | input.elements],
        links: [Link.new("calls", pay.id, bus.id) | input.links]
    }
  end

  defp archived(input) do
    {c, channels, names} = analyze(input)

    {for({_, {_, "OrderArchived"}, _} = l <- links(c, names, "publishes"), do: l),
     for(%{key: key} <- channels, key =~ "OrderArchived", do: key)}
  end

  test "a method that passes its event to the module publishes in its own application" do
    input = paying(with_shop(bundled([]), []), "boot")
    pay = "boot.Audit#pay(Lio/sdmap/events/order/OrderArchived;)V"

    # Not in the other application, which has no channel for it then.
    assert archived(input) ==
             {[{pay, {"boot", "OrderArchived"}, %{"lines" => [7]}}],
              ["spring_event boot #{@o}OrderArchived"]}
  end

  test "a method of a source that shares no application with the module publishes in the module's" do
    elements = events_elements()
    module = %{input(events(), elements) | links: events_links()}
    other = Element.new("artifact", "other", "artifact", name: "other")
    {:ok, {_name, jar}} = :zip.create(~c"other.jar", [{~c"META-INF/MANIFEST.MF", ""}], [:memory])

    input = %{
      module
      | sources: module.sources ++ [%{hd(module.sources) | id: "other"}],
        elements: [other | audit(other, [])] ++ elements,
        read: fn
          "other", "artifact" -> {:ok, jar}
          source, item -> module.read.(source, item)
        end
    }

    pay = "other.Audit#pay(Lio/sdmap/events/order/OrderArchived;)V"

    assert {[{^pay, {"io.sdmap:events-app", "OrderArchived"}, %{"lines" => [7]}}], [_channel]} =
             archived(paying(input, "other"))
  end

  test "does not depend on the order of the sources and of the elements" do
    input = with_shop(bundled(~w(OrderPlaced OrderEvent)), ["OrderCancelled"])

    canonical = fn input ->
      {:ok, c} = Analyzer.analyze(input)

      {Enum.sort_by(c.elements, & &1.id), Enum.sort_by(c.links, &Link.sort_key/1),
       Enum.sort_by(c.diagnostics, &{&1.code, &1.message})}
    end

    shuffled = %{
      input
      | sources: Enum.reverse(input.sources),
        elements: Enum.shuffle(input.elements),
        links: Enum.shuffle(input.links)
    }

    assert canonical.(shuffled) == canonical.(input)
  end
end
