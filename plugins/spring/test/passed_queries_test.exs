# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.PassedQueriesTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  test "a method that hands its query on writes for sure only if that surely runs" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    writes =
      for %{type: "writes", attributes: a} = link <- contribution.links,
          "io.sdmap.cb.Statements#" <> method <- [elements[link.from].key],
          into: %{},
          do: {method |> String.split("(") |> hd(), {elements[link.to].name, a["runs"]}}

    assert writes == %{
             "sure" => {"order_log", nil},
             "possible" => {"order_log", "possible"},
             "sureOnce" => {"order_log", nil},
             "possibleTwice" => {"order_log", "possible"},
             "sureQuery" => {"orders", nil},
             "possibleQuery" => {"orders", "possible"},
             "sureBean" => {"order_log", nil},
             "possibleObject" => {"order_log", "possible"},
             # `anonymous` passes an object of an anonymous class that does nothing.
             "possibleSubclass" => {"order_log", "possible"},
             # The bean is a lambda that does nothing.
             "possibleBean" => {"order_log", "possible"},
             "sureChoice" => {"order_log", nil},
             "possibleChoice" => {"order_log", "possible"}
           }
  end
end
