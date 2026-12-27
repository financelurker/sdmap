# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSpring.PathPatternsTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapSpec.{Pattern, PatternPairs}
  alias SdmapSpring.PathPatterns

  defp address do
    gen all(
          method <- member_of(["ANY", "GET", "POST"]),
          segments <-
            list_of(member_of(["a", "b", "{}", "*", "**", "*.do", "x.do"]), max_length: 4)
        ) do
      method <> " /" <> Enum.join(segments, "/")
    end
  end

  # The first pattern that covers the address, else the first that meets it.
  defp first(patterns, address) do
    named = Enum.with_index(patterns)

    Enum.find_value(named, fn {p, name} ->
      if Pattern.covers?("http", p, address), do: {:covers, name}
    end) ||
      Enum.find_value(named, fn {p, name} ->
        if Pattern.overlap("http", p, address), do: {:meets, name}
      end)
  end

  property "finds the pattern that a search through all of them in order finds" do
    check all(
            lists <- list_of(list_of(address(), max_length: 6), max_length: 4),
            addresses <- list_of(address(), max_length: 10)
          ) do
      known = Enum.map(lists, &PathPatterns.new(Enum.with_index(&1)))
      meeting = PathPatterns.meeting(known, addresses)

      for {patterns, list} <- Enum.zip(known, lists), address <- addresses do
        assert PathPatterns.fit(patterns, address, meeting) == first(list, address)
      end
    end
  end

  test "the calls for n patterns and n addresses grow with n" do
    assert count(200) / count(100) < 2.5
  end

  defp count(n) do
    patterns = PathPatterns.new(for i <- 1..n, do: {"ANY /api/r#{i}/**", i})
    addresses = for i <- 1..n, do: "GET /api/r#{i}/{}"
    modules = [PathPatterns, PatternPairs, Pattern]

    SdmapTest.CallCount.total(modules, fn ->
      meeting = PathPatterns.meeting([patterns], addresses)

      for {a, i} <- Enum.with_index(addresses, 1),
          do: {:covers, ^i} = PathPatterns.fit(patterns, a, meeting)
    end)
  end
end
