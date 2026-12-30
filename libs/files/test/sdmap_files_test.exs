# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFilesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapFiles

  test "a listed folder keeps its root and canonical globs" do
    assert SdmapFiles.contract("data", :folder, []) == {"data/", []}
    assert SdmapFiles.contract("/in/./orders/", :folder, ["*.CSV"]) == {"/in/orders/", ["*.CSV"]}
  end

  test "a dataset is the file contract with its patterns and where its address came from" do
    artifact = SdmapSdk.Element.new("artifact", "app", "artifact")
    source = %{key: "export.dir", file: "application.yml", profile: nil}
    d = SdmapFiles.dataset(artifact, "/out/orders/", ["{}.csv", "{}.csv"], [source, source])

    assert d.type == "dataset"
    assert d.key == SdmapSpec.Contract.key("file", nil, "/out/orders/")
    assert d.parent == artifact.id
    assert d.layers == ["files"]
    assert d.attributes["file"] == %{"path" => "/out/orders/", "patterns" => ["{}.csv"]}

    assert d.attributes["resolved_from"] == [
             %{
               "part" => "address",
               "key" => "export.dir",
               "file" => "application.yml",
               "profile" => nil
             }
           ]
  end

  test "a trigger is the trigger contract of the same address" do
    artifact = SdmapSdk.Element.new("artifact", "app", "artifact")
    t = SdmapFiles.trigger(artifact, "/in/orders/", ["*.csv"], [])
    d = SdmapFiles.dataset(artifact, "/in/orders/", ["{}.csv"], [])

    assert t.type == "trigger"
    assert t.key == d.key
    assert t.id != d.id

    assert t.attributes["contract"] ==
             SdmapSpec.Contract.attribute("trigger", "file", nil, "/in/orders/")

    assert t.attributes["file"] == %{"path" => "/in/orders/", "patterns" => ["*.csv"]}
  end

  test "a relative name is read in the package first, then anywhere" do
    files = %{"io/sdmap/a/x.json" => "a", "io/sdmap/b/x.json" => "b", "x.json" => "root"}
    assert SdmapFiles.resources(files, "x.json", "io/sdmap/a") == {:ok, ["a"], true}
    assert SdmapFiles.resources(files, "x.json", "io/sdmap/c") == {:ok, ["a", "b", "root"], false}
    assert SdmapFiles.resources(files, "x.json", nil) == {:ok, ["root"], true}
    assert SdmapFiles.resources(files, "**/x.json", nil) == {:ok, ["a", "b", "root"], true}
    assert SdmapFiles.resources(files, "io/sdmap/?/x.json", nil) == {:ok, ["a", "b"], true}
    assert SdmapFiles.resources(files, "io/sdmap/{}/x.json", nil) == {:ok, ["a", "b"], false}
  end

  test "names with regular expression characters match literally" do
    files = %{"a+b/(1).txt" => "p", "aab/x1y.txt" => "q"}
    assert SdmapFiles.resources(files, "a+b/(1).txt", nil) == {:ok, ["p"], true}
  end

  property "the resource files found do not depend on the order of the index" do
    check all(
            names <-
              uniq_list_of(string([?a..?c, ?/], min_length: 1, max_length: 6), max_length: 8),
            pattern <- member_of(["*", "a*", "**/a", "{}/b", "a"])
          ) do
      files = names |> Enum.with_index() |> Map.new(fn {n, i} -> {n, "id#{i}"} end)
      reversed = files |> Enum.reverse() |> Map.new()

      assert SdmapFiles.resources(files, pattern, nil) ==
               SdmapFiles.resources(reversed, pattern, nil)
    end
  end
end
