# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.DrawingRulesTest do
  # The "Drawing rules" of the README, checked on the page's source: the
  # diagrams draw every shape through the drawing gate of uml-draw.js,
  # which cuts or leaves out what is far larger than the screen.
  use ExUnit.Case, async: true

  @app Path.expand("../priv/app", __DIR__)

  test "uml.js makes no shape or text of its own, only through the drawing gate" do
    direct =
      @app
      |> Path.join("uml.js")
      |> File.read!()
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.filter(fn {line, _} ->
        Regex.match?(~r/\bel\(\s*"(rect|line|polyline|polygon|path|circle|ellipse|text)"/, line)
      end)
      |> Enum.map(fn {line, n} -> "uml.js:#{n}: #{String.trim(line)}" end)

    assert direct == [],
           "draw these through D.rect, D.poly, D.circle, D.curve or D.label:\n" <>
             Enum.join(direct, "\n")
  end

  # A list of its own would lack the filter, and would show everything at
  # once or cut it: all lists of the panel come from uml-list.js.
  test "uml.js makes no list of its own, only through lists.list" do
    refute @app |> Path.join("uml.js") |> File.read!() =~ ~r/<[uo]l\b/
  end

  # The page has the rule in uml-list.js (see list.spec.js).
  test "names are as short as the cases that all outputs share say" do
    cases = Path.join(__DIR__, "browser/golden/naming.json") |> File.read!() |> JSON.decode!()
    assert length(cases) > 5

    for %{"items" => items, "called" => called} <- cases,
        do: assert(Enum.map(items, SdmapUml.Names.naming(items, & &1)) == called)
  end
end
