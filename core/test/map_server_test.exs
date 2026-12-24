# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.MapServerTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.{MapServer, Query}
  alias SdmapCore.Query.Index

  @moduletag :tmp_dir

  defp acquired(dir, overrides \\ %{}) do
    path = write_config(dir, overrides)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    path
  end

  defp more_items(dir) do
    {:ok, config} = dir |> Path.join("sdmap.json") |> File.read!() |> JSON.decode()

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

    {:ok, built} = SdmapCore.build(path, plugins())
    assert {:ok, %{stale: false, map: loaded}} = MapServer.current(server)
    assert loaded.map["name"] == built.map["name"]
    assert loaded.elements == length(built.map["elements"])
    assert %{state: :ready, stale: false, requests: 2} = MapServer.status(server)

    # The index answers like the map's lists.
    {:ok, _config, cached} = SdmapCore.build_map(path, plugins(), cache: :only)
    assert Query.find(loaded.index, "x", [], 10) == Query.find(cached.elements, "x", [], 10)

    for element <- cached.elements do
      assert Query.show(loaded.index, [], element.id) ==
               Query.show(cached.elements, cached.links, element.id)
    end
  end

  test "a changed configuration gives stale answers until the new map is built", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    server = start_supervised!({MapServer, config: path, plugins: plugins()})
    assert {:ok, %{stale: false, map: old}} = MapServer.current(server)

    File.write!(path, JSON.encode!(more_items(dir)))
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())

    # The old map still answers, marked stale.
    assert {:ok, %{stale: true, map: ^old}} = MapServer.current(server)
    assert %{stale: true, key: key} = MapServer.status(server)
    assert key == old.key

    # After the build, the next question gets the new map, and the tables of
    # the old one are gone.
    {:ok, built} = SdmapCore.build(path, plugins())
    assert {:ok, %{stale: false, map: new}} = MapServer.current(server)
    assert :ets.info(old.index.table) == :undefined
    assert new.key != old.key
    assert new.elements == length(built.map["elements"])
    assert new.elements > old.elements
    assert %{stale: false, state: :ready} = MapServer.status(server)
  end

  test "lets go of the loaded map before it loads the new one", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    test = self()

    # The projection runs while the server loads.
    project = fn elements, links, _view ->
      send(test, {:loading, self()})

      receive do
        :go -> {elements, links}
        :fail -> raise "no"
      end
    end

    server = start_supervised!({MapServer, config: path, plugins: plugins(), project: project})
    ask = fn -> Task.async(fn -> MapServer.current(server) end) end

    release = fn message ->
      assert_receive {:loading, pid}, 5_000
      send(pid, message)
    end

    question = ask.()
    release.(:go)
    assert {:ok, %{map: old}} = Task.await(question)
    old_tables = [old.index.table | Enum.map(old.views, & &1.index.table)]

    File.write!(path, JSON.encode!(more_items(dir)))
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmapCore.build(path, plugins())

    # The build has cached the map, but not yet written its query index.
    assert {:ok, %{stale: true, map: ^old}} = MapServer.current(server)
    keep = fn elements, links, _view -> {elements, links} end
    {:ok, _} = SdmapCore.build(path, plugins(), project: keep)
    # A damaged index makes the server load the map cache, and so project it.
    [meta] = Path.wildcard(Path.join(dir, "sdmap/cache/index-*/meta.bin"))
    File.write!(meta, "")

    # Questions wait while the new map loads; the old one is gone by then.
    questions = [ask.(), ask.()]
    assert_receive {:loading, loader}, 5_000
    assert Enum.all?(old_tables, &(:ets.info(&1) == :undefined))
    assert :persistent_term.get({MapServer, server}, nil) == nil
    assert %{state: :loading, stale: false, key: nil} = MapServer.status(server)
    assert Enum.all?(questions, &(Task.yield(&1, 50) == nil))
    send(loader, :go)

    for {:ok, %{stale: false, map: new}} <- Task.await_many(questions),
        do: assert(new.key != old.key)

    # A load that fails is an error, and the next question tries again.
    config = path |> File.read!() |> JSON.decode!() |> Map.put("views", [%{"name" => "other"}])
    File.write!(path, JSON.encode!(config))
    question = ask.()
    release.(:fail)
    assert {:error, [%{code: :map_server}]} = Task.await(question)
    question = ask.()
    release.(:go)

    assert {:ok, %{stale: false, map: %{views: [%{view: %{name: "other"}}]}}} =
             Task.await(question)
  end

  test "frees the content of the index before it loads the new one", %{tmp_dir: dir} do
    path = acquired(dir)
    keep = fn elements, links, _view -> {elements, links} end
    {:ok, _} = SdmapCore.build(path, plugins(), project: keep)
    test = self()

    project = fn elements, links, _view ->
      send(test, {:loading, self()})
      receive do: (:go -> {elements, links})
    end

    server = start_supervised!({MapServer, config: path, plugins: plugins(), project: project})
    assert {:ok, %{map: %{from: :query_index} = old}} = MapServer.current(server)
    size = byte_size(old.index.table.fds.hash)
    holds = fn -> server |> Process.info(:binary) |> elem(1) |> List.keymember?(size, 1) end

    File.write!(path, JSON.encode!(more_items(dir)))
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    old_index = Path.wildcard(Path.join(dir, "sdmap/cache/index-*/meta.bin"))
    {:ok, _} = SdmapCore.build(path, plugins(), project: keep)
    # A damaged index makes the server load the map cache, and so project it.
    for meta <- Path.wildcard(Path.join(dir, "sdmap/cache/index-*/meta.bin")) -- old_index,
        do: File.write!(meta, "")

    question = Task.async(fn -> MapServer.current(server) end)
    assert_receive {:loading, loader}, 5_000
    refute holds.()
    send(loader, :go)
    assert {:ok, %{stale: false}} = Task.await(question)
  end

  test "with a projection, it keeps an index per view and reloads when the views change", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    test = self()

    project = fn elements, links, view ->
      send(test, {:projected, view.name})
      {elements, links}
    end

    server = start_supervised!({MapServer, config: path, plugins: plugins(), project: project})
    assert {:ok, %{stale: false, map: loaded}} = MapServer.current(server)
    assert [%{view: %{name: "code"}, index: index}] = loaded.views
    assert_received {:projected, "code"}
    {:ok, _config, built} = SdmapCore.build_map(path, plugins(), cache: :only)
    assert Query.find(index, "", [], 50) == Query.find(built.elements, "", [], 50)

    # Other views: the same map, loaded again with them.
    config = path |> File.read!() |> JSON.decode!()
    views = [%{"name" => "first"}, %{"name" => "second"}]
    File.write!(path, JSON.encode!(Map.put(config, "views", views)))
    reloaded = await_fresh(server).map
    assert reloaded.key == loaded.key
    assert Enum.map(reloaded.views, & &1.view.name) == ["first", "second"]
    assert_received {:projected, "first"}
    assert %{stale: false, state: :ready} = MapServer.status(server)
  end

  test "with the query index of a build, it reads the index and keeps the shadows", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    {:ok, _config, built} = SdmapCore.build_map(path, plugins(), cache: :off)
    [first, second | _] = Enum.map(built.elements, & &1.id)
    test = self()

    # Shows the first element in place of the second.
    project = fn elements, links, view ->
      send(test, {:projected, view.name})
      {elements, links, %{second => first}}
    end

    {:ok, _} = SdmapCore.build(path, plugins(), project: project)
    assert_received {:projected, "code"}

    server = start_supervised!({MapServer, config: path, plugins: plugins(), project: project})
    assert {:ok, %{stale: false, map: loaded}} = MapServer.current(server)
    refute_received {:projected, _}
    assert %Index.Files{} = loaded.index.table
    assert loaded.map["name"] == built.map["name"]
    assert {loaded.elements, loaded.links} == {length(built.elements), length(built.links)}
    assert %{state: :ready, elements: elements, from: :query_index} = MapServer.status(server)
    assert elements == length(built.elements)

    # The server read the index into memory, and any process reads it.
    [%{view: %{name: "code"}, index: index}] = loaded.views
    assert Enum.all?(Map.values(index.table.fds), &is_binary/1)

    answer =
      fn -> {Query.find(index, "", [], 50), Index.shadow(index, second)} end
      |> Task.async()
      |> Task.await()

    assert answer == {Query.find(built.elements, "", [], 50), first}

    # Without the index, the server keeps the shadows in memory.
    stop_supervised!(MapServer)

    for name <- File.ls!(Path.join(dir, "sdmap/cache")),
        String.starts_with?(name, "index-"),
        do: File.rm_rf!(Path.join([dir, "sdmap/cache", name]))

    server = start_supervised!({MapServer, config: path, plugins: plugins(), project: project})
    assert {:ok, %{map: loaded}} = MapServer.current(server)
    assert_received {:projected, "code"}
    [%{index: index}] = loaded.views
    refute match?(%Index.Files{}, index.table)
    assert %{from: :map_cache} = MapServer.status(server)
    assert Index.shadow(index, second) == first
  end
end
