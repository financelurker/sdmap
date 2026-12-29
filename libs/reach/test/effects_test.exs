# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.EffectsTest do
  # Counts the calls of functions, so nothing else may run beside it.
  use ExUnit.Case, async: false

  alias SdmapReach.{CalleesFirst, Effects}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  defp dataset(id, source \\ "s"), do: %{Element.new("dataset", source, id, name: id) | id: id}
  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})
  defp calls(from, to), do: Link.new("calls", from, to)
  defp writes(from, to), do: Link.new("writes", from, to)

  defp own(links, by_id),
    do: for({method, link} <- Effects.leaving(links, by_id), do: {method, link.to, link})

  defp reached(links, by_id, follow \\ %{}),
    do: Effects.reached(own(links, by_id), links, by_id, follow).by_method

  test "code leaves the application where it requests, publishes, writes or reads data" do
    by_id = by_id([dataset("t"), %{Element.new("resource_file", "s", "f") | id: "f"}])

    kinds = [
      {"requests", "o"},
      {"publishes", "c"},
      {"writes", "t"},
      {"reads", "t"},
      {"reads", "?"}
    ]

    leaving = for {type, to} <- kinds, do: Link.new(type, "m", to)
    staying = [Link.new("reads", "m", "f"), Link.new("calls", "m", "n")]

    assert Effects.leaving(leaving ++ staying, by_id) == for(l <- leaving, do: {"m", l})
  end

  test "code that accesses data for some entities does so for the methods it runs for" do
    link = Link.new("writes", "stamp", "t", %{"entities" => ["Order"]})
    runs_for = %{"stamp" => [{"save", ["Order"]}, {"other", ["Item"]}]}

    assert Effects.leaving([link], %{}, runs_for) == [{"save", link}]
    assert Effects.leaving([link], %{}) == []
  end

  test "a method has the effects of all it calls, also in a circle; one without any is left out" do
    links = [
      calls("a", "b"),
      calls("b", "c"),
      calls("c", "b"),
      calls("a", "idle"),
      writes("a", "t1"),
      writes("b", "t2"),
      writes("c", "t3")
    ]

    assert reached(links, by_id(for t <- ~w(t1 t2 t3), do: dataset(t))) == %{
             "a" => {["t1"], ["t1", "t2", "t3"]},
             "b" => {["t2"], ["t2", "t3"]},
             "c" => {["t3"], ["t2", "t3"]}
           }

    assert Effects.reached([], links, %{}) == %{by_method: %{}, entered: %{}}
  end

  test "what intercepts a call counts for the call, not for the called method" do
    links = [calls("a", "b"), writes("b", "t"), writes("audit", "log")]
    intercepted = fn "a", "b" -> ["b", "audit"] end
    found = reached(links, by_id([dataset("t"), dataset("log")]), %{intercepted: intercepted})

    assert found["a"] == {[], ["log", "t"]}
    assert found[{"b", ["b", "audit"]}] == {["t"], ["log", "t"]}
    assert found["b"] == {["t"], ["t"]}
  end

  test "code that runs at a link counts for the method, by side where that goes on" do
    [before, later] = links = [writes("round", "t1"), writes("round", "t2")]
    links = links ++ [writes("stamp", "log")]
    side = fn link -> if link == before, do: [:ahead], else: [:behind] end
    follow = %{steps: [{"round", later, "stamp"}], sides: %{"round" => side}}
    found = reached(links, by_id(for t <- ~w(t1 t2 log), do: dataset(t)), follow)

    assert found["round"] == {["t1", "t2"], ["log", "t1", "t2"]}
    assert found[{:ahead, "round"}] == {["t1"], ["t1"]}
    assert found[{:behind, "round"}] == {["t2"], ["log", "t2"]}
  end

  test "the work and the room for the effects of n methods grow with n" do
    count = fn n ->
      # Each method calls the next one in its group of ten and writes a table.
      by_id = by_id(for i <- 1..n, do: dataset("t#{i}"))
      writes = for i <- 1..n, do: writes("m#{i}", "t#{i}")
      links = writes ++ for i <- 1..n, rem(i, 10) != 0, do: calls("m#{i}", "m#{i + 1}")
      own = own(links, by_id)
      size = :erts_debug.flat_size(Effects.reached(own, links, by_id))

      {CallCount.total([Effects, CalleesFirst, :ordsets], fn ->
         Effects.reached(own, links, by_id)
       end), size}
    end

    [{once, size}, {twice, size2}] = Enum.map([1_000, 2_000], count)
    assert twice < 2.2 * once
    assert size2 < 2.2 * size
  end
end
