# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Analyzer do
  @moduledoc """
  Analyzer `npm`: gives each application and library of an `npm` source an
  `artifact`, says with which configuration it is built (attribute `npm`,
  see the specification's "Attributes of npm projects"), and links the
  packages that it needs.

  An artifact `depends_on` what its `package.json` asks for: another
  project of the same source, or else a `library` with the exact version of
  the lock file. Libraries `depends_on` what they need in turn. A library
  that only development needs, such as a test runner, has
  `development: true`. All have `bundled: false`: the sources do not hold
  them. Whether the build puts one into its result depends on the code.

  If the source has several projects, an artifact of its own (`kind`
  `workspace`) holds all libraries, each once, since one lock file says
  what is installed for all of them. It also `depends_on` what a
  `package.json` asks for that is not that of one project: several projects
  that share one do not say which of them needs which package. They then get
  no links from it, and a warning.

  The scripts of `package.json` are kept with their commands. They never run.
  """

  @behaviour SdmapSdk.Analyzer

  import SdmapJs.Json, only: [map: 1]

  alias SdmapJs.Json
  alias SdmapNpm.{Connector, Lock}
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Element, Link, Options}

  @named 5

  # Answers no question.
  @no_lock %Lock{format: :yarn, packages: %{}, index: %{}}

  @impl true
  def type, do: "npm"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides, do: ["artifact", "depends_on", "library"]

  @impl true
  def reads, do: []

  @doc "Applies if the snapshot has a source of type `npm`."
  @impl true
  def applies?(input), do: sources(input) != []

  @impl true
  def validate_options(options),
    do:
      Options.check(options, fn key, _ ->
        [{"/" <> key, "is not an option of the npm analyzer"}]
      end)

  # The sources, without their parts, which have no projects.json.
  defp sources(input) do
    for %{type: "npm"} = source <- input.sources,
        Enum.any?(source.items, &(&1.key == Connector.projects_key())),
        do: source
  end

  @impl true
  def analyze(input) do
    found = Enum.flat_map(sources(input), &source(&1, input))

    {:ok,
     %Contribution{
       elements: for(%Element{} = e <- found, do: e),
       links: for(%Link{} = l <- found, do: l),
       diagnostics: for(%Diagnostic{} = d <- found, do: d)
     }}
  end

  defp source(source, input) do
    with {:ok, json} <- input.read.(source.id, Connector.projects_key()),
         {:ok, %{"projects" => projects}} <- JSON.decode(json) do
      keys = MapSet.new(source.items, & &1.key)
      {lock, problems} = lock(source, keys, input)
      paths = ["package.json" | Enum.map(projects, & &1["package"])] |> Enum.uniq()
      packages = for path <- paths, into: %{}, do: {path, package(source, keys, path, input)}
      workspace = workspace(source, projects, packages["package.json"])
      {askers, shared} = askers(source, projects, workspace)

      context = %{
        lock: lock,
        packages: packages,
        # The artifact that holds the libraries, and its part.
        home: home(source, workspace, askers),
        folders: Map.new(projects, &{&1["root"], artifact_id(source, &1)}),
        names:
          for(
            p <- projects,
            own?(p),
            name = packages[p["package"]]["name"],
            into: %{},
            do: {name, artifact_id(source, p)}
          )
      }

      List.wrap(workspace) ++
        for(p <- projects, do: artifact(source, p, packages[p["package"]])) ++
        dependencies(askers, context) ++ shared(shared, source) ++ problems
    else
      _ ->
        message = "the item #{Connector.projects_key()} cannot be read"
        [Diagnostic.warning(:invalid_project, message, %{"source" => source.id})]
    end
  end

  # A single project of the root package.json needs no workspace around it,
  # and the result of a build has no package.json.
  defp workspace(_source, [%{"package" => package}], _) when package in ["package.json", nil],
    do: nil

  defp workspace(source, _projects, package) do
    version = version(package["version"])
    name = if is_binary(package["name"]), do: package["name"], else: source.id

    npm = %{
      "kind" => "workspace",
      "package" => "package.json",
      "scripts" => scripts(package)
    }

    Element.new("artifact", source.id, "artifact",
      name: Enum.join([name | List.wrap(version)], " "),
      attributes: present(%{"version" => version, "npm" => present(npm)})
    )
  end

  # Who asks for the packages of each package.json, as {file, artifact, part},
  # and the projects that share one.
  defp askers(source, projects, workspace) do
    projects = Enum.reject(projects, &(&1["package"] == nil))
    users = Enum.frequencies_by(projects, & &1["package"])
    {told, shared} = Enum.split_with(projects, &(own?(&1) or users[&1["package"]] == 1))
    own = for p <- told, do: {p["package"], artifact_id(source, p), part(source, p)}
    files = Enum.uniq(["package.json" | Enum.map(shared, & &1["package"])])
    left = files -- Enum.map(told, & &1["package"])
    {own ++ for(%Element{id: id} <- [workspace], file <- left, do: {file, id, source.id}), shared}
  end

  defp home(source, %Element{id: id}, _askers), do: {id, source.id}
  defp home(_source, nil, [{_, artifact, part}]), do: {artifact, part}
  defp home(_source, nil, []), do: nil

  defp lock(source, keys, input) do
    with file when file != nil <- Enum.find(Lock.files(), &(&1 in keys)),
         {:ok, content} <- input.read.(source.id, file) do
      case Lock.parse(file, content) do
        {:ok, lock} ->
          {lock, []}

        {:error, :invalid} ->
          message =
            "#{file} is no lock file that SDMap knows, so the versions of packages are unknown"

          {@no_lock,
           [
             Diagnostic.warning(:invalid_lock_file, message, %{
               "source" => source.id,
               "item" => file
             })
           ]}
      end
    else
      # The connector has reported that there is none.
      _ -> {@no_lock, []}
    end
  end

  defp package(source, keys, path, input) do
    with true <- path in keys,
         {:ok, content} <- input.read.(source.id, path),
         {:ok, object} <- Json.object(content) do
      object
    else
      _ -> %{}
    end
  end

  defp own?(project), do: project["package"] == Path.join(project["root"], "package.json")

  ## Artifacts

  defp artifact_id(source, project),
    do: Element.new("artifact", part(source, project), "artifact").id

  defp part(source, project), do: "#{source.id}/#{project["part"]}"

  defp artifact(source, project, package) do
    version = if own?(project), do: version(package["version"])

    attributes = %{
      "version" => version,
      "purl" =>
        if(own?(project) and package["private"] != true, do: purl(package["name"], version)),
      "npm" => attribute(project, package)
    }

    Element.new("artifact", part(source, project), "artifact",
      name: Enum.join([project["name"] | List.wrap(version)], " "),
      attributes: present(attributes)
    )
  end

  defp attribute(project, package) do
    project
    |> Map.take(~w(kind root source_root package defined_in configuration main index tsconfig))
    |> Map.put(
      "replaced",
      for({file, by} <- Enum.sort(project["replaced"]), do: %{"file" => file, "by" => by})
    )
    |> Map.put("scripts", if(own?(project), do: scripts(package), else: %{}))
    |> present()
  end

  defp scripts(package),
    do:
      for(
        {name, command} when is_binary(command) <- map(package["scripts"]),
        into: %{},
        do: {name, command}
      )

  defp present(map), do: Map.reject(map, fn {_, value} -> value in [nil, [], "", %{}] end)

  ## Packages

  defp dependencies(askers, context) do
    found =
      for {file, artifact, part} <- askers,
          folder = {:folder, file |> Path.dirname() |> String.replace_prefix(".", "")},
          {name, range, scope, optional?} <- asked(context.packages[file]),
          do: %{
            name: name,
            scope: scope,
            optional?: optional?,
            to: target(context, folder, name, range),
            from: artifact,
            file: file,
            part: part
          }

    {names, missing, used} = packages(found, context.lock)
    places = Enum.group_by(Map.keys(names), &names[&1])

    libraries =
      for {name, _} <- missing |> Map.merge(places) |> Enum.sort(), into: %{} do
        keys = Enum.sort(places[name] || [])
        {name, library(name, context.lock.packages, keys, name in used, context.home)}
      end

    id = fn
      {:package, key}, _name -> libraries[names[key]].id
      {:element, id}, _name -> id
      nil, name -> if library = libraries[{name, nil}], do: library.id
    end

    direct =
      for one <- found,
          to = id.(one.to, one.name),
          do: {{one.from, to}, one.scope, one.optional?}

    Map.values(libraries) ++
      links(direct ++ inner(names, id, context)) ++ unknown(found, context)
  end

  # The name and version of each place in the lock file that the projects
  # need, the packages that the file does not know (they still are
  # libraries, without a version), and those that not only development needs.
  defp packages(found, lock) do
    {development, shipped} = Enum.split_with(found, &(&1.scope == "development"))
    keys = fn found -> for %{to: {:package, key}} <- found, do: key end
    run = reached(keys.(shipped), lock, %{})
    all = reached(keys.(development), lock, run)
    names = Map.new(all, fn {key, _} -> {key, name(lock.packages[key])} end)

    unknown = fn found ->
      for one <- found, unknown?(one), into: %{}, do: {{one.name, nil}, []}
    end

    used = for({key, _} <- run, do: names[key]) ++ Map.keys(unknown.(shipped))
    {names, unknown.(found), MapSet.new(used)}
  end

  defp inner(names, id, context) do
    for {key, _} <- names,
        {name, range, optional?} <- context.lock.packages[key].needs,
        to = target(context, key, name, range),
        do: {{id.({:package, key}, nil), id.(to, name)}, "runtime", optional?}
  end

  @groups [
    {"optionalDependencies", "runtime", true},
    {"dependencies", "runtime", false},
    {"peerDependencies", "peer", false},
    {"devDependencies", "development", false}
  ]

  # A package in several groups counts for the first.
  defp asked(package) do
    optional = map(package["peerDependenciesMeta"])

    for(
      {group, scope, optional?} <- @groups,
      {name, range} <- map(package[group]),
      is_binary(range),
      do:
        {name, range, scope,
         optional? or (scope == "peer" and map(optional[name])["optional"] == true)}
    )
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.sort()
  end

  defp target(context, from, name, range) do
    case Lock.target(context.lock, from, name, range) do
      {:package, _} = package ->
        package

      {:folder, folder} ->
        if id = context.folders[folder], do: {:element, id}, else: project(context, name)

      nil ->
        project(context, name)
    end
  end

  # Yarn 1 does not list the folders of the project.
  defp project(context, name), do: if(id = context.names[name], do: {:element, id})

  defp reached([], _lock, seen), do: seen
  defp reached([key | rest], lock, seen) when is_map_key(seen, key), do: reached(rest, lock, seen)

  defp reached([key | rest], lock, seen) do
    next =
      for {name, range, _} <- lock.packages[key].needs,
          {:package, to} <- [Lock.target(lock, key, name, range)],
          do: to

    reached(next ++ rest, lock, Map.put(seen, key, true))
  end

  # Several places may hold the same package in the same version.
  defp name(package), do: {package.name, version(package.version)}

  defp library({name, version}, packages, keys, used?, {artifact, part}) do
    license = Enum.find_value(keys, &packages[&1].license)

    Element.new("library", part, purl(name, version),
      name: Enum.join([name | List.wrap(version)], " "),
      parent: artifact,
      layers: ["libraries"],
      attributes:
        present(%{
          "purl" => purl(name, version),
          "version" => version,
          "bundled" => false,
          "development" => if(not used?, do: true),
          "licenses" => if(license, do: [%{"name" => license}])
        })
    )
  end

  defp links(found) do
    for {{from, to}, same} <- found |> Enum.group_by(&elem(&1, 0)) |> Enum.sort(), from != to do
      scopes = Enum.map(same, &elem(&1, 1))
      scope = Enum.find(~w(runtime peer development), &(&1 in scopes))
      optional = if Enum.all?(same, &elem(&1, 2)), do: true
      Link.new("depends_on", from, to, present(%{"scope" => scope, "optional" => optional}))
    end
  end

  # A lock file may name an address instead of a version.
  defp version(version) when is_binary(version),
    do: if(version =~ ~r/\A\d[0-9A-Za-z.+-]*\z/, do: version)

  defp version(_), do: nil

  defp purl(name, version) when is_binary(name) do
    path =
      name
      |> String.split("/")
      |> Enum.map_join("/", &URI.encode(&1, fn c -> URI.char_unreserved?(c) end))

    "pkg:npm/" <>
      path <> if(version, do: "@" <> URI.encode(version, &URI.char_unreserved?/1), else: "")
  end

  defp purl(_, _), do: nil

  ## Warnings

  defp unknown?(one), do: one.to == nil and not one.optional?

  # Without a lock file, the connector has said so once.
  defp unknown(_found, %{lock: @no_lock}), do: []

  defp unknown(found, _context) do
    missing = found |> Enum.filter(&unknown?/1) |> Enum.group_by(&{&1.file, &1.part}, & &1.name)

    for {{file, part}, names} <- Enum.sort(missing) do
      message = "the lock file does not say which version #{file} gets of #{list(names)}"
      Diagnostic.warning(:unknown_version, message, %{"source" => part})
    end
  end

  defp shared([], _source), do: []

  defp shared(projects, source) do
    message =
      "several projects share one package.json, which does not say which of them needs which " <>
        "package: #{projects |> Enum.map(& &1["name"]) |> list()}"

    [Diagnostic.warning(:shared_packages, message, %{"source" => source.id})]
  end

  defp list(names) do
    {named, more} = names |> Enum.sort() |> Enum.split(@named)
    Enum.join(named, ", ") <> if(more == [], do: "", else: " and #{length(more)} more")
  end
end
