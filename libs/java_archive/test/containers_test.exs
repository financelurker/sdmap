# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ContainersTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Containers

  @table Map.new(~w(a.Box a.List a.Map a.Unused), &{&1, %{"holds" => "one"}})

  defp element(type, source, attributes),
    do: %{type: type, source: source, id: "#{type} #{source}", attributes: attributes}

  test "finds the types of the table that code names with type arguments, by artifact" do
    elements = [
      element("artifact", "one", %{}),
      element("artifact", "two", %{}),
      element("unit", "one", %{
        "fields" => [
          %{"name" => "a", "generic_type" => "a.Map<a.Key, ? extends a.Box<a.Pet[]>>"},
          %{"name" => "b", "type" => "a.List"}
        ]
      }),
      element("function", "one", %{
        "generic_parameters" => ["int", "a.Box<T>"],
        "generic_returns" => "a.Other<a.Unused>"
      }),
      element("unit", "two", %{}),
      element("function", "without artifact", %{"generic_returns" => "a.List<T>"})
    ]

    found = Containers.by_artifact(elements, @table)
    assert Map.keys(found) == ["artifact one"]
    assert found["artifact one"] |> Map.keys() |> Enum.sort() == ["a.Box", "a.Map"]
    assert Containers.by_artifact(Enum.reverse(elements), @table) == found
  end
end
