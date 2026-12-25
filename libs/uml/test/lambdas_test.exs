# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.LambdasTest do
  use ExUnit.Case, async: true

  doctest SdmapUml.Lambdas

  alias SdmapUml.Lambdas

  @lambda %{"kind" => "call", "method" => "S#body", "lambda" => true}

  defp call(from), do: %{"kind" => "call", "method" => "S#run", "from" => from}

  test "a lambda goes to the call that its value reaches, alone, in a list or on some paths" do
    nodes = [
      @lambda,
      @lambda,
      @lambda,
      # A lambda that captures another gets nothing.
      Map.put(@lambda, "from", [%{"node" => 0}]),
      call([%{"node" => 0}, nil, %{"node" => 1}]),
      call([%{"computed" => [%{"node" => 2}, %{"parameter" => 0}]}]),
      call([%{"one_of" => [%{"constant" => "null"}, %{"node" => 3}]}])
    ]

    assert Lambdas.receivers(nodes) == %{0 => 4, 1 => 4, 2 => 5, 3 => 6}
  end

  test "a lambda with no call or several calls that get it goes nowhere" do
    nodes = [
      @lambda,
      call([%{"node" => 0}]),
      call([%{"node" => 0}]),
      # Kept, returned, or what the call is made on.
      @lambda,
      %{"kind" => "call", "method" => "R#run", "on" => %{"node" => 3}},
      %{"kind" => "return", "value" => %{"node" => 3}},
      # Only a part of what the call gets.
      call([%{"field" => "f", "of" => %{"node" => 3}}])
    ]

    assert Lambdas.receivers(nodes) == %{}
    assert Lambdas.receivers([]) == %{}
  end

  defp edge(from, to), do: %{"from" => from, "to" => to}

  # s = xs.map(λ); b(); s.each(); in a `try` that ends before `s.each()`.
  defp flow(runs) do
    call = &%{"kind" => "call", "method" => "X##{&1}()V"}

    %{
      "nodes" => [
        %{"kind" => "initial"},
        Map.merge(call.("l"), %{"lambda" => true, "runs" => runs}),
        call.("map"),
        call.("b"),
        call.("each"),
        %{"kind" => "final"}
      ],
      "edges" => for(i <- 0..4, do: edge(i, i + 1)),
      "regions" => [%{"nodes" => [1, 2, 3], "handler" => 5, "exception" => "any"}]
    }
  end

  defp chain(nodes), do: %{"kind" => "chain", "nodes" => nodes}

  test "a chain that runs later stands before the call that runs it" do
    moved = Lambdas.at_runs(flow(4), [chain([1, 2]), chain([4])])
    assert moved["edges"] == [edge(0, 3), edge(1, 2), edge(2, 4), edge(3, 1), edge(4, 5)]
    assert [%{"nodes" => [3]}] = moved["regions"]
    assert moved["nodes"] == flow(4)["nodes"]

    # So it does before a call that is no chain.
    assert Lambdas.at_runs(flow(4), [chain([1, 2])]) == moved
  end

  test "a chain that is one with its end, or right before it, stays" do
    assert Lambdas.at_runs(flow(4), [chain([1, 2, 3, 4])]) == flow(4)
    assert Lambdas.at_runs(flow(3), [chain([1, 2]), chain([3])]) == flow(3)
  end

  test "a call on one of several lambdas has all of them" do
    lambda = &%{@lambda | "method" => &1}
    on = %{"one_of" => [%{"node" => 0}, %{"node" => 1}]}
    run = %{"kind" => "call", "method" => "Runnable#run()V", "on" => on, "handed" => ["a", "b"]}
    assert Lambdas.calls([lambda.("a"), lambda.("b"), run]) == %{2 => [0, 1]}
    assert Lambdas.calls([lambda.("a"), lambda.("b"), Map.delete(run, "handed")]) == %{}
  end
end
