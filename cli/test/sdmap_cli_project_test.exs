# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliProjectTest do
  # Changes the environment and the current folder of the VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCli.Dirs

  @fixture Path.expand("../../plugins/jar/test/fixtures/sample-app/sample-app.jar", __DIR__)
  @variables ~w(HOME XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR)

  @moduletag :tmp_dir

  setup do
    saved = Map.new(@variables, &{&1, System.get_env(&1)})
    cwd = File.cwd!()

    on_exit(fn ->
      File.cd!(cwd)

      for {name, value} <- saved,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)
  end

  describe "the folders" do
    test "follow XDG on Linux, with defaults for unset, empty and relative variables" do
      env = %{"HOME" => "/home/u", "XDG_CACHE_HOME" => "", "XDG_DATA_HOME" => "data"}

      assert {:ok,
              %Dirs{
                config: "/home/u/.config/sdmap",
                cache: "/home/u/.cache/sdmap",
                data: "/home/u/.local/share/sdmap",
                state: "/home/u/.local/state/sdmap",
                log: "/home/u/.local/state/sdmap",
                runtime: "/home/u/.local/state/sdmap"
              }} = Dirs.resolve(env, :linux)

      env = %{
        "HOME" => "/home/u",
        "XDG_CONFIG_HOME" => "/c",
        "XDG_CACHE_HOME" => "/k/",
        "XDG_DATA_HOME" => "/d",
        "XDG_STATE_HOME" => "/s"
      }

      assert {:ok,
              %Dirs{
                config: "/c/sdmap",
                cache: "/k/sdmap",
                data: "/d/sdmap",
                state: "/s/sdmap",
                log: "/s/sdmap",
                runtime: "/s/sdmap"
              }} = Dirs.resolve(env, :linux)
    end

    test "follow macOS there, but keep the configuration in ~/.config" do
      env = %{"HOME" => "/Users/u", "TMPDIR" => "/var/folders/xy/T/"}

      assert {:ok,
              %Dirs{
                config: "/Users/u/.config/sdmap",
                cache: "/Users/u/Library/Caches/sdmap",
                data: "/Users/u/Library/Application Support/sdmap",
                state: "/Users/u/Library/Application Support/sdmap",
                log: "/Users/u/Library/Logs/sdmap",
                runtime: "/var/folders/xy/T/sdmap"
              }} = Dirs.resolve(env, :darwin)

      assert {:ok, %Dirs{cache: "/k/sdmap", log: "/s/sdmap"}} =
               Dirs.resolve(
                 Map.merge(env, %{"XDG_CACHE_HOME" => "/k", "XDG_STATE_HOME" => "/s"}),
                 :darwin
               )
    end

    test "take the runtime folder only if only its owner can enter it", %{tmp_dir: dir} do
      runtime = Path.join(dir, "run")
      File.mkdir_p!(runtime)
      env = %{"HOME" => dir, "XDG_RUNTIME_DIR" => runtime}

      File.chmod!(runtime, 0o700)
      assert {:ok, %Dirs{runtime: ^runtime <> "/sdmap"}} = Dirs.resolve(env, :linux)

      File.chmod!(runtime, 0o755)
      state = Path.join(dir, ".local/state/sdmap")
      assert {:ok, %Dirs{runtime: ^state}} = Dirs.resolve(env, :linux)

      env = %{env | "XDG_RUNTIME_DIR" => Path.join(dir, "missing")}
      assert {:ok, %Dirs{runtime: ^state}} = Dirs.resolve(env, :linux)
    end

    test "need an absolute HOME" do
      assert {:error, "HOME is not an absolute path" <> _} = Dirs.resolve(%{}, :linux)
      assert {:error, _} = Dirs.resolve(%{"HOME" => "home"}, :linux)
    end
  end

  # A home folder in `dir` and the sample app as project `app` in
  # `dir/src/app`, with a configuration that names no snapshot and no output
  # paths.
  defp add_project(dir, config \\ %{}) do
    home = Path.join(dir, "home")
    root = Path.join(dir, "src/app")
    File.mkdir_p!(Path.join(root, "lib/deep"))
    File.cp!(@fixture, Path.join(root, "app.jar"))

    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", home)

    config_dir = Path.join(home, ".config/sdmap")
    File.mkdir_p!(Path.join(config_dir, "projects"))

    File.write!(
      Path.join(config_dir, "config.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "projects" => [%{"name" => "app", "path" => root}]
      })
    )

    doc =
      Map.merge(
        %{
          "config_version" => "0.1.0",
          "name" => "Sample app",
          "sources" => [
            %{
              "id" => "app",
              "type" => "jar",
              "mode" => "refreshed",
              "options" => %{"path" => "app.jar"}
            }
          ],
          "outputs" => [%{"type" => "json"}]
        },
        config
      )

    File.write!(Path.join(config_dir, "projects/app.json"), JSON.encode!(doc))
    {home, root}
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

  defp files(dir) do
    for path <- Path.wildcard(Path.join(dir, "**/*"), match_dot: true),
        File.regular?(path),
        do: Path.relative_to(path, dir)
  end

  # The map without the snapshot ids, which depend on the time of acquire.
  defp masked_map(file) do
    file
    |> File.read!()
    |> JSON.decode!()
    |> update_in(["sources"], &Enum.map(&1, fn s -> %{s | "snapshot" => "(masked)"} end))
  end

  test "a project of SDMap runs from any of its folders and keeps its files out of it",
       %{tmp_dir: dir} do
    {home, root} = add_project(dir)
    File.cd!(Path.join(root, "lib/deep"))

    assert {0, "", _err} = run(["run"])

    # The project folder holds only what it held before.
    assert Enum.sort(files(root)) == ["app.jar"]

    assert "manifest.json" in files(Path.join(home, ".local/state/sdmap/app/snapshot"))
    assert Enum.any?(files(Path.join(home, ".cache/sdmap/app")), &(&1 =~ ~r/^map-.*\.bin$/))
    map = Path.join(home, ".local/share/sdmap/app/json/map.json")
    assert File.exists?(map)

    assert {0, out, ""} = run(["query", "find", "OwnerController"])
    assert out =~ "OwnerController"

    # The same map as from a configuration in the project folder.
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
        "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
      })
    )

    assert {0, "", _} = run(["run", "--config", Path.join(root, "sdmap.json")])
    assert masked_map(map) == masked_map(Path.join(root, "sdmap/json/map.json"))
    File.rm_rf!(Path.join(root, "sdmap"))
    File.rm!(Path.join(root, "sdmap.json"))

    # clean leaves the folders of SDMap as they were before the first run.
    assert {0, "removed " <> _, _} = run(["clean"])
    assert files(Path.join(home, ".local/share/sdmap")) == []
    assert files(Path.join(home, ".cache/sdmap")) == []
    refute File.exists?(Path.join(home, ".local/state/sdmap/app/snapshot"))
    refute File.exists?(Path.join(home, ".local/share/sdmap/app"))
  end

  test "an output with a path and the snapshot may stay in the project folder", %{tmp_dir: dir} do
    {home, root} =
      add_project(dir, %{
        "snapshot" => "release/snapshot",
        "outputs" => [%{"type" => "json"}, %{"type" => "json", "path" => "docs/map"}]
      })

    File.cd!(root)
    assert {0, "", _} = run(["run"])
    assert "manifest.json" in files(Path.join(root, "release/snapshot"))
    assert File.exists?(Path.join(root, "docs/map/map.json"))
    assert File.exists?(Path.join(home, ".local/share/sdmap/app/json/map.json"))
  end

  test "two outputs of one type need a path", %{tmp_dir: dir} do
    {_home, root} = add_project(dir, %{"outputs" => [%{"type" => "json"}, %{"type" => "json"}]})
    File.cd!(root)

    assert {2, "", err} = run(["build"])

    assert err =~
             "error[invalid_config] /outputs/1/path: is required for a second output of type json"
  end

  test "sdmap.json is found in the folder or above it", %{tmp_dir: dir} do
    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", Path.join(dir, "home"))
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    File.write!(
      Path.join(dir, "sdmap.json"),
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
        "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
      })
    )

    File.mkdir_p!(Path.join(dir, "a/b"))
    File.cd!(Path.join(dir, "a/b"))
    assert {0, "", _} = run(["run"])
    assert File.exists?(Path.join(dir, "sdmap/json/map.json"))
    assert File.exists?(Path.join(dir, "sdmap/cache"))
  end

  test "without a project, a command says so", %{tmp_dir: dir} do
    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", Path.join(dir, "home"))
    File.cd!(dir)

    assert {2, "", err} = run(["build"])
    assert err =~ "error: no project of SDMap holds this folder"
    assert err =~ "[no_project]"
  end

  test "a configuration among the projects needs its folder", %{tmp_dir: dir} do
    {home, _root} = add_project(dir)
    File.write!(Path.join(home, ".config/sdmap/config.json"), ~s({"config_version": "0.1.0"}))
    config = Path.join(home, ".config/sdmap/projects/app.json")

    assert {2, "", err} = run(["build", "--config", config])
    assert err =~ "error[unknown_project] the project app has no folder in "
  end
end
