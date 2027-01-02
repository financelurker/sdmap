# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.BlocksTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  doctest SdmapReach.Condition
  doctest SdmapReach.Words

  alias SdmapReach.{Blocks, Condition, Words}
  alias SdmapSdk.Element

  ## A control flow from a program: `:call`, `:return`, `:throw`, `:leave` (a
  ## loop), `{:if, then, else}`, `{:switch, cases}`, `{:while, body}`,
  ## `{:do, body}` and `{:try, body, handler}`.

  defp flow(program) do
    {i, state} = node(%{nodes: [], edges: [], regions: [], left: []}, "initial")
    {open, state} = steps(program, [{i, nil}], state)
    {_last, state} = node(state, "return", open ++ state.left)
    {final, state} = node(state, "final")
    returns = for {%{"kind" => "return"}, i} <- nodes(state), do: {i, nil}
    state = link(state, returns, final)

    %{
      "nodes" => state |> nodes() |> Enum.map(&elem(&1, 0)),
      "edges" => Enum.uniq(state.edges),
      "regions" => state.regions
    }
  end

  defp nodes(state), do: state.nodes |> Enum.reverse() |> Enum.with_index()

  defp node(state, kind, open \\ []) do
    i = length(state.nodes)
    node = %{"kind" => kind, "condition" => "c#{i}()"}
    {i, link(%{state | nodes: [node | state.nodes]}, open, i)}
  end

  defp link(state, open, to) do
    edges =
      for {from, guard} <- open do
        edge = %{"from" => from, "to" => to}
        if guard, do: Map.put(edge, "guard", guard), else: edge
      end

    %{state | edges: edges ++ state.edges}
  end

  defp steps(program, open, state) do
    Enum.reduce(program, {open, state}, fn
      _step, {[], state} -> {[], state}
      step, {open, state} -> step(step, open, state)
    end)
  end

  defp step(:call, open, state) do
    {i, state} = node(state, "call", open)
    {[{i, nil}], state}
  end

  defp step(:leave, open, state), do: {[], %{state | left: open ++ state.left}}
  defp step(:return, open, state), do: {[], state |> node("return", open) |> elem(1)}
  defp step(:throw, open, state), do: {[], state |> node("throw", open) |> elem(1)}

  defp step({:if, yes, no}, open, state) do
    {i, state} = node(state, "decision", open)
    {a, state} = steps(yes, [{i, "true"}], state)
    {b, state} = steps(no, [{i, "false"}], state)
    {a ++ b, state}
  end

  defp step({:switch, cases}, open, state) do
    {i, state} = node(state, "decision", open)

    cases
    |> Enum.with_index()
    |> Enum.flat_map_reduce(state, fn {on, n}, state -> steps(on, [{i, "case #{n}"}], state) end)
  end

  defp step({:while, body}, open, %{left: outer} = state) do
    {i, state} = node(%{state | left: []}, "decision", open)
    {last, state} = steps(body, [{i, "true"}], state)
    {[{i, "false"} | state.left], link(%{state | left: outer}, last, i)}
  end

  defp step({:do, body}, open, %{left: outer} = state) do
    {i, state} = node(%{state | left: []}, "merge", open)
    {last, state} = steps(body, [{i, nil}], state)
    {d, state} = if last == [], do: {nil, state}, else: node(state, "decision", last)
    left = state.left
    state = %{state | left: outer}
    if d, do: {[{d, "false"} | left], link(state, [{d, "true"}], i)}, else: {left, state}
  end

  defp step({:try, body, handler}, open, state) do
    from = length(state.nodes)
    {a, state} = steps(body, open, state)
    calls = for {%{"kind" => "call"}, i} <- nodes(state), i >= from, do: i
    {to, state} = node(state, "merge")
    {b, state} = steps(handler, [{to, nil}], state)
    region = %{"nodes" => calls, "handler" => to, "exception" => "E#{to}"}
    regions = if calls == [], do: state.regions, else: state.regions ++ [region]
    {a ++ if(calls == [], do: [], else: b), %{state | regions: regions}}
  end

  defp program do
    leaf = frequency([{8, constant(:call)}, {1, member_of([:return, :throw, :leave])}])

    tree(leaf, fn step ->
      steps = list_of(step, max_length: 3)

      one_of([
        tuple({constant(:if), steps, steps}),
        tuple({constant(:switch), list_of(steps, length: 3)}),
        tuple({constant(:while), steps}),
        tuple({constant(:do), steps}),
        tuple({constant(:try), steps, steps})
      ])
    end)
    |> list_of(length: 4)
  end

  defp calls(flow), do: for({%{"kind" => "call"}, i} <- Enum.with_index(flow["nodes"]), do: i)

  ## The calls of a run of the flow, and how it ended

  defp run(flow) do
    next = Enum.group_by(flow["edges"], & &1["from"], & &1["to"])
    caught = for r <- flow["regions"], i <- r["nodes"], do: {i, r["handler"]}
    run(0, flow, next, Enum.group_by(caught, &elem(&1, 0), &elem(&1, 1)), [], 60)
  end

  defp run(_i, _flow, _next, _caught, calls, 0), do: {Enum.reverse(calls), :cut}

  defp run(i, flow, next, caught, calls, left) do
    kind = Enum.at(flow["nodes"], i)["kind"]
    calls = if kind == "call", do: [i | calls], else: calls

    to =
      if is_map_key(caught, i) and :rand.uniform(5) == 1,
        do: hd(caught[i]),
        else: next |> Map.get(i, [nil]) |> Enum.random()

    if to,
      do: run(to, flow, next, caught, calls, left - 1),
      else: {Enum.reverse(calls), if(kind == "throw", do: :thrown, else: :returned)}
  end

  ## Where in a run the blocks can be: `on` behind them, `left` where they
  ## leave the loop, `ended` where they end the method, `any` at any step

  defp follow(blocks, run, at) do
    Enum.reduce(blocks, %{on: at, left: [], ended: [], any: at}, fn block, all ->
      new = block(block, run, all.on)
      all = Map.merge(all, new, fn _, a, b -> Enum.uniq(a ++ b) end)
      %{all | on: new.on}
    end)
  end

  defp block({:node, i}, run, at) do
    on = for n <- at, Enum.at(run, n) == i, do: n + 1
    %{on: on, any: on}
  end

  defp block(:leave, _run, at), do: %{on: [], left: at}
  defp block({:end, _how}, _run, at), do: %{on: [], ended: at}

  defp block({:choice, ways}, run, at) do
    for({_condition, on} <- ways, do: follow(on, run, at))
    |> Enum.reduce(%{on: at, left: [], ended: [], any: []}, &joined/2)
  end

  defp block({:try, on, options}, run, at) do
    tried = follow(on, run, at)
    for({_, on} <- options, do: follow(on, run, tried.any)) |> Enum.reduce(tried, &joined/2)
  end

  defp block({:loop, place, _condition, on}, run, at) do
    first = if place == :before, do: at, else: []
    repeated(on, run, at, at, %{on: first, ended: [], any: at})
  end

  defp repeated(_on, _run, [], _seen, all), do: all

  defp repeated(on, run, at, seen, all) do
    new = follow(on, run, at)
    all = joined(%{on: new.on ++ new.left, ended: new.ended, any: new.any}, all)
    repeated(on, run, new.on -- seen, new.on ++ seen, all)
  end

  defp joined(a, b), do: Map.merge(a, b, fn _, a, b -> Enum.uniq(a ++ b) end)

  property "every run of a method fits its blocks" do
    check all(program <- program(), seed <- integer(1..1_000_000), max_runs: 200) do
      :rand.seed(:exsss, seed)
      flow = flow(program)
      calls = calls(flow)
      shown = Enum.filter(calls, fn _ -> :rand.uniform(4) > 1 end)
      blocks = Blocks.read(flow, shown)

      for _ <- 1..10 do
        {run, how} = run(flow)
        run = Enum.filter(run, &(&1 in shown))
        found = follow(blocks, run, [0])
        ends = if how == :returned, do: found.on ++ found.ended, else: found.any
        assert length(run) in ends
      end
    end
  end

  property "a method that is read once has the blocks of any of its nodes" do
    check all(program <- program(), seed <- integer(1..1_000_000), max_runs: 200) do
      :rand.seed(:exsss, seed)
      flow = flow(program)
      calls = calls(flow)

      code =
        Blocks.code(
          Element.new("function", "s", "m", attributes: %{"control_flow" => flow}),
          calls
        )

      for most <- [1, 2, 4] do
        shown = Enum.filter(calls, fn _ -> :rand.uniform(most) == 1 end)
        assert Blocks.of(code, shown) == Blocks.read(flow, shown)
      end
    end
  end

  property "conditions that mean the same are equal" do
    ways = {"a", "b", "c"}
    one = {integer(1..3), list_of(member_of(["a", "b", "c"]), length: 1..2)}

    going = fn n, all ->
      for {d, w} <- Enum.zip([1, 2, 3], n), into: %{}, do: {d, elem(all, w)}
    end

    check all(list <- list_of({one, member_of([:all, :any])}, length: 1..5), gone <- one) do
      condition = fn {n, on} -> Condition.goes(n, on, ways) end
      holds? = fn {n, on}, run -> run[n] in on end

      {c, holds} =
        Enum.reduce(list, {true, fn _ -> true end}, fn {one, join}, {c, holds} ->
          c = apply(Condition, join, [c, condition.(one)])

          if join == :all,
            do: {c, &(holds.(&1) and holds?.(one, &1))},
            else: {c, &(holds.(&1) or holds?.(one, &1))}
        end)

      runs = for a <- 0..2, b <- 0..2, d <- 0..2, do: going.([a, b, d], ways)
      left = Condition.without(c, condition.(gone))

      for run <- runs do
        assert value(c, run) == holds.(run)
        assert value(Condition.negate(c), run) != holds.(run)
        if not holds?.(gone, run), do: assert(value(left, run) == holds.(run))
      end

      assert is_boolean(c) == (runs |> Enum.map(holds) |> Enum.uniq() |> length() == 1)
    end
  end

  defp value(c, _run) when is_boolean(c), do: c
  defp value({n, _, _, ways}, run), do: ways |> Map.get(run[n], false) |> value(run)

  defp read(program) do
    flow = flow(program)
    {flow, Blocks.read(flow, calls(flow))}
  end

  test "both conditions of a loop are its condition" do
    # while (a || b) { call }
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "a()"},
        %{"kind" => "decision", "condition" => "b()"},
        %{"kind" => "call"},
        %{"kind" => "return"},
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 3, "guard" => "true"},
        %{"from" => 1, "to" => 2, "guard" => "false"},
        %{"from" => 2, "to" => 3, "guard" => "true"},
        %{"from" => 2, "to" => 4, "guard" => "false"},
        %{"from" => 3, "to" => 1},
        %{"from" => 4, "to" => 5}
      ]
    }

    assert [{:loop, :before, condition, [{:node, 3}]}] = Blocks.read(flow, [3])
    assert Words.text(condition, flow["nodes"]) == "a() or b()"
  end

  test "a loop that asks at its end runs once at least, one that does not ask has no condition" do
    assert {_, [{:loop, :after, {_, _, _, _}, [{:node, 2}]}]} = read([{:do, [:call]}])

    endless = %{
      "nodes" => [%{"kind" => "initial"}, %{"kind" => "call"}],
      "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 1}]
    }

    assert Blocks.read(endless, [1]) == [{:loop, :before, nil, [{:node, 1}]}]
  end

  test "a loop left in its middle, and a method that ends in one, say so there" do
    assert {_, [{:loop, :before, _, [{:node, 2}, {:choice, [{_, [:leave]}]}, {:node, 4}]}]} =
             read([{:while, [:call, {:if, [:leave], []}, :call]}])

    assert {_, [{:loop, _, _, [{:choice, [{_, [{:node, 3}, {:end, :return}]}]}, _]}, _]} =
             read([{:while, [{:if, [:call, :return], []}, :call]}, :call])
  end

  test "a handler belongs to its try, one that does nothing shows if steps may be left out" do
    assert {_, [{:try, [{:node, 1}], [{["E2"], [{:node, 3}]}]}, {:node, 4}]} =
             read([{:try, [:call], [:call]}, :call])

    assert {_, [{:node, 1}]} = read([{:try, [:call], []}])

    assert {_, [{:try, [{:node, 1}, {:node, 2}], [{["E3"], []}]}]} =
             read([{:try, [:call, :call], []}])

    assert {_, [{:node, 1}, {:node, 2}]} = read([{:try, [:call, :call], [:throw]}])
  end

  test "many returns one after the other do not nest" do
    {_, blocks} = read(List.duplicate({:if, [:return], []}, 30) ++ [:call])
    assert {:node, _} = List.last(blocks)
    assert Enum.count(blocks, &match?({:choice, [{_, [{:end, :return}]}]}, &1)) == 30
  end

  test "a flow that is missing, cut, or enters a loop in two places has no blocks" do
    assert Blocks.read(nil, []) == nil
    {flow, _} = read([:call])
    assert Blocks.read(Map.put(flow, "truncated", true), [1]) == nil

    edges = for {from, to} <- [{0, 1}, {0, 2}, {1, 2}, {2, 1}], do: %{"from" => from, "to" => to}
    nodes = [%{"kind" => "decision"}, %{"kind" => "call"}, %{"kind" => "call"}]
    assert Blocks.read(%{"nodes" => nodes, "edges" => edges}, [1, 2]) == nil
  end

  test "words name four decisions at most, and of many cases those left out" do
    nodes = for i <- 0..9, do: %{"kind" => "decision", "condition" => "c#{i}"}
    ways = {"false", "true"}
    ask = fn i -> Condition.goes({i, i}, ["true"], ways) end
    all = Enum.reduce(0..9, true, &Condition.all(ask.(&1), &2))
    assert Words.text(all, nodes) == "c0 and c1 and c2 and c3 and …"

    either = Condition.any(Condition.all(ask.(0), ask.(1)), ask.(2))
    assert Words.text(either, nodes) == "not (c0) and c2 or (c0 and (c1 or c2))"

    cases = List.to_tuple(for i <- 0..9, do: "case #{i}")
    most = Condition.goes({0, 0}, tl(Tuple.to_list(cases)), cases)
    assert Words.text(most, nodes) == "not (c0 is 0)"
    assert Words.text(:unknown, nodes) == nil
  end

  test "reading the blocks grows with the method" do
    cases = &[{:switch, List.duplicate([:call, &2], &1)}, :call]

    shapes = [
      &List.duplicate({:if, [:return], []}, &1),
      &List.duplicate({:while, [:call]}, &1),
      &List.duplicate({:try, [:call, :call], [:call]}, &1),
      &[{:while, List.duplicate({:if, [:return], [:call]}, &1)}],
      &cases.(&1, :call),
      &cases.(&1, :return),
      &cases.(&1, :throw)
    ]

    for shape <- shapes do
      count = fn n ->
        flow = flow(shape.(n))
        modules = [Blocks, Condition, Enum, Map, :lists]
        SdmapTest.CallCount.total(modules, fn -> Blocks.read(flow, calls(flow)) end)
      end

      assert count.(200) / count.(100) < 2.5
    end
  end
end
