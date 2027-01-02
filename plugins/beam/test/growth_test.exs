# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapBeamAnalyzer.GrowthTest do
  use ExUnit.Case, async: false

  alias SdmapBeam.Module
  alias SdmapBeamAnalyzer.Sources
  alias SdmapTest.CallCount

  defp modules(n) do
    for i <- 1..n do
      file = "lib/shop/area#{rem(i, 20)}/page#{i}.ex"

      {"shop",
       %Module{
         name: "Shop.Page#{i}",
         language: :elixir,
         kind: "module",
         behaviours: [],
         functions: [],
         source_file: file,
         paths: ["/build/shop/" <> file, "/build/shop/lib/shop/area1", "/var/shop/#{i}"]
       }}
    end
  end

  test "finds the paths of the build in a time that grows with the modules" do
    count = fn n ->
      CallCount.total([Sources, Path, MapSet], fn -> Sources.built(modules(n)) end)
    end

    assert map_size(Sources.built(modules(100))) == 101
    assert count.(400) < 2.2 * count.(200)
  end
end
