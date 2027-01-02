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
  `development: true` and `bundled: false`. Of the others it is not said
  whether the build puts them into its result: that depends on the code.

  A `package.json` that several projects share does not say which of them
  needs which package. They then get no links from it, and a warning.

  The names of the scripts in `package.json` are kept, not their commands:
  those may hold secrets, and they never run.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapNpm.{Connector, Json, Lock}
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
      paths = projects |> Enum.map(& &1["package"]) |> Enum.uniq()
      packages = for path <- paths, into: %{}, do: {path, package(source, keys, path, input)}
      users = Enum.group_by(projects, & &1["package"])

      context = %{
        source: source.id,
        lock: lock,
        folders: Map.new(projects, &{&1["root"], artifact_id(source, &1)}),
        names:
          Map.new(
            for(
              p <- projects,
              own?(p),
              name = packages[p["package"]]["name"],
              do: {name, artifact_id(source, p)}
            )
          )
      }

      {told, shared} =
        projects
        |> Enum.reject(&(&1["package"] == nil))
        |> Enum.split_with(&(own?(&1) or length(users[&1["package"]]) == 1))

      for(p <- projects, do: artifact(source, p, packages[p["package"]])) ++
        Enum.flat_map(
          told,
          &dependencies(&1, packages[&1["package"]], artifact_id(source, &1), context)
        ) ++
        shared(shared, source) ++ problems
    else
      _ ->
        message = "the item #{Connector.projects_key()} cannot be read"
        [Diagnostic.warning(:invalid_project, message, %{"source" => source.id})]
    end
  end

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
    scripts =
      if own?(project), do: package["scripts"] |> map() |> Map.keys() |> Enum.sort(), else: []

    project
    |> Map.take(~w(kind root source_root package defined_in configuration main index tsconfig))
    |> Map.put(
      "replaced",
      for({file, by} <- Enum.sort(project["replaced"]), do: %{"file" => file, "by" => by})
    )
    |> Map.put("scripts", scripts)
    |> present()
  end

  defp present(map), do: Map.reject(map, fn {_, value} -> value in [nil, [], ""] end)

  ## Packages

  defp dependencies(project, package, artifact, context) do
    from = {:folder, project["package"] |> Path.dirname() |> String.replace_prefix(".", "")}
    parent = %{part: context.source <> "/" <> project["part"], artifact: artifact}

    found =
      for {name, range, scope, optional?} <- asked(package),
          do: {name, scope, optional?, target(context, from, name, range)}

    {names, missing, used} = packages(found, context.lock)
    places = Enum.group_by(Map.keys(names), &names[&1])

    libraries =
      for {name, _} <- missing |> Map.merge(places) |> Enum.sort(), into: %{} do
        keys = Enum.sort(places[name] || [])
        {name, library(name, context.lock.packages, keys, name in used, parent)}
      end

    id = fn
      {:package, key}, _name -> libraries[names[key]].id
      {:element, id}, _name -> id
      nil, name -> if library = libraries[{name, nil}], do: library.id
    end

    direct =
      for {name, scope, optional?, to} <- found,
          to = id.(to, name),
          do: {{artifact, to}, scope, optional?}

    Map.values(libraries) ++
      links(direct ++ inner(names, id, context)) ++
      unknown(Map.keys(missing), project, parent, context)
  end

  # The name and version of each place in the lock file that the project
  # needs, the packages that the file does not know (they still are
  # libraries, without a version), and those that not only development needs.
  defp packages(found, lock) do
    {development, shipped} =
      Enum.split_with(found, fn {_, scope, _, _} -> scope == "development" end)

    keys = fn found -> for {_, _, _, {:package, key}} <- found, do: key end
    run = reached(keys.(shipped), lock, %{})
    all = reached(keys.(development), lock, run)
    names = Map.new(all, fn {key, _} -> {key, name(lock.packages[key])} end)
    unknown = fn found -> for {name, _, false, nil} <- found, into: %{}, do: {{name, nil}, []} end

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

  defp library({name, version}, packages, keys, used?, parent) do
    license = Enum.find_value(keys, &packages[&1].license)

    Element.new("library", parent.part, purl(name, version),
      name: Enum.join([name | List.wrap(version)], " "),
      parent: parent.artifact,
      layers: ["libraries"],
      attributes:
        present(%{
          "purl" => purl(name, version),
          "version" => version,
          "bundled" => if(not used?, do: false),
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

  # A lock file may name an address instead of a version, and an address
  # may hold a password.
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

  # Without a lock file, the connector has said so once.
  defp unknown([], _project, _parent, _context), do: []
  defp unknown(_, _project, _parent, %{lock: @no_lock}), do: []

  defp unknown(names, project, parent, _context) do
    names = list(for {name, _} <- names, do: name)
    message = "the lock file does not say which version #{project["package"]} gets of #{names}"
    [Diagnostic.warning(:unknown_version, message, %{"source" => parent.part})]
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

  defp map(%{} = map), do: map
  defp map(_), do: %{}
end
