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
  a map from key to bytes; by default the files of the fixture. With
  `code`, it has a source_code source with these files, too.
  """
  def input(files \\ files(@release), code \\ nil) do
    sources =
      [{"app", "otp_release", files}] ++ if(code, do: [{"code", "source_code", code}], else: [])

    contents = Map.new(sources, fn {id, _type, files} -> {id, files} end)

    %SdmapSdk.Analyzer.Input{
      sources: for({id, type, files} <- sources, do: source(id, type, files)),
      read: fn id, key -> {:ok, contents |> Map.fetch!(id) |> Map.fetch!(key)} end,
      elements: [],
      links: [],
      options: %{}
    }
  end

  @doc "The source code of the fixture's applications, by its path in them."
  def code do
    for app <- ["greeter", "counter"],
        {path, text} <- files(Path.join([@release, "../src", app])),
        Path.extname(path) in [".ex", ".erl"],
        into: %{},
        do: {app <> "/" <> path, text}
  end

  defp source(id, type, files) do
    items =
      for {key, bytes} <- Enum.sort(files) do
        sha = SdmapSpec.Id.digest(bytes)

        %{
          key: key,
          sha256: sha,
          size: byte_size(bytes),
          origin: id <> "/" <> key,
          revision: "sha256:" <> sha
        }
      end

    %SdmapSdk.Analyzer.SnapshotSource{id: id, type: type, mode: :frozen, items: items}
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
