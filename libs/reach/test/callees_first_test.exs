# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.CalleesFirstTest do
  use ExUnit.Case, async: true

  alias SdmapReach.CalleesFirst

  test "a node comes after all that it leads to, a circle as one group" do
    steps = %{a: [:b, :d], b: [:c], c: [:b, :d], d: [:d], unused: [:a]}

    assert CalleesFirst.order([:a], steps) ==
             [{[:d], true}, {[:b, :c], true}, {[:a], false}]
  end
end
