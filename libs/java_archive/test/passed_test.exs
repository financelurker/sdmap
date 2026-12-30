# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.PassedTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Passed

  test "a fact about a parameter holds for those that methods of any source pass to it" do
    passes = fn class, to ->
      node = %{
        "kind" => "call",
        "method" => to,
        "from" => [%{"this" => true}, %{"parameter" => 0}]
      }

      method = %{name: "m", descriptor: "(LT;)V", control_flow: %{"nodes" => [node]}}
      [%{name: class, methods: [method]}]
    end

    one = Passed.passing(passes.("a.A", "b.B#m(LS;LT;)V"))
    two = Passed.passing(passes.("b.B", "c.C#run(LS;LT;)V"))
    assert one == [{{"b.B#m(LS;LT;)V", 1}, {"a.A#m(LT;)V", 0}}]

    # The second source passes on another parameter than the first one gives.
    fact = {{"c.C#run(LS;LT;)V", 1}, :runs}
    assert Passed.on([fact], one ++ two) == MapSet.new([fact, {{"b.B#m(LT;)V", 0}, :runs}])

    on = {{"b.B#m(LS;LT;)V", 1}, :runs}
    assert Passed.on([on], one ++ two) == MapSet.new([on, {{"a.A#m(LT;)V", 0}, :runs}])
  end
end
