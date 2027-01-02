# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliSetupTest do
  # Changes the environment and the current folder of the VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCli.Setup

  @fixture Path.expand("../../plugins/jar/test/fixtures/sample-app/sample-app.jar", __DIR__)
  @variables ~w(HOME XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR)

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    saved = Map.new(@variables, &{&1, System.get_env(&1)})
    cwd = File.cwd!()

    on_exit(fn ->
      File.cd!(cwd)

      for {name, value} <- saved,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)

    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", Path.join(dir, "home"))
    {:ok, config: Path.join(dir, "home/.config/sdmap")}
  end

  defp run(args) do
    parent = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(parent, {:code, SdmapCli.run(args)}) end)
        send(parent, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    {code, stdout, stderr}
  end

  defp read(file), do: file |> File.read!() |> JSON.decode!()

  defp folder(dir, name) do
    root = Path.join([dir, "src", name])
    File.mkdir_p!(root)
    root
  end

  defp maven(root, artifact) do
    File.write!(
      Path.join(root, "pom.xml"),
      "<project><groupId>g</groupId><artifactId>#{artifact}</artifactId><version>1</version></project>"
    )
  end

  test "adds a Maven project that SDMap finds, and acquires it by its name",
       %{tmp_dir: dir, config: config} do
    root = folder(dir, "checkout")
    maven(root, "Shop_Service")
    File.mkdir_p!(Path.join(root, "src/main/java"))
    File.cd!(root)

    assert {0, out, ""} = run(["add"])
    assert out =~ "added project shop-service: #{root}"
    assert out =~ "source maven: maven ."

    assert read(Path.join(config, "config.json")) == %{
             "config_version" => "0.1.0",
             "projects" => [%{"name" => "shop-service", "path" => root}]
           }

    assert read(Path.join(config, "projects/shop-service.json")) == %{
             "config_version" => "0.1.0",
             "name" => "shop-service",
             "services" => %{"grpc" => ["shop-service"], "http" => ["shop-service"]},
             "sources" => [
               %{
                 "id" => "maven",
                 "type" => "maven",
                 "mode" => "refreshed",
                 "options" => %{"path" => "."}
               }
             ],
             "outputs" => [%{"type" => "webmap"}]
           }

    # Canonical JSON: the same project gives the same bytes.
    assert File.read!(Path.join(config, "config.json")) =~ ~r/\A\{"config_version"/

    assert {2, "", err} = run(["add", root])
    assert err =~ "is already the project shop-service"

    File.cd!(dir)
    assert {0, _, _} = run(["acquire", "shop-service"])
    assert File.ls!(root) |> Enum.sort() == ~w(pom.xml src)
  end

  test "adds an Angular workspace and shows its applications and packages", %{tmp_dir: dir} do
    root = folder(dir, "shop")
    project = %{"root" => "", "architect" => %{"build" => %{}}}

    for {file, content} <- %{
          "angular.json" => %{"projects" => %{"web" => project}},
          "package.json" => %{"name" => "shop", "dependencies" => %{"rxjs" => "^7.0.0"}},
          "package-lock.json" => %{
            "lockfileVersion" => 3,
            "packages" => %{"node_modules/rxjs" => %{"version" => "7.8.1"}}
          }
        },
        do: File.write!(Path.join(root, file), JSON.encode!(content))

    File.cd!(root)
    assert {0, out, ""} = run(["add"])
    assert out =~ "source npm: npm ."
    assert {0, _, _} = run(["run", "shop"])
    assert {0, found, _} = run(["query", "find", "rxjs"])
    assert found =~ "pkg:npm/rxjs@7.8.1"
  end

  test "takes over sdmap.json without the old default paths", %{tmp_dir: dir, config: config} do
    root = folder(dir, "app")
    File.cp!(@fixture, Path.join(root, "app.jar"))

    File.write!(
      Path.join(root, "sdmap.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Sample app",
        "snapshot" => "sdmap/snapshot",
        "sources" => [
          %{
            "id" => "app",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "app.jar"}
          }
        ],
        "outputs" => [
          %{"type" => "json", "path" => "sdmap/out/map.json"},
          %{"type" => "mermaid", "path" => "docs/map"}
        ]
      })
    )

    assert {0, out, ""} = run(["add", root, "--name", "sample"])
    assert out =~ "added project sample"

    doc = read(Path.join(config, "projects/sample.json"))
    refute Map.has_key?(doc, "snapshot")
    assert doc["name"] == "Sample app"
    assert doc["outputs"] == [%{"type" => "json"}, %{"type" => "mermaid", "path" => "docs/map"}]

    File.cd!(root)
    assert {0, "", _} = run(["run", "--config", Path.join(config, "projects/sample.json")])
    assert File.exists?(Path.join(dir, "home/.local/share/sdmap/sample/json"))
  end

  test "notes a map that another project's old output folder holds", %{tmp_dir: dir} do
    root = folder(dir, "web")

    File.write!(
      Path.join(root, "sdmap.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Web",
        "sources" => [
          %{
            "id" => "lib",
            "type" => "sdmap",
            "mode" => "refreshed",
            "options" => %{"path" => "../lib/sdmap/out/map.json"}
          }
        ],
        "outputs" => [%{"type" => "json"}]
      })
    )

    assert {0, out, ""} = run(["add", root])
    assert out =~ "note: source lib reads ../lib/sdmap/out/map.json"
  end

  test "adds a release with the source code it was built from", %{tmp_dir: dir, config: config} do
    root = folder(dir, "checkout")
    release = Path.join(root, "_build/prod/rel/sample")
    File.mkdir_p!(Path.dirname(release))
    fixture = Path.expand("../../plugins/beam/test/fixtures/sample-release", __DIR__)
    File.cp_r!(Path.join(fixture, "release"), release)
    File.cp_r!(Path.join(fixture, "src/greeter/lib"), Path.join(root, "lib"))
    File.write!(Path.join(root, "mix.exs"), "")

    assert {0, out, ""} = run(["add", root])
    assert out =~ "added project sample: #{root}"

    assert %{
             "sources" => [
               %{
                 "type" => "otp_release",
                 "options" => %{"path" => "_build/prod/rel/sample"}
               },
               %{"type" => "source_code", "options" => %{"path" => "."}}
             ]
           } = read(Path.join(config, "projects/sample.json"))

    assert {0, _, _} = run(["run", "sample"])
    assert {0, out, _} = run(["query", "show", "Greeter.Store#save/2", "--map", "sample"])
    assert out =~ "Writes the greeting of a name."
    assert out =~ ~S(parameter_names = ["name","text"])
  end

  test "takes sources from --source and the name from the folder", %{tmp_dir: dir, config: config} do
    root = folder(dir, "My App")
    File.cp!(@fixture, Path.join(root, "app.jar"))

    assert {2, "", err} = run(["add", root])
    assert err =~ "found no project in #{root}"

    assert {2, "", err} = run(["add", root, "--source", "nope:app.jar"])
    assert err =~ "no source type nope; the types are "

    assert {2, "", err} = run(["add", root, "--source", "jar"])
    assert err =~ "--source takes TYPE:PATH"

    assert {0, _, ""} = run(["add", root, "--source", "jar:app.jar", "--source", "jar:app.jar"])

    assert %{"name" => "my-app", "sources" => [%{"id" => "jar-1"}, %{"id" => "jar-2"}]} =
             read(Path.join(config, "projects/my-app.json"))
  end

  test "refuses a name that another project has", %{tmp_dir: dir} do
    maven(folder(dir, "one"), "shop")
    maven(folder(dir, "two"), "shop")
    assert {0, _, ""} = run(["add", Path.join(dir, "src/one")])
    assert {2, "", err} = run(["add", Path.join(dir, "src/two")])
    assert err =~ "the name shop is the project in #{Path.join(dir, "src/one")}"
    assert {2, "", err} = run(["add", Path.join(dir, "src/two"), "--name", "Shop"])
    assert err =~ "--name takes lowercase letters"
    assert {0, _, ""} = run(["add", Path.join(dir, "src/two"), "--name", "shop-2"])
  end

  test "init writes the engine and keeps the projects", %{tmp_dir: dir, config: config} do
    maven(folder(dir, "shop"), "shop")
    assert {0, _, ""} = run(["add", Path.join(dir, "src/shop")])

    assert {0, out, ""} = run(["init", "--engine", "native"])
    assert out =~ "engine: native"
    assert %{"engine" => "native", "projects" => [_]} = read(Path.join(config, "config.json"))

    assert {2, "", err} = run(["init", "--engine", "lxc"])
    assert err =~ "unknown engine lxc"

    assert {2, _, err} = run(["init"])
    assert err =~ "init needs --engine"

    assert {0, _} = Setup.init(nil, fn _question -> "docker\n" end)
    assert %{"engine" => "docker"} = read(Path.join(config, "config.json"))
  end
end
