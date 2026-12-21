# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJpa.TestHelper do
  @moduledoc false

  # The shop app of the JAR plugin's tests, and what the jar analyzer finds
  # in it (its golden file), and what the flyway analyzer finds. Plugins do not depend on each other, so the jar
  # analyzer's result is read from that file instead of computed.
  @shop Path.expand("../../jar/test/fixtures/shop-app/shop-app.jar", __DIR__)
  @shop_golden Path.expand("../../jar/test/golden/shop-app.jsonl", __DIR__)

  @doc "The shop app: JPA entities and Flyway migrations."
  def shop, do: File.read!(@shop)

  @flyway_golden Path.expand("../../flyway/test/golden/shop-app.jsonl", __DIR__)

  @callbacks Path.expand("../../jar/test/fixtures/callbacks-app/callbacks-app.jar", __DIR__)
  @callbacks_golden Path.expand("../../jar/test/golden/callbacks-app.jsonl", __DIR__)

  @doc "The callbacks app: entity callbacks, listeners, auditing and Envers."
  def callbacks, do: File.read!(@callbacks)

  @doc "What the jar analyzer finds in the callbacks app."
  def callbacks_elements, do: golden_elements(@callbacks_golden)

  @doc "What the jar analyzer finds in the shop app."
  def shop_elements, do: golden_elements(@shop_golden)

  @doc "What the flyway analyzer finds in the shop app: tables and routines."
  def flyway_elements, do: golden_elements(@flyway_golden)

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
  def input(bytes \\ shop(), elements \\ shop_elements(), options \\ %{}) do
    sha = SdmapSpec.Id.digest(bytes)
    test = self()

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
      read: fn
        "app", "artifact" -> {:ok, bytes}
        source, item -> read_other(test, source, item)
      end,
      elements: elements,
      links: [],
      options: options
    }
  end

  # Other artifacts of a test, by `Process.put({:artifact, source}, bytes)`
  # in the test's process; the analyzer may read them from another one.
  defp read_other(test, source, "artifact") do
    {:dictionary, dictionary} = Process.info(test, :dictionary)

    case List.keyfind(dictionary, {:artifact, source}, 0) do
      nil -> {:error, :not_found}
      {_, bytes} -> {:ok, bytes}
    end
  end
end
