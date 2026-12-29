# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.ReachingTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.{Classes, Reaching, Types}
  alias SdmapSdk.Element

  @rest "lib.Rest#proceed()V"
  @initial %{"kind" => "initial"}
  @return %{"kind" => "return"}
  @final %{"kind" => "final"}
  @p %{"parameter" => 0}
  @proceed %{"kind" => "call", "method" => @rest, "on" => @p}
  @other %{"kind" => "call", "method" => "lib.Log#info()V"}

  # A flow: nodes, and edges as {from, to} or {from, to, guard}.
  defp flow(nodes, edges, regions \\ []) do
    edges =
      for e <- edges do
        case e do
          {f, t} -> %{"from" => f, "to" => t}
          {f, t, g} -> %{"from" => f, "to" => t, "guard" => g}
        end
      end

    %{"nodes" => nodes, "edges" => edges, "regions" => regions, "truncated" => false}
  end

  # The steps one after the other, then a return.
  defp line(steps) do
    nodes = [@initial | steps] ++ [@return, @final]
    flow(nodes, for(i <- 0..(length(nodes) - 2), do: {i, i + 1}))
  end

  defp method(key, flow) do
    [class, name] = String.split(key, "#")

    %Element{
      id: key,
      type: "function",
      key: key,
      name: name,
      parent: class,
      source: "app",
      attributes: if(flow, do: %{"control_flow" => flow}, else: %{})
    }
  end

  defp unit(name, attributes),
    do: %Element{
      id: name,
      type: "unit",
      key: name,
      name: name,
      source: "app",
      attributes: attributes
    }

  defp read(flow, others, classes \\ %{}) do
    method = method("a.A#x()V", flow)
    methods = [method | for({key, flow} <- others, do: method(key, flow))]

    units =
      for name <- methods |> Enum.map(& &1.parent) |> Enum.uniq(),
          do: unit(name, Map.get(classes, name, %{}))

    java = Classes.index(units, methods)

    {outcomes, places} =
      Reaching.parameters(java, Types.new(java), [{method, 0}], &(&1 == @rest))

    names = Map.new(methods, &{&1.id, &1.key})
    {outcomes[{method.id, 0}], Map.new(places, fn {id, nodes} -> {names[id], nodes} end)}
  end

  defp outcome(flow, others \\ [], classes \\ %{}), do: flow |> read(others, classes) |> elem(0)

  test "a call on each way, on some, on none" do
    assert outcome(line([@other, @proceed, @other])) == :always
    assert outcome(line([@other])) == :never
    assert outcome(line([%{@proceed | "on" => %{"parameter" => 1}}])) == :never
    assert outcome(nil) == :possible
    assert outcome(%{line([@proceed]) | "truncated" => true}) == :possible

    decision = %{"kind" => "decision", "condition" => "ok"}
    branches = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 4}, {3, 5}, {4, 5}]

    assert outcome(flow([@initial, decision, @proceed, @return, @return, @final], branches)) ==
             :possible

    throw = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 4}, {4, 5}]
    nodes = [@initial, decision, @proceed, %{"kind" => "throw"}, @return, @final]
    assert outcome(flow(nodes, throw)) == :always
  end

  test "a call in a handler alone is possible, code that nothing reaches is none" do
    region = %{"nodes" => [1], "handler" => 3, "exception" => "any"}
    nodes = [@initial, @other, @return, @proceed, @return, @final]
    edges = [{0, 1}, {1, 2}, {2, 5}, {3, 4}, {4, 5}]

    assert outcome(flow(nodes, edges, [region])) == :possible
    assert outcome(flow(nodes, Enum.take(edges, 3))) == :never
  end

  test "a loop that counts up to a number runs once, another may not" do
    loop = fn condition ->
      flow(
        [
          @initial,
          %{"kind" => "merge"},
          %{"kind" => "decision", "condition" => condition},
          @proceed,
          @return,
          @final
        ],
        [{0, 1}, {1, 2}, {2, 3, "true"}, {2, 4, "false"}, {3, 1}, {4, 5}]
      )
    end

    assert outcome(loop.("i < 3")) == :always
    assert outcome(loop.("i < 0")) == :possible
    assert outcome(loop.("more()")) == :possible

    skipping =
      flow(
        [
          @initial,
          %{"kind" => "merge"},
          %{"kind" => "decision", "condition" => "i < 3"},
          %{"kind" => "decision", "condition" => "ok"},
          @proceed,
          @return,
          @final
        ],
        [{0, 1}, {1, 2}, {2, 3, "true"}, {2, 5, "false"}, {3, 4, "true"}, {3, 1, "false"}] ++
          [{4, 1}, {5, 6}]
      )

    assert outcome(skipping) == :possible
  end

  test "through a method that is given the object" do
    helper = %{"kind" => "call", "method" => "a.H#run(I)V", "from" => [nil, @p]}
    second = %{@proceed | "on" => %{"parameter" => 1}}

    assert outcome(line([helper]), [{"a.H#run(I)V", line([second])}]) == :always
    assert outcome(line([helper]), [{"a.H#run(I)V", line([@other])}]) == :never
    assert outcome(line([helper])) == :possible
    assert outcome(line([Map.put(helper, "standard_library", true)])) == :never

    # One of two methods that a dispatched call may run.
    dispatched = Map.put(helper, "dispatch", true)
    others = [{"a.H#run(I)V", nil}, {"a.B#run(I)V", line([second])}]
    classes = %{"a.B" => %{"super" => "a.H"}, "a.C" => %{"super" => "a.H"}}

    assert outcome(line([dispatched]), others, classes) == :always

    assert outcome(line([dispatched]), [{"a.C#run(I)V", line([@other])} | others], classes) ==
             :possible

    # A method that calls itself.
    again = %{"kind" => "call", "method" => "a.A#x()V", "from" => [@p]}
    assert outcome(line([again])) == :possible
  end

  test "a lambda or method reference, as surely as it runs" do
    lambda = %{"kind" => "call", "lambda" => true, "method" => "a.A#lambda$0()V", "from" => [@p]}
    reference = Map.put(@proceed, "lambda", true)
    run = %{"kind" => "call", "method" => "a.T#run()V", "from" => [%{"node" => 1}]}
    body = {"a.A#lambda$0()V", line([@proceed])}
    go = %{"kind" => "call", "method" => "a.F#go()V", "on" => @p}
    runs = {"a.T#run()V", line([go])}

    assert outcome(line([lambda, run]), [body, runs]) == :always
    assert outcome(line([reference, run]), [runs]) == :always
    assert outcome(line([lambda, run]), [body]) == :possible
    assert outcome(line([lambda, run]), [{"a.A#lambda$0()V", line([@other])}, runs]) == :never
    assert outcome(line([lambda, @other]), [body, runs]) == :possible

    direct = %{"kind" => "call", "method" => "a.F#go()V", "on" => %{"node" => 1}}
    assert outcome(line([lambda, direct]), [body]) == :always
  end

  test "an object that is kept may be called later" do
    write = %{"kind" => "write", "class" => "a.A", "field" => "f", "value" => @p}
    create = %{"kind" => "create", "class" => "a.J", "from" => [%{"one_of" => [@p, nil]}]}
    assert outcome(line([write])) == :possible
    assert outcome(line([create])) == :possible
  end

  test "the nodes that make the call, in each method that the object gets into" do
    helper = %{"kind" => "call", "method" => "a.H#h()V", "from" => [@p]}

    assert read(line([@other, helper, @other, @proceed]), [{"a.H#h()V", line([@proceed])}]) ==
             {:always, %{"a.A#x()V" => [2, 4], "a.H#h()V" => [1]}}

    assert read(line([@other]), []) == {:never, %{}}
  end

  test "reads twice as much code in twice the calls" do
    count = fn n ->
      # Each method hands the object on twice to the next one.
      others =
        for i <- 1..n do
          next = %{"kind" => "call", "method" => "a.H#m#{i + 1}()V", "from" => [@p]}
          {"a.H#m#{i}()V", line([next, next, @proceed])}
        end

      first = %{"kind" => "call", "method" => "a.H#m1()V", "from" => [@p]}
      counter = :counters.new(1, [])
      methods = for {key, flow} <- [{"a.A#x()V", line([first])} | others], do: method(key, flow)
      units = for name <- ["a.A", "a.H"], do: unit(name, %{})
      java = Classes.index(units, methods)

      Reaching.parameters(java, Types.new(java), [{hd(methods), 0}], fn key ->
        :counters.add(counter, 1, 1)
        key == @rest
      end)

      :counters.get(counter, 1)
    end

    assert count.(40) == 2 * count.(20)
  end

  test "whether a method can end normally" do
    throws = flow([@initial, %{"kind" => "throw"}, @final], [{0, 1}])
    assert Reaching.returns?(method("a.A#x()V", line([])))
    refute Reaching.returns?(method("a.A#x()V", throws))
    assert Reaching.returns?(method("a.A#x()V", nil))
  end

  test "the objects of a method that other code gets" do
    from = &%{"node" => &1}
    make = %{"kind" => "call", "method" => "lib.Rest#make()V"}
    on = &%{"kind" => "call", "method" => "lib.Rest##{&1}()V", "on" => from.(&2)}

    say = fn
      "lib.Rest#same()V" -> :same
      "lib.Rest#run()V" -> :done
      _ -> nil
    end

    leaving = &(&1 |> line() |> then(fn f -> method("a.A#x()V", f) end) |> Reaching.leaving(say))
    given = %{"kind" => "call", "method" => "a.H#m()V", "from" => [@p, from.(1)]}

    # Node 1 makes the object.
    assert leaving.([make]) == MapSet.new()
    assert leaving.([make, on.("same", 1), on.("run", 2)]) == MapSet.new()
    assert leaving.([make, given]) == MapSet.new([1])
    assert leaving.([make, on.("other", 1)]) == MapSet.new([1])
    assert leaving.([make, on.("same", 1), on.("other", 2)]) == MapSet.new([1, 2])
    assert Reaching.leaving(method("a.A#x()V", nil), say) == MapSet.new()
  end
end
