# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.KeyedTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Keyed

  test "an entry of a map of which nothing is known leaves the others" do
    key = %{"constant" => "\"a\""}
    value = %{"parameter" => 0}

    nodes = [
      %{"kind" => "call", "method" => "java.util.Map#entry(", "from" => [key, value]},
      %{
        "kind" => "call",
        "method" => "java.util.Map#ofEntries(",
        "from" => [nil, %{"node" => 0}]
      },
      %{"kind" => "write", "class" => "a.A", "field" => "all", "value" => %{"node" => 1}}
    ]

    made = fn value -> [value] end
    facts = Keyed.facts(nodes, [], "a.A#<init>()V", made, fn _ -> nil end)
    assert {:keyed, {"a.A", "all"}, {key, value}} in facts
  end
end
