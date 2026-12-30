# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJavaIo.TestHelper do
  @moduledoc false

  # The file app of the JAR plugin's tests, and what the jar and spring
  # analyzers find in it (their golden files). Plugins do not depend on
  # each other, so their results are read from those files instead of
  # computed.
  @app Path.expand("../../jar/test/fixtures/file-app/file-app.jar", __DIR__)
  @golden Path.expand("../../jar/test/golden/file-app.jsonl", __DIR__)
  @spring_golden Path.expand("../../spring/test/golden/file-app.jsonl", __DIR__)
  @cli_app Path.expand("../../jar/test/fixtures/cli-app/cli-app.jar", __DIR__)
  @cli_golden Path.expand("../../jar/test/golden/cli-app.jsonl", __DIR__)
  @messaging Path.expand("../../jar/test/fixtures/messaging-app/messaging-app.jar", __DIR__)
  @messaging_golden Path.expand("../../jar/test/golden/messaging-app.jsonl", __DIR__)
  @http Path.expand("../../jar/test/fixtures/http-clients-app/http-clients-app.jar", __DIR__)
  @http_golden Path.expand("../../jar/test/golden/http-clients-app.jsonl", __DIR__)

  @doc "The file app: reads and writes files through java.io and java.nio.file."
  def app, do: File.read!(@app)

  @doc """
  What the jar analyzer finds in the file app, and the elements the spring
  analyzer adds (its resource files and datasets): their elements and
  links.
  """
  def jar_result(paths \\ [@golden, @spring_golden]) do
    lines =
      for path <- paths,
          line <- String.split(File.read!(path), "\n", trim: true),
          do: JSON.decode!(line)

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
  An analyzer input with the file app as jar source `app`, or with the
  command line app (`:cli`), the messaging app (`:messaging`) or the HTTP clients
  app (`:http`), which only the jar analyzer has read.
  """
  def input(options \\ %{}, app \\ :files) do
    {bytes, {elements, links}} =
      case app do
        :files -> {app(), jar_result()}
        :cli -> {File.read!(@cli_app), jar_result([@cli_golden])}
        :messaging -> {File.read!(@messaging), jar_result([@messaging_golden])}
        :http -> {File.read!(@http), jar_result([@http_golden])}
      end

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
          origin: "build/file-app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: links,
      options: options
    }
  end

  @doc "Of the links of a class whose methods hand a text on, whether each is possible."
  def handed(input, contribution, class) do
    keys = Map.new(input.elements ++ contribution.elements, &{&1.id, &1.key})

    for l <- contribution.links,
        [_, method] <- [String.split(keys[l.from], ".#{class}#")],
        into: %{},
        do: {{l.type, method |> String.split("(") |> hd()}, l.attributes["runs"]}
  end
end
