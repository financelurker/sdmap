# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapBeamAnalyzer.TestHelper do
  @moduledoc false

  @release Path.expand("fixtures/sample-release/release", __DIR__)

  @doc "The release folder of the fixture."
  def release, do: @release

  @doc """
  An analyzer input with one otp_release source whose items are `files`,
  a map from key to bytes; by default the files of the fixture.
  """
  def input(files \\ files(@release)) do
    items =
      for {key, bytes} <- Enum.sort(files) do
        sha = SdmapSpec.Id.digest(bytes)

        %{
          key: key,
          sha256: sha,
          size: byte_size(bytes),
          origin: "release/" <> key,
          revision: "sha256:" <> sha
        }
      end

    %SdmapSdk.Analyzer.Input{
      sources: [
        %SdmapSdk.Analyzer.SnapshotSource{
          id: "app",
          type: "otp_release",
          mode: :frozen,
          items: items
        }
      ],
      read: fn "app", key -> {:ok, Map.fetch!(files, key)} end,
      elements: [],
      links: [],
      options: %{}
    }
  end

  @doc "The files of a release folder, by their path in it."
  def files(root) do
    for path <- Path.wildcard(Path.join(root, "**/*"), match_dot: true),
        File.regular?(path),
        into: %{} do
      {Path.relative_to(path, root), File.read!(path)}
    end
  end
end
