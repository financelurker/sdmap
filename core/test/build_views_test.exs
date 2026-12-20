# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.BuildViewsTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Build
  alias SdmapSdk.{Element, Link}

  describe "views" do
    defp layered(key, layers), do: %{Element.new("class", "s", key) | layers: layers}

    test "default views: augmented with all abstractions, then code" do
      class = layered("class", ["java", "spring"])
      bean = layered("bean", ["spring"])
      service = layered("service", ["grpc"])
      table = layered("table", ["database"])

      links = [
        Link.new("represents", bean.id, class.id),
        Link.new("represents", service.id, bean.id)
      ]

      layers = ["database", "grpc", "java", "spring"]

      assert Build.views(nil, [class, bean, service, table], links) == [
               %{name: "augmented", layers: layers, abstractions: ["grpc", "spring"]},
               %{name: "code", layers: layers, abstractions: []}
             ]

      assert Build.views(nil, [class, table], []) == [
               %{name: "code", layers: ["database", "java", "spring"], abstractions: []}
             ]
    end

    test "configured views keep their order and resolve missing layers" do
      class = layered("class", ["java"])

      configured = [
        %{name: "z", layers: ["java"], abstractions: ["spring"], pointer: "/views/0"},
        %{name: "a", layers: nil, abstractions: [], pointer: "/views/1"},
        %{name: "m", layers: nil, abstractions: :all, pointer: "/views/2"}
      ]

      assert Build.views(configured, [class], []) == [
               %{name: "z", layers: ["java"], abstractions: ["spring"]},
               %{name: "a", layers: ["java"], abstractions: []},
               %{name: "m", layers: ["java"], abstractions: []}
             ]
    end
  end
end
