# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapGrpcJava.TestHelper do
  @moduledoc false

  # The gRPC app of the JAR plugin's tests, and what the jar analyzer finds
  # in it (its golden file). Plugins do not depend on each other, so the
  # jar analyzer's result is read from that file instead of computed.
  @app Path.expand("../../jar/test/fixtures/grpc-app/grpc-app.jar", __DIR__)
  @app_golden Path.expand("../../jar/test/golden/grpc-app.jsonl", __DIR__)

  @spring Path.expand("../../jar/test/fixtures/spring-grpc-app/spring-grpc-app.jar", __DIR__)
  @spring_golden Path.expand("../../jar/test/golden/spring-grpc-app.jsonl", __DIR__)

  @devh Path.expand("../../jar/test/fixtures/grpc-spring-app/grpc-spring-app.jar", __DIR__)
  @devh_golden Path.expand("../../jar/test/golden/grpc-spring-app.jsonl", __DIR__)

  @doc "The grpc-spring app: services and clients set up by grpc-spring (`net.devh`)."
  def devh_app, do: File.read!(@devh)

  @doc "What the jar analyzer finds in the grpc-spring app."
  def devh_elements, do: golden_elements(@devh_golden)

  @checkout Path.expand("../../jar/test/fixtures/grpc-shop/checkout-client.jar", __DIR__)
  @checkout_golden Path.expand("../../jar/test/golden/checkout-client.jsonl", __DIR__)

  @doc "The shop's checkout client: stubs on channels that Spring beans build."
  def checkout_app, do: File.read!(@checkout)

  @doc "What the jar analyzer finds in the checkout client."
  def checkout_elements, do: golden_elements(@checkout_golden)

  @doc "The checkout client as input, with the `calls` links of the jar analyzer."
  def checkout_input,
    do: %{input(checkout_app(), checkout_elements()) | links: golden_calls(@checkout_golden)}

  @lognet Path.expand("../../jar/test/fixtures/lognet-app/lognet-app.jar", __DIR__)
  @lognet_golden Path.expand("../../jar/test/golden/lognet-app.jsonl", __DIR__)

  @doc "The LogNet app: services registered by LogNet, a plain grpc-java client."
  def lognet_app, do: File.read!(@lognet)

  @doc "What the jar analyzer finds in the LogNet app."
  def lognet_elements, do: golden_elements(@lognet_golden)

  @doc "The gRPC app: plain grpc-java services and clients."
  def app, do: File.read!(@app)

  @doc "The Spring gRPC app: services and clients set up by Spring gRPC, and a plain server."
  def spring_app, do: File.read!(@spring)

  @doc "What the jar analyzer finds in the gRPC app."
  def app_elements, do: golden_elements(@app_golden)

  @doc "What the jar analyzer finds in the Spring gRPC app."
  def spring_elements, do: golden_elements(@spring_golden)

  defp golden_calls(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        %{"type" => "calls", "from" => from, "to" => to} = json <- [JSON.decode!(line)],
        do: SdmapSdk.Link.new("calls", from, to, json["attributes"])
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

  @doc "An analyzer input with the JAR as jar source `app`."
  def input(bytes \\ app(), elements \\ app_elements(), options \\ %{}) do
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
          origin: "build/app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: options
    }
  end
end
