# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `maven`: says of the artifacts of a `maven` source which module
  of the project they are and what they depend on.

  Each artifact gets the attribute `maven` (see the specification's
  "Attributes of Maven modules"): the module's POM and packaging and the
  profiles it can be built with. A module without a built artifact gets an
  `artifact` of its own with its coordinates, and a warning, unless only a
  profile that is not applied adds it to the project.

  Each artifact `depends_on` what its module declares, or inherits from a
  parent: the artifact of another module of the project, the library it
  bundles, or else a `library` of its own with `bundled: false`. A bundled
  library that does not name its Maven coordinates gets those of the only
  dependency, declared or managed, that its file name fits.

  The project is read from the POMs in the snapshot, through
  `SdmapMaven.Project`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapMaven.Project
  alias SdmapMavenAnalyzer.Connector
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Element, Enrichment, Link}

  # From the widest to the narrowest.
  @scopes ["compile", "runtime", "provided", "system"]

  @impl true
  def type, do: "maven"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides do
    ["artifact", "artifact.maven", "depends_on", "library"] ++
      ["library.artifact", "library.group", "library.purl", "library.version"]
  end

  @impl true
  def reads, do: ["artifact", "library"]

  @doc "Applies if the snapshot has a source of type `maven`."
  @impl true
  def applies?(input), do: projects(input) != []

  @impl true
  def validate_options(options) do
    case for {key, _} <- Enum.sort(options),
             do: {"/" <> key, "is not an option of the maven analyzer"} do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  # The projects, without their parts, which have no modules.json.
  defp projects(input) do
    for %{type: "maven"} = source <- input.sources,
        Enum.any?(source.items, &(&1.key == Connector.modules_key())),
        do: source
  end

  @impl true
  def analyze(input) do
    artifacts = for %{type: "artifact"} = e <- input.elements, into: %{}, do: {e.source, e.id}
    types = Map.new(input.sources, &{&1.id, &1.type})
    libraries = for %{type: "library"} = e <- input.elements, do: e
    libraries = libraries |> Enum.sort_by(& &1.id) |> Enum.group_by(& &1.parent)
    found = Enum.flat_map(projects(input), &project(&1, input, artifacts, types, libraries))

    {:ok,
     %Contribution{
       elements: for(%Element{} = e <- found, do: e),
       links: for(%Link{} = l <- found, do: l),
       enrichments: for(%Enrichment{} = e <- found, do: e),
       diagnostics: for(%Diagnostic{} = d <- found, do: d)
     }}
  end

  defp project(source, input, artifacts, types, libraries) do
    with {:ok, json} <- input.read.(source.id, Connector.modules_key()),
         {:ok, %{"profiles" => profiles, "parts" => parts}} <- JSON.decode(json) do
      project =
        Project.load(&item(source, input, &1),
          profiles: profiles,
          repository: &item(source, input, Connector.repository_key(&1))
        )

      modules =
        for module <- project.modules, name = parts[module.pom] do
          part = "#{source.id}/#{name}"
          {module, part, module(module, part, artifacts[part], types[part])}
        end

      # The artifact of each module of the project, by its coordinates.
      targets =
        for {module, part, [_ | _]} <- modules, into: %{} do
          {{module.group, module.artifact}, {module.version, artifact(part)}}
        end

      for {module, part, [_ | _] = found} <- modules,
          result <-
            found ++ dependencies(module, part, targets, Map.get(libraries, artifact(part), [])),
          do: result
    else
      _ ->
        message = "the item #{Connector.modules_key()} cannot be read"
        [Diagnostic.warning(:invalid_project, message, %{"source" => source.id})]
    end
  end

  defp item(source, input, key) do
    if Enum.any?(source.items, &(&1.key == key)),
      do: input.read.(source.id, key),
      else: {:error, :enoent}
  end

  defp artifact(part), do: Element.new("artifact", part, "artifact").id

  # An artifact another analyzer found, or a module that was not built.
  defp module(module, _part, artifact, "jar") when is_binary(artifact),
    do: [Enrichment.new(artifact, attributes: %{"maven" => attribute(module, true)})]

  defp module(module, part, nil, "maven") do
    name = [module.artifact || Path.dirname(module.pom), module.version]

    element =
      Element.new("artifact", part, "artifact",
        name: name |> Enum.reject(&is_nil/1) |> Enum.join(" "),
        attributes:
          Map.reject(
            %{
              "group" => module.group,
              "artifact" => module.artifact,
              "version" => module.version,
              "purl" => purl(module),
              "maven" => attribute(module, false)
            },
            fn {_, value} -> value == nil end
          )
      )

    [element | not_built(module, part)]
  end

  # The jar analyzer has reported that it cannot read the artifact.
  defp module(_module, _part, _artifact, _type), do: []

  defp not_built(%{only_in_profiles: []} = module, part) do
    message =
      "the snapshot has no built artifact of #{module.pom}, so its code is missing; " <>
        "build the project (mvn package) before sdmap acquire"

    [Diagnostic.warning(:module_not_built, message, %{"source" => part})]
  end

  defp not_built(_module, _part), do: []

  defp purl(%{group: g, artifact: a, version: v})
       when is_binary(g) and is_binary(a) and is_binary(v),
       do: "pkg:maven/#{g}/#{a}@#{v}"

  defp purl(_), do: nil

  defp attribute(module, built?) do
    %{
      "pom" => module.pom,
      "packaging" => module.packaging,
      "built" => built?,
      "profiles" =>
        for p <- module.profiles do
          %{
            "id" => p.id,
            "declared_in" => p.declared_in,
            "activation" => p.activation,
            "changes" => p.changes,
            "applied" => p.applied
          }
        end
    }
    |> then(fn attribute ->
      if module.only_in_profiles == [],
        do: attribute,
        else: Map.put(attribute, "only_in_profiles", module.only_in_profiles)
    end)
  end

  ## Dependencies

  defp dependencies(module, part, targets, bundled) do
    from = artifact(part)
    {named, enrichments} = name(bundled, module)

    # `at` is the element depended on, `new` the library to add for it.
    found =
      for d <- module.dependencies do
        case find(d, targets, named) do
          nil -> %{at: library(d, part, from).id, new: library(d, part, from), dependency: d}
          id -> %{at: id, new: nil, dependency: d}
        end
      end

    links =
      for {to, same} <- found |> Enum.group_by(& &1.at, & &1.dependency) |> Enum.sort(),
          to != from,
          do: Link.new("depends_on", from, to, link(same))

    new = for(%{new: %Element{} = e} <- found, uniq: true, do: e)
    enrichments ++ new ++ links ++ without_version(module, part)
  end

  # The module of the project, or else the bundled library.
  defp find(d, targets, named) do
    case targets[{d.group, d.artifact}] do
      {version, id} when d.version in [nil, version] ->
        id

      _ ->
        same = Enum.filter(named, &(&1.group == d.group and &1.artifact == d.artifact))
        exact = Enum.find(same, &(&1.classifier == d.classifier and &1.version == d.version))
        library = exact || Enum.find(same, &(&1.classifier == d.classifier)) || List.first(same)
        library && library.id
    end
  end

  # One link for all the dependencies that lead to the same element, such
  # as those on a module's JAR and on its classes with a classifier.
  defp link(dependencies) do
    scope = Enum.min_by(dependencies, &Enum.find_index(@scopes, fn s -> s == &1.scope end)).scope
    profiles = Enum.map(dependencies, & &1.profiles)

    %{"scope" => scope}
    |> then(
      &if Enum.all?(dependencies, fn d -> d.optional end),
        do: Map.put(&1, "optional", true),
        else: &1
    )
    |> then(
      &if [] in profiles,
        do: &1,
        else: Map.put(&1, "profiles", profiles |> Enum.concat() |> Enum.uniq() |> Enum.sort())
    )
  end

  # A library that the artifact needs but does not bundle.
  defp library(d, part, artifact) do
    qualifiers =
      for {name, value} <- [{"classifier", d.classifier}, {"type", d.type}],
          value not in [nil, "jar"],
          do: "#{name}=#{URI.encode_www_form(value)}"

    purl =
      "pkg:maven/#{d.group}/#{d.artifact}" <>
        if(d.version, do: "@" <> d.version, else: "") <>
        if(qualifiers == [], do: "", else: "?" <> Enum.join(qualifiers, "&"))

    attributes = %{
      "bundled" => false,
      "purl" => purl,
      "group" => d.group,
      "artifact" => d.artifact
    }

    Element.new("library", part, purl,
      name: Enum.join([d.artifact | List.wrap(d.version)], " "),
      parent: artifact,
      layers: ["libraries"],
      attributes: if(d.version, do: Map.put(attributes, "version", d.version), else: attributes)
    )
  end

  # The bundled libraries with coordinates, and the enrichments of those
  # that get them from the POMs.
  defp name(bundled, module) do
    by_file =
      for d <- module.dependencies ++ module.managed,
          is_binary(d.group) and is_binary(d.artifact) and is_binary(d.version),
          reduce: %{} do
        acc ->
          file = Enum.join([d.artifact, d.version | List.wrap(d.classifier)], "-") <> ".jar"
          c = Map.take(d, [:group, :artifact, :version, :classifier])
          Map.update(acc, file, [c], &Enum.uniq([c | &1]))
      end

    for library <- bundled, reduce: {[], []} do
      {named, enrichments} ->
        file = Path.basename(library.attributes["path"] || "")

        case {library.attributes, by_file[file]} do
          {%{"group" => g, "artifact" => a, "version" => v}, _} ->
            {[%{id: library.id, group: g, artifact: a, version: v, classifier: nil} | named],
             enrichments}

          {_, [c]} ->
            {[Map.put(c, :id, library.id) | named], [coordinates(library, c) | enrichments]}

          _ ->
            {named, enrichments}
        end
    end
  end

  defp coordinates(library, c) do
    qualifier = if c.classifier, do: "?classifier=" <> URI.encode_www_form(c.classifier), else: ""

    Enrichment.new(library.id,
      attributes: %{
        "purl" => "pkg:maven/#{c.group}/#{c.artifact}@#{c.version}" <> qualifier,
        "group" => c.group,
        "artifact" => c.artifact,
        "version" => c.version
      }
    )
  end

  defp without_version(module, part) do
    case for d <- module.dependencies, d.version == nil, do: "#{d.group}:#{d.artifact}" do
      [] ->
        []

      names ->
        message =
          "#{module.pom} depends on libraries whose version the POMs in the snapshot do not " <>
            "say: #{names |> Enum.uniq() |> Enum.join(", ")}"

        [Diagnostic.warning(:unknown_version, message, %{"source" => part})]
    end
  end
end
