# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.AnswersTest do
  # Counts the calls of functions, in every process.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Answers
  alias SdmapTest.CallCount

  # What the methods of a framework have to do with a status.
  defp meaning("x.Response#set(" <> _), do: 0
  defp meaning("x.Response#refuse(" <> _), do: :error
  defp meaning("x.Answer#refused(" <> _), do: :error
  defp meaning("x.Answer#last(" <> _), do: -1
  defp meaning("x.Code#of(" <> _), do: 0
  defp meaning("x.Answer#build(" <> _), do: :on
  defp meaning(_key), do: nil

  defp mark(flow),
    do: Answers.mark(flow, %{sets: ~r/^x\.Response#/, gives: ~r/^x\.Answer#/, status: &meaning/1})

  defp call(key, more \\ %{}), do: Map.merge(%{"kind" => "call", "method" => key}, more)
  defp status(value), do: call("x.Response#set(I)V", %{"from" => [value]})
  defp number(n), do: %{"constant" => "#{n}"}
  defp answer(value), do: %{"kind" => "return", "value" => value}

  defp flow(nodes),
    do: %{
      "nodes" => nodes,
      "edges" => for(i <- 1..(length(nodes) - 1)//1, do: %{"from" => i - 1, "to" => i})
    }

  # The places marked.
  defp marked(nodes) do
    for {%{"outcome" => "error"}, i} <- Enum.with_index(mark(flow(nodes))["nodes"]), do: i
  end

  test "a call that sets a status of 400 or above answers with an error" do
    assert marked([status(number(399))]) == []
    assert marked([status(number(400))]) == [0]
    assert marked([status(%{"static" => "x.Status#NOT_FOUND"})]) == [0]
    assert marked([status(%{"static" => "x.Status#OK"})]) == []
    assert marked([call("x.Response#refuse(I)V"), call("x.Other#refuse(I)V")]) == [0]
  end

  test "only where all values that the status may have are errors" do
    assert marked([status(%{"one_of" => [number(400), number(404)]})]) == [0]
    assert marked([status(%{"one_of" => [number(200), number(404)]})]) == []

    assert marked([status(%{"parameter" => 0}), status(nil), call("x.Response#set(I)V")]) ==
             []
  end

  test "not where the code may set another status after it" do
    assert marked([status(number(404)), status(number(200))]) == []
    assert marked([status(number(404)), status(%{"parameter" => 0})]) == []
    assert marked([status(number(200)), status(number(404))]) == [1]
  end

  test "a return answers with an error where what makes the answer says so" do
    made = &[call(&1, &2), call("x.Answer#build()L;", %{"on" => %{"node" => 0}})]

    for {key, more, places} <- [
          {"x.Answer#refused()L;", %{}, [2]},
          {"x.Answer#last(L;I)L;", %{"from" => [number(200), number(404)]}, [2]},
          {"x.Answer#last(L;I)L;", %{"from" => [number(404), number(200)]}, []},
          {"x.Client#ask()L;", %{}, []}
        ],
        do: assert(marked(made.(key, more) ++ [answer(%{"node" => 1})]) == places)
  end

  test "a return of a number or a constant is no answer" do
    locked = %{"static" => "x.State#LOCKED"}
    code = call("x.Code#of(I)L;", %{"from" => [number(404)]})
    refused = call("x.Answer#refused()L;")

    assert marked([answer(number(500))]) == []
    assert marked([answer(locked)]) == []
    assert marked([code, answer(%{"node" => 0})]) == []
    assert marked([refused, answer(%{"one_of" => [%{"node" => 0}, locked]})]) == []
    assert marked([refused, answer(%{"one_of" => [%{"node" => 0}]})]) == [1]
  end

  test "looks at each value once, however many ways lead to it" do
    # Each of n variables is made in two branches of the one before.
    calls = fn n ->
      made = for _ <- 1..2, do: call("x.Answer#refused()L;")

      more =
        for i <- 1..n, _ <- 1..2 do
          before = %{"one_of" => [%{"node" => 2 * i - 2}, %{"node" => 2 * i - 1}]}
          call("x.Answer#build()L;", %{"on" => before})
        end

      flow = flow(made ++ more ++ [answer(%{"node" => 2 * n})])
      CallCount.total([Answers], fn -> assert %{"outcome" => "error"} = marked_last(flow) end)
    end

    assert calls.(80) / calls.(40) < 2.5
  end

  defp marked_last(flow), do: List.last(mark(flow)["nodes"])

  test "leaves methods without code, and values that lead back to themselves" do
    assert mark(nil) == nil
    around = call("x.Answer#build()L;", %{"on" => %{"node" => 0}})
    assert marked([around, answer(%{"node" => 0})]) == []
    assert marked([%{"kind" => "return"}, answer(%{"constant" => "null"})]) == []
  end
end
