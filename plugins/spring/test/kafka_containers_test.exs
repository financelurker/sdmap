# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.KafkaContainersTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  Code.require_file("../../../spec/test/support/dead_step.ex", __DIR__)

  # What the analyzer finds in the messaging app whose library
  # `spring-kafka-3.3.1.jar` has become `library`.
  defp found(library \\ "spring-kafka-3.3.1.jar", change \\ & &1) do
    input = messaging_app()

    elements =
      for e <- input.elements do
        path = e.attributes["path"]
        if e.type == "library", do: library(e, path, library), else: change.(e)
      end

    {:ok, c} = Analyzer.analyze(%{input | elements: elements})
    Map.put(c, :names, Map.new(elements ++ c.elements, &{&1.id, short(&1)}))
  end

  defp library(e, path, library),
    do: put_in(e.attributes["path"], String.replace(path, "spring-kafka-3.3.1.jar", library))

  defp short(%{type: "function", key: key}),
    do: key |> String.split(".") |> Enum.find(&(&1 =~ "#")) |> String.split("(") |> hd()

  defp short(e), do: e.name

  defp links(c, type, method) do
    for l <- c.links, l.type == type, c.names[l.from] =~ method do
      {c.names[l.from], c.names[l.to], l.attributes["runs"]}
    end
    |> Enum.sort()
  end

  test "a record whose listener throws goes to a dead letter topic" do
    assert links(found(), "publishes", ~r/^(FailingListeners|RetriedListener)#/) == [
             {"FailingListeners#onInvoice", "invoices-dlt", nil},
             {"FailingListeners#onPayment", "payments.failed", nil},
             {"RetriedListener#onParcel", "parcels-dlt", nil}
           ]

    c = found()

    assert for(
             %{type: "publishes"} = l <- c.links,
             c.names[l.to] in ["invoices-dlt", "payments.failed", "parcels-dlt"],
             do: l.attributes["phase"]
           ) == List.duplicate("after_throwing", 3)

    assert {"RetriedListener#onDeadParcel", "parcels-dlt", nil} in links(
             found(),
             "listens",
             ~r/^RetriedListener#/
           )
  end

  test "the suffix of the dead letter topic depends on the version of the library" do
    dead = fn c -> links(c, "publishes", ~r/#onInvoice$/) end
    assert [{_, "invoices.DLT", nil}] = dead.(found("spring-kafka-3.2.4.jar"))

    unknown = found("spring-kafka.jar")
    assert dead.(unknown) == []
    warnings = for d <- unknown.diagnostics, d.code == :unresolved_channel, do: d.message
    assert Enum.any?(warnings, &(&1 =~ "FailingListeners#onInvoice"))
  end

  test "code that handles a failure runs after the listener throws" do
    c = found()

    handlers =
      for l <- c.links,
          l.type == "intercepts",
          l.attributes["phase"] == "after_throwing",
          do: {c.names[l.from], c.names[l.to], l.attributes["mechanism"]}

    assert [
             {"FailureConfig#lambda$answering$" <> _, "FailingListeners#onQuestion", "pipeline"},
             {"FailureConfig#lambda$recoveringFactory$" <> _, "FailingListeners#onRefund",
              "pipeline"}
           ] = Enum.sort(handlers)
  end

  test "a filter, or an interceptor that returns null, may keep a record from the listener" do
    c = found()

    around =
      for l <- c.links,
          l.type == "intercepts",
          c.names[l.to] =~ ~r/^FilteredListeners#/,
          c.names[l.from] =~ ~r/^FilterConfig/,
          do: {c.names[l.to], c.names[l.from], l.attributes["phase"], l.attributes["proceeds"]}

    assert [
             {"FilteredListeners#onPulse", "FilterConfig$Dropping#intercept", "before",
              "possible"},
             {"FilteredListeners#onReading", "FilterConfig#lambda$filteringFactory$" <> _,
              "before", "possible"},
             {"FilteredListeners#onSample", "FilterConfig#lambda$drafts$" <> drafts, "before",
              "possible"},
             {"FilteredListeners#onSignal", "FilterConfig#lambda$drafts$" <> drafts, "before",
              "possible"}
           ] = Enum.sort(around)

    # Spring Boot takes no filter that is for records of one type.
    refute Enum.any?(
             c.links,
             &(&1.type == "intercepts" and c.names[&1.from] =~ "$drafts$" and
                 c.names[&1.to] =~ "FailingListeners")
           )

    # An interceptor that always hands the record on.
    assert for(
             l <- c.links,
             l.type == "intercepts",
             c.names[l.from] == "AuditRecordInterceptor#intercept",
             do: l.attributes["proceeds"]
           )
           |> Enum.uniq() == [nil]
  end

  test "a container of the code listens on the topics of its properties" do
    assert [
             {"FailureConfig#lambda$returnsContainer$" <> _, "exchanges", nil},
             {_, "returns", nil}
           ] = links(found(), "listens", ~r/^FailureConfig#/)
  end

  test "a step that never runs changes nothing of what follows it" do
    used = &for(type <- ["publishes", "listens"], do: links(&1, type, ~r/./))
    moved = &(&1 |> List.wrap() |> SdmapTest.DeadStep.insert() |> hd())
    assert used.(found("spring-kafka-3.3.1.jar", moved)) == used.(found())
  end
end
