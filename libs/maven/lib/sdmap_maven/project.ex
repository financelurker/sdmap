# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMaven.Project do
  @moduledoc """
  The modules of a Maven project, found from its root POM.

  A module gets its coordinates, properties, build settings and
  dependencies from its own POM and from its parents; `${…}` is replaced
  with these properties. Parents that are not in the project, and the BOMs
  whose dependency management is imported, come from the local Maven
  repository, if `load/2` can read it. What stays unknown, such as a
  version that only the command line gives, is `nil`.

  ## Dependencies

  The `dependencies` of a module are those its POM and its parents declare.
  Versions and scopes that they leave out come from the dependency
  management. `resolved` are these, without those of a profile that is not
  applied, and what they need in turn (see `SdmapMaven.Resolution`), as far
  as the repository has their POMs. Dependencies of the scope `test` are
  left out: they are no part of what is built. The version of a range such
  as `[1.0,2.0)` is unknown, because it depends on what is published.

  ## Profiles

  A profile is **applied** if `load/2` is asked for it, or if it is active
  by default and no other profile of the same POM is asked for, as Maven
  does it. The other conditions of a profile (JDK, operating system,
  property, file) depend on the machine, so they are only reported, never
  evaluated. Modules that only a profile that is not applied adds are found
  too, with the names of these profiles in `only_in_profiles`.
  """

  alias SdmapMaven.{Pom, Resolution}

  @max_poms 5_000
  @max_parents 32
  @max_boms 16
  @max_text 1_024

  @typedoc "Group, artifact and version of a POM in the repository."
  @type coordinates :: {String.t(), String.t(), String.t()}

  @typedoc """
  A dependency of a module. `profiles` is empty if the module has it as it
  was loaded, and else names the profiles, none of them applied, that add
  it.
  """
  @type dependency :: %{
          group: String.t(),
          artifact: String.t(),
          version: String.t() | nil,
          type: String.t(),
          classifier: String.t() | nil,
          scope: String.t(),
          optional: boolean(),
          exclusions: [{group :: String.t() | nil, artifact :: String.t() | nil}],
          profiles: [String.t()]
        }

  @typedoc """
  A profile that a module can be built with, with the path of the POM that
  declares it: the module's own, that of a parent, or that of a POM that
  lists it as a module; for a parent from the repository its coordinates,
  such as `org.example:parent:1.0`.
  """
  @type profile :: %{
          id: String.t(),
          declared_in: String.t(),
          activation: Pom.activation(),
          changes: [String.t()],
          applied: boolean()
        }

  @typedoc """
  A module: the path of its POM in the project, its coordinates, the
  folder it is built into and the name of its artifact without extension.
  `managed` are the coordinates of its dependency management.
  """
  @type maven_module :: %{
          pom: String.t(),
          group: String.t() | nil,
          artifact: String.t() | nil,
          version: String.t() | nil,
          packaging: String.t(),
          directory: String.t() | nil,
          final_name: String.t() | nil,
          profiles: [profile()],
          only_in_profiles: [String.t()],
          dependencies: [dependency()],
          resolved: [Resolution.node_()],
          managed: [Pom.dependency()]
        }

  @typedoc """
  A POM that was left out, and why: what `read` said, that it is malformed
  or that it lies outside the project. A POM of the repository is named by
  its coordinates.
  """
  @type problem :: {path :: String.t(), reason :: term()}

  @type t :: %{
          modules: [maven_module()],
          poms: [String.t()],
          repository: [coordinates()],
          problems: [problem()]
        }

  @doc """
  Finds the modules of the project whose root POM is `pom.xml`.

  `read` returns the content of a file, given its path in the project.
  Option `profiles` lists the profiles to apply; option `repository` is a
  function that returns the content of a POM in the local repository, given
  its coordinates. `poms` in the result are the paths of all POMs of the
  project that were read, and `repository` the coordinates of those of the
  repository, sorted; `modules` are sorted by the path of their POM.
  """
  @spec load((String.t() -> {:ok, binary()} | {:error, term()}), keyword()) :: t()
  def load(read, opts \\ []) do
    state = %{
      read: read,
      repository: Keyword.get(opts, :repository),
      asked: Keyword.get(opts, :profiles, []),
      poms: %{},
      parents: %{},
      managed: %{},
      described: %{},
      listed: %{},
      problems: %{}
    }

    state = visit([{"pom.xml", nil}], state)
    active = active(state.listed)
    paths = for path <- Map.keys(state.listed), match?({:ok, _}, state.poms[path]), do: path
    {modules, state} = Enum.map_reduce(Enum.sort(paths), state, &maven_module(&1, active, &2))

    # The profiles asked for apply to the project, not to its libraries.
    state = %{state | asked: [], managed: %{}}
    in_project = Map.new(modules, &{{&1.group, &1.artifact, &1.version}, &1})
    {modules, state} = Enum.map_reduce(modules, state, &resolve_module(&1, in_project, &2))
    read = for {key, {:ok, _}} <- state.poms, do: key

    %{
      modules: modules,
      poms: read |> Enum.filter(&is_binary/1) |> Enum.sort(),
      repository: read |> Enum.filter(&is_tuple/1) |> Enum.sort(),
      problems: Enum.sort(for {key, reason} <- state.problems, do: {label(key), reason})
    }
  end

  # A POM is known by its path in the project or, in the repository, by its
  # coordinates.
  defp label({group, artifact, version}), do: "#{group}:#{artifact}:#{version}"
  defp label(path), do: path

  # `listed` maps the path of each module's POM to the POMs that list it,
  # each with the profile that does so if it is not applied (else nil).
  defp visit([], state), do: state

  defp visit([{path, from} | rest], state) when is_map_key(state.listed, path),
    do: visit(rest, update_in(state.listed[path], &[from | &1]))

  defp visit([{path, from} | rest], state) do
    {pom, state} = pom(path, state)
    state = put_in(state.listed[path], [from])

    case pom do
      {:ok, pom} ->
        state = parents(path, pom, state, @max_parents)

        {found, outside} =
          pom
          |> listed_modules(state.asked)
          |> Enum.map(fn {name, profile} -> {name, resolve(path, name), {path, profile}} end)
          |> Enum.split_with(fn {_, target, _} -> target != :outside end)

        problems = for {name, _, _} <- outside, into: %{}, do: {"#{path}: #{name}", :outside}
        next = for {_, target, from} <- found, do: {target, from}
        visit(next ++ rest, %{state | problems: Map.merge(state.problems, problems)})

      _ ->
        visit(rest, state)
    end
  end

  # The modules a POM lists, with nil or the profile that must be applied.
  defp listed_modules(pom, asked) do
    applied = applied(pom, asked)

    for(m <- pom.modules, do: {m, nil}) ++
      for p <- pom.profiles, m <- p.modules, do: {m, if(p.id in applied, do: nil, else: p.id)}
  end

  # Reads the parents of a POM and notes which POM is whose parent.
  defp parents(key, _pom, state, left) when left == 0 or is_map_key(state.parents, key), do: state

  defp parents(key, pom, state, left) do
    {parent, state} = parent(key, pom, state)
    state = put_in(state.parents[key], parent)
    if parent, do: parents(parent, pom!(parent, state), state, left - 1), else: state
  end

  defp parent(_key, %{parent: nil}, state), do: {nil, state}

  defp parent(key, pom, state) do
    path = parent_path(key, pom)

    # A POM that is not at this path is no problem: Maven then takes the
    # parent from a repository.
    {found, read} = if path, do: pom(path, state), else: {:error, state}

    if match?({:ok, _}, found) and parent?(elem(found, 1), pom.parent),
      do: {path, read},
      else: from_repository(pom.parent, %{read | problems: state.problems})
  end

  # The key of a POM of the repository, nil if it cannot be read.
  defp from_repository(%{group: g, artifact: a, version: v}, state)
       when is_binary(g) and is_binary(a) and is_binary(v) and state.repository != nil do
    case pom({g, a, v}, state) do
      {{:ok, _}, state} -> {{g, a, v}, state}
      {_, state} -> {nil, state}
    end
  end

  defp from_repository(_named, state), do: {nil, state}

  defp pom!(key, state), do: elem(state.poms[key], 1)

  defp pom(path, state) do
    case state.poms do
      %{^path => pom} ->
        {pom, state}

      poms when map_size(poms) >= @max_poms ->
        {:error, put_in(state.problems[path], :too_many_poms)}

      _ ->
        read = if is_tuple(path), do: state.repository, else: state.read
        pom = with {:ok, bytes} <- read.(path), do: Pom.parse(bytes)
        state = put_in(state.poms[path], pom)

        case pom do
          {:ok, _} -> {pom, state}
          {:error, reason} -> {pom, put_in(state.problems[path], reason)}
        end
    end
  end

  defp parent_path(key, _pom) when is_tuple(key), do: nil
  defp parent_path(_path, %{parent: %{relative_path: ""}}), do: nil

  defp parent_path(path, %{parent: %{relative_path: relative}}) do
    case resolve(path, relative) do
      :outside -> nil
      parent -> parent
    end
  end

  # The path of a POM that `reference` names in the POM at `path`, as a
  # file or as the folder that holds a pom.xml.
  defp resolve(path, reference) do
    reference = String.replace(reference, "\\", "/")

    reference =
      if String.ends_with?(reference, ".xml"), do: reference, else: reference <> "/pom.xml"

    inside(Path.dirname(path), reference)
  end

  @doc """
  The path that `relative` leads to from the folder `dir` of the project,
  or `:outside` if that is not in the project.

      iex> SdmapMaven.Project.inside("web", "../core/pom.xml")
      "core/pom.xml"

      iex> SdmapMaven.Project.inside("web", "../../other/pom.xml")
      :outside
  """
  @spec inside(String.t(), String.t()) :: String.t() | :outside
  def inside(dir, relative) do
    (Path.split(dir) ++ String.split(relative, "/"))
    |> Enum.reduce_while([], fn
      part, parts when part in ["", "."] -> {:cont, parts}
      "..", [] -> {:halt, :outside}
      "..", [_ | parts] -> {:cont, parts}
      part, parts -> {:cont, [part | parts]}
    end)
    |> case do
      :outside -> :outside
      [] -> "."
      parts -> parts |> Enum.reverse() |> Enum.join("/")
    end
    |> then(&if String.starts_with?(relative, "/"), do: :outside, else: &1)
  end

  ## Modules

  defp maven_module(path, active, state) do
    chain = chain(path, state, [])
    pom = pom!(path, state)
    properties = properties(chain, state.asked)
    final_name = setting(chain, :final_name, state.asked) || "${artifactId}-${version}"
    directory = setting(chain, :directory, state.asked) || "target"
    {managed, state} = managed(path, state, @max_boms)

    {%{
       pom: path,
       group: properties["project.groupId"] |> expand(properties),
       artifact: expand(pom.artifact, properties),
       version: properties["project.version"] |> expand(properties),
       packaging: expand(pom.packaging, properties) || "jar",
       directory: directory |> expand(properties) |> directory(path),
       final_name: expand(final_name, properties),
       profiles: profiles(path, chain, state),
       only_in_profiles: only_in_profiles(path, state.listed, active),
       dependencies: dependencies(chain, properties, managed, state.asked),
       managed: managed,
       licenses: licenses(chain, properties)
     }, state}
  end

  defp resolve_module(module, in_project, state) do
    root = {module.group, module.artifact, "jar", nil}
    own = Enum.filter(module.dependencies, &(&1.profiles == []))

    {resolved, state} =
      Resolution.resolve(root, own, module.managed, &describe(&1, in_project, &2), state)

    module = %{
      module
      | dependencies: module.dependencies |> Enum.reject(&(&1.scope == "test")) |> Enum.sort(),
        managed: module.managed |> Enum.sort() |> Enum.map(&elem(&1, 1))
    }

    {module |> Map.delete(:licenses) |> Map.put(:resolved, resolved), state}
  end

  # What the POM of a dependency says (see `Resolution.resolve/5`).
  defp describe(%{version: nil}, _in_project, state), do: {nil, state}

  defp describe(%{group: g, artifact: a, version: v} = dependency, in_project, state) do
    case in_project do
      %{{^g, ^a, ^v} => module} ->
        {%{dependencies: module.dependencies, licenses: module.licenses, relocation: nil}, state}

      _ ->
        case from_repository(dependency, state) do
          {nil, state} -> {nil, state}
          {key, state} -> library(key, state)
        end
    end
  end

  defp library(key, state) when is_map_key(state.described, key),
    do: {state.described[key], state}

  defp library(key, state) do
    {managed, state} = managed(key, state, @max_boms)
    chain = chain(key, state, [])
    properties = properties(chain, [])
    relocation = pom!(key, state).relocation

    described = %{
      dependencies: dependencies(chain, properties, managed, []),
      licenses: licenses(chain, properties),
      relocation: relocation && known(expand_fields(relocation, properties))
    }

    {described, put_in(state.described[key], described)}
  end

  defp known(fields), do: Map.reject(fields, fn {_, text} -> text == nil end)

  # The licenses of the nearest POM that names some.
  defp licenses(chain, properties) do
    named = first(chain, &if(&1.licenses != [], do: &1.licenses)) || []
    for l <- named, license = expand_fields(l, properties), known(license) != %{}, do: license
  end

  # The POM and its parents, the nearest first.
  defp chain(key, state, seen) do
    parent = state.parents[key]
    link = {key, pom!(key, state)}

    if parent == nil or parent in seen or length(seen) >= @max_parents,
      do: [link],
      else: [link | chain(parent, state, [key | seen])]
  end

  # The properties of the first POM of the chain, with those it inherits.
  defp properties([{key, pom} | _] = chain, asked) do
    group = first(chain, & &1.group) || (pom.parent && pom.parent.group)
    version = first(chain, & &1.version) || (pom.parent && pom.parent.version)

    chain
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn {_, pom}, acc ->
      Enum.reduce([pom | applied_profiles(pom, asked)], acc, &Map.merge(&2, &1.properties))
    end)
    |> Map.merge(built_in(key, pom, group, version))
  end

  ## Dependencies

  # What the chain declares, a profile before its POM and the nearest first.
  defp declared(chain, field, asked) do
    for {_, pom} <- chain,
        from <- Enum.reverse(applied_profiles(pom, asked)) ++ [pom],
        dependency <- Map.fetch!(from, field),
        do: dependency
  end

  # The dependency management of a POM: its own and its parents', then that
  # of the BOMs it imports.
  defp managed(key, state, left) when is_map_key(state.managed, key) or left == 0,
    do: {Map.get(state.managed, key, %{}), state}

  defp managed(key, state, left) do
    state = parents(key, pom!(key, state), state, @max_parents)
    chain = chain(key, state, [])
    properties = properties(chain, state.asked)

    {boms, own} =
      chain
      |> declared(:managed, state.asked)
      |> Enum.map(&expand_dependency(&1, properties))
      |> Enum.split_with(&(&1.scope == "import"))

    # Ends a circle of BOMs.
    state = put_in(state.managed[key], %{})

    {managed, state} =
      Enum.reduce(boms, {by_key(own), state}, fn bom, {managed, state} ->
        {key, state} = bom(bom, state)
        {imported, state} = if key, do: managed(key, state, left - 1), else: {%{}, state}
        {Map.merge(imported, managed), state}
      end)

    {managed, put_in(state.managed[key], managed)}
  end

  # A BOM may be a module of the project itself.
  defp bom(bom, state) do
    in_project =
      for {path, {:ok, pom}} when is_binary(path) <- state.poms,
          pom.artifact == bom.artifact,
          properties = properties(chain(path, state, []), state.asked),
          expand(properties["project.groupId"], properties) == bom.group,
          expand(properties["project.version"], properties) == bom.version,
          do: path

    case in_project do
      [] -> from_repository(bom, state)
      paths -> {Enum.min(paths), state}
    end
  end

  # In the order in which Maven has them: those of a POM before those of its
  # profiles, and before those of its parent.
  defp dependencies(chain, properties, managed, asked) do
    own =
      chain
      |> declared(:dependencies, asked)
      |> Enum.map(&expand_dependency(&1, properties))
      |> by_key()

    order =
      for {_, pom} <- chain,
          from <- [pom | applied_profiles(pom, asked)],
          d <- expand_all(from.dependencies, properties),
          do: management_key(d)

    in_profiles =
      for {_, pom} <- chain,
          profile <- pom.profiles -- applied_profiles(pom, asked),
          properties = Map.merge(properties, profile.properties),
          managed = Map.merge(managed, by_key(expand_all(profile.managed, properties))),
          {key, dependency} <- by_key(expand_all(profile.dependencies, properties)),
          not is_map_key(own, key),
          do: {key, dependency |> complete(managed) |> Map.put(:profiles, [profile.id])}

    all =
      Enum.reduce(in_profiles, Map.new(own, fn {k, d} -> {k, complete(d, managed)} end), fn
        {key, dependency}, acc ->
          Map.update(acc, key, dependency, fn known ->
            %{known | profiles: Enum.sort(Enum.uniq(known.profiles ++ dependency.profiles))}
          end)
      end)

    for {group, artifact, _, _} = key <- Enum.uniq(order ++ Enum.sort(Map.keys(all))),
        group != nil and artifact != nil,
        do: all[key]
  end

  defp expand_all(dependencies, properties),
    do: Enum.map(dependencies, &expand_dependency(&1, properties))

  defp expand_dependency(%{exclusions: exclusions} = dependency, properties) do
    dependency
    |> Map.delete(:exclusions)
    |> expand_fields(properties)
    |> Map.put(
      :exclusions,
      for({g, a} <- exclusions, do: {expand(g, properties), expand(a, properties)})
    )
  end

  defp expand_fields(fields, properties),
    do: Map.new(fields, fn {field, text} -> {field, expand(text, properties)} end)

  defp management_key(d), do: {d.group, d.artifact, d.type, d.classifier}

  # The first of each.
  defp by_key(dependencies) do
    for d <- dependencies, reduce: %{} do
      acc -> Map.put_new(acc, management_key(d), %{d | version: exact(d.version)})
    end
  end

  defp complete(dependency, managed) do
    from =
      Map.get(managed, management_key(dependency), %{version: nil, scope: nil, exclusions: []})

    %{
      dependency
      | version: dependency.version || from.version,
        scope: dependency.scope || from.scope || "compile",
        optional: dependency.optional == "true",
        exclusions:
          if(dependency.exclusions == [], do: from.exclusions, else: dependency.exclusions)
    }
    |> Map.put(:profiles, [])
  end

  # nil for a range of versions; `[1.0]` is only one.
  defp exact(nil), do: nil

  defp exact(version) do
    case Regex.run(~r/\A(?:\[([^\[\](),]+)\]|([^\[\](),]+))\z/, version, capture: :all_but_first) do
      nil -> nil
      found -> List.last(found)
    end
  end

  # Maven takes the POM at the relative path only if it is the parent named.
  defp parent?(pom, named),
    do: pom.artifact == named.artifact and (pom.group == nil or pom.group == named.group)

  defp first(chain, fun), do: Enum.find_value(chain, fn {_, pom} -> fun.(pom) end)

  # The nearest value; a profile's comes before that of its POM.
  defp setting(chain, key, asked) do
    first(chain, fn pom ->
      (Enum.reverse(applied_profiles(pom, asked)) ++ [pom]) |> Enum.find_value(&Map.get(&1, key))
    end)
  end

  defp built_in(key, pom, group, version) do
    dir = if is_binary(key), do: Path.dirname(key), else: "."

    own =
      for {name, value} <- [
            {"groupId", group},
            {"artifactId", pom.artifact},
            {"version", version},
            {"basedir", "/" <> dir}
          ],
          value != nil,
          prefix <- ["", "project.", "pom."],
          do: {prefix <> name, value}

    parent =
      for {name, key} <- [{"groupId", :group}, {"artifactId", :artifact}, {"version", :version}],
          value = pom.parent && pom.parent[key],
          do: {"project.parent." <> name, value}

    Map.new(own ++ parent)
  end

  # The build folder in the project; relative to the module unless it
  # begins with its base folder (see `built_in/4`).
  defp directory(nil, _path), do: nil

  defp directory("/" <> directory, _path), do: in_project(inside(".", directory))
  defp directory(directory, path), do: in_project(inside(Path.dirname(path), directory))

  defp in_project(:outside), do: nil
  defp in_project(directory), do: directory

  # Replaces `${…}`; nil if one is unknown or the text grows too long.
  defp expand(text, properties, left \\ 16)
  defp expand(nil, _properties, _left), do: nil
  defp expand(_text, _properties, 0), do: nil

  defp expand(text, properties, left) do
    cond do
      byte_size(text) > @max_text ->
        nil

      not String.contains?(text, "${") ->
        text

      true ->
        expanded = Regex.replace(~r/\$\{([^${}]*)\}/, text, &value(properties, &1, &2))
        if expanded == text, do: nil, else: expand(expanded, properties, left - 1)
    end
  end

  defp value(properties, reference, name) do
    value = Map.get(properties, name, reference)
    if byte_size(value) > @max_text, do: reference, else: value
  end

  ## Profiles

  defp applied(pom, asked) do
    ids = Enum.map(pom.profiles, & &1.id)

    case Enum.filter(ids, &(&1 in asked)) do
      [] -> for p <- pom.profiles, p.activation["default"], do: p.id
      chosen -> chosen
    end
  end

  defp applied_profiles(pom, asked) do
    applied = applied(pom, asked)
    Enum.filter(pom.profiles, &(&1.id in applied))
  end

  # The profiles of the module, of its parents and of the POMs that list it.
  defp profiles(path, chain, state) do
    own = Enum.map(chain, &elem(&1, 0))

    for declared_in <- Enum.uniq(own ++ listing([path], state.listed, [])),
        pom = pom!(declared_in, state),
        applied = applied(pom, state.asked),
        p <- pom.profiles do
      %{
        id: p.id,
        declared_in: label(declared_in),
        activation: p.activation,
        changes: p.changes,
        applied: p.id in applied
      }
    end
    |> Enum.sort_by(&{&1.id, &1.declared_in})
  end

  # The POMs that list the module, directly or through others.
  defp listing([], _listed, seen), do: Enum.reverse(seen)

  defp listing([path | rest], listed, seen) do
    new = for({from, _} <- Map.get(listed, path, []), from not in seen, uniq: true, do: from)
    listing(new ++ rest, listed, Enum.reverse(new) ++ seen)
  end

  # The POMs that the profiles applied lead to from the root.
  defp active(listed) do
    lists =
      for {path, from} <- listed, {lister, nil} <- from, reduce: %{} do
        acc -> Map.update(acc, lister, [path], &[path | &1])
      end

    reach(["pom.xml"], lists, %{})
  end

  defp reach([], _lists, seen), do: seen

  defp reach([path | rest], lists, seen) do
    if is_map_key(seen, path),
      do: reach(rest, lists, seen),
      else: reach(Map.get(lists, path, []) ++ rest, lists, Map.put(seen, path, true))
  end

  # The profiles on the way to a module that is not active: those that list
  # it, or that list a module it is in.
  defp only_in_profiles(path, listed, active) do
    if is_map_key(active, path) do
      []
    else
      for on_the_way <- [path | listing([path], listed, [])],
          not is_map_key(active, on_the_way),
          {_, profile} when profile != nil <- listed[on_the_way],
          uniq: true,
          do: profile
    end
    |> Enum.sort()
  end
end
