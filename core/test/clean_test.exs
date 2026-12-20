# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.CleanTest do
  use ExUnit.Case, async: true

  import SdmCore.TestHelper

  @moduletag :tmp_dir

  test "clean removes only what SDMap wrote into the cache and the snapshot", %{tmp_dir: dir} do
    path = write_config(dir)
    {:ok, _} = SdmCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmCore.build(path, plugins())
    File.write!(Path.join(dir, "sdmap/cache/mine.txt"), "keep")
    File.write!(Path.join(dir, "snapshot/mine.txt"), "keep")

    assert {:ok, %{removed: removed, diagnostics: []}} = SdmCore.clean(path)
    assert removed == ["out/one", "out/two", "sdmap/cache", "snapshot"]
    assert File.ls!(Path.join(dir, "sdmap/cache")) == ["mine.txt"]
    assert File.ls!(Path.join(dir, "snapshot")) == ["mine.txt"]
    refute File.exists?(Path.join(dir, "out"))
    assert File.exists?(path)
  end

  test "clean without anything built removes nothing", %{tmp_dir: dir} do
    path = write_config(dir)
    assert {:ok, %{removed: [], diagnostics: []}} = SdmCore.clean(path)
  end
end
