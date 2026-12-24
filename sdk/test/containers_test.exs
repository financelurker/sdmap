# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ContainersTest do
  use ExUnit.Case, async: true

  doctest SdmapSdk.Containers

  test "of the elements of a map, the one with the smaller id wins" do
    elements =
      for {key, holds} <- [{"a", "one"}, {"b", "many"}] do
        containers = %{"a.Box" => %{"holds" => holds}, key => %{"holds" => "one"}}
        SdmapSdk.Element.new("artifact", "s", key, attributes: %{"containers" => containers})
      end

    first = Enum.min_by(elements, & &1.id).attributes["containers"]["a.Box"]
    all = SdmapSdk.Containers.all([SdmapSdk.Element.new("unit", "s", "x") | elements])

    assert Map.keys(all) == ["a", "a.Box", "b"]
    assert all["a.Box"] == first
    assert SdmapSdk.Containers.all(Enum.reverse(elements)) == all
  end
end
