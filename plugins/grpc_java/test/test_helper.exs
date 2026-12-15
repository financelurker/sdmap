# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmGrpcJava.TestHelper do
  @moduledoc false

  # The gRPC app of the JAR plugin's tests, and what the jar analyzer finds
  # in it (its golden file). Plugins do not depend on each other, so the
  # jar analyzer's result is read from that file instead of computed.
  @app Path.expand("../../jar/test/fixtures/grpc-app/grpc-app.jar", __DIR__)
  @app_golden Path.expand("../../jar/test/golden/grpc-app.jsonl", __DIR__)

  @doc "The gRPC app: plain grpc-java services and clients."
  def app, do: File.read!(@app)

  @doc "What the jar analyzer finds in the gRPC app."
  def app_elements do
    for line <- String.split(File.read!(@app_golden), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "key") do
      %SdmSdk.Element{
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

  @doc "An analyzer input with the JAR as jar source `app`."
  def input(bytes \\ app(), elements \\ app_elements(), options \\ %{}) do
    sha = SdmSpec.Id.digest(bytes)

    source = %SdmSdk.Analyzer.SnapshotSource{
      id: "app",
      type: "jar",
      mode: :pinned,
      items: [
        %{
          key: "artifact",
          sha256: sha,
          size: byte_size(bytes),
          origin: "build/app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: options
    }
  end
end
