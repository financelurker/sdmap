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
end
