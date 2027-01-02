# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.ConnectorTest do
  use ExUnit.Case, async: true

  import SdmapNpm.TestHelper, only: [write: 2, acquire: 1, acquire: 2, acquire: 3]

  alias SdmapNpm.Connector

  doctest SdmapNpm.SourceMaps

  @moduletag :tmp_dir

  defp keys(items), do: items |> Enum.map(& &1.key) |> Enum.sort()
  defp codes(acquisition), do: Enum.map(acquisition.diagnostics, & &1.code)
  defp parts(acquisition), do: Map.new(acquisition.parts, &{&1.name, keys(&1.items)})

  defp projects(acquisition) do
    item = Enum.find(acquisition.items, &(&1.key == Connector.projects_key()))
    {:binary, json} = item.content
    JSON.decode!(json)["projects"]
  end

  @angular %{
    "projects" => %{
      "shop" => %{
        "projectType" => "application",
        "root" => "",
        "sourceRoot" => "src",
        "architect" => %{
          "build" => %{
            "options" => %{
              "browser" => "src/main.ts",
              "index" => "src/index.html",
              "polyfills" => ["zone.js", "src/polyfills.ts"],
              "tsConfig" => "tsconfig.app.json"
            },
            "configurations" => %{
              "production" => %{
                "fileReplacements" => [%{"replace" => "src/env.ts", "with" => "src/env.prod.ts"}]
              },
              "test" => %{"browser" => "src/main.test.ts"}
            },
            "defaultConfiguration" => "production"
          }
        }
      },
      "ui" => %{
        "projectType" => "library",
        "root" => "projects/ui",
        "sourceRoot" => "projects/ui/src",
        "architect" => %{
          "build" => %{
            "options" => %{
              "project" => "projects/ui/ng-package.json",
              "tsConfig" => "projects/ui/tsconfig.lib.json"
            }
          }
        }
      },
      "shop-e2e" => %{"root" => "e2e", "architect" => %{"e2e" => %{}}}
    }
  }

  defp workspace(dir) do
    write(dir, %{
      "package.json" => %{"name" => "shop"},
      "package-lock.json" => %{"lockfileVersion" => 3, "packages" => %{}},
      "angular.json" => @angular,
      "tsconfig.json" => "{ /* comment */ }",
      "src/main.ts" => "",
      "src/app/coverage/coverage.component.html" => "",
      "src/app/style.scss" => "",
      "projects/ui/src/public-api.ts" => "",
      "projects/ui/ng-package.json" => %{"lib" => %{"entryFile" => "src/public-api.ts"}},
      "shared/util.ts" => "",
      "shared/page.html" => "",
      "dist/main.js" => "",
      "node_modules/rxjs/index.js" => "",
      ".angular/cache.js" => ""
    })
  end

  test "gives each application and library its own code", %{tmp_dir: dir} do
    workspace(dir)
    assert {:ok, acquisition} = acquire(dir)

    assert parts(acquisition) == %{
             "shop" => ["src/app/coverage/coverage.component.html", "src/main.ts"],
             "ui" => ["projects/ui/src/public-api.ts"]
           }

    assert keys(acquisition.items) == [
             "angular.json",
             "package-lock.json",
             "package.json",
             "projects/ui/ng-package.json",
             "sdmap:projects.json",
             "shared/util.ts",
             "tsconfig.json"
           ]

    assert [%{code: :not_built, message: message}] = acquisition.diagnostics
    assert message =~ "shop-e2e"
  end

  @tag catalog: [
         {"angular.json",
          [
            "configurations",
            "defaultConfiguration",
            "projects, sourceRoot, root, projectType, prefix"
          ]},
         {"angular.json/application", ~w(polyfills fileReplacements)},
         {"angular.json/ng-packagr", ~w(project tsConfig)}
       ]
  test "describes the build that holds", %{tmp_dir: dir} do
    workspace(dir)
    {:ok, acquisition} = acquire(dir)
    assert [shop, ui] = projects(acquisition)

    assert %{
             "configuration" => "production",
             "index" => "src/index.html",
             "kind" => "application",
             "main" => ["src/main.ts", "src/polyfills.ts"],
             "replaced" => %{"src/env.ts" => "src/env.prod.ts"},
             "tsconfig" => "tsconfig.app.json"
           } = shop

    assert %{
             "kind" => "library",
             "main" => ["projects/ui/src/public-api.ts"],
             "tsconfig" => "projects/ui/tsconfig.lib.json"
           } = ui

    {:ok, asked} = acquire(dir, %{"configuration" => "test"})
    assert [%{"main" => ["src/main.test.ts" | _], "replaced" => replaced}, _] = projects(asked)
    assert replaced == %{}

    {:ok, unknown} = acquire(dir, %{"configuration" => "staging"})
    assert :unknown_configuration in codes(unknown)
  end

  # As `ng new` writes it: Angular 15 (16 alike), 17 (18 and 19 alike) and 22 (20 and 21 alike).
  for {version, builder, options} <- [
        {15, "@angular-devkit/build-angular:browser",
         %{"index" => "src/index.html", "main" => "src/main.ts", "polyfills" => ["zone.js"]}},
        {17, "@angular-devkit/build-angular:application",
         %{"index" => "src/index.html", "browser" => "src/main.ts", "polyfills" => ["zone.js"]}},
        {22, "@angular/build:application",
         %{
           "browser" => "src/main.ts",
           "server" => "src/main.ts",
           "ssr" => %{"entry" => "src/main.ts"}
         }},
        {22, "@angular/build:application", %{}}
      ] do
    @tag catalog: [
           {"angular.json/application", ~w(browser server ssr index)},
           {"index.html", ["name of the file"]}
         ]
    test "knows where the build of Angular #{version} starts: #{map_size(options)} options",
         %{tmp_dir: dir} do
      options = Map.put(unquote(Macro.escape(options)), "tsConfig", "tsconfig.app.json")
      build = %{"builder" => unquote(builder), "options" => options}

      write(dir, %{
        "package.json" => %{"name" => "web"},
        "src/main.ts" => "",
        "angular.json" => %{
          "projects" => %{
            "web" => %{"root" => "", "sourceRoot" => "src", "architect" => %{"build" => build}}
          }
        }
      })

      {:ok, acquisition} = acquire(dir)

      assert [%{"main" => ["src/main.ts"], "index" => "src/index.html"}] =
               projects(acquisition)
    end
  end

  @tag catalog: [{"angular.json/library", ~w(tsConfig)}]
  test "knows where the build of a library of Angular 22 starts", %{tmp_dir: dir} do
    options = %{"tsConfig" => "ui/tsconfig.json"}
    build = %{"builder" => "@angular/build:library", "options" => options}
    project = %{"projectType" => "library", "root" => "ui", "architect" => %{"build" => build}}

    main = fn exports ->
      write(dir, %{
        "package.json" => %{},
        "angular.json" => %{"projects" => %{"ui" => project}},
        "ui/package.json" => %{"name" => "ui", "exports" => exports}
      })

      {:ok, acquisition} = acquire(dir)
      assert [%{"tsconfig" => "ui/tsconfig.json"} = project] = projects(acquisition)
      project["main"]
    end

    assert main.("./src/public-api.ts") == ["ui/src/public-api.ts"]
    assert main.(%{"types" => "./a.d.ts", "default" => "./a.ts"}) == ["ui/a.ts"]

    assert main.(%{
             "." => ["./a.ts", "./b.ts"],
             "./testing" => %{"default" => "./testing/index.mts"},
             "./theme" => "./theme.scss",
             "./types" => "./types.d.ts"
           }) == ["ui/a.ts", "ui/testing/index.mts"]

    assert main.(7) == []
  end

  @tag catalog: [{"angular.json/application", ~w(scripts)}]
  test "starts with the scripts of the page too, those of packages aside", %{tmp_dir: dir} do
    scripts = [
      "src/a.js",
      %{"input" => "src/b.js"},
      "node_modules/c/c.js",
      "./node_modules/d.js",
      7
    ]

    build = %{"options" => %{"browser" => "src/main.ts", "scripts" => scripts}}

    write(dir, %{
      "package.json" => %{},
      "angular.json" => %{"projects" => %{"app" => %{"architect" => %{"build" => build}}}}
    })

    {:ok, acquisition} = acquire(dir)
    assert [%{"main" => ["src/main.ts", "src/a.js", "src/b.js"]}] = projects(acquisition)
  end

  @tag catalog: [{"nx.json, project.json", ["projects and targets"]}]
  test "reads the projects of an Nx workspace", %{tmp_dir: dir} do
    write(dir, %{
      "package.json" => %{"name" => "org"},
      "nx.json" => %{},
      "apps/web/project.json" => %{
        "name" => "web",
        "projectType" => "application",
        "sourceRoot" => "apps/web/src",
        "targets" => %{"build" => %{"options" => %{"main" => "{projectRoot}/src/main.ts"}}}
      },
      "apps/web/src/main.ts" => "",
      "libs/data/project.json" => %{"name" => "data", "projectType" => "library"},
      "libs/data/src/index.ts" => ""
    })

    {:ok, acquisition} = acquire(dir)

    assert parts(acquisition) == %{
             "data" => ["libs/data/src/index.ts"],
             "web" => ["apps/web/src/main.ts"]
           }

    assert ["apps/web/src/main.ts"] =
             acquisition |> projects() |> Enum.find(&(&1["name"] == "web")) |> Map.get("main")
  end

  @tag catalog: [{"package.json", ~w(workspaces)}]
  test "reads the packages of a workspace, and a folder that is one project", %{tmp_dir: dir} do
    write(dir, %{
      "many/package.json" => %{"name" => "root", "workspaces" => ["packages/*"]},
      "many/packages/a/package.json" => %{"name" => "@demo/a"},
      "many/packages/a/index.ts" => "",
      "one/package.json" => %{"name" => "one"},
      "one/index.js" => ""
    })

    {:ok, many} = acquire(dir, %{"path" => "many"})
    assert [%{"name" => "@demo/a", "kind" => "library", "part" => part}] = projects(many)
    assert part =~ ~r/\Ademo-a-[0-9a-f]{8}\z/
    assert parts(many) == %{part => ["packages/a/index.ts"]}

    {:ok, one} = acquire(dir, %{"path" => "one"})
    assert parts(one) == %{"one" => ["index.js"]}
    assert :missing_lock_file in codes(one)
  end

  test "follows no symbolic link", %{tmp_dir: dir} do
    write(dir, %{"outside/secret.ts" => "", "app/package.json" => %{"name" => "app"}})
    File.ln_s!("../outside", Path.join(dir, "app/linked"))
    File.ln_s!("../outside/secret.ts", Path.join(dir, "app/file.ts"))

    {:ok, acquisition} = acquire(dir, %{"path" => "app"})
    assert parts(acquisition) == %{"app" => []}
    assert %{message: message} = Enum.find(acquisition.diagnostics, &(&1.code == :symlink))
    assert message =~ "file.ts, linked"

    File.ln_s!("app", Path.join(dir, "link"))
    File.rm!(Path.join(dir, "app/package.json"))
    File.ln_s!("../outside/secret.ts", Path.join(dir, "app/package.json"))
    assert {:error, %{code: :not_an_npm_project}} = acquire(dir, %{"path" => "app"})
  end

  test "a broken file is a warning", %{tmp_dir: dir} do
    write(dir, %{
      "package.json" => %{"name" => "app"},
      "angular.json" => "{\"projects\": ",
      "src/a.ts" => ""
    })

    {:ok, acquisition} = acquire(dir)
    assert :invalid_file in codes(acquisition)
    assert parts(acquisition) == %{"app" => ["src/a.ts"]}
  end

  @tag catalog: [{"*.map", ~w(sourcesContent)}]
  test "takes the code out of the source maps of a build", %{tmp_dir: dir} do
    map = %{
      "sources" => [
        "webpack:///./src/a.ts",
        "webpack:///node_modules/x/b.js",
        "src/none.ts",
        "angular:script/global:scripts.js"
      ],
      "sourcesContent" => ["let a", "let b", nil, "let d"]
    }

    write(dir, %{
      "web/main.js" => "",
      "web/main.js.map" => map,
      "web/more.js.map" => %{"sections" => [%{"map" => %{map | "sources" => ["src/c.ts"]}}]},
      "web/broken.js.map" => "{",
      "empty/main.js" => ""
    })

    {:ok, acquisition} = acquire(dir, %{"path" => "web"})
    assert parts(acquisition) == %{"web" => ["src/a.ts", "src/c.ts"]}
    assert codes(acquisition) == [:from_source_maps, :unreadable]
    assert {:binary, "let a"} = hd(hd(acquisition.parts).items).content

    assert {:error, %{code: :not_an_npm_project}} = acquire(dir, %{"path" => "empty"})
    assert {:error, %{code: :not_an_npm_project}} = acquire(dir, %{"path" => "missing"})
  end

  test "checks the pinned revision", %{tmp_dir: dir} do
    workspace(dir)
    {:ok, acquisition} = acquire(dir)
    revision = SdmapSdk.Connector.revision(acquisition)
    pinned = &acquire(dir, %{}, mode: :pinned, revision: &1)

    assert pinned.(revision) == {:ok, acquisition}
    File.write!(Path.join(dir, "src/main.ts"), "x")
    assert {:error, %{code: :revision_mismatch}} = pinned.(revision)
  end

  test "detects a project that says how it is built", %{tmp_dir: dir} do
    assert Connector.detect(dir) == :none
    write(dir, %{"package.json" => %{"name" => "shop"}})
    assert Connector.detect(dir) == :none
    write(dir, %{"angular.json" => @angular})
    assert Connector.detect(dir) == {:ok, %{name: "shop", options: %{"path" => "."}}}
  end

  test "validates its options" do
    assert Connector.validate_options(%{"path" => ".", "configuration" => "production"}) == :ok

    assert {:error, [{"/configuration", _}, {"", _}, {"/x", _}]} =
             Connector.validate_options(%{"configuration" => 1, "x" => 1})
  end
end
