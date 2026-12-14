# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmFlyway.TestHelper do
  @moduledoc false

  # The shop app of the JAR plugin's tests, and what the jar analyzer finds
  # in it (its golden file). Plugins do not depend on each other, so the jar
  # analyzer's result is read from that file instead of computed.
  @shop Path.expand("../../jar/test/fixtures/shop-app/shop-app.jar", __DIR__)
  @shop_golden Path.expand("../../jar/test/golden/shop-app.jsonl", __DIR__)

  @doc "The shop app: Flyway migrations with tables, a function and a procedure."
  def shop, do: File.read!(@shop)

  @doc "What the jar analyzer finds in the shop app."
  def shop_elements do
    for line <- String.split(File.read!(@shop_golden), "\n", trim: true),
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

  @doc "A plain JAR with the given files, and the elements the jar analyzer would find."
  def plain_jar(files) do
    entries = for {name, content} <- files, do: {String.to_charlist(name), content}
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", entries, [:memory])

    artifact =
      SdmSdk.Element.new("artifact", "app", "app", attributes: %{"layout" => "plain"})

    library =
      SdmSdk.Element.new("library", "app", "path:lib/flyway-core-9.jar",
        parent: artifact.id,
        attributes: %{"path" => "lib/flyway-core-9.jar"}
      )

    {bytes, [artifact, library]}
  end

  @doc "An analyzer input with the JAR as jar source `app`."
  def input(bytes \\ shop(), elements \\ shop_elements(), options \\ %{}) do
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
