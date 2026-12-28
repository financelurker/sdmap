# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSql.UsesGrowthTest do
  use ExUnit.Case, async: false

  # N: names of WITH, each read in a sub-query.
  test "the work grows with the text" do
    count = fn n ->
      names = Enum.map_join(1..n, ", ", &"c#{&1} as (select * from t#{&1})")
      reads = Enum.map_join(1..n, ", ", &"(select * from c#{&1}) x#{&1}")
      text = "with #{names} select * from #{reads}"
      SdmapTest.CallCount.total([SdmapSql.Uses], fn -> SdmapSql.uses(text) end)
    end

    assert count.(400) <= 2.1 * count.(200)
  end
end
