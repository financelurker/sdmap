# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSql.TablesGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapSpec.PatternPairs
  alias SdmapSql.Tables

  # N: tables, and as many names known in part.
  test "the work grows with the tables and the names" do
    count = fn n ->
      tables = Map.new(1..n, &{"app#{&1}_lock#{&1}", "#{&1}"})
      names = Enum.flat_map(1..div(n, 2), &["app#{&1}_{}", "{}_lock#{&1}"])

      SdmapTest.CallCount.total([Tables, PatternPairs], fn -> Tables.matching([tables], names) end)
    end

    assert count.(400) <= 2.3 * count.(200)
  end
end
