# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.ChoicesTest do
  use ExUnit.Case, async: true

  alias SdmapUml.Choices

  doctest Choices

  defp link(name, choices), do: {name, %{"choices" => choices}}
  defp choice(set, texts, of), do: %{"node" => 1, "choice" => set, "texts" => texts, "of" => of}
  defp parts(links), do: Choices.parts(links, 1, &elem(&1, 1))

  test "texts with the same effects are one alternative, those without any an empty one" do
    a = link(:a, [choice("c", [0, 2], 4)])
    b = link(:b, [choice("c", [1], 4)])
    assert parts([a, b]) == [{:one_of, 4, [[a], [b], []]}]
  end

  test "two choices of one call stand apart, and so does what only may happen" do
    a = link(:a, [choice("from", [0], 2)])
    b = link(:b, [choice("to", [1], 2)])
    c = link(:c, [%{"node" => 1}])
    d = link(:d, [%{"node" => 7}])

    assert parts([a, b, c, d]) ==
             [{:one_of, 2, [[a], []]}, {:one_of, 2, [[], [b]]}, {:some, [c]}, {:always, [d]}]
  end
end
