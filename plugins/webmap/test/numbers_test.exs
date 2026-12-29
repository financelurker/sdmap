# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.NumbersTest do
  use ExUnit.Case, async: true

  alias SdmapWebmap.Numbers

  doctest Numbers

  test "gives each id a number of its own, also where the range is nearly full" do
    ids = for i <- 1..90, do: "id #{i}"
    numbers = Numbers.of(ids, 100)
    assert numbers |> Map.values() |> Enum.uniq() |> length() == 90
    # Those before a new one keep theirs.
    assert Map.delete(Numbers.of(ids ++ ["new"], 100), "new") == numbers
  end

  test "takes work that grows with the ids" do
    calls = fn n ->
      ids = for i <- 1..n, do: "id #{i}"
      SdmapTest.CallCount.total(Numbers, fn -> Numbers.of(ids, Numbers.range(div(n, 512))) end)
    end

    assert calls.(20_000) < 2.2 * calls.(10_000)
  end
end
