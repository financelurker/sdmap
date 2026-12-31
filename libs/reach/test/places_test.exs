# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.PlacesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.Places

  property "sets of places are those of their members, the same ones the same term" do
    places = list_of(member_of([0, 1, 7, 8, 254, 255, 256, 257, 511, 512, 700, 100_000]))

    check all(a <- places, b <- places) do
      set = &(&1 |> Enum.uniq() |> Enum.sort())
      [x, y] = [Places.new(a), Places.new(b)]

      assert Places.to_list(x) == set.(a)
      assert Places.size(x) == length(set.(a))

      for most <- [0, 1, 3, 100],
          do: assert(Places.first(x, most) == Places.new(Enum.take(set.(a), most)))

      for {found, expected} <- [
            {Places.union(x, y), a ++ b},
            {Places.intersection(x, y), Enum.filter(a, &(&1 in b))},
            {Places.difference(x, y), Enum.reject(a, &(&1 in b))}
          ] do
        assert found == Places.new(expected)
        assert Places.to_list(found) == set.(expected)
      end
    end
  end

  test "a whole block of places counts" do
    assert Places.size(Places.new(Enum.to_list(0..600))) == 601
  end
end
