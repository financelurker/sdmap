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
  dependency, needed or managed, that its file name fits.

  Libraries `depends_on` what they need in turn, as Maven resolves it for
  the module, and have the `licenses` that their POMs name. What another
  module of the project needs is linked at its artifact, and in addition
  only where an artifact bundles that module.

  The project is read from the POMs in the snapshot, through
  `SdmapMaven.Project`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapMaven.{Project, Resolution}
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
      ["library.artifact", "library.group", "library.licenses", "library.purl", "library.version"]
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
              "purl" =>
                module.version &&
                  purl(coordinates({module.group, module.artifact, "jar", nil}, module.version)),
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

  defp purl(%{group: g, artifact: a} = c) when is_binary(g) and is_binary(a) do
    qualifiers =
      for {name, value} <- [{"classifier", c.classifier}, {"type", c.type}],
          value not in [nil, "jar"],
          do: "#{name}=#{URI.encode_www_form(value)}"

    "pkg:maven/#{g}/#{a}" <>
      if(c.version, do: "@" <> c.version, else: "") <>
      if(qualifiers == [], do: "", else: "?" <> Enum.join(qualifiers, "&"))
  end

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
    nodes = for n <- module.resolved, into: %{}, do: {n.key, coordinates(n.key, n.version)}
    {named, enrichments} = name(bundled, Map.values(nodes), module)

    context = %{
      part: part,
      artifact: artifact(part),
      targets: targets,
      nodes: nodes,
      named: named
    }

    licenses = for n <- module.resolved, into: %{}, do: {nodes[n.key], licenses(n.licenses)}
    found = declared(module, context) ++ behind(module, context)

    enrichments ++
      libraries(found, context, licenses) ++
      links(found) ++
      licensed(named, licenses) ++ versions(module, part, Map.values(nodes), named)
  end

  # What the module declares: from which element to which, the coordinates
  # of the latter and the dependency.
  defp declared(module, context) do
    keys = for n <- module.resolved, as <- n.declared, into: %{}, do: {as, n.key}

    for d <- module.dependencies do
      key = keys[{d.group, d.artifact, d.type, d.classifier}]
      c = context.nodes[key] || coordinates(Resolution.key(d), d.version)
      {{context.artifact, target(c, context.targets) || library_id(c, context)}, c, d}
    end
  end

  # The same for what the libraries need. What lies behind another module is
  # linked there, unless this artifact bundles that module.
  defp behind(module, context) do
    nodes = Map.new(module.resolved, &{&1.key, &1})
    keys = for n <- module.resolved, n.declared != [], library?(n.key, context), do: n.key

    for {key, _} <- keys |> reached(nodes, context, %{}) |> Enum.sort(),
        {to, scope} <- nodes[key].needs do
      c = context.nodes[to]
      ends = {inner_id(context.nodes[key], context), inner_id(c, context)}
      {ends, c, %{scope: scope, optional: false, profiles: []}}
    end
  end

  defp reached([], _nodes, _context, seen), do: seen

  defp reached([key | rest], nodes, context, seen) when is_map_key(seen, key),
    do: reached(rest, nodes, context, seen)

  defp reached([key | rest], nodes, context, seen) do
    next = for {to, _} <- nodes[key].needs, library?(to, context), do: to
    reached(next ++ rest, nodes, context, Map.put(seen, key, true))
  end

  defp library?(key, context) do
    c = context.nodes[key]
    find(c, context.named) != nil or target(c, context.targets) == nil
  end

  # A library sees another module as its artifact bundles it, if it does.
  defp inner_id(c, context) do
    if find(c, context.named),
      do: library_id(c, context),
      else: target(c, context.targets) || library_id(c, context)
  end

  defp links(found) do
    for {{from, to}, same} <-
          found |> Enum.group_by(&elem(&1, 0), &elem(&1, 2)) |> Enum.sort(),
        from != to,
        do: Link.new("depends_on", from, to, link(same))
  end

  # The libraries found that no other analyzer has.
  defp libraries(found, context, licenses) do
    known =
      Map.new(
        Enum.map(context.named, &{&1.id, true}) ++
          for({_, {_, id}} <- context.targets, do: {id, true})
      )

    for {{_, to}, c, _} <- found,
        not is_map_key(known, to),
        uniq: true,
        do: library(c, context, licenses[c] || %{})
  end

  defp coordinates({group, artifact, type, classifier}, version),
    do: %{group: group, artifact: artifact, type: type, classifier: classifier, version: version}

  # The artifact of the module of the project with these coordinates.
  defp target(c, targets) do
    case targets[{c.group, c.artifact}] do
      {version, id} when c.version in [nil, version] -> id
      _ -> nil
    end
  end

  # The bundled library, in this version or else in another.
  defp find(c, named) do
    same = Enum.filter(named, &(&1.group == c.group and &1.artifact == c.artifact))

    Enum.find(same, &(&1.classifier == c.classifier and &1.version == c.version)) ||
      Enum.find(same, &(&1.classifier == c.classifier)) || List.first(same)
  end

  defp library_id(c, context), do: (find(c, context.named) || library(c, context, %{})).id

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
  defp library(c, context, licenses) do
    Element.new("library", context.part, purl(c),
      name: Enum.join([c.artifact | List.wrap(c.version)], " "),
      parent: context.artifact,
      layers: ["libraries"],
      attributes: c |> attributes() |> Map.put("bundled", false) |> Map.merge(licenses)
    )
  end

  defp attributes(c) do
    attributes = %{"purl" => purl(c), "group" => c.group, "artifact" => c.artifact}
    if c.version, do: Map.put(attributes, "version", c.version), else: attributes
  end

  # The bundled libraries with coordinates, and the enrichments of those
  # that get them from the POMs.
  defp name(bundled, nodes, module) do
    declared =
      for d <- module.dependencies ++ module.managed,
          is_binary(d.group) and is_binary(d.artifact),
          do: coordinates(Resolution.key(d), d.version)

    by_file =
      for %{version: version, type: "jar"} = c when is_binary(version) <- nodes ++ declared,
          reduce: %{} do
        acc ->
          file = Enum.join([c.artifact, version | List.wrap(c.classifier)], "-") <> ".jar"
          Map.update(acc, file, [c], &Enum.uniq([c | &1]))
      end

    for library <- bundled, reduce: {[], []} do
      {named, enrichments} ->
        file = Path.basename(library.attributes["path"] || "")

        case {library.attributes, by_file[file]} do
          {%{"group" => g, "artifact" => a, "version" => v}, _} ->
            c = coordinates({g, a, "jar", nil}, v)
            {[Map.put(c, :id, library.id) | named], enrichments}

          {_, [c]} ->
            {[Map.put(c, :id, library.id) | named],
             [Enrichment.new(library.id, attributes: attributes(c)) | enrichments]}

          _ ->
            {named, enrichments}
        end
    end
  end

  # As the POMs name them; a bundled library has them only if it is the
  # version that the POMs give.
  defp licenses([]), do: %{}

  defp licenses(licenses) do
    named =
      for l <- licenses,
          do: Map.reject(%{"name" => l.name, "url" => l.url}, &(elem(&1, 1) == nil))

    %{"licenses" => named}
  end

  defp licensed(named, licenses) do
    for library <- named,
        %{"licenses" => _} = attributes <- [licenses[Map.delete(library, :id)]],
        do: Enrichment.new(library.id, attributes: attributes)
  end

  # Warnings about versions that are unknown, or not those of the artifact.
  defp versions(module, part, nodes, named) do
    unknown =
      for %{version: nil} = c <- module.dependencies ++ nodes,
          uniq: true,
          do: "#{c.group}:#{c.artifact}"

    other =
      for %{version: version} = c when is_binary(version) <- nodes,
          %{version: bundled} when bundled != version <- [find(c, named)],
          uniq: true,
          do: "#{c.group}:#{c.artifact} #{bundled} instead of #{version}"

    for {code, text, [_ | _] = list} <- [
          {:unknown_version,
           "depends on libraries whose version the POMs in the snapshot do not say", unknown},
          {:other_version, "was built with other versions than its POMs give", other}
        ],
        do:
          Diagnostic.warning(
            code,
            "#{module.pom} #{text}: #{Enum.join(Enum.sort(list), ", ")}",
            %{
              "source" => part
            }
          )
  end
end
