# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapNpm.TestHelper, only: [write: 2, analyze: 1]

  alias SdmapNpm.Analyzer

  @moduletag :tmp_dir

  defp package(version, more \\ %{}),
    do: Map.merge(%{"version" => version, "license" => "MIT"}, more)

  @build %{"architect" => %{"build" => %{"options" => %{"browser" => "src/main.ts"}}}}

  defp shop(dir, more \\ %{}) do
    write(
      dir,
      Map.merge(
        %{
          "angular.json" => %{"projects" => %{"shop" => Map.put(@build, "root", "")}},
          "package.json" => %{
            "name" => "shop",
            "version" => "1.2.0",
            "scripts" => %{"deploy" => "ng build && ./upload.sh", "broken" => 1.5},
            "dependencies" => %{"rxjs" => "^7.0.0"},
            "devDependencies" => %{"karma" => "^6.0.0", "tslib" => "^2.0.0"},
            "optionalDependencies" => %{"fsevents" => "^2.0.0"}
          },
          "package-lock.json" => %{
            "lockfileVersion" => 3,
            "packages" => %{
              "" => %{"name" => "shop"},
              "node_modules/rxjs" =>
                package("7.8.2", %{"dependencies" => %{"tslib" => "^2.1.0"}}),
              "node_modules/tslib" => package("2.8.1"),
              "node_modules/karma" =>
                package("6.4.0", %{"dependencies" => %{"tslib" => "1.0.0"}}),
              "node_modules/karma/node_modules/tslib" => package("1.0.0")
            }
          },
          "src/main.ts" => ""
        },
        more
      )
    )
  end

  defp named(contribution), do: Map.new(contribution.elements, &{&1.name, &1})

  defp links(contribution) do
    names = Map.new(contribution.elements, &{&1.id, &1.name})
    for l <- contribution.links, into: %{}, do: {{names[l.from], names[l.to]}, l.attributes}
  end

  @tag catalog: [{"package.json", ["dependencies", "name, version, license"]}]
  test "links the packages in the versions of the lock file", %{tmp_dir: dir} do
    shop(dir)
    found = analyze(dir)

    assert links(found) == %{
             {"shop 1.2.0", "rxjs 7.8.2"} => %{"scope" => "runtime"},
             {"shop 1.2.0", "karma 6.4.0"} => %{"scope" => "development"},
             {"shop 1.2.0", "tslib 2.8.1"} => %{"scope" => "development"},
             {"rxjs 7.8.2", "tslib 2.8.1"} => %{"scope" => "runtime"},
             {"karma 6.4.0", "tslib 1.0.0"} => %{"scope" => "runtime"}
           }

    assert found.diagnostics == []
  end

  @tag catalog: [{"package.json", ["optionalDependencies, peerDependencies"]}]
  test "tells what has to be there and what may be", %{tmp_dir: dir} do
    lock = %{"node_modules/a" => package("1.0.0"), "node_modules/b" => package("2.0.0")}

    shop(dir, %{
      "package.json" => %{
        "name" => "shop",
        "peerDependencies" => %{"a" => "1"},
        "optionalDependencies" => %{"b" => "2"}
      },
      "package-lock.json" => %{"lockfileVersion" => 3, "packages" => lock}
    })

    links = dir |> analyze() |> links()
    assert links[{"shop", "a 1.0.0"}]["scope"] == "peer"
    assert links[{"shop", "b 2.0.0"}] == %{"scope" => "runtime", "optional" => true}
  end

  @tag catalog: [{"package.json", ["devDependencies"]}]
  test "marks what only development needs", %{tmp_dir: dir} do
    shop(dir)
    libraries = dir |> analyze() |> named()

    assert libraries["karma 6.4.0"].attributes["development"]
    assert libraries["tslib 1.0.0"].attributes["development"]

    # rxjs needs it too.
    assert libraries["tslib 2.8.1"].attributes == %{
             "bundled" => false,
             "licenses" => [%{"name" => "MIT"}],
             "purl" => "pkg:npm/tslib@2.8.1",
             "version" => "2.8.1"
           }
  end

  @tag catalog: [{"package.json", ~w(scripts)}]
  test "says how the application is built", %{tmp_dir: dir} do
    shop(dir)
    found = analyze(dir)
    artifact = named(found)["shop 1.2.0"]

    assert artifact.attributes["npm"] == %{
             "defined_in" => "angular.json",
             "kind" => "application",
             "main" => ["src/main.ts"],
             "package" => "package.json",
             "scripts" => %{"deploy" => "ng build && ./upload.sh"}
           }
  end

  test "without a lock file, packages have no version", %{tmp_dir: dir} do
    shop(dir)
    File.rm!(Path.join(dir, "package-lock.json"))
    found = analyze(dir)

    assert found |> named() |> Map.keys() |> Enum.sort() ==
             ["karma", "rxjs", "shop 1.2.0", "tslib"]

    assert named(found)["rxjs"].attributes == %{"bundled" => false, "purl" => "pkg:npm/rxjs"}
    assert found.diagnostics == []
  end

  test "names the packages that the lock file does not know", %{tmp_dir: dir} do
    shop(dir, %{"package-lock.json" => %{"lockfileVersion" => 3, "packages" => %{}}})
    assert [%{code: :unknown_version, message: message}] = analyze(dir).diagnostics
    assert message =~ "karma, rxjs, tslib"

    shop(dir, %{"package-lock.json" => "broken"})
    assert [%{code: :invalid_lock_file}] = analyze(dir).diagnostics
  end

  test "an address is no version", %{tmp_dir: dir} do
    shop(dir, %{
      "package-lock.json" => %{
        "lockfileVersion" => 1,
        "dependencies" => %{"rxjs" => %{"version" => "git+https://host/rxjs.git"}}
      }
    })

    assert named(analyze(dir))["rxjs"].attributes["version"] == nil
  end

  test "links the projects of a workspace to each other", %{tmp_dir: dir} do
    write(dir, %{
      "package.json" => %{"name" => "root", "workspaces" => ["packages/*"]},
      "packages/a/package.json" => %{"name" => "a", "dependencies" => %{"b" => "1.0.0"}},
      "packages/b/package.json" => %{"name" => "b", "version" => "1.0.0"},
      "yarn.lock" => "# yarn lockfile v1\n"
    })

    found = analyze(dir)
    assert links(found) == %{{"a", "b 1.0.0"} => %{"scope" => "runtime"}}
    assert named(found)["root"].attributes["npm"]["kind"] == "workspace"
  end

  test "the workspace holds each package once, and what the root asks for", %{tmp_dir: dir} do
    project = &%{"name" => &1, "dependencies" => %{"rxjs" => "^7.0.0"}}

    shop(dir, %{
      "angular.json" => %{},
      "packages/a/package.json" => project.("a"),
      "packages/b/package.json" => project.("b")
    })

    found = analyze(dir)

    assert for(%{type: "library"} = e <- found.elements, do: {e.name, e.source}) |> Enum.sort() ==
             for(
               name <- ["karma 6.4.0", "rxjs 7.8.2", "tslib 1.0.0", "tslib 2.8.1"],
               do: {name, "app"}
             )

    assert %{
             {"a", "rxjs 7.8.2"} => %{"scope" => "runtime"},
             {"b", "rxjs 7.8.2"} => %{"scope" => "runtime"},
             {"shop 1.2.0", "karma 6.4.0"} => %{"scope" => "development"}
           } = links(found)
  end

  test "the workspace holds the packages also if the root is one of the projects", %{tmp_dir: dir} do
    shop(dir, %{
      "angular.json" => %{
        "projects" => %{
          "shop" => Map.put(@build, "root", ""),
          "web" => Map.put(@build, "root", "w")
        }
      },
      "w/package.json" => %{"name" => "web"}
    })

    found = analyze(dir)
    sources = for %{type: "library"} = e <- found.elements, uniq: true, do: e.source
    assert sources == ["app"]
    assert length(links(found) |> Map.keys()) == 5
  end

  test "does not guess which project needs what of a shared package.json", %{tmp_dir: dir} do
    projects = %{
      "web" => Map.put(@build, "root", "apps/web"),
      "admin" => Map.put(@build, "root", "apps/admin")
    }

    shop(dir, %{"angular.json" => %{"projects" => projects}})
    found = analyze(dir)

    # The workspace asks for them.
    assert found.links != []
    workspace = named(found)["shop 1.2.0"]
    assert workspace.attributes["npm"]["kind"] == "workspace"
    apps = for e <- found.elements, e.type == "artifact", e != workspace, do: e.id
    assert length(apps) == 2
    refute Enum.any?(found.links, &(&1.from in apps))
    assert found.diagnostics == []
  end

  test "gives the same result twice", %{tmp_dir: dir} do
    shop(dir)
    assert analyze(dir) == analyze(dir)
  end

  test "knows no packages of code that comes from source maps", %{tmp_dir: dir} do
    write(dir, %{"a.js.map" => %{"sources" => ["a.ts"], "sourcesContent" => [""]}})
    assert %{elements: [artifact], links: [], diagnostics: []} = analyze(dir)
    assert artifact.attributes == %{"npm" => %{"kind" => "application"}}
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Analyzer.validate_options(%{"x" => 1})
  end
end
