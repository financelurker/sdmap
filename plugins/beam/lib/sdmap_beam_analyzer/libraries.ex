# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Libraries do
  @moduledoc """
  What the project of a release (`SdmapBeamAnalyzer.Project`) says about its
  applications and libraries: where each comes from and its licenses, and
  the libraries that the project needs but the release does not contain,
  such as those of its tests.

  The version is always that of the release. A package URL or a license is
  taken only from what names the same version, or none.
  """

  alias SdmapBeamAnalyzer.Project
  alias SdmapSdk.{Diagnostic, Element, Link}

  @typedoc "An application of the release, as `SdmapBeamAnalyzer.Analyzer` reads it."
  @type app :: %{
          :name => String.t(),
          :otp? => boolean(),
          :element => Element.t(),
          optional(atom()) => term()
        }

  @doc """
  The applications with what the project adds to them, the attributes that
  it adds to the artifact, and the further elements and links.
  """
  @spec add([app()], Project.t(), %{
          source: String.t(),
          artifact: String.t(),
          release: String.t() | nil
        }) ::
          %{
            apps: [app()],
            artifact: map(),
            elements: [Element.t()],
            links: [Link.t()],
            diagnostics: [Diagnostic.t()]
          }
  def add(apps, project, ctx) do
    names = for %{otp?: false, name: name} <- apps, into: MapSet.new(), do: name

    case Project.own(project, names) do
      [] -> %{apps: apps, artifact: %{}, elements: [], links: [], diagnostics: []}
      own -> add(apps, project, own, ctx)
    end
  end

  defp add(apps, project, own, ctx) do
    own = for one <- own, do: Map.put(one, :lock, Project.lock(project, one.place))
    locks = own |> Enum.map(& &1.lock) |> Enum.uniq() |> Enum.reject(&is_nil/1)
    locked = for place <- locks, entry <- project.locks[place], do: entry
    locked = Enum.group_by(locked, &elem(&1, 0), &elem(&1, 1))

    by_name = Map.new(Enum.reverse(own), &{&1.app, &1})

    {apps, differing} =
      apps
      |> Enum.map(&described(&1, project, by_name[&1.name], locked[&1.name] || []))
      |> Enum.unzip()

    {elements, links, missing} = further(apps, project, own, ctx)

    %{
      apps: apps,
      artifact: %{"project" => about(own, ctx.release)},
      elements: elements,
      links: links,
      diagnostics: other_versions(Enum.reject(differing, &is_nil/1), ctx) ++ unknown(missing, ctx)
    }
  end

  # The project that builds the release is the one that names it, or else
  # the one of the application of this name, or the first.
  defp about(own, release) do
    main =
      Enum.find(own, &(release in &1.releases)) || Enum.find(own, &(&1.app == release)) || hd(own)

    present(%{
      "defined_in" => main.file,
      "applications" =>
        for(%{app: app} when app != nil <- own, uniq: true, do: app) |> Enum.sort(),
      "releases" => Enum.sort(main.releases)
    })
  end

  defp described(%{otp?: true} = app, _project, _mine, _locked), do: {app, nil}

  defp described(app, project, mine, locked) do
    version = app.element.attributes["version"]
    named = if mine, do: [mine], else: locked
    fits = Enum.filter(named, &(&1.version in [nil, version]))

    attributes =
      present(%{
        "defined_in" => mine && mine.file,
        "purl" =>
          Enum.find_value(if(mine, do: [], else: fits), & &1.purl) ||
            purl(project, app.name, version),
        "licenses" => licenses(project, app.name, version)
      })

    app = update_in(app.element.attributes, &Map.merge(&1, attributes))

    if named != [] and fits == [] and version != nil,
      do: {app, {app.name, version, hd(named).version}},
      else: {app, nil}
  end

  # What files say of an application in this version, or without one.
  defp known(project, name, version),
    do: Enum.filter(project.known[name] || [], &(version == nil or &1.version in [nil, version]))

  defp purl(project, name, version),
    do: project |> known(name, version) |> Enum.find_value(& &1.purl)

  defp licenses(project, name, version) do
    project
    |> known(name, version)
    |> Enum.find_value([], &(&1.licenses != [] && &1.licenses))
    |> Enum.map(&%{"name" => &1})
  end

  ## Libraries that the release does not contain

  defp further(apps, project, own, ctx) do
    bundled = Map.new(apps, &{&1.name, &1.element.id})
    locks = project.locks
    asked = asked(own, bundled, locks, ctx)
    {all, run} = needed(own, locks)

    places = for {{_, app} = key, _} <- all, not is_map_key(bundled, app), do: key
    used = for key <- places, is_map_key(run, key), into: %{}, do: {purl_of(key, locks), true}

    libraries =
      for key <- Enum.sort(places),
          do: {key, library(key, not is_map_key(used, purl_of(key, locks)), project, ctx)}

    # A profile of Rebar has libraries that no lock file knows.
    {loose, missing} =
      asked
      |> Enum.reject(&(&1.known? or &1.local?))
      |> Enum.split_with(&(&1.scope == "development" and &1.purl != nil))

    loose = for one <- loose, do: {one.key, loose(one, project, ctx)}
    ids = Map.new(loose ++ libraries, fn {key, element} -> {key, element.id} end)
    direct = for one <- asked, to = ids[one.key], do: {{one.from, to}, one.scope, one.optional?}
    elements = Enum.uniq_by(Enum.map(libraries ++ loose, &elem(&1, 1)), & &1.id)
    {elements, links(direct ++ inner(all, bundled, ids, locks)), missing}
  end

  # What the own projects name and the release does not contain.
  defp asked(own, bundled, locks, ctx) do
    for one <- own, dependency <- one.dependencies, not is_map_key(bundled, dependency.app) do
      Map.merge(dependency, %{
        from: if(one.app, do: bundled[one.app], else: ctx.artifact),
        key: {one.lock, dependency.app},
        known?: locks[one.lock][dependency.app] != nil,
        file: one.file
      })
    end
  end

  # The libraries in the lock files that the own projects need, and those of
  # them that not only development needs.
  defp needed(own, locks) do
    {development, shipped} =
      for(one <- own, %{scope: scope, app: app} <- one.dependencies, do: {scope, {one.lock, app}})
      |> Enum.split_with(&(elem(&1, 0) == "development"))

    # rebar.lock holds only what runs, and not what needs it.
    rebar =
      for(one <- own, one.lock, Path.basename(one.file) != "mix.exs", uniq: true, do: one.lock)
      |> Enum.flat_map(fn place -> for {app, _} <- locks[place], do: {place, app} end)

    run = reached(rebar ++ Enum.map(shipped, &elem(&1, 1)), locks, %{})
    {reached(Enum.map(development, &elem(&1, 1)), locks, run), run}
  end

  defp inner(all, bundled, ids, locks) do
    for {{place, app} = key, _} <- all,
        from = bundled[app] || ids[key],
        {need, optional?} <- locks[place][app].needs,
        to = ids[{place, need}],
        do: {{from, to}, "runtime", optional?}
  end

  # The libraries that run if these do. One that another can do without is
  # in the lock file only if something else needs it.
  defp reached([], _locks, seen), do: seen

  defp reached([{place, app} = key | rest], locks, seen) do
    entry = locks[place][app]

    if entry == nil or is_map_key(seen, key) do
      reached(rest, locks, seen)
    else
      next = for {need, false} <- entry.needs, do: {place, need}
      reached(next ++ rest, locks, Map.put(seen, key, true))
    end
  end

  # The address of a repository that is neither Hex nor Git is not known.
  defp purl_of({place, app}, locks) do
    entry = locks[place][app]
    entry.purl || "pkg:generic/#{app}@#{entry.version}"
  end

  defp library({place, app} = key, development?, project, ctx) do
    entry = project.locks[place][app]

    element(app, purl_of(key, project.locks), ctx, %{
      "purl" => entry.purl,
      "version" => entry.version,
      "development" => if(development?, do: true),
      "licenses" => licenses(project, app, entry.version)
    })
  end

  defp loose(one, project, ctx) do
    element(one.app, one.purl, ctx, %{
      "purl" => one.purl,
      "development" => true,
      "licenses" => licenses(project, one.app, nil)
    })
  end

  defp element(app, key, ctx, attributes) do
    Element.new("library", ctx.source, key,
      name: Enum.join([app | List.wrap(attributes["version"])], " "),
      parent: ctx.artifact,
      layers: ["libraries"],
      attributes: Map.merge(present(attributes), %{"application" => app, "bundled" => false})
    )
  end

  defp links(found) do
    for {{from, to}, same} <- found |> Enum.group_by(&elem(&1, 0)) |> Enum.sort(), from != to do
      scopes = Enum.map(same, &elem(&1, 1))
      scope = Enum.find(["runtime", nil, "build", "development"], &(&1 in scopes))
      optional = if Enum.all?(same, &elem(&1, 2)), do: true
      Link.new("depends_on", from, to, present(%{"scope" => scope, "optional" => optional}))
    end
  end

  defp present(map), do: Map.reject(map, fn {_, value} -> value in [nil, []] end)

  ## Warnings

  defp other_versions([], _ctx), do: []

  defp other_versions([{name, release, project} | _] = all, ctx) do
    message =
      "#{length(all)} applications have another version in the project than in the release, the " <>
        "first is #{name} (#{project} in the project, #{release} in the release): is the source " <>
        "code that of this release?"

    [Diagnostic.warning(:other_version, message, %{"source" => ctx.source})]
  end

  defp unknown(missing, ctx) do
    for {file, all} <- missing |> Enum.group_by(& &1.file) |> Enum.sort() do
      names = all |> Enum.map(& &1.app) |> Enum.uniq() |> Enum.sort()

      message =
        "#{file} names #{length(names)} libraries that are neither in the release nor in a lock " <>
          "file, the first is #{hd(names)}; the map does not show them"

      Diagnostic.warning(:unknown_library, message, %{"source" => ctx.source})
    end
  end
end
