# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.ImpliedTest do
  # Not async: call counts would include other tests.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Hierarchy, Implied}

  # A class with a method that calls `keys`.
  defp classes(keys) do
    nodes = for key <- keys, do: %{"kind" => "call", "method" => key}

    [
      %{
        name: "a.A",
        kind: "class",
        access: ["public"],
        super: "java.lang.Object",
        interfaces: [],
        fields: [],
        methods: [
          %{
            name: "run",
            descriptor: "()V",
            access: ["public"],
            control_flow: %{"nodes" => nodes, "regions" => []}
          }
        ]
      }
    ]
  end

  test "what a method does is asked once, however often code calls it" do
    asked = fn keys ->
      classes = classes(keys)
      hierarchy = Hierarchy.new(classes)

      {marked, calls} =
        SdmapTest.CallCount.by_function([Implied], fn ->
          Implied.mark(classes, %{}, hierarchy)
        end)

      assert marked == classes
      calls[{Implied, :effect, 1}]
    end

    [send, save] = ["b.Mail#send()V", "b.Store#save()V"]
    assert asked.([send]) == 1
    assert asked.(List.duplicate(send, 50) ++ List.duplicate(save, 50)) == 2
  end
end
