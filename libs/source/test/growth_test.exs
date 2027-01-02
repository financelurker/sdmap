# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSource.GrowthTest do
  use ExUnit.Case, async: false

  alias SdmapTest.CallCount

  test "compares in a time that grows with the functions" do
    count = fn n ->
      source =
        for i <- 1..n do
          %{
            kind: :function,
            name: "f#{i}",
            arity: 0,
            line: i,
            names: [],
            parameters: nil,
            returns: nil,
            documentation: nil,
            deprecated: nil,
            exported: true,
            conditional: false
          }
        end

      artifact = for i <- 1..n, do: %{kind: :function, name: "f#{i + 5}", arity: 0, line: i}

      CallCount.total([SdmapSource, Enum, Map], fn ->
        SdmapSource.compare(source, artifact, fn _ -> false end)
      end)
    end

    assert count.(800) < 2.2 * count.(400)
  end
end
