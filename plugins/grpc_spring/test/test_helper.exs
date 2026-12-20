# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapGrpcSpring.TestHelper do
  @moduledoc false

  # The grpc-spring app of the JAR plugin's tests, and what the `jar` and
  # `grpc_java` analyzers find in it (their golden files). Plugins do not
  # depend on each other, so their results are read from those files.
  @app Path.expand("../../jar/test/fixtures/grpc-spring-app/grpc-spring-app.jar", __DIR__)
  @jar_golden Path.expand("../../jar/test/golden/grpc-spring-app.jsonl", __DIR__)
  @grpc_java_golden Path.expand("../../grpc_java/test/golden/grpc-spring-app.jsonl", __DIR__)

  @doc "The grpc-spring app."
  def app, do: File.read!(@app)

  @doc """
  The elements and links of the `jar` and `grpc_java` analyzers, with the
  enrichments of `grpc_java` applied.
  """
  def app_elements do
    lines =
      for l <- String.split(File.read!(@grpc_java_golden), "\n", trim: true), do: JSON.decode!(l)

    enrichments = for %{"enrich" => id} = e <- lines, into: %{}, do: {id, e}

    for e <- golden_elements(@jar_golden) ++ golden_elements(@grpc_java_golden) do
      case enrichments[e.id] do
        nil ->
          e

        en ->
          %{
            e
            | layers: Enum.sort(Enum.uniq(e.layers ++ en["layers"])),
              attributes: Map.merge(e.attributes, en["attributes"])
          }
      end
    end
  end

  @doc "The links of the `grpc_java` analyzer."
  def app_links, do: golden_links(@grpc_java_golden)

  @doc "An analyzer input with the app as jar source `app`."
  def input(bytes \\ app(), elements \\ app_elements(), links \\ app_links()) do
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
          origin: "build/grpc-spring-app.jar",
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

  defp golden_links(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "from") do
      SdmapSdk.Link.new(json["type"], json["from"], json["to"], json["attributes"])
    end
  end

  defp golden_elements(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "key") do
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
  end
end
