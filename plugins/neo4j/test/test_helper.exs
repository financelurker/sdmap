# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapNeo4j.TestHelper do
  @moduledoc false

  # The Neo4j app of the JAR plugin's tests, and what the jar analyzer
  # finds in it (its golden file). Plugins do not depend on each other, so
  # its result is read from that file instead of computed.
  @app Path.expand("../../jar/test/fixtures/neo4j-app/neo4j-app.jar", __DIR__)
  @golden Path.expand("../../jar/test/golden/neo4j-app.jsonl", __DIR__)

  @doc "The Neo4j app: uses a graph database through the driver and Spring Data."
  def app, do: File.read!(@app)

  @doc "What the jar analyzer finds in the Neo4j app: its elements and links."
  def jar_result do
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

  @doc "An analyzer input with the Neo4j app as jar source `app`."
  def input(elements \\ elem(jar_result(), 0)) do
    bytes = app()
    {_elements, links} = jar_result()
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
          origin: "build/neo4j-app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: links,
      options: %{}
    }
  end
end
