# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.UndoingTest do
  # Counts the calls of functions, in every process.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Undoing
  alias SdmapTest.CallCount

  @manager "org.springframework.transaction.PlatformTransactionManager#"
  @methods %{
    begin: @manager <> "getTransaction(LD;)LS;",
    commit: @manager <> "commit(LS;)V",
    rollback: @manager <> "rollback(LS;)V",
    mark: "org.springframework.transaction.TransactionStatus#setRollbackOnly()V",
    savepoint: "java.sql.Connection#rollback(Ljava/sql/Savepoint;)V"
  }

  # A flow of steps, each `{name, the steps it goes on to}`; `save` writes.
  defp places(steps, regions \\ []) do
    nodes =
      for {name, _} <- steps do
        case name do
          :refuse -> %{"kind" => "return", "outcome" => "error"}
          kind when kind in [:return, :throw] -> %{"kind" => "#{kind}"}
          name -> %{"kind" => "call", "method" => @methods[name] || "x.Orders##{name}()V"}
        end
      end

    edges = for {{_, to}, i} <- Enum.with_index(steps), j <- to, do: %{"from" => i, "to" => j}
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => regions}
    places = Undoing.places(flow, Undoing.steps(flow))
    for {{:save, _}, i} <- Enum.with_index(steps), do: places[i]
  end

  test "a write may be undone where a rollback may follow and the method returns" do
    either = [begin: [1], save: [2, 3], rollback: [4], commit: [4], return: []]
    assert places(either) == [:undone]
    assert places(begin: [1], save: [2], commit: [3], return: []) == [:open]
    # Outside of the transaction, nothing undoes it.
    before = [save: [1], begin: [2, 3], rollback: [4], commit: [4], return: []]
    assert places(before) == [nil]
    behind = [begin: [1, 2], rollback: [3], commit: [3], save: [4], return: []]
    assert places(behind) == [nil]
    # The transaction that others began.
    assert places(save: [1, 2], rollback: [2], return: []) == [:undone]
  end

  test "a mark undoes all of the transaction, also what comes after it" do
    assert places(begin: [1], mark: [2], save: [3], commit: [4], save: [5], return: []) ==
             [:undone, nil]
  end

  test "nothing is stored where the code rolls back on every way" do
    assert places(save: [1], mark: [2], return: []) == [:lost]
    assert places(begin: [1], save: [2], rollback: [3], return: []) == [:lost]
    # Also where an exception comes first, as with `finally`.
    steps = [save: [1], x: [2], mark: [3], return: [], mark: [5], throw: []]
    assert places(steps, [%{"nodes" => [0, 1], "handler" => 4}]) == [:lost]
    caught = [save: [1, 2], throw: [], mark: [3], return: []]
    assert places(caught, [%{"nodes" => [0, 1], "handler" => 2}]) == [:lost]
  end

  test "a write may be stored where only some ways roll back, or only a part" do
    assert places(save: [1, 2], mark: [2], return: []) == [:undone]
    # The handler goes on without a rollback.
    steps = [save: [1], mark: [2], return: [], x: [2]]
    assert places(steps, [%{"nodes" => [0], "handler" => 3}]) == [:undone]
    # What the code throws may not roll back.
    assert places(save: [1, 3], mark: [2], return: [], throw: []) == [:undone]
    # A commit comes first.
    assert places(begin: [1], save: [2], commit: [3], mark: [4], return: []) == [:open]
    assert places(save: [1], savepoint: [2], return: []) == [:undone]
  end

  test "an exception or an error answer undoes it before the code commits" do
    throws = [begin: [1], save: [2, 3], throw: [], commit: [4], return: []]
    assert places(throws) == [:unless_error]
    refuses = [begin: [1], save: [2, 3], refuse: [], commit: [4], return: []]
    assert places(refuses) == [:unless_error]
    behind = [begin: [1], save: [2], commit: [3, 4], throw: [], return: []]
    assert places(behind) == [:open]
    # Whoever calls it has to commit.
    assert places(begin: [1], save: [2], return: []) == [:unless_error]
  end

  test "a rollback in a handler counts where the method returns after it" do
    steps = &[begin: [1], save: [2], commit: [5], rollback: [4], "#{&1}": [], return: []]
    caught = [%{"nodes" => [1, 2], "handler" => 3}]
    assert places(steps.(:return), caught) == [:undone]
    assert places(steps.(:throw), caught) == [:unless_error]
    assert places(steps.(:refuse), caught) == [:unless_error]
  end

  test "says what becomes of the writes at some nodes, or at any" do
    places = %{1 => :undone, 2 => :unless_error, 3 => :open}
    assert Undoing.persists(places, [1, 2]) == "possible"
    assert Undoing.persists(places, [2, 3]) == "unless_error"
    assert Undoing.persists(places, [3, 4]) == nil
    assert Undoing.persists(places, nil) == "possible"
  end

  test "the work grows with the code" do
    calls = fn n ->
      saves = for i <- 1..n, do: {:save, [i + 1, n + 1]}
      steps = [{:begin, [1]} | saves] ++ [rollback: [n + 2], return: []]

      CallCount.total([Undoing, SdmapReach.Origins, Enum, Map, :lists, :maps], fn ->
        assert places(steps) |> Enum.uniq() == [:lost]
      end)
    end

    assert calls.(2000) / calls.(1000) < 2.2
  end
end
