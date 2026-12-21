# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.LambdasTest do
  use ExUnit.Case, async: true

  alias SdmapUml.Lambdas

  defp call(key), do: %{"kind" => "call", "method" => key}
  defp lambda(key), do: %{"kind" => "call", "method" => key, "lambda" => true}

  defp flow(nodes, edges) do
    %{"nodes" => nodes, "edges" => for({f, t} <- edges, do: %{"from" => f, "to" => t})}
  end

  defp straight(nodes), do: flow(nodes, for(i <- 0..(length(nodes) - 2), do: {i, i + 1}))

  test "a lambda goes to the next call, past the object and null check of a reference" do
    nodes = [
      %{"kind" => "initial"},
      # opt.ifPresentOrElse(repo::save, () -> …)
      %{"kind" => "read", "class" => "S", "field" => "repo"},
      call("java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;"),
      lambda("R#save(LItem;)V"),
      lambda("S#lambda$m$0()V"),
      call(
        "java.util.Optional#ifPresentOrElse(Ljava/util/function/Consumer;Ljava/lang/Runnable;)V"
      ),
      # retry(() -> …)
      lambda("S#lambda$m$1()Ljava/lang/Object;"),
      call("S#retry(Ljava/util/function/Supplier;)Ljava/lang/Object;"),
      %{"kind" => "final"}
    ]

    assert Lambdas.receivers(straight(nodes)) == %{3 => 5, 4 => 5, 6 => 7}
  end

  test "a lambda before a branch or a join, or without a call that takes it, goes nowhere" do
    nodes = [
      %{"kind" => "initial"},
      lambda("S#lambda$m$0()V"),
      %{"kind" => "decision"},
      call("A#a(Ljava/lang/Runnable;)V"),
      lambda("S#lambda$m$1()V"),
      %{"kind" => "merge"},
      call("A#b(Ljava/lang/Runnable;)V"),
      lambda("S#lambda$m$2()V"),
      %{"kind" => "return"},
      # A call that takes no object gets no lambda.
      lambda("S#lambda$m$3()V"),
      call("S#check()V"),
      %{"kind" => "final"}
    ]

    edges =
      [{0, 1}, {1, 2}, {2, 3}, {2, 4}, {3, 5}, {4, 5}, {5, 6}, {6, 7}, {7, 8}, {8, 9}] ++
        [{9, 10}, {10, 11}]

    assert Lambdas.receivers(flow(nodes, edges)) == %{}
    assert Lambdas.receivers(%{}) == %{}
  end
end
