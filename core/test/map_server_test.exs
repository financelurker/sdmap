# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.MapServerTest do
  use ExUnit.Case, async: true

  import SdmCore.TestHelper

  alias SdmCore.{Build, Config, MapServer, Query}
  alias SdmCore.Query.Index

  @moduletag :tmp_dir

  defp acquired(dir, overrides \\ %{}) do
    path = write_config(dir, overrides)
    {:ok, _} = SdmCore.acquire(path, plugins(), now: now())
    path
  end

  defp more_items(dir) do
    {:ok, config} = dir |> Path.join("sdm.json") |> File.read!() |> JSON.decode()

    put_in(
      config,
      ["sources", Access.at(0), "options", "items", "x.W"],
      "x.Y"
    )
  end

  # Asks until the answer is not stale, as the new map loads in the background.
  defp await_fresh(server, tries \\ 100) do
    {:ok, answer} = MapServer.current(server)

    cond do
      not answer.stale -> answer
      tries == 0 -> flunk("the map server did not load the new map")
      true -> await_fresh_later(server, tries - 1)
    end
  end

  defp await_fresh_later(server, tries) do
    Process.sleep(20)
    await_fresh(server, tries)
  end

  test "the server loads the map once the cache has it and answers like the map", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    server = start_supervised!({MapServer, config: path, plugins: plugins()})

    # Nothing is built yet.
    assert {:error, [%{code: :no_map}]} = MapServer.current(server)
    assert %{state: :failed, name: nil} = MapServer.status(server)

    {:ok, built} = SdmCore.build(path, plugins())
    assert {:ok, %{stale: false, map: loaded}} = MapServer.current(server)
    assert loaded.map["name"] == built.map["name"]
    assert loaded.elements == length(built.map["elements"])
    assert %{state: :ready, stale: false, requests: 2} = MapServer.status(server)

    # At each level, the index answers like the filtered map.
    {:ok, config} = Config.load(path)
    {:ok, _config, cached} = SdmCore.build_map(path, plugins(), cache: :only)

    for {level, rank} <- Enum.with_index(config.levels) do
      {elements, links} = Build.visible(cached, config.levels, level)
      index = Index.at(loaded.index, rank)

      assert Query.find(index, "x", [], 10) == Query.find(elements, "x", [], 10)

      for element <- elements do
        assert Query.show(index, [], element.id) == Query.show(elements, links, element.id)
      end
    end
  end

  test "a changed configuration gives stale answers until the new map is built", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    {:ok, _} = SdmCore.build(path, plugins())
    server = start_supervised!({MapServer, config: path, plugins: plugins()})
    assert {:ok, %{stale: false, map: old}} = MapServer.current(server)

    File.write!(path, JSON.encode!(more_items(dir)))
    {:ok, _} = SdmCore.acquire(path, plugins(), now: now())

    # The old map still answers, marked stale.
    assert {:ok, %{stale: true, map: ^old}} = MapServer.current(server)
    assert %{stale: true, reloading: false, key: key} = MapServer.status(server)
    assert key == old.key

    # After the build, the server loads the new map in the background.
    {:ok, built} = SdmCore.build(path, plugins())
    new = await_fresh(server).map
    assert new.key != old.key
    assert new.elements == length(built.map["elements"])
    assert new.elements > old.elements
    assert %{stale: false, state: :ready} = MapServer.status(server)
  end
end
