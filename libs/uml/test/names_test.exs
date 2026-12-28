# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.NamesTest do
  # Counts calls, so no other test may run beside it.
  use ExUnit.Case, async: false
  doctest SdmapUml.Names

  alias SdmapTest.CallCount
  alias SdmapUml.Names

  test "the work grows with the items" do
    count = fn n ->
      items = for i <- 1..n, do: ["get()", "C#{rem(i, 50)}.get()", "p#{i}.C#{rem(i, 50)}.get()"]
      run = fn -> Names.apart(items, & &1, fn _item, name -> name end) end
      assert run.() |> Enum.uniq() |> length() == n
      CallCount.total(Names, run)
    end

    assert count.(400) <= 2.2 * count.(200)
  end
end
