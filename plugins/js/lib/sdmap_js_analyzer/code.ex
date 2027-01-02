# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Code do
  @moduledoc """
  Analyzer `js_code`: reads the TypeScript and JavaScript of the projects
  that the map has as artifacts with the attribute `npm`, and adds their
  folders, files, classes, interfaces, enums, types and functions, and what
  uses what (see the specification's "Attributes of JavaScript and
  TypeScript elements").

  It follows the imports from the file where each application or library
  starts, as the compiler and the bundler do. What it does not get to,
  such as tests, is not in the map, and the artifact says which files these
  are (`unreached_files`). A project without such a file is read whole.

  The imports also say which packages an application needs. Where its
  `package.json` is not its own, its artifact gets the `depends_on` link
  that the artifact of the workspace has.

  The code is parsed and never runs. Functions within functions are not in
  the map yet. Of each construct that the map leaves out so far, the artifact
  says how often the code has it (see `SdmapJsAnalyzer.Code.Gaps`). It has no
  options.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJs.Json
  alias SdmapJsAnalyzer.Code.{Elements, Gaps, Project}
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Enrichment, Link, Options, Ui}

  @named 5

  # Part of Node.js.
  @builtin ~w(assert async_hooks buffer child_process cluster console constants crypto dgram
              diagnostics_channel dns domain events fs http http2 https inspector module net os
              path perf_hooks process punycode querystring readline repl stream string_decoder
              sys timers tls trace_events tty url util v8 vm wasi worker_threads zlib)

  @impl true
  def type, do: "js_code"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides,
    do: [
      "artifact.diagnostics",
      "artifact.unread",
      "depends_on",
      "function",
      "namespace",
      "references",
      "unit"
    ]

  @impl true
  def reads, do: ["artifact", "depends_on", "library"]

  @doc "Applies if an artifact of the map is built by an npm project."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &npm?/1)

  defp npm?(element),
    do: element.type == "artifact" and is_map(element.attributes["npm"])

  @impl true
  def validate_options(options),
    do:
      Options.check(options, fn key, _ ->
        [{"/" <> key, "is not an option of the js_code analyzer"}]
      end)

  @impl true
  def analyze(input) do
    artifacts = input.elements |> Enum.filter(&npm?/1) |> Enum.group_by(&root(&1.source))
    sources = Enum.group_by(input.sources, &root(&1.id))

    found =
      for {root, artifacts} <- Enum.sort(artifacts) do
        sources = Map.get(sources, root, [])
        # The links of the packages come from the map, so they are not part of what is kept.
        digests = for s <- sources, i <- s.items, do: {s.id, i.key, i.sha256}
        owners = for a <- artifacts, do: {a.id, a.source, a.attributes["npm"]}

        {elements, links, enrichments, diagnostics, packages} =
          input.keep.({digests, owners}, fn -> code(root, sources, owners, input) end)

        {needs, unknown} = needs(packages, artifacts, input)
        {elements, links ++ needs, enrichments, diagnostics ++ unknown}
      end

    {:ok,
     %Contribution{
       elements: Enum.flat_map(found, &elem(&1, 0)),
       links: Enum.flat_map(found, &elem(&1, 1)),
       enrichments: Enum.flat_map(found, &elem(&1, 2)),
       diagnostics: Enum.flat_map(found, &elem(&1, 3))
     }}
  end

  # A part is named after its source (`shop/web`).
  defp root(source), do: source |> String.split("/", parts: 2) |> hd()

  defp code(root, sources, owners, input) do
    homes = for s <- sources, i <- s.items, into: %{}, do: {i.key, s.id}
    read = fn path -> input.read.(Map.get(homes, path, root), path) end
    artifacts = Map.new(owners, fn {id, source, _} -> {source, id} end)
    # The files outside of a single project have no artifact of their own.
    [{rest, _, _} | _] = owners
    home = fn path -> {homes[path], Map.get(artifacts, homes[path], rest)} end

    parts =
      for {_, source, npm} <- owners, npm["kind"] != "workspace" do
        %{
          id: source,
          main: npm["main"] || [],
          tsconfig: npm["tsconfig"],
          replaced: Map.new(npm["replaced"] || [], &{&1["file"], &1["by"]})
        }
      end

    project = Project.read(parts, homes, packages(owners, read), internal(owners, read), read)
    {notes, diagnostics} = notes(project, home, read)

    {Elements.elements(project, home), Elements.references(project, home), notes, diagnostics,
     used(project, home)}
  end

  # The projects that others import by the name in their package.json.
  defp packages(owners, read) do
    for {_, _, %{"package" => path} = npm} <- owners,
        npm["kind"] != "workspace",
        Path.dirname(path) == Map.get(npm, "root", "."),
        {:ok, content} <- [read.(path)],
        {:ok, %{"name" => name} = object} when is_binary(name) <- [Json.object(content)],
        into: %{},
        do:
          {name,
           %{root: Map.get(npm, "root", ""), object: object, main: List.first(npm["main"] || [])}}
  end

  # The names that start with `#`, which a package.json has for the code around it.
  defp internal(owners, read) do
    for {_, _, %{"package" => path}} <- owners,
        {:ok, content} <- [read.(path)],
        {:ok, %{"imports" => %{} = imports}} <- [Json.object(content)],
        uniq: true,
        do: {path |> Path.dirname() |> String.replace(~r/\A\.\z/, ""), imports}
  end

  ## What is not known

  defp notes(project, home, read) do
    files = Enum.sort(project.files)

    missing =
      for {path, file} <- files, {source, line} <- file.missing do
        {home.(path),
         note("unresolved_import", "no file found for the import #{source}", path, line)}
      end

    invalid =
      for {path, %{invalid: {code, line}}} <- files,
          do: {home.(path), note(code, nil, path, line)}

    unreached =
      for {artifact, paths} <- Enum.group_by(project.unreached, &elem(home.(&1), 1)),
          do:
            {{nil, artifact}, note("unreached_files", "nothing imports #{list(paths)}", nil, nil)}

    unread = MapSet.new(invalid, fn {{_, artifact}, _} -> artifact end)

    enrichments =
      for {artifact, notes} <-
            (missing ++ invalid ++ unreached ++ gaps(project, home, read))
            |> Enum.group_by(fn {{_, artifact}, _} -> artifact end, &elem(&1, 1))
            |> Enum.sort() do
        attributes = %{"diagnostics" => Ui.diagnostics(notes)}

        Enrichment.new(artifact,
          attributes:
            if(artifact in unread,
              do: Map.put(attributes, "unread", "incomplete"),
              else: attributes
            )
        )
      end

    warnings =
      for {{source, _}, %{"path" => path, "code" => code} = note} <- invalid do
        Diagnostic.warning(:skipped_file, "the file is not read: #{code}", %{
          "source" => source,
          "item" => path,
          "line" => note["line"]
        })
      end

    {enrichments, warnings}
  end

  # What the code holds and no analyzer evaluates.
  defp gaps(project, home, read) do
    catalog = Gaps.read()

    for {artifact, files} <- Enum.group_by(project.files, &elem(home.(elem(&1, 0)), 1)),
        gap <- Gaps.diagnostics(catalog, files, read, type()),
        do: {{nil, artifact}, gap}
  end

  defp note(code, detail, path, line) do
    %{
      "code" => code,
      "analyzer" => type(),
      "detail" => detail,
      "path" => path,
      "line" => line
    }
    |> Map.reject(fn {_, value} -> value == nil end)
  end

  defp list(names) do
    {named, more} = Enum.split(names, @named)
    Enum.join(named, ", ") <> if(more == [], do: "", else: " and #{length(more)} more")
  end

  ## Packages

  # The packages that the code of each artifact imports.
  defp used(project, home) do
    for {path, file} <- project.files,
        {_source, {:package, name}} <- file.targets,
        uniq: true do
      {path |> home.() |> elem(1), name}
    end
    |> Enum.sort()
  end

  # An artifact without links of its own gets those of the workspace for
  # the packages that its code imports.
  defp needs(used, artifacts, input) do
    names = Map.new(for %{type: "library"} = e <- input.elements, do: {e.id, name(e)})
    artifacts = Map.new(artifacts, &{&1.id, &1})

    own =
      input.links |> Enum.filter(&(&1.type == "depends_on" and is_map_key(artifacts, &1.from)))

    linked = Enum.group_by(own, & &1.from)

    workspace =
      for {id, %{attributes: %{"npm" => %{"kind" => "workspace"}}}} <- artifacts,
          link <- Map.get(linked, id, []),
          into: %{},
          do: {names[link.to], link}

    asked = for {id, links} <- linked, link <- links, into: MapSet.new(), do: {id, names[link.to]}

    {links, unknown} =
      used
      |> Enum.reject(fn {id, name} -> asked?(asked, id, name) or builtin?(name) end)
      |> Enum.map(fn {id, name} -> {id, name, workspace[name] || workspace[types(name)]} end)
      |> Enum.split_with(&elem(&1, 2))

    {for(
       {id, _, link} <- links,
       link.from != id,
       do: Link.new("depends_on", id, link.to, link.attributes)
     ), unknown(unknown, artifacts)}
  end

  defp asked?(asked, id, name), do: {id, name} in asked or {id, types(name)} in asked

  # The package with the types of one that has none, or that is only types.
  defp types("@" <> name), do: "@types/" <> String.replace(name, "/", "__")
  defp types(name), do: "@types/" <> name

  defp builtin?(name), do: String.starts_with?(name, "node:") or name in @builtin

  defp name(library) do
    case library.attributes["purl"] do
      "pkg:npm/" <> rest -> rest |> String.split("@") |> named() |> URI.decode()
      _ -> library.name
    end
  end

  # The `@` of a scope is written as `%40`.
  defp named([name | _]), do: name

  # Of the result of a build, nothing says what it needs.
  defp unknown(unknown, artifacts) do
    for {id, names} <- unknown |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.sort(),
        artifacts[id].attributes["npm"]["package"] do
      message = "the code imports packages that no package.json names: #{list(names)}"
      Diagnostic.warning(:undeclared_package, message, %{"source" => artifacts[id].source})
    end
  end
end
