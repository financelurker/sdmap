# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.TextFlowTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.TextFlow

  @use {"com.x.Client", "use", "(Ljava/lang/String;)V"}
  @concat {:concat, "\u0001\u0001", [],
           "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"}

  defp scan(instructions, descriptor \\ "()V"),
    do: instructions |> Enum.with_index(&{&2, &1}) |> TextFlow.scan(descriptor, true)

  defp used(instructions, descriptor \\ "()V") do
    %{calls: [%{arguments: [value]}]} =
      scan(instructions ++ [{:invoke, @use, :static}], descriptor)

    value
  end

  test "joins the branches of a conditional value" do
    assert used([:push, {:if, 1, :eq, 4}, {:string, "ab"}, {:goto, 5}, {:string, "ac"}]) ==
             [{:one_of, [[{:text, "ab"}], [{:text, "ac"}]]}]

    assert used([:push, {:if, 1, :eq, 4}, {:string, "a"}, {:goto, 5}, :null]) == [{:text, "a"}]
  end

  test "keeps what branches have in common, so that texts do not double" do
    value = [{:load, 0}, :push, {:if, 1, :eq, 5}, {:string, "x"}, @concat]

    assert used(value, "(Ljava/lang/String;)V") ==
             [{:parameter, 0}, {:one_of, [[], [{:text, "x"}]]}]
  end

  test "a text that grows past the bound is unknown" do
    double = [{:load, 0}, {:load, 0}, @concat, {:store, 0}]
    grown = List.flatten(List.duplicate(double, 60)) ++ [{:load, 0}]
    assert used(grown, "(Ljava/lang/String;)V") == [:unknown]
  end

  test "results, returns and writes" do
    make = {"com.x.Client", "make", "(Ljava/lang/String;)Ljava/lang/String;"}
    field = {"com.x.Client", "url", "Ljava/lang/String;"}

    flow =
      scan([
        {:string, "a"},
        {:invoke, make, :static},
        {:put, field, :static},
        {:string, "b"},
        {:return, :value}
      ])

    assert flow.writes == [{field, [{:result, make, [[{:text, "a"}]]}]}]
    assert flow.returns == [[{:text, "b"}]]
  end
end
