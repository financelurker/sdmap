# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.BelowTest do
  # Counts calls in all processes.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @object "java.lang.Object"

  # Each class declares `go()`, without code if it is `Root`.
  defp java(supers) do
    classes =
      for {name, super, interfaces} <- supers do
        attributes = %{"super" => super, "interfaces" => interfaces, "kind" => "class"}
        Element.new("unit", "a", name, attributes: attributes)
      end

    methods = for c <- classes, do: Element.new("function", "a", c.key <> "#go()V", parent: c.id)
    Classes.index(classes, methods)
  end

  defp wide(n), do: [{"Root", @object, []} | for(i <- 1..n, do: {"C#{i}", "Root", []})]
  defp deep(n), do: [{"Root", @object, []} | for(i <- 1..n, do: {"C#{i}", above(i), []})]
  defp above(1), do: "Root"
  defp above(i), do: "C#{i - 1}"

  defp bodies(java, below, class),
    do: for(m <- Classes.bodies(java, below, Classes.method(java, class <> "#go()V")), do: m.key)

  test "the classes below one, over each way once, sorted" do
    java =
      java([
        {"Port", nil, []},
        {"Left", @object, ["Port"]},
        {"Right", "Left", ["Port", "Gone"]},
        {"Alone", @object, ["Gone"]}
      ])

    below = Classes.index_below(java)
    assert Classes.below(below, "Port") == ["Left", "Right"]
    assert Classes.below(below, "Left") == ["Right"]
    assert Classes.below(below, "Right") == []
    # Neither is in the map.
    assert Classes.below(below, "Gone") == []
    assert Classes.below(below, @object) == []
    assert bodies(java, below, "Port") == ["Left#go()V", "Right#go()V"]
  end

  # One question per class, as calls ask them, and the index: N is the number of classes.
  test "the calls grow with the classes, however wide or deep these are" do
    object = &[{@object, nil, []} | wide(&1)]

    for {shape, asked} <- [{&wide/1, :all}, {&deep/1, "Root"}, {object, @object}] do
      count = fn n ->
        java = java(shape.(n))

        SdmapTest.CallCount.total([Classes, Enum, Map, List, String], fn ->
          below = Classes.index_below(java)
          asked = if asked == :all, do: Map.keys(java.types), else: List.duplicate(asked, 20)
          for class <- asked, do: bodies(java, below, class)
        end)
      end

      [once, twice] = Enum.map([400, 800], count)
      assert twice < once * 2.2
    end
  end
end
