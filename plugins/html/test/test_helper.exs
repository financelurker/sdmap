# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapHtmlAnalyzer.TestHelper do
  @moduledoc false

  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.Contract

  @fixtures Path.expand("fixtures/petclinic", __DIR__)

  @doc "The files of the pet clinic fixture: `{path below the classpath root, bytes}`, sorted."
  def files do
    for path <- Path.wildcard(Path.join(@fixtures, "**/*"), match_dot: true),
        File.regular?(path),
        do: {Path.relative_to(path, @fixtures), File.read!(path)}
  end

  @doc "A Spring Boot JAR of `files`, with entries in the given order."
  def jar(files \\ files()) do
    entries =
      for {name, bytes} <- files, do: {~c"BOOT-INF/classes/" ++ String.to_charlist(name), bytes}

    {:ok, {_, bytes}} = :zip.create(~c"petclinic.jar", entries, [:memory])
    bytes
  end

  @doc """
  What `jar` and `spring` would find: the artifact, a template or resource
  file for each HTML document, and two operations a controller exposes in
  the namespace `petclinic`.
  """
  def elements(files \\ files()) do
    artifact =
      Element.new("artifact", "app", "artifact",
        name: "petclinic.jar",
        attributes: %{"layout" => "spring-boot"}
      )

    documents =
      for {path, _} <- files, Path.extname(path) in [".html", ".htm"] do
        type = if String.starts_with?(path, "templates/"), do: "template", else: "resource_file"

        Element.new(type, "app", path,
          parent: artifact.id,
          attributes: %{"path" => "BOOT-INF/classes/" <> path, "media_type" => "text/html"}
        )
      end

    method =
      Element.new("function", "app", "org.example.OwnerController#find()V", parent: artifact.id)

    operations =
      for address <- ["GET /owners/find", "POST /owners/{}/edit"] do
        Element.new("operation", "app", Contract.key("http", "petclinic", address),
          name: address,
          parent: artifact.id,
          attributes: %{"contract" => Contract.attribute("call", "http", "petclinic", address)}
        )
      end

    [artifact, method] ++ documents ++ operations
  end

  @doc "The `exposes` links of the operations in `elements`."
  def links(elements) do
    method = Enum.find(elements, &(&1.type == "function"))
    for e <- elements, e.type == "operation", do: Link.new("exposes", method.id, e.id)
  end

  @doc "An analyzer input with one template `templates/p.html` holding `html`."
  def page_input(html, opts \\ []) do
    files = [{"templates/p.html", html}]
    input(Keyword.merge([files: files], opts))
  end

  @doc """
  An analyzer input with the JAR as jar source `app`, whose files are read
  as the `jar` connector reads them: by their names in the JAR.
  """
  def input(opts \\ []) do
    files = Keyword.get(opts, :files, files())
    bytes = Keyword.get_lazy(opts, :jar, fn -> jar(files) end)
    elements = Keyword.get_lazy(opts, :elements, fn -> elements(files) end)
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
          origin: "build/petclinic.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      file_reader: fn "app" -> open(bytes) end,
      elements: elements,
      links: Keyword.get_lazy(opts, :links, fn -> links(elements) end),
      analyzers: Keyword.get(opts, :analyzers, []),
      options: Keyword.get(opts, :options, %{}),
      dialects: Keyword.get(opts, :dialects, [])
    }
  end

  defp open(bytes) do
    case :zip.unzip(bytes, [:memory]) do
      {:ok, entries} ->
        files = Map.new(entries, fn {name, data} -> {List.to_string(name), data} end)

        {:ok,
         fn path ->
           with :error <- Map.fetch(files, path),
                do: {:error, Diagnostic.error(:unknown_entry, "no such file", %{"entry" => path})}
         end}

      {:error, _} ->
        {:error, Diagnostic.error(:invalid_jar, "cannot read the JAR", %{"item" => "artifact"})}
    end
  end
end
