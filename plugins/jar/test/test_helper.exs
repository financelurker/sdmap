# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJar.TestHelper do
  @moduledoc false

  @fixture Path.expand("fixtures/sample-app/sample-app.jar", __DIR__)

  def fixture_path, do: @fixture
  def fixture, do: File.read!(@fixture)

  @doc "An analyzer input with one jar source whose artifact is `bytes`."
  def input(bytes, options \\ %{}) do
    sha = SdmapSpec.Id.digest(bytes)

    source = %SdmapSdk.Analyzer.SnapshotSource{
      id: "app",
      type: "jar",
      mode: :pinned,
      items: [
        %{
          key: "artifact",
          sha256: sha,
          size: byte_size(bytes),
          origin: "build/sample-app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: [],
      links: [],
      options: options
    }
  end

  @doc "An analyzer input with a jar source for each `{id, bytes}`."
  def inputs(sources) do
    %{
      input(<<>>)
      | sources:
          for {id, bytes} <- sources do
            sha = SdmapSpec.Id.digest(bytes)

            %SdmapSdk.Analyzer.SnapshotSource{
              id: id,
              type: "jar",
              mode: :pinned,
              items: [%{key: "artifact", sha256: sha, size: byte_size(bytes), revision: sha}]
            }
          end,
        read: fn id, "artifact" -> {:ok, Map.new(sources)[id]} end
    }
  end

  @doc "Builds a ZIP in memory from `{name, content}` pairs with :zip."
  def zip(files) do
    {:ok, {_, bytes}} =
      :zip.create(
        ~c"t.zip",
        for({name, content} <- files, do: {String.to_charlist(name), content}),
        [:memory]
      )

    bytes
  end
end
