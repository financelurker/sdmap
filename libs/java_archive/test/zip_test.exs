# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ZipTest do
  use ExUnit.Case, async: true

  import SdmapJavaArchive.TestHelper

  alias SdmapJavaArchive.Zip

  doctest Zip

  test "lists and reads the entries of a JAR, sorted, without directories" do
    jar = fixture()
    assert {:ok, entries, []} = Zip.entries(jar)
    names = Enum.map(entries, & &1.name)
    assert names == Enum.sort(names)
    assert "BOOT-INF/lib/greeting-lib-1.0.0.jar" in names
    refute Enum.any?(names, &String.ends_with?(&1, "/"))
    for e <- entries, do: assert({:ok, _} = Zip.read(jar, e))
  end
end
