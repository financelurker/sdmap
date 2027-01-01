# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.FoundTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.Found
  alias SdmapSdk.{Element, Link}

  # What an analyzer adds: elements that are new, those it enriches, and
  # links, each sure or possible.
  defp additions do
    links = tuple({member_of(~w(a b c)), member_of(~w(a b c)), boolean(), integer(1..9)})

    gen all(
          keys <- uniq_list_of(integer(1..100_000), max_length: 20),
          cuts <- list_of(integer(0..20), max_length: 4),
          links <- list_of(list_of(links, max_length: 8), length: length(cuts) + 1)
        ) do
      cuts = Enum.sort([0, 20 | cuts])

      for {[from, to], links} <- cuts |> Enum.chunk_every(2, 1, :discard) |> Enum.zip(links) do
        elements =
          for key <- Enum.slice(keys, from, to - from), do: Element.new("unit", "s", "k#{key}")

        {elements, for({from, to, possible?, line} <- links, do: link(from, to, possible?, line))}
      end
    end
  end

  defp link(from, to, possible?, line) do
    more = if possible?, do: %{"heuristic" => true}, else: %{}
    Link.new("calls", from, to, Map.put(more, "lines", [line]))
  end

  property "elements and links are those of a map that is sorted as a whole" do
    check all(additions <- additions()) do
      found =
        Enum.reduce(additions, %Found{}, fn {elements, links}, found ->
          # Each analyzer marks the first element that is there.
          enriched = for e <- Enum.take(found.elements, 1), into: %{}, do: {e.id, mark(e)}
          next = Found.add(found, elements, enriched, links)
          assert for({id, e} <- enriched, next.by_id[id] != e, do: id) == []
          next
        end)

      assert found.elements == found.by_id |> Map.values() |> Enum.sort_by(& &1.id)

      assert Enum.map(found.elements, & &1.id) ==
               Enum.sort(for {elements, _} <- additions, e <- elements, do: e.id)

      {possible, sure} =
        additions
        |> Enum.flat_map(&elem(&1, 1))
        |> Enum.split_with(& &1.attributes["heuristic"])

      assert found.links ==
               (sure ++ possible)
               |> Enum.uniq_by(&Link.sort_key/1)
               |> Enum.sort_by(&Link.sort_key/1)
    end
  end

  test "a link found before gets `persists` from one that says the same" do
    call = Link.new("calls", "a", "b", %{"order" => 1})
    marked = Link.new("calls", "a", "b", %{"persists" => "possible"})
    found = %Found{} |> Found.add([], %{}, [call]) |> Found.add([], %{}, [marked])
    assert [%{attributes: %{"order" => 1, "persists" => "possible"}}] = found.links

    begun = Link.new("calls", "a", "b", %{"transaction" => %{}})
    found = Found.add(found, [], %{}, [begun])
    assert [%{attributes: %{"persists" => "possible", "transaction" => %{}}}] = found.links
    assert Found.found(hd(found.links)) == call
  end

  test "adding to n elements and links takes a walk over them" do
    [small, large] =
      for n <- [1000, 2000] do
        elements = for i <- 1..n, do: Element.new("unit", "s", "k#{i}")
        links = for i <- 1..n, do: link("k#{i}", "k", rem(i, 2) == 0, 1)
        found = Found.add(%Found{}, elements, %{}, links)
        more = [Element.new("unit", "s", "more")]

        SdmapTest.CallCount.total(Found, fn ->
          assert length(Found.add(found, more, %{}, [link("k", "k", false, 1)]).elements) == n + 1
        end)
      end

    assert large / small < 2.5
  end

  defp mark(element), do: update_in(element.attributes["n"], &((&1 || 0) + 1))
end
