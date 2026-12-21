# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.OrderTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Order

  defp a(type, opts \\ []) do
    %{
      type: type,
      requires: Keyword.get(opts, :requires, []),
      provides: Keyword.get(opts, :provides, []),
      reads: Keyword.get(opts, :reads, []),
      fills: Keyword.get(opts, :fills, [])
    }
  end

  test "without declarations, the analyzers run by type and matches comes last" do
    assert Order.plan([a("b"), a("a")]) == {["a", "b", :matches], []}
  end

  test "a reader runs after every provider, whatever their names" do
    analyzers = [
      a("aspnet", provides: ["exposes", "renders"]),
      a("a_ui", reads: ["exposes", "renders"]),
      a("spring", provides: ["exposes"])
    ]

    assert {["aspnet", "spring", "a_ui", :matches], []} = Order.plan(analyzers)
  end

  test "an analyzer runs after those it requires, if they are candidates" do
    assert {["x", "a", :matches], []} = Order.plan([a("a", requires: ["x", "gone"]), a("x")])
  end

  test "enrichments are kinds of their own" do
    analyzers = [
      a("a", reads: ["class.jpa"]),
      a("b", provides: ["class.spring"]),
      a("c", provides: ["class.jpa"])
    ]

    assert {["b", "c", "a", :matches], []} = Order.plan(analyzers)
  end

  test "a kind without technology meets every technology of it" do
    analyzers = [
      a("a", reads: ["requests:grpc"]),
      a("zb", provides: ["requests:http"]),
      a("c", provides: ["requests"]),
      a("d", reads: ["requests"]),
      a("e", provides: ["requests:grpc"])
    ]

    {order, []} = Order.plan(analyzers)

    before = fn x, y ->
      Enum.find_index(order, &(&1 == x)) < Enum.find_index(order, &(&1 == y))
    end

    assert before.("c", "a") and before.("e", "a") and before.("zb", "d") and before.("c", "d")
    # `a` does not wait for the requests of another technology.
    assert before.("a", "zb")
  end

  test "peers that both provide and read a kind do not wait for each other on it" do
    analyzers = [
      a("flyway", provides: ["dataset"]),
      a("jpa", provides: ["dataset", "maps"], reads: ["dataset"]),
      a("a_spring", provides: ["dataset"], reads: ["dataset", "maps"])
    ]

    assert {["flyway", "jpa", "a_spring", :matches], []} = Order.plan(analyzers)
  end

  test "an analyzer that fills a kind runs after its other providers, which never wait for it" do
    analyzers = [
      a("a_fallback",
        fills: ["requests:grpc"],
        provides: ["requests:grpc"],
        reads: ["requests:grpc"]
      ),
      a("b", provides: ["requests:grpc"], reads: ["requests:grpc"]),
      a("c", provides: ["operation:grpc"], reads: ["requests"]),
      a("d", reads: ["requests"])
    ]

    # `c` provides none of the filled kinds, so it reads what `a_fallback` adds.
    assert {["b", "a_fallback", "c", "d", :matches], []} = Order.plan(analyzers)
  end

  test "matches runs once every analyzer that adds contracts has run, before its readers" do
    analyzers = [
      a("a", reads: ["matches"]),
      a("b", provides: ["operation:http"]),
      a("c", provides: ["interaction.outcomes"])
    ]

    assert {["b", "c", :matches, "a"], []} = Order.plan(analyzers)
  end

  test "a cycle is broken by type and reported" do
    analyzers = [a("b", provides: ["x"], reads: ["y"]), a("a", provides: ["y"], reads: ["x"])]
    assert Order.plan(analyzers) == {[:matches, "a", "b"], [{["a", "b"], "a"}]}
  end

  test "matches waits for an analyzer that adds contracts, even in a cycle with it" do
    analyzers = [a("a", provides: ["operation"], reads: ["matches"])]
    assert Order.plan(analyzers) == {["a", :matches], [{["a"], "a"}]}
  end

  test "consecutive analyzers that do not read what earlier ones provide form a batch" do
    analyzers = [
      a("a", provides: ["class"]),
      a("b", provides: ["x"], reads: ["class"]),
      a("c", provides: ["y"], reads: ["class"]),
      a("d", provides: ["z"], reads: ["x"]),
      a("e", reads: ["z"], requires: []),
      a("f", provides: ["w"], reads: ["class"], requires: ["e"])
    ]

    {steps, []} = Order.plan(analyzers)
    assert steps == ["a", "b", "c", "d", "e", "f", :matches]
    assert Order.batches(steps, analyzers) == [["a"], ["b", "c"], ["d"], ["e"], ["f"], [:matches]]
  end

  test "peers never share a batch" do
    analyzers = [a("a", provides: ["x"], reads: ["x"]), a("b", provides: ["x"], reads: ["x"])]
    {steps, []} = Order.plan(analyzers)
    assert Order.batches(steps, analyzers) == [["a"], ["b"], [:matches]]
  end

  property "batches keep the plan's order, and no analyzer reads what an earlier one of its batch provides" do
    kinds = ["x", "y", "z", "x:1", "y.a"]

    analyzer =
      gen all(
            type <- member_of(~w(a b c d e f g h i j k l)),
            provides <- list_of(member_of(kinds), max_length: 3),
            reads <- list_of(member_of(kinds), max_length: 3)
          ) do
        a(type, provides: provides, reads: reads)
      end

    check all(analyzers <- uniq_list_of(analyzer, uniq_fun: & &1.type, max_length: 6)) do
      {steps, _} = Order.plan(analyzers)
      batches = Order.batches(steps, analyzers)
      assert Enum.concat(batches) == steps
      by_type = Map.new(analyzers, &{&1.type, &1})

      # A later analyzer of a batch reads nothing that an earlier one
      # provides, so it finds the same as if it ran after it.
      for batch <- batches,
          {x, i} <- Enum.with_index(batch),
          {y, j} <- Enum.with_index(batch),
          i < j do
        refute Enum.any?(by_type[x].provides, fn k ->
                 Enum.any?(by_type[y].reads, &Order.fits?(k, &1))
               end)
      end
    end
  end

  property "the plan does not depend on the order of the analyzers" do
    kinds = ["x", "y", "z", "x:1", "y.a"]

    analyzer =
      gen all(
            type <- member_of(~w(a b c d e f g h i j k l)),
            provides <- list_of(member_of(kinds), max_length: 3),
            reads <- list_of(member_of(kinds), max_length: 3)
          ) do
        a(type, provides: provides, reads: reads)
      end

    check all(analyzers <- uniq_list_of(analyzer, uniq_fun: & &1.type, max_length: 6)) do
      assert Order.plan(Enum.shuffle(analyzers)) == Order.plan(analyzers)
    end
  end
end
