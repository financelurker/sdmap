# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.AtEndTest do
  use ExUnit.Case, async: false

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapTest.CallCount
  alias SdmapWebmap.AtEnd

  doctest AtEnd

  defp reader do
    %{
      call: fn
        "own", _class -> []
        id, class -> [{id, class}]
      end,
      sent: fn names -> for name <- names, do: {:row, %{at: :behind, id: name}} end
    }
  end

  defp names(rows, id), do: for({how, %{id: name}} <- rows[{id, nil}] || [], do: {name, how})

  # Each method with its steps, as the page's calls have them.
  defp rows(methods) do
    methods
    |> Map.new(fn {id, steps} -> {{to_string(id), nil}, AtEnd.items(steps, reader())} end)
    |> AtEnd.rows()
  end

  test "what is sent deeper runs as often as the code on the way there does" do
    frame = fn name, text -> {:frame, name, [{text, ["send"]}]} end

    for {step, how} <- [
          {"send", :once},
          {{:at_step, {[], []}, %{}, ["send"]}, :once},
          {{:alt, %{}, [%{id: "send"}]}, :once},
          {{:alt, %{}, [%{id: "send"}, %{id: "read"}]}, :sometimes},
          {{:alt, %{}, {"C", 1}, [{nil, %{id: "send"}}, {nil, %{id: "read"}}]}, :sometimes},
          {frame.("opt", "paid"), :sometimes},
          {frame.("loop", "while more"), :each},
          {frame.("critical", "until an exception"), :once},
          {frame.("par", SdmapUml.Sequence.part(:rest)), :once},
          {{:transaction, :joins, "lambda", ["send"]}, :once}
        ] do
      found = rows(outer: [step], send: [{:request, ["mail"]}], read: [])
      assert names(found, "outer") == [{"mail", how}]
    end

    # Another thread and a transaction of its own leave nothing for the one round them.
    for step <- [
          frame.("par", SdmapUml.Sequence.part(:task)),
          "own",
          {:transaction, :own, "lambda", ["send"]}
        ] do
      found = rows(outer: [step], own: ["send"], send: [{:request, ["mail"]}])
      assert names(found, "outer") == []
    end

    found = rows(outer: [{:transaction, :own, "lambda", ["send"]}], send: [{:request, ["mail"]}])
    assert names(found, "lambda") == [{"mail", :once}]
  end

  test "an event that is sent twice, or by methods that call each other, runs for each" do
    send = [{:request, ["mail"]}]
    assert names(rows(outer: ["send", "send"], send: send), "outer") == [{"mail", :each}]

    found = rows(outer: ["ping"], ping: ["pong" | send], pong: ["ping"])
    for id <- ~w(outer ping pong), do: assert(names(found, id) == [{"mail", :each}])
  end

  test "a method shows a bounded part, and says so" do
    found = rows(outer: [{:request, Enum.to_list(1..101)}])[{"outer", nil}]
    assert length(found) == 101
    assert List.last(found) == :more
  end

  test "the work grows with the calls" do
    [once, twice] =
      for n <- [400, 800] do
        chain = for i <- 1..n, do: {:"m#{i}", ["m#{i + 1}", {:request, ["mail#{i}"]}]}
        CallCount.total(AtEnd, fn -> rows(chain) end)
      end

    assert twice <= 2.2 * once
  end
end
