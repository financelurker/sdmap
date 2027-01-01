# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.PassedTest do
  # Counts calls, see SdmapTest.CallCount.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Hierarchy, Passed}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  # `bus.add(x)` of an interface with `count` implementations, each of which passes on.
  defp bus(count) do
    add = %{name: "add", descriptor: "(LT;)V", access: ["public"]}
    type = %{kind: "class", access: ["public"], super: "java.lang.Object", interfaces: []}

    buses =
      for n <- 1..count//1,
          do: Map.merge(type, %{name: "a.Bus#{n}", interfaces: ["a.Api"], methods: [add]})

    api = %{name: "a.Api", kind: "interface", access: ["abstract"], methods: [add]}
    below = %{name: "a.Low", super: "a.Bus1", methods: []}
    hierarchy = Hierarchy.new([Map.merge(type, api), Map.merge(type, below) | buses])
    passing = for n <- 1..count//1, do: {{"a.List#keep(LT;)V", 0}, {"a.Bus#{n}#add(LT;)V", 0}}
    called = Passed.called(hierarchy, Hierarchy.overrides(hierarchy))
    Passed.way(passing, called, [{"a.List#keep(LT;)V", 0}])
  end

  test "facts are handed down over interfaces and super classes to where they end" do
    arriving = fn class, way -> Passed.arriving([{{class <> "#add(LT;)V", 0}, :x}], way) end

    for class <- ["a.Api", "a.Bus1", "a.Low"] do
      assert arriving.(class, bus(2)) == [{{"a.List#keep(LT;)V", 0}, :x}]
    end

    # What leads elsewhere, and an interface with many implementations.
    assert Passed.arriving([{{"a.Other#run(LT;)V", 0}, :x}], bus(2)) == []
    refute Passed.leads?(bus(2), {"a.Other#run(LT;)V", 0})
    assert arriving.("a.Api", bus(5)) == []
    assert [_] = arriving.("a.Bus5", bus(5))
  end

  test "the work grows with the facts" do
    way = bus(2)

    count = fn n ->
      found = for i <- 1..n, do: {{"a.Api#add(LT;)V", 0}, i}

      SdmapTest.CallCount.total([Passed, Hierarchy], fn ->
        assert length(Passed.arriving(found, way)) == n
      end)
    end

    assert count.(400) <= 2.1 * count.(200)
  end

  test "a fact about a parameter holds for those that methods of any source pass to it" do
    passes = fn class, to ->
      node = %{
        "kind" => "call",
        "method" => to,
        "from" => [%{"this" => true}, %{"parameter" => 0}]
      }

      method = %{name: "m", descriptor: "(LT;)V", control_flow: %{"nodes" => [node]}}
      [%{name: class, methods: [method]}]
    end

    one = Passed.passing(passes.("a.A", "b.B#m(LS;LT;)V"))
    two = Passed.passing(passes.("b.B", "c.C#run(LS;LT;)V"))
    assert one == [{{"b.B#m(LS;LT;)V", 1}, {"a.A#m(LT;)V", 0}}]

    # The second source passes on another parameter than the first one gives.
    fact = {{"c.C#run(LS;LT;)V", 1}, :runs}
    assert Passed.on([fact], one ++ two) == MapSet.new([fact, {{"b.B#m(LT;)V", 0}, :runs}])

    on = {{"b.B#m(LS;LT;)V", 1}, :runs}
    assert Passed.on([on], one ++ two) == MapSet.new([on, {{"a.A#m(LT;)V", 0}, :runs}])
  end
end
