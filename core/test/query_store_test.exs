# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryStoreTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.{Config, Plugins, Query, QueryStore}
  alias SdmapCore.Query.Index

  @moduletag :tmp_dir

  # Every view shows the whole map; the first element shadows the second.
  defp project(elements, links, _view) do
    [a, b | _] = Enum.sort_by(elements, & &1.id)
    {elements, links, %{b.id => a.id}}
  end

  defp built(dir, overrides \\ %{}) do
    path = write_config(dir, overrides)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, report} = SdmapCore.build(path, plugins(), project: &project/3)
    {:ok, config} = Config.load(path)
    {path, config, report}
  end

  defp open(config), do: QueryStore.open(config, Plugins.new(plugins()))

  defp store_dir(dir), do: dir |> Path.join("sdmap/cache/index-*") |> Path.wildcard()

  test "a build writes the query index, which answers like the map", %{tmp_dir: dir} do
    {path, config, report} = built(dir)
    refute Enum.any?(report.diagnostics, &(&1.code == :cache_not_written))
    assert [store] = store_dir(dir)
    {:ok, _config, map} = SdmapCore.build_map(path, plugins(), cache: :only)

    assert {:ok, opened} = open(config)
    assert opened.map == Map.take(map.map, ["spec_version", "name", "sources", "analyzers"])
    assert opened.diagnostics == map.diagnostics

    assert Enum.map(opened.views, & &1.view) ==
             SdmapCore.Build.views(config.views, map.elements, map.links)

    for term <- ["x", "z", "Q", ""] do
      assert Query.find(opened.index, term, [], 50) == Query.find(map.elements, term, [], 50)
    end

    for e <- map.elements do
      assert Query.show(opened.index, [], e.id) == Query.show(map.elements, map.links, e.id)
    end

    # Read into memory, it answers the same.
    {:ok, in_memory} = QueryStore.open(config, Plugins.new(plugins()), memory: true)
    assert Query.find(in_memory.index, "", [], 50) == Query.find(map.elements, "", [], 50)

    for e <- map.elements do
      assert Query.show(in_memory.index, [], e.id) == Query.show(map.elements, map.links, e.id)
    end

    [a, b | _] = Enum.sort_by(map.elements, & &1.id)
    [%{index: view} | _] = opened.views
    assert Index.shadow(view, b.id) == a.id
    assert Index.shadow(view, a.id) == a.id
    QueryStore.close(opened)

    # The manifest records every file with its size and digest.
    manifest = store |> Path.join("manifest.json") |> File.read!() |> JSON.decode!()

    for {file, %{"size" => size, "sha256" => digest}} <- manifest["files"] do
      data = File.read!(Path.join(store, file))
      assert byte_size(data) == size
      assert digest == :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
    end
  end

  test "the same input gives the same files; a store is written once", %{tmp_dir: dir} do
    trees =
      for sub <- ["one", "two"] do
        d = Path.join(dir, sub)
        File.mkdir_p!(d)
        built(d)
        [store] = store_dir(d)
        {Path.basename(store), tree(store)}
      end

    assert [{_store, files} = same, same] = trees
    # Nor does a view leave the file that it first writes its rows to.
    assert files |> Enum.map(&(&1 |> elem(0) |> Path.extname())) |> Enum.uniq() |> Enum.sort() ==
             [".bin", ".idx", ".json"]

    # A second build leaves it alone.
    one = Path.join(dir, "one")
    [store] = store_dir(one)
    File.touch!(Path.join(store, "manifest.json"), {{2000, 1, 1}, {0, 0, 0}})
    {:ok, _} = SdmapCore.build(Path.join(one, "sdmap.json"), plugins(), project: &project/3)
    assert File.stat!(Path.join(store, "manifest.json")).mtime == {{2000, 1, 1}, {0, 0, 0}}
  end

  test "other views give another store and the old one goes; clean removes it", %{tmp_dir: dir} do
    {path, _config, _report} = built(dir)
    [old] = store_dir(dir)

    write_config(dir, %{"views" => [%{"name" => "only"}]})
    {:ok, _} = SdmapCore.build(path, plugins(), project: &project/3)
    assert [new] = store_dir(dir)
    assert new != old
    {:ok, config} = Config.load(path)
    {:ok, opened} = open(config)
    assert [%{view: %{name: "only"}}] = opened.views
    QueryStore.close(opened)

    {:ok, _} = SdmapCore.clean(path)
    assert store_dir(dir) == []
  end

  test "without a store, or for another snapshot, there is none to open", %{tmp_dir: dir} do
    path = write_config(dir)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmapCore.build(path, plugins())
    {:ok, config} = Config.load(path)
    assert open(config) == :miss
  end

  test "a damaged store is reported and not used", %{tmp_dir: dir} do
    {_path, config, _report} = built(dir)
    [store] = store_dir(dir)
    pristine = tree(store)

    restore = fn ->
      for {file, data} <- pristine, do: File.write!(Path.join(store, file), data)
    end

    damages = [
      fn -> File.write!(Path.join(store, "manifest.json"), "{}") end,
      fn -> File.write!(Path.join(store, "manifest.json"), "not json") end,
      fn -> File.rm!(Path.join(store, "whole/hash.bin")) end,
      fn -> File.write!(Path.join(store, "0/values.bin"), "short") end,
      fn -> File.write!(Path.join(store, "meta.bin"), "x") end
    ]

    for damage <- damages do
      damage.()
      assert {:error, %{code: :invalid_cache, severity: :warning}} = open(config)
      restore.()
    end

    # Damage of the same size is found when the row is read.
    values = Path.join(store, "whole/values.bin")
    data = File.read!(values)
    File.write!(values, :binary.copy(<<0>>, byte_size(data)))
    {:ok, opened} = open(config)

    assert {:error, %{code: :invalid_cache}} =
             QueryStore.with_store(opened, &Query.show(&1.index, [], "x.Y"))

    rows = Path.join(store, "whole/hash.bin")
    restore.()
    File.write!(rows, :binary.copy(<<255>>, byte_size(File.read!(rows))))
    {:ok, opened} = open(config)

    assert {:error, %{code: :invalid_cache}} =
             QueryStore.with_store(opened, &Query.show(&1.index, [], "x.Y"))
  end
end
