# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapBeamIo.TestHelper do
  @moduledoc false

  # The sample release of the BEAM plugin's tests, and what the beam
  # analyzer finds in it (its golden file). Plugins do not depend on each
  # other, so its result is read from that file instead of computed.
  @release Path.expand("../../beam/test/fixtures/sample-release/release", __DIR__)
  @golden Path.expand("../../beam/test/golden/sample-release.jsonl", __DIR__)

  @doc "The files of the sample release, by their path in it."
  def files do
    for path <- Path.wildcard(Path.join(@release, "**/*"), match_dot: true),
        File.regular?(path),
        into: %{},
        do: {Path.relative_to(path, @release), File.read!(path)}
  end

  @doc "What the beam analyzer finds in the sample release: its elements and links."
  def beam_result do
    lines =
      for line <- String.split(File.read!(@golden), "\n", trim: true), do: JSON.decode!(line)

    elements =
      for json <- lines, Map.has_key?(json, "key") do
        %SdmapSdk.Element{
          id: json["id"],
          type: json["type"],
          key: json["key"],
          name: json["name"],
          source: json["source"],
          parent: json["parent"],
          layers: json["layers"],
          attributes: json["attributes"]
        }
      end

    links =
      for json <- lines,
          Map.has_key?(json, "from"),
          do: SdmapSdk.Link.new(json["type"], json["from"], json["to"], json["attributes"])

    {elements, links}
  end

  @doc """
  An analyzer input with the sample release as otp_release source `app`;
  `files` replaces some of its files.
  """
  def input(files \\ %{}) do
    files = Map.merge(files(), files)
    {elements, links} = beam_result()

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
      elements: elements,
      links: links,
      options: %{}
    }
  end
end
