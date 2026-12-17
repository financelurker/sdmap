# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmapTest do
  use ExUnit.Case, async: true

  alias SdmSdk.{Element, Link}

  defp input(name \\ "Demo <app>") do
    artifact = Element.new("artifact", "s", "artifact", name: "app 1.0")

    lib =
      Element.new("library", "s", "pkg:maven/g/a@1", parent: artifact.id, layers: ["libraries"])

    pkg = Element.new("package", "s", "com.x", parent: artifact.id, layers: ["java"])

    cls =
      Element.new("class", "s", "com.x.A",
        name: "A",
        parent: pkg.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "strings" => ["hidden"]}
      )

    m =
      Element.new("method", "s", "com.x.A#run()V",
        name: "run()",
        parent: cls.id,
        layers: ["java"]
      )

    %SdmSdk.Output.Input{
      name: name,
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by([artifact, lib, pkg, cls, m], & &1.id),
      links: [Link.new("references", m.id, cls.id)]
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

  test "puts files and file triggers in the area Files, resource files in Resources" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))

    contract = fn type, concept, tech, address ->
      Element.new(type, "s", SdmSpec.Contract.key(tech, nil, address),
        name: address,
        parent: artifact.id,
        attributes: %{"contract" => SdmSpec.Contract.attribute(concept, tech, nil, address)}
      )
    end

    extra = [
      contract.("dataset", "data", "file", "/out/"),
      contract.("trigger", "trigger", "file", "/in/"),
      contract.("dataset", "data", "sql", "orders"),
      contract.("trigger", "trigger", "schedule", "cron 0 * * * *"),
      Element.new("resource_file", "s", "banner.txt", name: "banner.txt", parent: artifact.id)
    ]

    {:ok, files} = SdmWebmap.render(%{base | elements: base.elements ++ extra}, %{})

    areas =
      data(files)["nodes"]
      |> Enum.chunk_while(
        nil,
        fn
          %{"type" => "area", "name" => n}, acc -> {:cont, acc, {n, []}}
          %{"depth" => 2, "name" => n}, {a, ns} -> {:cont, {a, ns ++ [n]}}
          _, acc -> {:cont, acc}
        end,
        &{:cont, &1, nil}
      )
      |> Enum.reject(&is_nil/1)
      |> Map.new()

    assert areas["Database"] == ["orders"]
    assert areas["Jobs"] == ["cron 0 * * * *"]
    assert Enum.sort(areas["Files"]) == ["/in/", "/out/"]
    assert areas["Resources"] == ["banner.txt"]
  end

  # The input with the public Java API of the method and, if `endpoint?`,
  # an HTTP endpoint that the method serves.
  defp with_api(endpoint?) do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    m = Enum.find(base.elements, &(&1.type == "method"))

    contract = fn tech, address, extra ->
      Element.new("operation", "s", SdmSpec.Contract.key(tech, nil, address),
        name: address,
        parent: artifact.id,
        layers: [tech],
        attributes:
          Map.merge(
            %{"contract" => SdmSpec.Contract.attribute("call", tech, nil, address)},
            extra
          )
      )
    end

    api = contract.("java", "com.x.A#run()V", %{"java" => %{"class" => "com.x.A$In"}})
    ep = contract.("http", "GET /a", %{})
    extra = if endpoint?, do: [api, ep], else: [api]

    %{
      base
      | elements: Enum.sort_by(base.elements ++ extra, & &1.id),
        links: base.links ++ for(e <- extra, do: Link.new("exposes", m.id, e.id))
    }
  end

  test "shows a library's Java API by class, and leaves it out where the map exposes more" do
    {:ok, files} = SdmWebmap.render(with_api(false), %{})
    nodes = data(files)["nodes"]

    assert [
             {"area", "Java API", 1},
             {"area", "A.In", 2},
             {"operation", "com.x.A#run()V", 3}
           ] =
             nodes
             |> Enum.map(&{&1["type"], &1["name"], &1["depth"]})
             |> Enum.drop_while(&(elem(&1, 1) != "Java API"))
             |> Enum.take(3)

    {:ok, files} = SdmWebmap.render(with_api(true), %{})
    names = Enum.map(data(files)["nodes"], & &1["name"])
    assert "GET /a" in names
    refute "Java API" in names
    refute "com.x.A#run()V" in names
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
