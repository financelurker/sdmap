# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.TransactionTest do
  use ExUnit.Case, async: true

  alias SdmapReach.Transaction
  alias SdmapSdk.Link

  doctest Transaction

  test "each propagation says what a call does with the transaction of its caller" do
    scope = &Transaction.scope([{Link.new("intercepts", "a", "b", %{"transaction" => &1}), nil}])

    said =
      for p <- ~w(required nested mandatory requires_new not_supported never supports),
          do: scope.(%{"propagation" => p})

    assert said == [:joins, :joins, :joins, :own, :none, :none, nil]
    assert Transaction.scope([{Link.new("intercepts", "a", "b"), nil}]) == nil

    assert for(
             s <- [:joins, :own, :none, nil],
             in_one? <- [false, true],
             do: Transaction.opens?(s, in_one?)
           ) ==
             [true, false, true, true, false, false, false, false]
  end

  test "the order of listeners is only open between those that run one after another" do
    open? = fn ways ->
      Transaction.any_order?(
        for {way, i} <- Enum.with_index(ways), do: Link.new("listens", "l#{i}", "e", way)
      )
    end

    late = %{"phase" => "after_commit"}
    refute open?.([%{"synchronous" => true}, %{}])
    refute open?.([late, Map.put(late, "synchronous", false)])
    refute open?.([late, %{"phase" => "after_rollback"}])
    assert open?.([late, late])
    assert open?.([Map.put(late, "precedence", 1), late])
  end
end
