# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapBeamAnalyzer.GrowthTest do
  use ExUnit.Case, async: false

  alias SdmapBeam.Module
  alias SdmapBeamAnalyzer.{Libraries, Project, Sources}
  alias SdmapTest.CallCount

  defp modules(n) do
    for i <- 1..n do
      file = "lib/shop/area#{rem(i, 20)}/page#{i}.ex"

      {"shop",
       %Module{
         name: "Shop.Page#{i}",
         language: :elixir,
         kind: "module",
         behaviours: [],
         functions: [],
         source_file: file,
         paths: ["/build/shop/" <> file, "/build/shop/lib/shop/area1", "/var/shop/#{i}"]
       }}
    end
  end

  test "finds the paths of the build in a time that grows with the modules" do
    count = fn n ->
      CallCount.total([Sources, Path, MapSet], fn -> Sources.built(modules(n)) end)
    end

    assert map_size(Sources.built(modules(100))) == 101
    assert count.(400) < 2.2 * count.(200)
  end

  # A chain of applications, each a project that names two libraries, which
  # are in the lock file and need the next ones.
  defp project(n) do
    lock =
      for i <- 1..n do
        needs = for j <- [i + 1, i + 2], do: "{:l#{j}, \"1.0\", [optional: false]}"
        ~s|"l#{i}": {:hex, :l#{i}, "1.0.0", "", [], [#{Enum.join(needs, ", ")}], "hexpm", ""}|
      end

    mix =
      for i <- 1..n, into: %{} do
        deps = "[{:l#{i}, \"1.0\", only: :dev}, {:l#{rem(i, n) + 1}, \"1.0\"}]"
        {"apps/a#{i}/mix.exs", "def project, do: [app: :a#{i}, version: \"1\", deps: #{deps}]"}
      end

    files = Map.put(mix, "mix.lock", "%{" <> Enum.join(lock, ",\n") <> "}")
    items = for key <- Map.keys(files), do: %{key: key}

    apps =
      for i <- 1..n do
        element =
          SdmapSdk.Element.new("library", "app", "path:lib/a#{i}",
            attributes: %{"version" => "1"}
          )

        %{name: "a#{i}", otp?: false, element: element}
      end

    input = %{
      sources: [%{id: "code", type: "source_code", items: items}],
      read: fn "code", key -> {:ok, files[key]} end
    }

    {input, apps}
  end

  test "reads the project and adds its libraries in a time that grows with them" do
    run = fn {input, apps} ->
      {project, []} = Project.read(input)
      Libraries.add(apps, project, %{source: "app", artifact: "artifact:1", release: nil})
    end

    modules = [Libraries, Project, Project.MixFile, Project.Package, Enum, Map, MapSet]
    count = fn n -> CallCount.total(modules, fn -> run.(project(n)) end) end

    assert %{elements: elements, diagnostics: []} = run.(project(50))
    assert length(elements) == 50
    {n, double} = {count.(200), count.(400)}
    assert double < 2.2 * n, "#{n} calls for 200, #{double} for 400"
  end
end
