# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapYaml.GrowthTest do
  # Call counting is process wide, so this runs alone.
  use ExUnit.Case, async: false

  alias SdmapTest.CallCount

  test "the work grows with the number of lines" do
    assert calls(400) / calls(200) < 2.1
  end

  defp calls(n) do
    text = Enum.map_join(1..n, fn i -> "k#{i}:\n  a: 1\n  b:\n    - x\n    - y\n" end)
    CallCount.total([SdmapYaml, Enum, String], fn -> SdmapYaml.entries(text) end)
  end
end
