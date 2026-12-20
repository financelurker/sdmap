# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.ViewNamesTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.ViewNames

  @moduletag :tmp_dir

  defp views_file(dir), do: Path.join(dir, "sdmap/cache/views.txt")

  test "a build puts the names of the default views into the cache", %{tmp_dir: dir} do
    path = write_config(dir)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmapCore.build(path, plugins())

    # The test map has no abstractions, so its only default view is code.
    assert File.read!(views_file(dir)) == "code\n"
  end

  test "the configured views keep their order, and clean removes the file", %{tmp_dir: dir} do
    path = write_config(dir, %{"views" => [%{"name" => "zeta"}, %{"name" => "alpha"}]})
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    {:ok, _} = SdmapCore.build(path, plugins())
    assert File.read!(views_file(dir)) == "zeta\nalpha\n"

    {:ok, _} = SdmapCore.clean(path)
    refute File.exists?(views_file(dir))
  end

  test "put leaves a file with the same names alone and ignores errors", %{tmp_dir: dir} do
    cache = Path.join(dir, "cache")
    assert ViewNames.put(cache, ["a", "b"]) == :ok
    file = Path.join(cache, "views.txt")
    File.touch!(file, {{2000, 1, 1}, {0, 0, 0}})
    assert ViewNames.put(cache, ["a", "b"]) == :ok
    assert File.stat!(file).mtime == {{2000, 1, 1}, {0, 0, 0}}

    assert ViewNames.put(cache, ["b"]) == :ok
    assert File.read!(file) == "b\n"

    # A file where the directory should be.
    blocked = Path.join(dir, "blocked")
    File.write!(blocked, "")
    assert ViewNames.put(blocked, ["a"]) == :ok
    assert File.ls!(dir) |> Enum.sort() == ["blocked", "cache"]
  end

  test "own_file? matches the file and its temporary files only" do
    assert ViewNames.own_file?("views.txt")
    assert ViewNames.own_file?("views.txt.12.tmp")
    refute ViewNames.own_file?("views.txt.bak")
    refute ViewNames.own_file?("other.txt")
  end
end
