# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Connector
  alias SdmapSdk.{Item, Source}

  @moduletag :tmp_dir

  defp source(dir, mode, revision \\ nil),
    do: %Source{
      id: "app",
      type: "jar",
      mode: mode,
      base_dir: dir,
      revision: revision,
      options: %{"path" => "build/app.jar"}
    }

  setup %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "build"))
    File.write!(Path.join(dir, "build/app.jar"), "jar bytes")
    %{revision: "sha256:" <> SdmapSpec.Id.digest("jar bytes")}
  end

  test "delivers the JAR with its digest as revision", %{tmp_dir: dir, revision: revision} do
    assert {:ok,
            [
              %Item{
                key: "artifact",
                origin: "build/app.jar",
                revision: ^revision,
                content: {:file, file}
              }
            ]} =
             Connector.acquire(source(dir, :refreshed))

    assert File.read!(file) == "jar bytes"
  end

  test "checks the pinned revision", %{tmp_dir: dir, revision: revision} do
    assert {:ok, [_]} = Connector.acquire(source(dir, :pinned, revision))

    assert {:error, %{code: :revision_mismatch}} =
             Connector.acquire(source(dir, :pinned, "sha256:00"))
  end

  test "reports missing files and directories", %{tmp_dir: dir} do
    assert {:error, %{code: :unreadable}} =
             Connector.acquire(%{source(dir, :refreshed) | options: %{"path" => "nope.jar"}})

    assert {:error, %{code: :not_a_file}} =
             Connector.acquire(%{source(dir, :refreshed) | options: %{"path" => "build"}})
  end

  test "reads the files of the JAR by their names in it" do
    {:ok, {_, zip}} =
      :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/static/index.html", "<p>"}], [:memory])

    assert {:ok, read} = Connector.file_reader(fn "artifact" -> {:ok, zip} end)
    assert read.("BOOT-INF/classes/static/index.html") == {:ok, "<p>"}
    assert {:error, %{code: :unknown_entry}} = read.("static/index.html")

    assert {:error, %{code: :invalid_jar}} =
             Connector.file_reader(fn "artifact" -> {:ok, "no zip"} end)

    assert {:error, %{code: :unknown_item}} =
             Connector.file_reader(fn "artifact" ->
               {:error, SdmapSdk.Diagnostic.error(:unknown_item, "no such item")}
             end)
  end

  test "validates options" do
    assert Connector.validate_options(%{"path" => "a.jar"}) == :ok
    assert {:error, [{"", "is missing the member path"}]} = Connector.validate_options(%{})

    assert {:error, [{"/path", _}, {"/other", _}]} =
             Connector.validate_options(%{"path" => "../a.jar", "other" => 1})
  end
end
