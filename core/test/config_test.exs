# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.ConfigTest do
  # Sets the application environment of :sdmap_core.
  use ExUnit.Case, async: false

  alias SdmapCore.Config

  @moduletag :tmp_dir

  # The locations that the test names in the process dictionary of the
  # caller, as the command line would name them.
  def locations(path), do: Process.get({__MODULE__, path}, {:ok, %{}})

  setup do
    Application.put_env(:sdmap_core, :locations, {__MODULE__, :locations})
    on_exit(fn -> Application.delete_env(:sdmap_core, :locations) end)
  end

  defp write(dir, doc) do
    path = Path.join(dir, "app.json")

    doc =
      Map.merge(
        %{
          "config_version" => "0.1.0",
          "name" => "App",
          "sources" => [%{"id" => "app", "type" => "jar", "mode" => "refreshed"}],
          "outputs" => [%{"type" => "json"}, %{"type" => "webmap", "path" => "docs/map"}]
        },
        doc
      )

    File.write!(path, JSON.encode!(doc))
    path
  end

  test "the locations place what the configuration leaves open", %{tmp_dir: dir} do
    path = write(dir, %{})

    locations = %{
      root: "/src/app",
      snapshot: "/state/sdmap/app/snapshot",
      cache: "/cache/sdmap/app",
      data: "/data/sdmap/app",
      state: "/log/sdmap/app",
      runtime: "/run/sdmap/app"
    }

    Process.put({__MODULE__, path}, {:ok, locations})

    assert {:ok, config} = Config.load(path)
    assert config.base_dir == "/src/app"
    assert [%{source: %{base_dir: "/src/app"}}] = config.sources
    assert config.snapshot_dir == "/state/sdmap/app/snapshot"
    assert config.cache_dir == "/cache/sdmap/app"
    assert Enum.map(config.outputs, & &1.dir) == ["/data/sdmap/app/json", "/src/app/docs/map"]
    assert config.state_dir == "/log/sdmap/app"
    assert config.runtime_dir == "/run/sdmap/app"

    assert config.clean_bounds ==
             [
               "/src/app",
               "/state/sdmap/app",
               "/cache/sdmap",
               "/data/sdmap",
               "/log/sdmap",
               "/run/sdmap"
             ]

    # What the configuration names stays in the project folder.
    path = write(dir, %{"snapshot" => "release/snapshot", "cache" => "tmp/cache"})
    Process.put({__MODULE__, path}, {:ok, locations})
    assert {:ok, config} = Config.load(path)
    assert config.snapshot_dir == "/src/app/release/snapshot"
    assert config.cache_dir == "/src/app/tmp/cache"
  end

  test "without locations, everything is in the folder of the configuration", %{tmp_dir: dir} do
    path =
      write(dir, %{
        "snapshot" => "sdmap/snapshot",
        "outputs" => [%{"type" => "json", "path" => "out"}]
      })

    assert {:ok, config} = Config.load(path)
    assert config.base_dir == dir
    assert config.cache_dir == Path.join(dir, "sdmap/cache")
    assert config.state_dir == config.cache_dir
    assert config.runtime_dir == config.cache_dir
    assert config.clean_bounds == [dir]

    path = write(dir, %{})
    assert {:error, errors} = Config.load(path)

    assert Enum.map(errors, &{&1.code, &1.message}) == [
             {:invalid_config, "/snapshot: is required"},
             {:invalid_config, "/outputs/0/path: is required"}
           ]
  end

  test "an error of the locations is an error of the configuration", %{tmp_dir: dir} do
    path = write(dir, %{})
    error = SdmapSdk.Diagnostic.error(:unknown_project, "no folder", %{})
    Process.put({__MODULE__, path}, {:error, [error]})
    assert Config.load(path) == {:error, [error]}
  end
end
