# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.LastingTest do
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Lasting, Overwritten}

  @list "java.util.List#"

  # A method that makes a list and two lambdas (nodes 0 to 2), and then runs the calls, each
  # `{name, arguments}`, one after the other; `edges` are more ways between the nodes.
  defp read(calls, edges \\ []) do
    calls =
      for {name, from} <- calls do
        returns = if name in ~w(add remove), do: "Z", else: "V"

        %{
          "kind" => "call",
          "method" => @list <> name <> "(X)" <> returns,
          "on" => %{"node" => 0},
          "from" => from
        }
      end

    lambda = %{"kind" => "call", "lambda" => true, "method" => "shop.Code#lambda$0()V"}
    nodes = [%{"kind" => "create", "class" => "java.util.ArrayList"}, lambda, lambda | calls]
    ways = for(i <- 1..(length(nodes) - 1), do: {i - 1, i}) ++ edges

    Lasting.read(%{
      "nodes" => nodes,
      "edges" => for({from, to} <- ways, do: %{"from" => from, "to" => to}),
      "truncated" => false
    })
  end

  @first [%{"node" => 1}]
  @second [%{"node" => 2}]
  @run {"forEach", [%{"parameter" => 0}]}

  test "what the code takes back is gone" do
    assert read([{"add", @first}, {"clear", []}, @run]) == %{3 => :gone}
    # The call that takes it back does not run it either.
    assert read([{"add", @first}, {"remove", @first}, @run]) == %{3 => :gone, 4 => :gone}
    assert read([{"add", @first}, {"clear", []}, {"add", @second}, @run]) == %{3 => :gone}
  end

  test "what is still there stays" do
    assert read([{"add", @first}, @run, {"clear", []}]) == %{}
    assert read([{"add", @first}, @run]) == %{}
    assert read([{"add", @first}, {"remove", @second}, @run]) == %{}
    # One of the two is left.
    twice = read([{"add", @first}, {"add", @first}, {"remove", @first}, @run])
    refute is_map_key(twice, 3) or is_map_key(twice, 4)
    # The code goes round: it adds, runs and clears.
    assert read([{"add", @first}, @run, {"clear", []}], [{5, 3}]) == %{}
  end

  test "a map keeps one thing for each key" do
    key = fn text -> [%{"constant" => text}] end
    put = fn text, value -> {"put", key.(text) ++ value} end
    assert read([put.("a", @first), put.("a", @second), @run]) == %{3 => :gone}
    assert read([put.("a", @first), put.("b", @second), @run]) == %{}
    assert read([put.("a", @first), {"remove", key.("a")}, @run]) == %{3 => :gone}
    # The next round puts it there again, after it ran.
    assert read([put.("a", @first), @run], [{4, 3}]) == %{}
    # The end of a long text is not known.
    assert read([put.("a…", @first), put.("a…", @second), @run]) == %{}
  end

  test "on one way it is gone, on another not" do
    assert read([{"add", @first}, {"clear", []}, @run], [{3, 5}]) == %{3 => :maybe}
  end

  test "the work grows with the code" do
    count = fn n ->
      calls = for _ <- 1..n, call <- [{"add", @first}, {"clear", []}, @run], do: call
      {added, _} = Enum.split_with(read(calls), fn {_at, how} -> how == :gone end)
      assert length(added) == n
      SdmapTest.CallCount.total(Lasting, fn -> read(calls) end)
    end

    {one, two} = {count.(100), count.(200)}
    assert two <= 2.2 * one, "#{one} calls for 100 rounds, #{two} for 200"
  end

  describe "a variable that gets another value" do
    @lambda {:lambda, [{"shop.Code", "lambda$0", "()V"}], 0}

    defp unused(code, handlers \\ []),
      do: code |> Enum.with_index(&{&2, &1}) |> Overwritten.read(handlers) |> Enum.sort()

    test "drops the lambda that it had, if the code did not read it" do
      over = [@lambda, {:store, 1}, @lambda, {:store, 1}, {:load, 1}, :return]
      assert unused(over) == [0]
      assert unused([@lambda, {:store, 1}, {:load, 1}, @lambda, {:store, 1}, :return]) == [3]
      # Passed on without a variable.
      assert unused([@lambda, :other, :return]) == []
    end

    test "keeps the one that the code reads on another way" do
      branch = [@lambda, {:store, 1}, {:if, :zero, :eq, 5}, @lambda, {:store, 1}, {:load, 1}]
      assert unused(branch ++ [:return]) == []

      # The handler reads what the variable had before the `try` failed.
      caught = [@lambda, {:store, 1}, :other, @lambda, {:store, 1}, :return, {:load, 1}, :return]
      assert unused(caught) == [0, 3]
      assert unused(caught, [{2, 3, 6, nil}]) == [3]
    end
  end
end
