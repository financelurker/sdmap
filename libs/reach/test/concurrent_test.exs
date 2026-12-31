# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.ConcurrentTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.Concurrent
  alias SdmapSdk.{Element, Link}

  defp read(nodes), do: Concurrent.read(%{"nodes" => nodes})
  defp starts(more \\ %{}), do: Map.put(more, "parallel", true)
  defp waits(on), do: %{"waits_for" => on}

  test "a node runs beside the method until a node waits for it" do
    p = read([%{}, starts(), %{}, waits([1]), waits([1])])

    assert Concurrent.ends(p, 1) == 3
    assert Concurrent.ends(p, 2) == nil
    assert Concurrent.ends(p, :none) == nil
  end

  test "who waits for a callback waits for what comes before it too" do
    p = read([%{}, starts(), starts(waits([1])), starts(waits([2])), %{}, waits([3])])

    assert for(i <- 1..3, do: Concurrent.ends(p, i)) == [5, 5, 5]
    assert Concurrent.follows(p, 3) == MapSet.new([1, 2])
    assert Concurrent.follows(p, 1) == MapSet.new()
  end

  test "a call that waits for its own tasks ends them" do
    p = read([%{}, starts(waits([1])), %{}])
    assert Concurrent.ends(p, 1) == 1
  end

  test "a flow without nodes has nothing in parallel" do
    refute Concurrent.starts?(Concurrent.read(nil), "a")
  end

  test "code that a node gets runs in parallel, the method that the node calls does not" do
    p =
      read([
        %{},
        %{"kind" => "call", "method" => "code", "lambda" => true},
        %{"kind" => "call", "method" => "execute", "from" => [%{"node" => 1}]}
        |> Map.merge(starts(%{"handed" => ["run"]}))
      ])

    assert for(key <- ~w(code execute run), do: Concurrent.starts?(p, key)) == [true, false, true]
  end

  test "the steps of a method say whether it waits for what they start" do
    call = &%{"kind" => "call", "method" => &1}
    start = &starts(%{"kind" => "call", "method" => "run", "handed" => [&1]})

    p =
      read(
        [start.("open"), start.("joined"), waits([1]), call.("asked"), waits([3])] ++
          [call.("plain"), start.("both"), call.("both")]
      )

    says = &(Link.new("calls", "m", &1) |> Concurrent.waiting(&1, p) |> Concurrent.waits())

    assert Enum.map(~w(open joined asked plain both), says) == [false, true, "started", nil, nil]

    ask = Link.new("requests", "m", "o", %{"synchronous" => false, "nodes" => [1]})
    assert ask |> Concurrent.waiting(nil, p) |> Concurrent.waits() == true
    assert ask |> Concurrent.waiting(nil, nil) |> Concurrent.later() == ["asynchronous"]
    assert Concurrent.later(%{ask | attributes: %{}}) == []
  end

  test "what a listener does happens in its phase, or later if the sender does not wait" do
    listens = &Link.new("listens", "m", "c", &1)
    at_once = listens.(%{"synchronous" => true})
    commit = listens.(%{"phase" => "after_commit"})

    assert Enum.map([at_once, commit, listens.(%{})], &Concurrent.later/1) ==
             [[], ["after_commit"], ["asynchronous"]]

    beside = listens.(%{"phase" => "after_commit", "synchronous" => false})
    assert Concurrent.later(beside) == ["after_commit", "asynchronous"]

    way = {[], true} |> Concurrent.along(commit) |> Concurrent.along(at_once)
    assert way == {["after_commit"], false}
    assert Concurrent.along(way, listens.(%{})) == {["after_commit", "asynchronous"], false}
  end

  describe "arrange" do
    # Steps by their places: capital letters are tasks.
    defp arrange(steps, nodes, edges \\ []) do
      steps = for {at, name} <- steps, do: {at, String.upcase(name) == name, name}
      Concurrent.arrange(steps, Concurrent.read(%{"nodes" => nodes, "edges" => edges}))
    end

    test "tasks run together until the method has waited for all of them" do
      nodes = [%{}, starts(), starts(), waits([1]), waits([2]), %{}]

      assert arrange([{0, "a"}, {1, "B"}, {2, "C"}, {5, "d"}], nodes) == [
               {:step, "a"},
               {:parallel, [task: [step: "B"], task: [step: "C"]]},
               {:waits, ["B", "C"]},
               {:step, "d"}
             ]
    end

    test "what the method does meanwhile is the last part" do
      nodes = [%{}, starts(), %{}, starts(), %{}, waits([1]), %{}, waits([3])]

      assert arrange([{1, "A"}, {2, "b"}, {3, "C"}, {4, "d"}, {6, "e"}], nodes) == [
               {:parallel,
                [
                  task: [step: "A"],
                  task: [step: "C"],
                  rest: [step: "b", starts: ["C"], step: "d", waits: ["A"], step: "e"]
                ]},
               {:waits, ["C"]}
             ]
    end

    test "a task that follows another goes on in its branch, one that follows several waits" do
      nodes = [%{}, starts(), starts(), starts(waits([1])), starts(waits([2, 3])), %{}]

      assert arrange([{1, "A"}, {2, "B"}, {3, "C"}, {4, "D"}, {5, "e"}], nodes) == [
               {:parallel,
                [
                  task: [step: "A", step: "C"],
                  task: [step: "B"],
                  task: [waits: ["B", "C"], step: "D"],
                  rest: [step: "e"]
                ]}
             ]
    end

    test "a task without a step stands for those it follows" do
      nodes = [%{}, starts(), starts(), starts(waits([1, 2])), starts(waits([3])), waits([3])]
      both = [task: [step: "A"], task: [step: "B"]]

      assert arrange([{1, "A"}, {2, "B"}, {4, "C"}], nodes) ==
               [parallel: both ++ [task: [waits: ["A", "B"], step: "C"]], waits: ["A", "B"]]

      assert arrange([{1, "A"}, {2, "B"}], nodes) == [parallel: both, waits: ["A", "B"]]
    end

    test "a call that waits for its own tasks holds them together" do
      nodes = [%{}, starts(waits([1])), %{}]

      assert arrange([{1, "A"}, {1, "B"}, {2, "c"}], nodes) ==
               [{:parallel, [task: [step: "A"], task: [step: "B"]]}, {:step, "c"}]

      assert arrange([{1, "A"}, {2, "b"}], nodes) == [step: "A", step: "b"]
    end

    test "a loop starts several" do
      nodes = [%{}, %{}, starts(), %{}, %{}]
      loop = [%{"from" => 3, "to" => 1}]

      assert arrange([{2, "A"}, {4, "b"}], nodes, loop) == [
               parallel: [several: [step: "A"], rest: [step: "b"]]
             ]

      assert arrange([{2, "A"}], nodes) == [parallel: [task: [step: "A"]]]
    end

    test "a loop that waits in each round starts one at a time" do
      nodes = [%{}, %{}, starts(), waits([2]), %{}]
      edges = [%{"from" => 3, "to" => 1}]
      assert arrange([{2, "A"}], nodes, edges) == [parallel: [task: [step: "A"]], waits: ["A"]]
      assert Concurrent.repeats(edges, [2], %{2 => 3}) == %{}
      assert Concurrent.repeats(edges, [2], %{2 => 4}) == %{2 => 1}
    end

    test "steps without a place stay behind the step before them" do
      assert arrange([{1, "A"}, {nil, "b"}], [%{}, starts()]) ==
               [parallel: [task: [step: "A"], rest: [step: "b"]]]
    end

    test "grows with the steps" do
      count = fn n ->
        nodes = [%{} | Enum.flat_map(1..n, fn i -> [starts(), %{}, waits([3 * i - 2])] end)]
        steps = for i <- 1..n, at <- [3 * i - 2, 3 * i - 1], do: {at, rem(at, 3) == 1, at}
        # All of them together, as nothing waits, and one after the other.
        for ns <- [nodes, Enum.map(nodes, &Map.delete(&1, "waits_for"))] do
          c = Concurrent.read(%{"nodes" => ns})
          calls(fn -> Concurrent.arrange(steps, c) end)
        end
      end

      for {small, large} <- Enum.zip(count.(200), count.(400)), do: assert(large / small < 2.5)
    end
  end

  test "nothing comes back for a message that nobody takes at once" do
    link = fn type, attributes -> SdmapSdk.Link.new(type, "m", "c", attributes) end
    sent = link.("publishes", %{})
    later = link.("listens", %{})
    at_once = link.("listens", %{"synchronous" => true})

    assert Concurrent.unanswered?(sent, [])
    assert Concurrent.unanswered?(sent, [later])
    # In the thread of the sender, but only once its transaction is over.
    after_commit = %{"synchronous" => true, "phase" => "after_commit"}
    assert Concurrent.unanswered?(sent, [link.("listens", after_commit)])
    refute Concurrent.unanswered?(sent, [later, at_once])

    refute Concurrent.unanswered?(link.("requests", %{}), [])
    assert Concurrent.unanswered?(link.("requests", %{"synchronous" => false}), [])
  end

  test "only a framework with the concern async lets a call run beside the caller" do
    attributes = %{"aspect" => %{"concerns" => ["async"]}}

    assert Concurrent.async?(
             Element.new("component", "app", "aspect async", attributes: attributes)
           )

    refute Concurrent.async?(Element.new("component", "app", "aspect async"))
    refute Concurrent.async?(Element.new("function", "app", "a.B#c()V", attributes: attributes))
    refute Concurrent.async?(nil)
  end

  test "reading grows with the nodes" do
    # Each callback follows the one before it, and each has its own wait.
    flow = fn n ->
      chain = for i <- 1..n, do: starts(if(i > 1, do: waits([i - 1]), else: %{}))
      [%{}] ++ chain ++ for(i <- 1..n, do: waits([i]))
    end

    assert calls(fn -> read(flow.(400)) end) / calls(fn -> read(flow.(200)) end) < 2.5
  end

  defp calls(run), do: SdmapTest.CallCount.total(Concurrent, run)
end
