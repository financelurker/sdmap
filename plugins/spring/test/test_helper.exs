# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmSpring.TestHelper do
  @moduledoc false

  # The sample app of the JAR plugin's tests, and what the jar analyzer
  # finds in it (its golden file). Plugins do not depend on each other, so
  # the jar analyzer's result is read from that file instead of computed.
  @fixture Path.expand("../../jar/test/fixtures/sample-app/sample-app.jar", __DIR__)
  @jar_golden Path.expand("../../jar/test/golden/sample-app.jsonl", __DIR__)

  @shop Path.expand("../../jar/test/fixtures/shop-app/shop-app.jar", __DIR__)
  @shop_golden Path.expand("../../jar/test/golden/shop-app.jsonl", __DIR__)

  def fixture, do: File.read!(@fixture)

  @doc "The shop app: HTTP clients and configuration with profiles and fake secrets."
  def shop, do: File.read!(@shop)

  @doc "What the jar analyzer finds in the shop app."
  def shop_elements, do: golden_elements(@shop_golden)

  @contracts ~w(operation channel dataset trigger)

  @doc "How tests name an element: a contract by its name, any other element by its key."
  def label(%{type: type, name: name}) when type in @contracts, do: name
  def label(element), do: element.key

  def jar_elements, do: golden_elements(@jar_golden)

  @flyway_golden Path.expand("../../flyway/test/golden/shop-app.jsonl", __DIR__)
  @jpa_golden Path.expand("../../jpa/test/golden/shop-app.jsonl", __DIR__)

  @doc """
  The shop app as the `jar`, `flyway` and `jpa` analyzers leave it: their
  elements and links (from their golden files), as input for Spring Data.
  """
  def shop_with_tables do
    elements = shop_elements() ++ golden_elements(@flyway_golden) ++ golden_elements(@jpa_golden)
    links = golden_links(@flyway_golden) ++ golden_links(@jpa_golden)
    %{input(shop(), elements) | links: links}
  end

  defp golden_links(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "from") do
      SdmSdk.Link.new(json["type"], json["from"], json["to"], json["attributes"])
    end
  end

  defp golden_elements(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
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
        visibility: json["visibility"],
        attributes: json["attributes"]
      }
    end
  end

  @doc "An analyzer input with the sample app as jar source `app`."
  def input(bytes \\ fixture(), elements \\ jar_elements(), options \\ %{}) do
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
          origin: "build/sample-app.jar",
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
