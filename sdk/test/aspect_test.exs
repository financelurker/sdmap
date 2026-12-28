# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.AspectTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Aspect, Element}

  doctest SdmapSdk.Aspect

  defp artifact, do: Element.new("artifact", "s", "app")

  defp tx,
    do: %{framework: "spring", concern: "transaction", name: "Transactions", mechanism: "proxy"}

  defp async, do: %{framework: "spring", concern: "async", name: "Async", mechanism: nil}

  test "framework interceptors come with the group of the artifact, sorted by id" do
    a = artifact()
    elements = Aspect.framework_interceptors(a, [tx(), async(), tx()], %{})

    assert Enum.map(elements, & &1.key) |> Enum.sort() ==
             ["aspect spring async", "aspect spring transaction", "aspects"]

    assert elements == Enum.sort_by(elements, & &1.id)

    group = Enum.find(elements, &(&1.key == "aspects"))
    assert group.parent == a.id
    assert group.layers == ["aspects"]

    t = Enum.find(elements, &(&1.key == "aspect spring transaction"))
    assert t.parent == group.id
    assert t.id == Aspect.id(a, "spring", "transaction")

    assert t.attributes == %{
             "framework" => "spring",
             "aspect" => %{"concerns" => ["transaction"], "mechanism" => "proxy"}
           }

    s = Enum.find(elements, &(&1.key == "aspect spring async"))
    assert s.attributes["aspect"] == %{"concerns" => ["async"]}
  end

  test "components the map already has are not created again" do
    a = artifact()
    first = Aspect.framework_interceptors(a, [tx()], %{})
    by_id = Map.new(first, &{&1.id, &1})

    assert Aspect.framework_interceptors(a, [tx(), async()], by_id) |> Enum.map(& &1.key) == [
             "aspect spring async"
           ]

    assert Aspect.framework_interceptors(a, [], %{}) == []
  end

  test "an intercepts link leaves out options without a value" do
    link =
      Aspect.intercepts("a", "b",
        side: "in",
        global: false,
        heuristic: true,
        order: 0,
        pattern: nil
      )

    assert link.type == "intercepts"
    assert link.attributes == %{"side" => "in", "heuristic" => true, "order" => 0}
  end

  test "values the specification does not allow are programmer errors" do
    assert_raise ArgumentError, fn -> Aspect.intercepts("a", "b", phase: "during") end
    assert_raise ArgumentError, fn -> Aspect.intercepts("a", "b", side: "both") end

    assert_raise ArgumentError, fn ->
      Aspect.intercepts("a", "b", event: "persist", mechanism: "proxy")
    end

    assert Aspect.intercepts("a", "b", event: "persist", mechanism: "callback").attributes ==
             %{"event" => "persist", "mechanism" => "callback"}
  end

  test "a list of events is sorted without duplicates; one event stays a name" do
    events = fn list ->
      Aspect.intercepts("a", "b", event: list, mechanism: "callback").attributes["event"]
    end

    assert events.(~w(update persist update)) == ~w(persist update)
    assert events.(~w(load load)) == "load"
    assert events.([]) == nil
    assert Aspect.events(Aspect.intercepts("a", "b", mechanism: "proxy")) == []
  end

  test "a framework may have one interceptor for each type" do
    artifact = Element.new("artifact", "s", "app")
    for_type = &%{framework: "spring", concern: "validation", of: &1, name: &1, mechanism: nil}

    components =
      Aspect.framework_interceptors(artifact, Enum.map(["a.B", "a.B (a.New)"], for_type), %{})

    assert for(%{attributes: %{"aspect" => %{"of" => of}}} = c <- components, do: {c.key, of})
           |> Enum.sort() == [
             {"aspect spring validation a.B", "a.B"},
             {"aspect spring validation a.B (a.New)", "a.B (a.New)"}
           ]

    assert components |> Enum.map(&Aspect.provided?/1) |> Enum.sort() == [false, true, true]
    refute Aspect.provided?(nil)
  end
end
