# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.AspectsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.Aspects

  @by_id %{
    "c" => %Element{id: "c", type: "unit", key: "a.Check", name: "Check", source: "s"},
    "m" => %Element{id: "m", type: "function", key: "m", name: "pre()", parent: "c", source: "s"},
    "n" => %Element{id: "n", type: "function", key: "n", name: "post()", parent: "c", source: "s"}
  }

  defp link(from, attributes), do: Link.new("intercepts", from, "t", attributes)

  defp steps(links) do
    {steps, nil} = links |> Enum.map(fn {from, a} -> entry(from, a) end) |> Aspects.placed()
    for s <- steps, do: {s.label, s.side, Aspects.note(s)}
  end

  defp entry(from, attributes), do: Aspects.entry(link(from, attributes), @by_id)

  test "a step says that only the run decides whether the code intercepts" do
    sure = %{"phase" => "before"}
    possible = %{"phase" => "after", "heuristic" => true}

    assert steps([{"m", sure}, {"n", possible}]) ==
             [{"Check.pre", :before, nil}, {"Check.post (possible)", :after, nil}]
  end

  test "a step says what code that does not always proceed lets run" do
    outer = %{"phase" => "around", "order" => 1}
    inner = %{"phase" => "before", "order" => 2}

    assert steps([
             {"m", Map.put(outer, "proceeds", "possible")},
             {"n", Map.put(inner, "heuristic", true)}
           ]) == [
             {"Check.pre", :round, "may not proceed"},
             {"Check.post (possible)", :before, nil}
           ]

    # What never runs is no step.
    never = [entry("m", Map.put(outer, "proceeds", "never")), entry("n", inner)]
    assert {[pre], also} = Aspects.placed(never)
    assert Aspects.note(pre) == "never proceeds"
    assert also == "also: Check.post (never runs)"
  end

  test "code without a known flow is a text with its settings, once by name" do
    log = %{"phase" => "around", "tx" => %{"readOnly" => true, "propagation" => "new"}}
    by_id = Map.delete(@by_id, "m")
    unknown = Aspects.entry(link("m", log), by_id)
    again = %{unknown | link: %{unknown.link | attributes: Map.put(log, "order", 3)}}

    assert Aspects.placed([unknown, again]) == {[], "also: ? (propagation new, readOnly)"}
    assert Aspects.placed([]) == {[], nil}
  end

  # A framework that runs on an event of an access; the map knows no flow of it.
  defp on(name, event, attributes \\ %{}) do
    link = link(name, Map.merge(%{"phase" => "before", "framework" => name}, attributes))
    %{Aspects.entry(link, %{}) | label: name, on: [event], kind: "callbacks"}
  end

  test "what runs on an event stands below it, a line each, and says once that it is possible" do
    tx = %{entry("m", %{"phase" => "before"}) | label: "Transactions", flow: false}
    possible = &Aspects.possible/1
    late = %{on("Envers", "on persist") | on: ["on persist", "before or after"]}

    {[], text} =
      Aspects.placed([
        tx,
        possible.(on("Auditing", "on persist", %{"order" => 1})),
        on("Search", "on remove", %{"order" => 2}),
        possible.(%{late | link: %{late.link | attributes: %{"order" => 3}}})
      ])

    assert String.split(text, "\n") == [
             "also: Transactions",
             "also possible on persist:",
             "· Auditing",
             "· Envers (before or after)",
             "also on remove:",
             "· Search"
           ]
  end

  test "one that runs on an event has one line, also with a break in its settings" do
    entry = on("Envers", "on persist", %{"tx" => %{"name" => "a\nb"}})
    assert Aspects.placed([entry]) == {[], "also: Envers (name a b, on persist)"}
  end

  test "texts are one line, or below each other if one has lines" do
    assert Aspects.joined(["a", "b"]) == "a · b"
    assert Aspects.joined(["a:\n· b", "c"]) == "a:\n· b\nc"
  end

  test "what has no order at a place says so, but not one step before it and one after" do
    before = %{"phase" => "before"}
    elsewhere = Map.put(@by_id, "n", %{@by_id["n"] | parent: "d"})
    by_id = Map.put(elsewhere, "d", %{@by_id["c"] | id: "d", name: "Other"})
    pre = Aspects.entry(link("m", before), by_id)
    post = &Aspects.entry(link("n", &1), by_id)

    assert {[_, _], "order not known among 2"} = Aspects.placed([pre, post.(before)])
    assert {[_, _], nil} = Aspects.placed([pre, post.(%{"phase" => "after"})])
    assert {[_, _], nil} = Aspects.placed([pre, post.(Map.put(before, "order", 1))])
  end

  test "of several handlers of an error each says that only one runs" do
    handler = %{"phase" => "after_throwing", "stage" => "handling"}

    assert {[_, _] = steps, nil} = Aspects.placed([entry("m", handler), entry("n", handler)])
    assert Enum.map(steps, &Aspects.note/1) == List.duplicate("if the call fails · one of 2", 2)
  end

  test "what intercepts the code of a step runs round that code, once" do
    nested =
      {link("m", %{"phase" => "after_throwing"}), [{link("n", %{"phase" => "before"}), []}]}

    entry = Aspects.entry(nested, @by_id)
    assert Aspects.note(entry) == "if the call fails"
    # What only runs if the call fails may run, as may what runs round it.
    assert Aspects.codes([entry]) == {[{"m", :possible}, {"n", :possible}], :always}
    assert Aspects.reached(entry) == :possible
    label = fn {:step, s} -> s.label end

    assert [:place | steps] = Aspects.items([entry])
    assert Enum.map(steps, label) == ["Check.post", "Check.pre"]

    # Where it stands at the place as well, it is not repeated.
    {steps, nil} = Aspects.placed([entry("n", %{"phase" => "before", "order" => 1}), entry])
    assert [post, :place, pre] = Aspects.items(steps)
    assert Enum.map([post, pre], label) == ["Check.post", "Check.pre"]
  end
end
