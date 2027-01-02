# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.KeptPartsTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  @moduletag :tmp_dir

  defmodule Keeping do
    @moduledoc false
    @behaviour SdmapSdk.Analyzer
    alias SdmapSdk.{Analyzer.Contribution, Element}

    @impl true
    def type, do: "keeping"
    @impl true
    def sdk_version, do: "0.1.0"
    @impl true
    def requires, do: []
    @impl true
    def provides, do: ["artifact", "unit"]
    @impl true
    def reads, do: []
    @impl true
    def validate_options(_), do: :ok

    # Keeps the elements of each source, and tells the test which it makes.
    @impl true
    def analyze(input) do
      elements =
        for source <- input.sources do
          input.keep.({source.id, source.items}, fn ->
            send(self(), {:made, source.id})
            elements(source, input.read)
          end)
        end

      made = for id <- made(), do: SdmapSdk.Diagnostic.warning(:made, id)
      {:ok, %Contribution{elements: List.flatten(elements), diagnostics: made}}
    end

    defp elements(source, read) do
      artifact = Element.new("artifact", source.id, "artifact", layers: [])

      units =
        for item <- source.items do
          {:ok, content} = read.(source.id, item.key)

          Element.new("unit", source.id, item.key,
            parent: artifact.id,
            layers: ["java"],
            attributes: %{"content" => content}
          )
        end

      [artifact | units]
    end

    defp made do
      receive do
        {:made, id} -> [id | made()]
      after
        0 -> []
      end
    end
  end

  # Acquires two sources, `b` with the `content`, and builds the map.
  defp build(dir, content, opts \\ []) do
    sources =
      for {id, content} <- [{"a", "one"}, {"b", content}] do
        %{
          "id" => id,
          "type" => "fake",
          "mode" => "refreshed",
          "options" => %{"items" => %{"x.Y" => content}}
        }
      end

    path =
      write_config(dir, %{"sources" => sources, "analyzers" => [%{"type" => "keeping"}]})

    plugins = [Keeping | plugins()]
    {:ok, _} = SdmapCore.acquire(path, plugins, now: now())
    {:ok, built} = SdmapCore.build(path, plugins, opts)
    built
  end

  defp made(built), do: for(%{code: :made, message: id} <- built.diagnostics, do: id)

  defp parts(dir) do
    cache = Path.join(dir, "sdmap/cache")
    for "part-" <> _ = name <- Enum.sort(File.ls!(cache)), do: Path.join(cache, name)
  end

  test "after a change to one source, only its part is made again", %{tmp_dir: dir} do
    assert made(build(dir, "two")) == ["a", "b"]
    first = parts(dir)
    assert [_, _] = first

    changed = build(dir, "three")
    assert made(changed) == ["b"]

    # The part of the old content is gone, that of the other source stays.
    assert [_, _] = parts(dir)
    assert [_] = parts(dir) -- first

    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    fresh = build(dir, "three")
    assert made(fresh) == ["a", "b"]
    assert fresh.map == changed.map
  end

  test "a part that cannot be used is made again", %{tmp_dir: dir} do
    first = build(dir, "two")

    # One is empty, the other has a digest that fits but is no term.
    broken = ["", :crypto.hash(:sha256, "no term") <> "no term"]
    for {path, content} <- Enum.zip(parts(dir), broken), do: File.write!(path, content)
    for path <- Path.wildcard(Path.join(dir, "sdmap/cache/map-*")), do: File.rm!(path)

    again = build(dir, "two")
    assert made(again) == ["a", "b"]
    assert again.map == first.map
  end

  test "clean removes the parts", %{tmp_dir: dir} do
    build(dir, "two")
    assert [_, _] = parts(dir)
    {:ok, _} = SdmapCore.clean(Path.join(dir, "sdmap.json"))
    refute File.exists?(Path.join(dir, "sdmap/cache"))
  end
end
