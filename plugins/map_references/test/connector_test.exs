# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMapReferences.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapMapReferences.Connector
  alias SdmapSdk.{Item, Source}

  @moduletag :tmp_dir

  defp source(dir, options, mode \\ :refreshed, revision \\ nil),
    do: %Source{
      id: "module",
      type: "sdmap",
      mode: mode,
      base_dir: Path.join(dir, "product"),
      revision: revision,
      options: options
    }

  setup %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "product"))
    File.mkdir_p!(Path.join(dir, "module/sdmap/json"))
    File.write!(Path.join(dir, "module/sdmap/json/map.json"), "{}")
    %{revision: "sha256:" <> SdmapSpec.Id.digest("{}")}
  end

  test "delivers map.json of a directory and the options to record", %{
    tmp_dir: dir,
    revision: revision
  } do
    assert {:ok,
            [
              %Item{key: "map", origin: "../module/sdmap/json", revision: ^revision} = map,
              %Item{key: "reference", content: {:binary, reference}}
            ]} = Connector.acquire(source(dir, %{"path" => "../module/sdmap/json"}))

    {:file, file} = map.content
    assert File.read!(file) == "{}"
    assert reference == ~s({"include":"reference","path":"../module/sdmap/json"})
  end

  test "takes a file as the map, and the option include", %{tmp_dir: dir} do
    options = %{"path" => "../module/sdmap/json/map.json", "include" => "bundle"}

    assert {:ok, [_, %Item{content: {:binary, reference}}]} =
             Connector.acquire(source(dir, options))

    assert JSON.decode!(reference) == options
  end

  test "checks the pinned revision", %{tmp_dir: dir, revision: revision} do
    options = %{"path" => "../module/sdmap/json"}
    assert {:ok, [_, _]} = Connector.acquire(source(dir, options, :pinned, revision))

    assert {:error, %{code: :revision_mismatch}} =
             Connector.acquire(source(dir, options, :pinned, "sha256:00"))
  end

  test "reports a missing map", %{tmp_dir: dir} do
    assert {:error, %{code: :unreadable, location: %{"path" => "../module"}}} =
             Connector.acquire(source(dir, %{"path" => "../module"}))
  end

  test "validates options" do
    assert Connector.validate_options(%{"path" => "../m/sdmap/json"}) == :ok
    assert Connector.validate_options(%{"path" => "m.json", "include" => "bundle"}) == :ok
    assert {:error, [{"", "is missing the member path"}]} = Connector.validate_options(%{})

    assert {:error, [{"/path", _}]} = Connector.validate_options(%{"path" => "/abs/map.json"})

    assert {:error, [{"/include", _}]} =
             Connector.validate_options(%{"path" => "m.json", "include" => "all"})

    assert {:error, [{"/other", _}, {"/url", "is not supported yet; name the map with path"}]} =
             Connector.validate_options(%{"path" => "m.json", "url" => "https://x", "other" => 1})
  end
end
