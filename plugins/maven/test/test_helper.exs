# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapMavenAnalyzer.TestHelper do
  @moduledoc false

  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Source

  @doc """
  Writes a Maven project to `dir`/shop: `api` (built), `core` (not built),
  `web` (a WAR with a name of its own) and `batch`, which only a profile adds.
  """
  def write_project(dir) do
    write(dir, "pom.xml", """
    <project><groupId>g</groupId><artifactId>shop</artifactId><version>1</version>
    <packaging>pom</packaging>
    <modules><module>api</module><module>core</module><module>web</module></modules>
    <properties><db.password>s3cret</db.password></properties>
    <profiles>
      <profile><id>dev</id><activation><activeByDefault>true</activeByDefault></activation></profile>
      <profile><id>nightly</id><modules><module>batch</module></modules></profile>
    </profiles></project>
    """)

    for name <- ~w(api core batch), do: write(dir, "#{name}/pom.xml", module_pom(name))

    write(
      dir,
      "web/pom.xml",
      module_pom("web", "<packaging>war</packaging><build><finalName>ROOT</finalName></build>")
    )

    write(dir, "api/target/api-1.jar", "api")
    write(dir, "web/target/ROOT.war", "web")
  end

  def module_pom(name, more \\ ""),
    do:
      "<project><parent><groupId>g</groupId><artifactId>shop</artifactId><version>1</version></parent>" <>
        "<artifactId>#{name}</artifactId>#{more}</project>"

  def write(dir, path, content) do
    file = Path.join([dir, "shop", path])
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, content)
  end

  @doc "Puts a POM into the local Maven repository `dir`/m2."
  def write_repository(dir, group, artifact, version, content) do
    folder = Path.join([dir, "m2", String.replace(group, ".", "/"), artifact, version])
    File.mkdir_p!(folder)

    File.write!(
      Path.join(folder, "#{artifact}-#{version}.pom"),
      "<project><groupId>#{group}</groupId><artifactId>#{artifact}</artifactId>" <>
        "<version>#{version}</version>#{content}</project>"
    )
  end

  @doc "The XML of a dependency."
  def dependency(group, artifact, version \\ nil, more \\ "") do
    "<dependency><groupId>#{group}</groupId><artifactId>#{artifact}</artifactId>" <>
      if(version, do: "<version>#{version}</version>", else: "") <> more <> "</dependency>"
  end

  @doc "A JAR whose pom.properties name the module `g:<artifact>:<version>`."
  def jar(artifact, version \\ "1") do
    entry = ~c"META-INF/maven/g/#{artifact}/pom.properties"
    properties = "groupId=g\nartifactId=#{artifact}\nversion=#{version}\n"
    {:ok, {_, bytes}} = :zip.create(~c"x.jar", [{entry, properties}], [:memory])
    bytes
  end

  def source(dir, options \\ %{}, more \\ []) do
    struct!(
      %Source{
        id: "shop",
        type: "maven",
        mode: :refreshed,
        base_dir: dir,
        revision: nil,
        options: Map.merge(%{"path" => "shop", "repository" => "m2"}, options)
      },
      more
    )
  end

  @doc "The analyzer's input for what the connector delivered."
  def input(acquisition, elements) do
    entries = [
      {"shop", "maven", acquisition.items}
      | for(p <- acquisition.parts, do: {"shop/" <> p.name, p.type, p.items})
    ]

    contents =
      for {id, _, items} <- entries, item <- items, into: %{} do
        bytes =
          case item.content do
            {:binary, bytes} -> bytes
            {:file, file} -> File.read!(file)
          end

        {{id, item.key}, bytes}
      end

    sources =
      for {id, type, items} <- entries do
        items =
          for i <- items do
            %{
              key: i.key,
              origin: i.origin,
              revision: i.revision,
              size: byte_size(contents[{id, i.key}]),
              sha256: SdmapSpec.Id.digest(contents[{id, i.key}])
            }
          end

        %SnapshotSource{id: id, type: type, mode: :refreshed, items: items}
      end

    %Input{
      sources: sources,
      read: fn id, key -> {:ok, Map.fetch!(contents, {id, key})} end,
      elements: elements,
      links: [],
      options: %{}
    }
  end
end
