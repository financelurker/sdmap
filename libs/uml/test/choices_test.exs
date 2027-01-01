# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.ChoicesTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapUml.Choices

  doctest Choices

  defp link(name, choices), do: {name, Choices.by_node(%{"choices" => choices})}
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

  # Decision 1 goes to the call 2, or 3; decision 5 to the call 6, or not, `again?`
  # and again; the call 7 takes what they make.
  defp flow(again?) do
    call = %{"kind" => "call"}
    decision = &%{"kind" => "decision", "condition" => &1}
    edge = &%{"from" => &1, "to" => &2}
    on = &Map.put(edge.(&1, &2), "guard", &3)

    %{
      "nodes" =>
        [%{"kind" => "initial"}, decision.("a"), call, call, %{"kind" => "merge"}] ++
          [decision.("b"), call, call, %{"kind" => "final"}],
      "edges" =>
        [edge.(0, 1), on.(1, 2, "true"), on.(1, 3, "false"), edge.(2, 4), edge.(3, 4)] ++
          [
            edge.(4, 5),
            on.(5, 6, "true"),
            on.(5, 7, "false"),
            edge.(6, if(again?, do: 5, else: 7)),
            edge.(7, 8)
          ],
      "regions" => [],
      "truncated" => false
    }
  end

  # What stands at call 7 for links that each have one text, made at a node.
  defp made(made_at, of, again? \\ false) do
    links =
      for {node, i} <- Enum.with_index(made_at) do
        choice = %{"node" => 7, "choice" => "c", "texts" => [i], "of" => of}
        link(i, [if(node, do: Map.put(choice, "made_at", [node]), else: choice)])
      end

    method = Element.new("function", "s", "A#a()V", attributes: %{"control_flow" => flow(again?)})
    made = Choices.made(method, for({_, choices} <- links, c <- choices[7], do: c))
    [{:one_of, of, ways}] = Choices.parts(links, 7, &elem(&1, 1), made)
    ways = for way <- ways, do: Enum.map(way, &"  text #{elem(&1, 0)}")
    ways |> Choices.lines(of, "p0") |> Enum.map(&String.trim/1)
  end

  test "an alternative stands in the block of the call that makes its text" do
    assert made([3, 2], 2) == ["alt if a", "text 1", "else if not (a)", "text 0", "end"]
  end

  test "blocks that do not tell which text it is are not said" do
    several = &["alt one of #{&1} texts" | &2]
    # Where `b` holds, call 6 replaces what the others made.
    assert made([2, 3, 6], 3) ==
             several.(3, ["text 0", "else", "text 1", "else", "text 2", "end"])

    # What one of the texts does, or the call that makes it, is not known.
    unknown = ["text 0", "else", "Note over p0: no effect known", "end"]
    assert made([2], 2) == several.(2, unknown)
    assert made([2, nil], 2) == several.(2, ["text 0", "else", "text 1", "end"])
    # Two texts of one call.
    assert made([2, 2], 2) == several.(2, ["text 0", "else", "text 1", "end"])
    # A loop may make it each time it runs.
    assert made([6], 1, true) == ["alt one of 1 texts", "text 0", "end"]
  end
end
