# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.ChoicesTest do
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Choices
  alias SdmapSdk.Element

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @method Element.new("function", "app", "p.A#run(Z)V")

  defp value(texts, groups \\ [], node \\ 1),
    do: %{
      place: {@method, {5, node}},
      own: texts,
      one?: match?([_, _ | _], texts),
      groups: groups
    }

  defp put(choices, fact, node \\ 1), do: Choices.put({5, node}, choices, @method, fact)

  test "the texts of a call that say different things are a choice" do
    facts = %{"a" => [:invoice, :log], "b" => [:reminder, :log], "c" => [:invoice, :log]}
    choices = Choices.read([[0]], %{0 => value(["a", "b", "c"])}, facts)

    assert {5, 1, {name, [0, 2], 3}} = put(choices, :invoice)
    assert {5, 1, {^name, [1], 3}} = put(choices, :reminder)
    assert put(choices, :log) == {5, 1}
  end

  test "texts that share a part of what they say are no choice between them" do
    facts = %{"a" => [:invoice], "b" => [:invoice, :account], "c" => [:account]}
    choices = Choices.read([[0]], %{0 => value(["a", "b", "c"])}, facts)

    assert put(choices, :invoice) == {5, 1, :possible}
    assert put(choices, :account) == {5, 1, :possible}
  end

  test "the values of the branches of an argument are alternatives, too" do
    facts = %{"a" => [:invoice], "b" => [:reminder]}
    choices = Choices.read([[0, 1]], %{0 => value(["a"]), 1 => value(["b"])}, facts)

    assert {5, 1, {_, [0], 2}} = put(choices, :invoice)
    assert {5, 1, {_, [1], 2}} = put(choices, :reminder)
  end

  test "what a caller decides for one of the branches only is possible" do
    facts = %{"a" => [:invoice], "b" => [:reminder]}
    up = value(["b"], [], 7)

    sure = %{0 => value([], [[2]]), 2 => up}
    assert put(Choices.read([[0]], sure, facts), :reminder, 7) == {5, 7}

    either = %{0 => value(["a"]), 1 => value([], [[2]]), 2 => up}
    assert put(Choices.read([[0, 1]], either, facts), :reminder, 7) == {5, 7, :possible}
  end

  test "a call that is not told apart from others has no choice" do
    facts = %{"a" => [:invoice], "b" => [:reminder]}
    choices = Choices.read([[0]], %{0 => value(["a", "b"], [], nil)}, facts)
    assert put(choices, :invoice, nil) == {5, nil}
  end

  test "the work grows with the number of values" do
    count = fn n ->
      facts = Map.new(0..(2 * n), &{&1, [{:table, &1}]})

      values =
        Map.new(0..(n - 1), fn i ->
          up = if i + 1 < n, do: [[i + 1], [0]], else: [[0]]
          {i, value([2 * i, 2 * i + 1], up, i)}
        end)

      SdmapTest.CallCount.total([Choices, Enum, Map, MapSet], fn ->
        Choices.read([[0]], values, facts)
      end)
    end

    assert count.(1000) < 2.1 * count.(500)
  end
end
