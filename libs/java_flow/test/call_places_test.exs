# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.CallPlacesTest do
  # Not async: calls of `Enum` by other tests would count as well.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.{CallPlaces, Texts}
  alias SdmapSdk.Element

  @load {"p.Repo", "load", "(I)V"}

  defp method(nodes) do
    Element.new("function", "s", "p.A#run()V",
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => []}}
    )
  end

  defp node(method, line, attributes \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method, "line" => line}, attributes)

  test "a call site is found by its class, method, number and whether it is a lambda" do
    places =
      [
        %{"kind" => "initial"},
        node("p.Repo#load(I)V", 3),
        node("p.Repo#load(I)V", 4, %{"lambda" => true}),
        node("p.Base#load(I)V", 5, %{"receiver" => "p.Repo"}),
        node("p.Repo#load(J)V", 6),
        node("p.Repo#<init>()V", 0, %{"kind" => "create"})
      ]
      |> method()
      |> CallPlaces.read()

    place = &CallPlaces.place(places, &1)

    assert place.(%{call: @load, occurrence: 0}) == {3, 1}
    # Declared further up, called on `Repo`.
    assert place.(%{call: @load, occurrence: 1}) == {5, 3}
    assert place.(%{call: @load, occurrence: 2}) == {nil, nil}
    assert place.(%{call: {"p.Base", "load", "(I)V"}, occurrence: 0}) == {nil, nil}
    assert place.(%{call: @load, occurrence: 0, lambda: true}) == {4, 2}
    # A lambda of the values that a method passes has no number.
    assert place.(%{call: @load}) == {4, 2}
    # A node without a line.
    assert place.(%{call: {"p.Repo", "<init>", "()V"}, occurrence: 0}) == {nil, 5}

    assert CallPlaces.all(places, @load) == [{3, 1}, {4, 2}, {5, 3}]
    assert CallPlaces.all(places, {"p.Repo", "load"}) == [{3, 1}, {4, 2}, {5, 3}, {6, 4}]
    assert {3, %{"line" => 5}} = CallPlaces.node(places, %{call: @load, occurrence: 1})
  end

  test "a node that names the method of the object's own class belongs to its site" do
    own = node("p.Own#load(J)V", 3)
    method = method([own, node("p.Other#load(I)V", 4), node("p.Repo#load(I)V", 5)])
    sites = for i <- 0..1, do: %{call: @load, occurrence: i}
    one? = &(&1 in ["p.Repo", "p.Own"] and &2 == "load")

    assert [{_, {0, ^own}}, {_, {2, %{"line" => 5}}}] = CallPlaces.nodes(method, sites, one?)
    # One more site than nodes: which of them has none is not known.
    more = sites ++ [%{call: @load, occurrence: 2}]
    found = for {_site, place} <- CallPlaces.nodes(method, more, one?), do: place
    assert [{2, %{"line" => 5}}, nil, nil] = found
  end

  test "each method has its own calls, one without control flow has none" do
    a = method([node("p.Repo#load(I)V", 1)])
    b = method([node("p.Repo#load(J)V", 2), node("p.Repo#load(I)V", 3)])
    line = &(&1 |> CallPlaces.read() |> CallPlaces.place(%{call: @load, occurrence: 0}))

    assert Enum.map([a, b, a, b], line) == [{1, 0}, {3, 1}, {1, 0}, {3, 1}]
    assert line.(Element.new("function", "s", "p.A#none()V")) == {nil, nil}
  end

  test "the places of all calls of a method grow with their number" do
    count = fn n ->
      method = method(for i <- 1..n, do: node("p.Repo#load(I)V", i))

      SdmapTest.CallCount.total([CallPlaces, Enum, String, Map], fn ->
        for i <- 0..(n - 1),
            do: method |> CallPlaces.read() |> CallPlaces.place(%{call: @load, occurrence: i})
      end)
    end

    assert count.(200) < 2.2 * count.(100)
  end

  test "a call of a library happens although the function that it gets may not run" do
    lambda = %{"kind" => "call", "method" => "p.A#lambda$0()V", "lambda" => true}
    given = &%{"kind" => "call", "method" => &1, "from" => [%{"node" => 0}]}
    conditional = &CallPlaces.conditional(method([lambda, given.(&1)]))

    assert conditional.("java.util.List#forEach(Ljava/util/function/Consumer;)V") ==
             MapSet.new([0, 1])

    assert conditional.("db.Jdbc#query(Ldb/RowMapper;)V") == MapSet.new([0])
  end

  test "what may not run is found once for a method, however many places ask" do
    count = fn n, lambda ->
      each = "java.util.List#forEach(Ljava/util/function/Consumer;)V"
      loop = %{"kind" => "call", "method" => each, "on" => %{"parameter" => 0}}
      update = %{"kind" => "call", "method" => "db.Jdbc#update()V", "line" => 3}
      first = [Map.merge(update, lambda), Map.put(loop, "from", [%{"node" => 0}])]
      flow = %{"nodes" => first ++ List.duplicate(update, n), "edges" => []}
      method = Element.new("function", "app", "a.B#c()V", attributes: %{"control_flow" => flow})

      SdmapTest.CallCount.total([CallPlaces, SdmapJavaArchive.Conditional, Enum], fn ->
        for i <- 0..n, do: Texts.put_places(%{}, [{3, i}], method)
      end)
    end

    for lambda <- [%{}, %{"lambda" => true}],
        do: assert(count.(400, lambda) <= 2.1 * count.(200, lambda))
  end
end
