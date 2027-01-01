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
             within <- [nil, Transaction.enter(nil, :own)],
             do: Transaction.opens?(s, within)
           ) ==
             [true, false, true, true, false, false, false, false]
  end

  test "the order of listeners is only open between those that run one after another" do
    open? = fn ways ->
      listens = for {way, i} <- Enum.with_index(ways), do: Link.new("listens", "l#{i}", "e", way)
      Transaction.order(listens) == :any
    end

    late = %{"phase" => "after_commit"}
    refute open?.([%{"synchronous" => true}, %{}])
    refute open?.([late, Map.put(late, "synchronous", false)])
    refute open?.([late, %{"phase" => "after_rollback"}])
    assert open?.([late, late])
    assert open?.([Map.put(late, "precedence", 1), late])
  end

  test "all listeners of an event run, by when they do" do
    heard = fn from, attributes -> SdmapSdk.Link.new("listens", from, "event", attributes) end
    now = &heard.(&1, %{"synchronous" => true, "precedence" => &2})
    [a, b, free] = [now.("a", 1), now.("b", 2), heard.("c", %{"synchronous" => true})]
    [t, u] = for from <- ~w(t u), do: heard.(from, %{"synchronous" => false})
    before = heard.("x", %{"phase" => "before_commit"})
    behind = heard.("y", %{"phase" => "after_commit"})

    assert Transaction.groups([a, b]) == [{:now, :fixed, [a, b]}]
    assert Transaction.groups([a, free]) == [{:now, :any, [a, free]}]

    assert Transaction.groups([t, behind, a, u, before]) == [
             {:now, :fixed, [a]},
             {"before_commit", :fixed, [before]},
             {"after_commit", :fixed, [behind]},
             {:beside, :fixed, [t]},
             {:beside, :fixed, [u]}
           ]

    # A queue gives a message to one of them, and no listener at all is no group.
    assert Transaction.groups([a, heard.("q", %{})]) == nil
    assert Transaction.groups([]) == nil
  end

  test "a listener with a phase runs by the transaction that its event is sent in" do
    listens = fn more ->
      Link.new("listens", "a", "x", Map.merge(%{"phase" => "after_commit"}, more))
    end

    open = Transaction.enter(nil, :joins)
    said = fn {moment, link} -> {moment, link.attributes} end
    sure = %{"phase" => "after_commit"}

    for {more, within, expected} <- [
          {%{"fallback" => false, "runs" => "possible"}, open, {:behind, sure}},
          {%{"fallback" => true}, open, {:behind, sure}},
          {%{"fallback" => true}, :none, {:now, %{}}},
          {%{"fallback" => false}, :none, {:never, Map.put(sure, "fallback", false)}},
          {%{"fallback" => true}, nil, {nil, Map.put(sure, "fallback", true)}},
          # The map does not say what decides.
          {%{"runs" => "possible"}, open, {:behind, Map.put(sure, "runs", "possible")}},
          {%{"runs" => "possible"}, :none, {nil, Map.put(sure, "runs", "possible")}}
        ] do
      assert said.(Transaction.settle(listens.(more), within)) == expected
    end

    now = Link.new("listens", "a", "x", %{"synchronous" => true})
    assert Transaction.settle(now, :none) == {:now, now}
  end

  test "a request, a job and a thread of its own begin without a transaction" do
    link = &Link.new(&1, "a", "x", &2)
    assert Transaction.entered(link.("exposes", %{})) == :none
    assert Transaction.entered(link.("handles", %{})) == :none
    assert Transaction.entered(link.("listens", %{"synchronous" => false})) == :none
    assert Transaction.entered(link.("listens", %{"synchronous" => true})) == nil
    assert Transaction.entered(nil) == nil
  end

  test "what waits runs where the transaction ends, as often as its event is sent" do
    outer = Transaction.enter(nil, :joins)
    each = Transaction.under(outer, :each)
    # What one that waits sends itself waits behind it, as often as it.
    first = Transaction.waiting(each, :before)
    first = Transaction.wait(first, :behind, :from_first, Transaction.waiting(first, :behind))
    each = Transaction.wait(each, :before, :first, first)
    # Once in a loop, a branch in it says no less.
    branch = Transaction.under(each, :sometimes)
    branch = Transaction.wait(branch, :behind, :last, nil)
    left = Transaction.back(outer, branch)

    assert left.often == :once
    assert {ended, nil} = Transaction.leave(nil, :joins, left)
    assert ended == [each: :first, each: :from_first, each: :last]
    assert Transaction.leave(outer, :joins, left) == {[], left}
    assert Transaction.leave(outer, :none, nil) == {[], outer}
  end
end
