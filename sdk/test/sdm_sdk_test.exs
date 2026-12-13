# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdkTest do
  use ExUnit.Case, async: true

  alias SdmSdk.{Element, Enrichment, Link}

  doctest SdmSdk

  test "compatibility follows SemVer, with equal minor versions below 1.0.0" do
    assert SdmSdk.compatible?(SdmSdk.version())
    refute SdmSdk.compatible?("1.0.0")
    refute SdmSdk.compatible?("0.0.9")
    refute SdmSdk.compatible?("not a version")
    assert SdmSdk.compatible?("1.2.0", "1.3.1")
    refute SdmSdk.compatible?("1.4.0", "1.3.1")
    refute SdmSdk.compatible?("2.0.0", "1.3.1")
  end

  test "elements get the id of type, source and key, and sorted layers" do
    e =
      Element.new("class", "app", "com.example.Foo",
        name: "Foo",
        layers: ["spring", "java", "java"]
      )

    assert e.id == SdmSpec.Id.element_id("class", "app", "com.example.Foo")
    assert e.layers == ["java", "spring"]
    assert Element.new("package", "app", "com.example").name == "com.example"
  end

  test "enrichments name an element and get sorted layers" do
    id = SdmSpec.Id.element_id("class", "app", "com.example.Foo")
    e = Enrichment.new(id, layers: ["spring", "java", "spring"], attributes: %{"role" => "x"})
    assert e.element == id
    assert e.layers == ["java", "spring"]
    assert e.attributes == %{"role" => "x"}
    assert Enrichment.new(id) == %Enrichment{element: id, layers: [], attributes: %{}}
  end

  test "elements and links in a map satisfy the specification" do
    artifact = Element.new("artifact", "app", "app.jar", layers: ["java"])
    class = Element.new("class", "app", "com.example.Foo", parent: artifact.id, layers: ["java"])
    other = Element.new("class", "app", "com.example.Bar", parent: artifact.id, layers: ["java"])
    link = Link.new("references", class.id, other.id)

    map = %{
      "spec_version" => "0.1.0",
      "name" => "App",
      "sources" => [
        %{"id" => "app", "type" => "jar", "mode" => "pinned", "snapshot" => SdmSpec.Id.digest("")}
      ],
      "analyzers" => [%{"type" => "jar", "version" => "0.1.0", "status" => "ran"}],
      "elements" =>
        [artifact, class, other]
        |> Enum.map(&%{&1 | visibility: "internal"})
        |> Enum.sort_by(& &1.id)
        |> Enum.map(&Element.to_json/1),
      "links" => [Link.to_json(link)]
    }

    assert SdmSpec.validate(:map, map) == :ok
    assert Link.sort_key(link) == {class.id, "references", other.id}
  end
end
