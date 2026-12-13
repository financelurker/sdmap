# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmapTest do
  use ExUnit.Case, async: true

  alias SdmSdk.{Element, Link}

  defp input(name \\ "Demo <app>") do
    artifact = %{Element.new("artifact", "s", "artifact", name: "app 1.0") | visibility: "public"}

    lib = %{
      Element.new("library", "s", "pkg:maven/g/a@1", parent: artifact.id, layers: ["libraries"])
      | visibility: "public"
    }

    pkg = %{
      Element.new("package", "s", "com.x", parent: artifact.id, layers: ["java"])
      | visibility: "public"
    }

    cls = %{
      Element.new("class", "s", "com.x.A",
        name: "A",
        parent: pkg.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "strings" => ["hidden"]}
      )
      | visibility: "public"
    }

    m = %{
      Element.new("method", "s", "com.x.A#run()V",
        name: "run()",
        parent: cls.id,
        layers: ["java"]
      )
      | visibility: "public"
    }

    %SdmSdk.Output.Input{
      name: name,
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by([artifact, lib, pkg, cls, m], & &1.id),
      links: [Link.new("references", m.id, cls.id)],
      visibility_levels: ["public"]
    }
  end

  defp data(files) do
    {_, script} = List.keyfind(files, "data.js", 0)
    "window.SDM_MAP = " <> json = IO.iodata_to_binary(script)
    json |> String.trim_trailing(";\n") |> JSON.decode!()
  end

  test "renders the page, its data, its assets and Leaflet's license" do
    {:ok, files} = SdmWebmap.render(input(), %{})
    paths = Enum.map(files, &elem(&1, 0))
    assert "index.html" in paths
    assert "assets/leaflet/leaflet.js" in paths
    assert "assets/leaflet/LICENSE" in paths
    {_, index} = List.keyfind(files, "index.html", 0)
    assert index =~ "<title>Demo &lt;app&gt;</title>"
  end

  test "groups the artifact's children into areas, parents before children" do
    {:ok, files} = SdmWebmap.render(input(), %{})
    d = data(files)
    names = Enum.map(d["nodes"], &{&1["type"], &1["name"], &1["depth"]})

    assert names == [
             {"artifact", "app 1.0", 0},
             {"area", "Libraries", 1},
             {"library", "pkg:maven/g/a@1", 2},
             {"area", "Code", 1},
             {"package", "com.x", 2},
             {"class", "A", 3},
             {"method", "run()", 4}
           ]

    assert d["layers"] == ["java", "libraries"]
    assert d["link_types"] == ["references"]
    assert d["links"] == [[6, 5, 0]]
  end

  test "marks links found by a heuristic" do
    base = input()
    m = Enum.find(base.elements, &(&1.type == "method"))
    lib = Enum.find(base.elements, &(&1.type == "library"))
    heuristic = Link.new("renders", m.id, lib.id, %{"heuristic" => true})
    {:ok, files} = SdmWebmap.render(%{base | links: base.links ++ [heuristic]}, %{})
    d = data(files)
    assert d["link_types"] == ["references", "renders"]
    assert [[_, _, 0], [_, _, 1, 1]] = Enum.sort_by(d["links"], &Enum.at(&1, 2))
  end

  test "passes on only attributes meant for display" do
    {:ok, files} = SdmWebmap.render(input(), %{})
    cls = Enum.find(data(files)["nodes"], &(&1["type"] == "class"))
    assert cls["attributes"] == %{"kind" => "class"}
  end

  test "rendering twice gives the same bytes" do
    render = fn ->
      {:ok, files} = SdmWebmap.render(input(), %{})
      Enum.map(files, fn {p, c} -> {p, IO.iodata_to_binary(c)} end)
    end

    assert render.() == render.()
  end

  test "has no options" do
    assert SdmWebmap.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = SdmWebmap.validate_options(%{"x" => 1})
  end
end
