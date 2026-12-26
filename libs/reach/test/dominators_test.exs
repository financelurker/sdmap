# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.DominatorsTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.Dominators

  defp graph do
    gen all(
          n <- integer(1..14),
          edges <- list_of({integer(0..n), integer(0..n)}, max_length: 3 * n)
        ) do
      {n, edges}
    end
  end

  defp next(edges), do: Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))

  defp reach(_next, [], _avoid, seen), do: seen

  defp reach(next, [x | rest], avoid, seen) do
    if x == avoid or x in seen,
      do: reach(next, rest, avoid, seen),
      else: reach(next, Map.get(next, x, []) ++ rest, avoid, [x | seen])
  end

  property "a dominates b if the root does not reach b without a" do
    check all({n, edges} <- graph(), max_runs: 500) do
      next = next(edges)
      tree = Dominators.tree(next, 0)
      reached = reach(next, [0], nil, [])

      for a <- 0..n do
        assert Dominators.reached?(tree, a) == a in reached
        without = reach(next, [0], a, [])

        for b <- 0..n do
          expected = a in reached and b in reached and b not in without
          assert Dominators.dominates?(tree, a, b) == expected, "#{a} and #{b}"
        end
      end
    end
  end

  property "the parent is the closest dominator, and the span holds what a node dominates" do
    check all({n, edges} <- graph()) do
      tree = Dominators.tree(next(edges), 0)

      for b <- 0..n, Dominators.reached?(tree, b) do
        above = for a <- 0..n, a != b, Dominators.dominates?(tree, a, b), do: a
        parent = Dominators.parent(tree, b)
        assert parent == nil == (above == [])
        for a <- above, do: assert(Dominators.dominates?(tree, a, parent))

        {first, last} = Dominators.span(tree, b)
        below = for x <- 0..n, Dominators.dominates?(tree, b, x), do: x
        assert last - first + 1 == length(below)
      end
    end
  end

  test "a node that the root does not reach has no place" do
    tree = Dominators.tree(%{0 => [1], 2 => [1]}, 0)
    assert Dominators.parent(tree, 1) == 0
    assert Dominators.span(tree, 2) == nil
    assert Dominators.parent(tree, 2) == nil
  end

  test "the tree grows nearly with the nodes, whatever the shape" do
    shapes = [
      # One after the other, each with a way out, as checks that throw.
      fn n -> for i <- 0..(n - 1), do: {i, [i + 1, n]} end,
      # The same turned round.
      fn n -> [{n, Enum.to_list(0..(n - 1))} | for(i <- 1..n, do: {i, [i - 1]})] end,
      # Loops in each other: the way there, and the ways back.
      fn n -> for i <- 0..n, do: {i, if(i < div(n, 2), do: [i + 1], else: [i + 1, n - i])} end,
      # Branches that join again.
      fn n ->
        for i <- 0..n, do: {i, if(rem(i, 3) == 0, do: [i + 1, i + 2], else: [i + 3 - rem(i, 3)])}
      end
    ]

    for {shape, i} <- Enum.with_index(shapes) do
      root = if i == 1, do: & &1, else: fn _n -> 0 end
      count = fn n -> calls(fn -> Dominators.tree(Map.new(shape.(n)), root.(n)) end) end
      assert count.(2000) / count.(1000) < 2.5, "shape #{i}"
    end
  end

  defp calls(run) do
    Code.ensure_loaded!(Dominators)
    functions = {Dominators, :_, :_}
    :erlang.trace_pattern(functions, true, [:call_count, :local])

    try do
      run.()

      Enum.sum_by(Dominators.module_info(:functions), fn {name, arity} ->
        {:call_count, n} = :erlang.trace_info({Dominators, name, arity}, :call_count)
        n
      end)
    after
      :erlang.trace_pattern(functions, false, [:call_count, :local])
    end
  end
end
