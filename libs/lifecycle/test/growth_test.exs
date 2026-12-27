# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapLifecycle.GrowthTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapLifecycle.{
    CalleesFirst,
    Code,
    Loose,
    Model,
    Plan,
    Saving,
    State,
    Table,
    TestMap,
    Value
  }

  alias SdmapTest.CallCount

  @modules [SdmapLifecycle, CalleesFirst, Code, Loose, Model, Plan, Saving, State, Table, Value]
  @steps [{:find, :a}, {:if, :a, :not_in, ["NEW"], [:throw], []}, {:set, :a, "PAID"}, {:save, :a}]

  test "the work grows with the steps of a function" do
    grows(fn n -> %{main: Enum.flat_map(1..n, fn _ -> @steps end)} end, [50, 100])
  end

  test "the work grows with a chain of calls" do
    grows(
      fn n ->
        for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}]} do
          next = if i < n, do: [{:call, :"f#{i + 1}", :given}], else: [{:save, :given}]
          {:"f#{i}", [{:if, :given, :in, ["PAID"], [:throw], []} | next]}
        end
      end,
      [100, 200]
    )
  end

  test "the work grows with branches that meet again" do
    either = {:hidden, [{:set, :a, "PAID"}], [{:set, :a, "SHIPPED"}]}
    grows(fn n -> %{main: [{:find, :a} | List.duplicate(either, n)]} end, [100, 200])
  end

  test "the work grows with functions that call each other" do
    grows(
      fn n ->
        for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}]} do
          {:"f#{i}", [{:save, :given}, {:hidden, [{:call, :"f#{rem(i, n) + 1}", :given}], []}]}
        end
      end,
      [100, 200]
    )
  end

  defp grows(program, sizes) do
    [small, large] =
      for n <- sizes do
        {elements, links} = TestMap.map(program.(n))
        CallCount.total(@modules, fn -> TestMap.evaluate({elements, links}) end)
      end

    assert large / small < 2.5
  end
end
