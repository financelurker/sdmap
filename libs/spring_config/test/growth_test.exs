# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSpringConfig.GrowthTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.Element
  alias SdmapSpringConfig.Values
  alias SdmapTest.CallCount

  # N modules of one application, each with a library of its own.
  defp calls(n) do
    app = Element.new("artifact", "app", "app", attributes: %{"layout" => "ear"})

    modules =
      for i <- 1..n, do: Element.new("artifact", "m#{i}", "m", attributes: %{"sha256" => "#{i}"})

    libraries =
      for i <- 1..n,
          do:
            Element.new("library", "app", "#{i}",
              parent: app.id,
              attributes: %{"sha256" => "#{i}"}
            )

    elements = [app | modules] ++ libraries
    read = fn _source, _item -> {:error, :unused} end
    assert map_size(Values.applications(modules, elements, read)) == n
    CallCount.total([Values, SdmapSql], fn -> Values.applications(modules, elements, read) end)
  end

  test "the applications of N modules are found in linear time" do
    small = calls(200)
    large = calls(400)
    assert large < 2.2 * small, "#{small} calls for 200 modules, #{large} for 400"
  end
end
