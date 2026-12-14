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

  def fixture, do: File.read!(@fixture)

  @contracts ~w(operation channel dataset trigger)

  @doc "How tests name an element: a contract by its name, any other element by its key."
  def label(%{type: type, name: name}) when type in @contracts, do: name
  def label(element), do: element.key

  def jar_elements do
    for line <- String.split(File.read!(@jar_golden), "\n", trim: true),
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
