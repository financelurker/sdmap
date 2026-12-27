# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmapTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link}

  defp input(name \\ "Demo <app>") do
    artifact = Element.new("artifact", "s", "artifact", name: "app 1.0")

    lib =
      Element.new("library", "s", "pkg:maven/g/a@1", parent: artifact.id, layers: ["libraries"])

    pkg = Element.new("namespace", "s", "com.x", parent: artifact.id, layers: ["java"])

    cls =
      Element.new("unit", "s", "com.x.A",
        name: "A",
        parent: pkg.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "stores" => ["hidden"]}
      )

    m =
      Element.new("function", "s", "com.x.A#run()V",
        name: "run()",
        parent: cls.id,
        layers: ["java"]
      )

    %SdmapSdk.Output.Input{
      name: name,
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by([artifact, lib, pkg, cls, m], & &1.id),
      links: [Link.new("references", m.id, cls.id)]
    }
  end

  test "renders the page, its diagrams and its assets" do
    {:ok, files} = SdmapWebmap.render(input(), %{})
    paths = Enum.map(files, &elem(&1, 0))
    assert "index.html" in paths
    assert "uml/map.js" in paths
    assert "assets/uml.js" in paths
    refute Enum.any?(paths, &String.starts_with?(&1, "assets/leaflet/"))
    refute "data.js" in paths
    {_, index} = List.keyfind(files, "index.html", 0)
    assert index =~ "<title>Demo &lt;app&gt;</title>"
  end

  test "reports its progress over its steps, then its files; the files do not depend on it" do
    test = self()
    report = fn done, total, unit -> send(test, {:progress, done, total, unit}) end

    assert SdmapWebmap.render(%{input() | progress: report}, %{}) ==
             SdmapWebmap.render(input(), %{})

    {:messages, messages} = Process.info(self(), :messages)
    reports = for {:progress, done, total, unit} <- messages, do: {done, total, unit}
    {:ok, files} = SdmapWebmap.render(input(), %{})
    made = Enum.count(files, fn {path, _} -> String.starts_with?(path, "uml/") end)

    assert reports ==
             for(done <- 0..7, do: {done, 7, "steps"}) ++
               for(done <- 0..made, do: {done, made, "files"})
  end

  test "leaves out the attributes that the specification marks as internal" do
    {:ok, files} = SdmapWebmap.render(input(), %{})
    text = Enum.map_join(files, fn {_, c} -> IO.iodata_to_binary(c) end)
    assert text =~ ~s("kind":"class")
    refute text =~ ~s("stores")
  end

  test "rendering twice gives the same bytes" do
    render = fn ->
      {:ok, files} = SdmapWebmap.render(input(), %{})
      Enum.map(files, fn {p, c} -> {p, IO.iodata_to_binary(c)} end)
    end

    assert render.() == render.()
  end

  test "update_sources gives the file that names the snapshots as render does" do
    old = input()
    new = %{old | sources: Enum.map(old.sources, &%{&1 | snapshot: String.duplicate("b", 64)})}

    whole = fn input ->
      input
      |> SdmapWebmap.render(%{})
      |> elem(1)
      |> Map.new(fn {p, c} -> {p, IO.iodata_to_binary(c)} end)
    end

    before = whole.(old)
    {:ok, files} = SdmapWebmap.update_sources(new, %{}, &Map.fetch(before, &1))
    changed = Map.new(files, fn {p, c} -> {p, IO.iodata_to_binary(c)} end)

    assert Map.keys(changed) == ["uml/map.js"]
    assert changed != Map.take(before, Map.keys(changed))
    assert Map.merge(before, changed) == whole.(new)
    assert SdmapWebmap.update_sources(new, %{}, fn _path -> :error end) == :render
  end

  test "has no options" do
    assert SdmapWebmap.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = SdmapWebmap.validate_options(%{"x" => 1})
  end
end
