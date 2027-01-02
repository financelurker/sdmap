# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapNpm.Connector

  doctest SdmapNpm.Json

  @moduletag :tmp_dir

  defp write(dir, files) do
    for {path, content} <- files do
      file = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, if(is_binary(content), do: content, else: JSON.encode!(content)))
    end
  end

  defp acquire(dir, options \\ %{}, source \\ []) do
    fields = [id: "app", type: "npm", mode: :refreshed, base_dir: dir]
    options = Map.merge(%{"path" => "."}, options)
    Connector.acquire(struct!(SdmapSdk.Source, fields ++ source ++ [options: options]))
  end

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
          "build" => %{"options" => %{"project" => "projects/ui/ng-package.json"}}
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
      ".angular/cache.js" => "",
      ".env" => "SECRET=1"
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

    assert %{"kind" => "library", "main" => ["projects/ui/src/public-api.ts"]} = ui

    {:ok, asked} = acquire(dir, %{"configuration" => "test"})
    assert [%{"main" => ["src/main.test.ts" | _], "replaced" => replaced}, _] = projects(asked)
    assert replaced == %{}

    {:ok, unknown} = acquire(dir, %{"configuration" => "staging"})
    assert :unknown_configuration in codes(unknown)
  end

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
