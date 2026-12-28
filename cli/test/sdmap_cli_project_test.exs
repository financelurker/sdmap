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

  test "a map runs by its name from any folder and keeps its files out of the project",
       %{tmp_dir: dir} do
    {home, root} = add_project(dir)
    File.cd!(dir)

    assert {0, "", _err} = run(["run", "app"])

    # The project folder holds only what it held before.
    assert Enum.sort(files(root)) == ["app.jar"]

    assert "manifest.json" in files(Path.join(home, ".local/state/sdmap/app/snapshot"))
    assert Enum.any?(files(Path.join(home, ".cache/sdmap/app")), &(&1 =~ ~r/^map-.*\.bin$/))
    map = Path.join(home, ".local/share/sdmap/app/json/map.json")
    assert File.exists?(map)

    File.cd!(Path.join(root, "lib/deep"))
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
    File.cd!(dir)
    assert {0, "removed " <> _, _} = run(["clean", "app"])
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
    assert {0, "", _} = run(["run", "app"])
    assert "manifest.json" in files(Path.join(root, "release/snapshot"))
    assert File.exists?(Path.join(root, "docs/map/map.json"))
    assert File.exists?(Path.join(home, ".local/share/sdmap/app/json/map.json"))
  end

  test "two outputs of one type need a path", %{tmp_dir: dir} do
    {_home, root} = add_project(dir, %{"outputs" => [%{"type" => "json"}, %{"type" => "json"}]})
    File.cd!(root)

    assert {2, "", err} = run(["build", "app"])

    assert err =~
             "error[invalid_config] /outputs/1/path: is required for a second output of type json"
  end

  test "sdmap.json is no longer read, and says so", %{tmp_dir: dir} do
    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", Path.join(dir, "home"))
    File.write!(Path.join(dir, "sdmap.json"), "{}")
    File.mkdir_p!(Path.join(dir, "a/b"))
    File.cd!(Path.join(dir, "a/b"))

    assert {2, "", err} = run(["query", "find", "x"])
    assert err =~ "error: SDMap no longer reads sdmap.json by itself"
    assert err =~ "[not_added]"
  end

  test "acquire, build, run and clean need names or --all, even in the project",
       %{tmp_dir: dir} do
    {_home, root} = add_project(dir)
    File.cd!(root)

    for command <- ["acquire", "build", "run", "clean"] do
      assert {2, "", err} = run([command])
      assert err =~ "#{command} needs the names of maps, or --all (sdmap ls lists them)"
    end

    assert {2, "", err} = run(["run", "app", "--all"])
    assert err =~ "name maps or pass --all, not both"
    assert {2, "", err} = run(["run", "app", "--config", "x.json"])
    assert err =~ "--config names the map itself"

    assert {2, "", err} = run(["build", "app", "nope"])
    assert err =~ "error: no map is called nope; the maps are app"
    assert err =~ "[unknown_map]"
    # Nothing ran: the known name before it neither.
    refute File.exists?(Path.join(dir, "home/.cache/sdmap/app"))
  end

  test "--all works on every map, by name, and ls lists them", %{tmp_dir: dir} do
    {home, root} = add_project(dir, %{"outputs" => [%{"type" => "json"}, %{"type" => "webmap"}]})
    # A second map, of another folder.
    other = Path.join(dir, "src/aaa")
    File.mkdir_p!(other)
    File.cp!(Path.join(root, "app.jar"), Path.join(other, "app.jar"))
    config = Path.join(home, ".config/sdmap")
    File.cp!(Path.join(config, "projects/app.json"), Path.join(config, "projects/aaa.json"))

    File.write!(
      Path.join(config, "config.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "projects" => [%{"name" => "aaa", "path" => other}, %{"name" => "app", "path" => root}]
      })
    )

    File.cd!(dir)
    assert {0, "no maps" <> _, ""} = with_home(Path.join(dir, "empty"), fn -> run(["ls"]) end)

    assert {0, "", "note: no maps yet" <> _} =
             with_home(Path.join(dir, "empty"), fn -> run(["run", "--all"]) end)

    assert {0, ls, ""} = run(["ls"])

    assert [header, "aaa " <> _, "app " <> _] = String.split(ls, "\n", trim: true)
    assert header =~ ~r/^NAME +FOLDER +BUILT +WEB MAP$/

    assert {0, "", err} = run(["run", "--all"])
    assert [_, _] = Regex.scan(~r/^== (aaa|app)$/m, err)
    assert err =~ ~r/== aaa.*== app/s

    assert {0, ls, ""} = run(["ls"])
    webmap = Path.join(home, ".local/share/sdmap/app/webmap/index.html")

    assert ls =~
             ~r/^app +#{Regex.escape(root)} +\d{4}-\d\d-\d\d \d\d:\d\d +~\/\.local\/share\/sdmap\/app\/webmap\/index\.html$/m

    assert {0, json, ""} = run(["ls", "--format", "json"])

    assert %{
             "maps" => [
               %{"name" => "aaa"},
               %{"name" => "app", "folder" => ^root, "webmap" => ^webmap}
             ]
           } =
             JSON.decode!(json)

    assert {0, out, ""} = run(["open", "app", "--print"])
    assert out == webmap <> "\n"

    assert {0, removed, "== aaa\n== app\n"} = run(["clean", "--all"])
    assert [_, _] = String.split(removed, "\n", trim: true)
    assert {2, "", err} = run(["open", "app"])
    assert err =~ "error: the web map is not built yet; sdmap run app builds it"
  end

  test "open opens the web map with the browser of $BROWSER", %{tmp_dir: dir} do
    {home, _root} = add_project(dir, %{"outputs" => [%{"type" => "webmap"}]})
    File.cd!(dir)
    assert {0, "", _} = run(["run", "app"])

    browser = Path.join(dir, "browser")
    opened = Path.join(dir, "opened")
    File.write!(browser, "#!/bin/sh\nprintf '%s' \"$1\" > '#{opened}'\n")
    File.chmod!(browser, 0o755)
    System.put_env("BROWSER", "no-such-browser:" <> browser)

    try do
      assert {0, "", ""} = run(["open", "app"])
    after
      System.delete_env("BROWSER")
    end

    assert File.read!(opened) == Path.join(home, ".local/share/sdmap/app/webmap/index.html")

    assert {2, "", err} = run(["open"])
    assert err =~ "open takes the name of a map"
    assert {2, "", err} = run(["open", "app", "app"])
    assert err =~ "open takes one map: app"
  end

  test "open says when a map has no web map", %{tmp_dir: dir} do
    add_project(dir)
    assert {2, "", err} = run(["open", "app"])
    assert err =~ "error: the map has no output of type webmap"
  end

  defp with_home(home, fun) do
    previous = System.get_env("HOME")
    System.put_env("HOME", home)

    try do
      fun.()
    after
      System.put_env("HOME", previous)
    end
  end

  test "without a project, a command says so", %{tmp_dir: dir} do
    for name <- @variables, do: System.delete_env(name)
    System.put_env("HOME", Path.join(dir, "home"))
    File.cd!(dir)

    assert {2, "", err} = run(["query", "find", "x"])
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
