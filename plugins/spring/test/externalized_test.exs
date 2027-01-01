# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ExternalizedTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpring.Analyzer

  @bean %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}

  # What the analyzer finds in the events app that bundles the broker of Modulith,
  # where the method `bean` of `Leaving` makes the configuration.
  defp found(bean \\ nil, broker \\ "kafka") do
    input = %{input(events(), events_elements()) | links: events_links()}
    app = Enum.find(input.elements, &(&1.type == "artifact"))
    path = "BOOT-INF/lib/spring-modulith-events-#{broker}-1.4.3.jar"
    library = Element.new("library", "app", path, parent: app.id, attributes: %{"path" => path})

    elements =
      for e <- input.elements do
        if bean && e.key =~ ".Leaving##{bean}(",
          do: %{e | attributes: Map.put(e.attributes, "annotations", [@bean])},
          else: e
      end

    {:ok, c} = Analyzer.analyze(%{input | elements: [library | elements]})
    Map.put(c, :by_id, Map.new(elements ++ c.elements, &{&1.id, &1}))
  end

  # The events of the class `Outside` that leave, with the topic and what may be.
  defp leaving(c) do
    to = for %{type: "publishes"} = l <- c.links, into: %{}, do: {l.from, c.by_id[l.to].name}

    for %{type: "listens"} = l <- c.links,
        %{type: "component", attributes: %{"setup" => %{"class" => event}}} <- [c.by_id[l.from]],
        l.attributes["phase"] == "after_commit" do
      {event |> String.split("$") |> List.last(), to[l.from], l.attributes["runs"]}
    end
    |> Enum.sort()
  end

  defp warnings(c), do: for(%{code: :unresolved_channel} = d <- c.diagnostics, do: d.message)

  @annotated [
    {"Computed", nil, nil},
    {"Placed", "orders.out", nil},
    {"Special", "orders.kinds", nil},
    {"Unnamed", "outside.Outside$Unnamed", nil}
  ]

  test "an event with @Externalized goes to its topic, or to one by its name" do
    c = found()
    assert leaving(c) == @annotated
    assert [message] = warnings(c)
    assert message =~ "Outside$Computed: Spring Modulith sends this event to a Kafka topic that"
    assert leaving(found("defaults")) == @annotated

    assert {"Unnamed", "io.sdmap.events.outside.Outside$Unnamed", nil} in leaving(
             found("annotated")
           )
  end

  test "it leaves after the commit and in a thread of its own" do
    c = found()

    for %{type: "listens"} = l <- c.links, c.by_id[l.from].type == "component" do
      assert l.attributes["synchronous"] == false
    end
  end

  test "the configuration of the application says what leaves and where to" do
    assert leaving(found("byType")) == [{"Special", "kinds.by-type", nil}]
    # A route for all replaces those before it.
    assert {"Inside", "all", nil} in leaving(found("byPackage"))
    assert length(leaving(found("byPackage"))) == 6
    assert leaving(found("byAnnotation")) == [{"Own", "orders.named", nil}]
    assert leaving(found("disabled")) == []
  end

  test "what the code decides only may leave, or goes to an unknown topic" do
    c = found("inCode")
    assert leaving(c) == [{"Inside", "inside", "possible"}]
    assert [message] = warnings(c)
    assert message =~ "Leaving#inCode"
    assert message =~ "is decided in code"
    assert leaving(found("computed")) == [{"Inside", nil, nil}]
  end

  test "RabbitMQ gets it at an exchange, which the map names in a warning" do
    c = found(nil, "amqp")
    assert Enum.map(leaving(c), &elem(&1, 0)) == Enum.map(@annotated, &elem(&1, 0))
    assert Enum.all?(leaving(c), &(elem(&1, 1) == nil))
    assert Enum.any?(warnings(c), &(&1 =~ "the RabbitMQ exchange orders.out;"))
  end

  test "without the library of a known broker a warning names what leaves" do
    c = found(nil, "jms")
    assert leaving(c) == []
    assert length(warnings(c)) == length(@annotated)
    assert Enum.all?(warnings(c), &(&1 =~ "bundles neither"))
  end

  test "what Modulith has stored may run again: the listeners that wait for the commit" do
    c = found()

    stored =
      Enum.find(c.elements, &(&1.type == "channel" and &1.name == "IncompleteEventPublications"))

    assert [{"Outside#again()V", nil}] =
             for(
               %{type: "publishes", to: to} = l <- c.links,
               to == stored.id,
               do: {c.by_id[l.from].key |> String.split(".") |> List.last(), l.attributes["runs"]}
             )

    again = for %{type: "listens", to: to} = l <- c.links, to == stored.id, do: l
    assert Enum.all?(again, &(&1.attributes["runs"] == "possible" and !&1.attributes["phase"]))

    waits =
      for %{type: "listens", attributes: %{"phase" => "after_commit"}} = l <- c.links, do: l.from

    assert Enum.sort(Enum.map(again, & &1.from)) == Enum.sort(Enum.uniq(waits))
  end
end
