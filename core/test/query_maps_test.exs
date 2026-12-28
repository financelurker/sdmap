# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.Query.MapsTest do
  use ExUnit.Case, async: false

  alias SdmapCore.Query.Maps

  @not_found {:not_found, "x"}

  test "the one map that answers is chosen" do
    assert Maps.pick([{"a", {:error, @not_found, []}}, {"b", {:ok, 1}}, {"c", :skipped}]) ==
             {:ok, "b", 1}
  end

  test "several maps that answer: none is chosen, all are named in order" do
    assert Maps.pick([{"a", {:ok, 1}}, {"b", {:error, @not_found}}, {"c", {:ok, 2}}]) ==
             {:error, {:several, ["a", "c"]}}
  end

  test "two elements in two maps lie apart, unless one map knows both" do
    a = {"a", {:error, {:no_path, 1}, [true, false]}}
    b = {"b", {:error, @not_found, [false, true]}}
    assert Maps.pick([a, b]) == {:error, {:different_maps, "a", "b"}}
    assert Maps.pick([b, a]) == {:error, {:different_maps, "a", "b"}}

    c = {"c", {:error, {:no_path, 2}, [true, true]}}
    assert Maps.pick([a, b, c]) == {:error, {"a", {:no_path, 1}}}
  end

  test "from and to: what another map knows of an element counts as not known" do
    # Both maps know both elements of path.
    a = {"a", {:ok, 1}}
    b = {"b", {:error, {:no_path, 2}, [true, true]}}

    assert Maps.pick([a, b], from: "a", to: "b") == {:error, {:different_maps, "a", "b"}}
    assert Maps.pick([a, b], from: "b", to: "a") == {:error, {:different_maps, "b", "a"}}
    assert Maps.pick([a, b], from: "a", to: "a") == {:ok, "a", 1}
    assert Maps.pick([a, b], from: "b", to: "b") == {:error, {"b", {:no_path, 2}}}
    assert Maps.pick([a, b], to: "b") == {:error, {"b", {:no_path, 2}}}

    # A map not named knows nothing: the other one answers.
    assert Maps.pick([a, {"c", {:ok, 3}}], from: "c") == {:ok, "c", 3}
    assert Maps.pick([a, b], from: "c") == {:error, :not_found}
  end

  test "otherwise the first reason other than not found, with its map, or not found" do
    assert Maps.pick([{"a", {:error, @not_found}}, {"b", {:error, {:ambiguous, 2}}}]) ==
             {:error, {"b", {:ambiguous, 2}}}

    assert Maps.pick([{"a", {:error, @not_found, []}}, {"b", :skipped}]) ==
             {:error, :not_found}

    assert Maps.pick([]) == {:error, :not_found}
  end

  test "the calls grow linearly with the number of maps" do
    outcomes = fn n ->
      for i <- 1..n, do: {"m#{i}", {:error, @not_found, [false, false]}}
    end

    counts =
      for n <- [500, 1000] do
        maps = outcomes.(n)

        SdmapTest.CallCount.total([Maps], fn ->
          Maps.pick(maps)
          Maps.pick(maps, from: "m1", to: "m2")
        end)
      end

    [small, large] = counts
    assert large <= 2.5 * small
  end

  describe "following a flow into other maps" do
    # Three maps: orders calls payments, which calls shipping, which calls
    # orders back; orders also calls a contract that two maps offer.
    defp pairs do
      meet = &%{map: &1, id: &2, certain: true, basis: "id"}

      %{
        {"orders", "o-pay"} => [meet.("payments", "p-pay")],
        {"orders", "o-get"} => [meet.("a", "a-get"), meet.("b", "b-get")],
        {"payments", "p-ship"} => [meet.("shipping", "s-ship")],
        {"shipping", "s-back"} => [meet.("orders", "o-start")]
      }
    end

    # What each element leads to in its map, as an answer.
    @leaves %{
      "o-start" => ["o-pay", "o-get"],
      "p-pay" => ["p-ship"],
      "s-ship" => ["s-back"],
      "a-get" => [],
      "b-get" => []
    }

    defp ways(asked) do
      %{
        pairs: pairs(),
        leaves: fn answer -> @leaves[answer] end,
        ask: fn map, id ->
          send(asked, {:asked, map, id})
          if map == "b", do: {:error, :not_built}, else: {:ok, id}
        end
      }
    end

    defp shape(%{map: map, answer: answer, onward: onward}) do
      {map, answer,
       for {id, steps} <- Enum.sort(onward) do
         {id, for(s <- steps, do: {s.map, then(s.then)})}
       end}
    end

    defp then(%{} = followed), do: shape(followed)
    defp then(other), do: other

    test "goes on in each map that meets a contract, and stops where it was before" do
      followed = Maps.follow("orders", "o-start", "o-start", ways(self()))

      assert shape(followed) ==
               {"orders", "o-start",
                [
                  {"o-get", [{"a", {"a", "a-get", []}}, {"b", {:error, :not_built}}]},
                  {"o-pay",
                   [
                     {"payments",
                      {"payments", "p-pay",
                       [
                         {"p-ship",
                          [
                            {"shipping",
                             {"shipping", "s-ship", [{"s-back", [{"orders", :above}]}]}}
                          ]}
                       ]}}
                   ]}
                ]}

      asked = for _ <- 1..4, do: receive(do: ({:asked, m, i} -> {m, i}))

      assert asked == [
               {"payments", "p-pay"},
               {"shipping", "s-ship"},
               {"a", "a-get"},
               {"b", "b-get"}
             ]

      refute_received {:asked, _, _}
    end

    test "crosses at most `bound` maps one after the other" do
      followed = Maps.follow("orders", "o-start", "o-start", ways(self()), bound: 1)
      [step] = followed.onward["o-pay"]
      assert step.then.onward["p-ship"] |> hd() |> Map.get(:then) == :cut
    end

    test "finds the way from one map into another across the fewest maps" do
      ways = %{
        pairs: pairs(),
        leaves: fn _map, id -> Map.get(@leaves, id, []) end,
        arrive: fn id -> if id == "s-ship", do: :arrived end
      }

      assert {:ok, %{crossings: crossings, answer: :arrived}} =
               Maps.route({"orders", "o-start"}, "shipping", ways)

      assert Enum.map(crossings, &{&1.map, &1.id, &1.step.map}) ==
               [{"orders", "o-pay", "payments"}, {"payments", "p-ship", "shipping"}]

      assert Maps.route({"orders", "o-start"}, "shipping", ways, bound: 1) == {:error, :cut}
      assert Maps.route({"orders", "o-start"}, "nowhere", ways) == {:error, :no_way}
    end
  end
end
