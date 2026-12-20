# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.CleanTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  @moduletag :tmp_dir

  test "clean removes only what SDMap wrote into the cache and the snapshot", %{tmp_dir: dir} do
    path = write_config(dir)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmapCore.build(path, plugins())
    File.write!(Path.join(dir, "sdmap/cache/mine.txt"), "keep")
    File.write!(Path.join(dir, "snapshot/mine.txt"), "keep")

    assert {:ok, %{removed: removed, diagnostics: []}} = SdmapCore.clean(path)
    assert removed == ["out/one", "out/two", "sdmap/cache", "snapshot"]
    assert File.ls!(Path.join(dir, "sdmap/cache")) == ["mine.txt"]
    assert File.ls!(Path.join(dir, "snapshot")) == ["mine.txt"]
    refute File.exists?(Path.join(dir, "out"))
    assert File.exists?(path)
  end

  test "clean without anything built removes nothing", %{tmp_dir: dir} do
    path = write_config(dir)
    assert {:ok, %{removed: [], diagnostics: []}} = SdmapCore.clean(path)
  end
end
