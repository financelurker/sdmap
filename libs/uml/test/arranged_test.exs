# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.Layout.ArrangedTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapTest.CallCount
  alias SdmapUml.{Edge, Layout, Node}
  alias SdmapUml.Layout.{Arranged, Diagram, Labels}

  # A package with classes, each named by its place and a text, and the associations between them.
  defp package(id, texts, edges) do
    %Node{
      id: id,
      name: id,
      kind: :package,
      children:
        for({t, i} <- Enum.with_index(texts), do: %Node{id: "#{id}.#{i}", name: t, kind: :class}),
      edges:
        for {from, to, label} <- edges do
          %Edge{from: "#{id}.#{from}", to: "#{id}.#{to}", kind: :association, labels: [label]}
        end
    }
  end

  defp packages do
    gen all(
          sizes <- list_of(integer(1..6), min_length: 1, max_length: 5),
          packages <-
            fixed_list(
              for {size, i} <- Enum.with_index(sizes) do
                gen all(
                      texts <- list_of(string(?a..?z, max_length: 12), length: size),
                      ends <-
                        list_of(
                          {integer(0..(size - 1)), integer(0..(size - 1)), member_of(~w(a bb))},
                          max_length: 8
                        )
                    ) do
                  package("p#{i}", texts, for({a, b, _} = e <- ends, a != b, do: e))
                end
              end
            )
        ) do
      packages
    end
  end

  defp layout(roots, kept), do: Arranged.keeping(kept, fn -> Layout.layout(roots) end)

  # How often `fun` arranges a diagram.
  defp arranged(fun) do
    {_, counts} = CallCount.by_function([Diagram, Labels], fun)
    assert counts[{Diagram, :arrange, 5}] == (counts[{Labels, :place, 3}] || 0) + 1
    counts[{Labels, :place, 3}] || 0
  end

  property "a diagram lies as if it were arranged again" do
    check all(before <- packages(), now <- packages()) do
      {first, kept} = layout(before, %{})
      assert first == Layout.layout(before)

      {second, used} = layout(now, kept)
      assert second == Layout.layout(now)

      # What is kept is that of the last rendering, wherever it came from.
      assert {^second, ^used} = layout(now, %{})
    end
  end

  test "only diagrams whose boxes, labels or lines changed are arranged again" do
    edges = [{0, 1, "one"}, {1, 2, "two"}]
    a = package("a", ~w(First Second Third), edges)
    b = package("b", ~w(First Second Third Fourth), edges)
    {_, kept} = layout([a, b], %{})

    assert arranged(fn -> layout([a, b], kept) end) == 0

    # Other names of the same length, and another label of the same length.
    renamed = package("a", ~w(Fifth Sixths Seven), [{0, 1, "six"}, {1, 2, "ten"}])
    assert arranged(fn -> layout([renamed, b], kept) end) == 0

    wider = package("a", ["AClassWithAMuchLongerNameThanBefore", "Second", "Third"], edges)
    assert arranged(fn -> layout([wider, b], kept) end) == 1
    other_line = package("a", ~w(First Second Third), [{0, 1, "one"}, {0, 2, "two"}])
    assert arranged(fn -> layout([other_line, b], kept) end) == 1
    other_label = package("a", ~w(First Second Third), [{0, 1, "one"}, {1, 2, "a longer one"}])
    assert arranged(fn -> layout([other_label, b], kept) end) == 1
  end

  test "large packages that are laid out beside each other lie as if one came after another" do
    # Packages with 1 to 260 classes, and one of them within another one.
    chain = fn n -> for i <- 1..(n - 1)//1, do: {i - 1, i, "next#{rem(i, 9)}"} end

    [first | packages] =
      for {n, i} <- Enum.with_index([1, 260, 101, 100, 30, 150]) do
        package("p#{i}", for(c <- 1..n, do: String.duplicate("c", rem(c * i, 20))), chain.(n))
      end

    outer = %Node{id: "outer", name: "outer", kind: :package, children: packages}
    alone = Arranged.keeping(%{}, fn -> Layout.layout([first, outer]) end)
    assert Arranged.keeping(%{}, fn -> Layout.layout([first, outer]) end, true) == alone
    assert elem(alone, 0) == Layout.layout([first, outer])
  end

  test "diagrams of the same shape are arranged once" do
    same = for i <- 1..5, do: package("p#{i}", ~w(First Second), [{0, 1, "one"}])
    assert arranged(fn -> layout(same, %{}) end) == 1
  end

  # N: the boxes and lines of the diagrams.
  test "finding the diagrams grows with their boxes and lines" do
    calls = fn n ->
      texts = for i <- 1..n, do: "Class#{rem(i, 7)}"
      roots = [package("p", texts, for(i <- 1..(n - 1), do: {i - 1, i, "next"}))]
      {_, kept} = layout(roots, %{})

      assert arranged(fn -> layout(roots, kept) end) == 0
      CallCount.total([Layout, Arranged], fn -> layout(roots, kept) end)
    end

    assert calls.(400) < 2.2 * calls.(200)
  end
end
