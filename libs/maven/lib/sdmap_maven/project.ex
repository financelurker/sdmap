# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMaven.Project do
  @moduledoc """
  The modules of a Maven project, found from its root POM.

  A module gets its coordinates, properties and build settings from its own
  POM and from its parents, as far as they are in the project; `${…}` is
  replaced with these properties. What stays unknown, such as a version
  that only the command line gives, is `nil`.

  ## Profiles

  A profile is **applied** if `load/2` is asked for it, or if it is active
  by default and no other profile of the same POM is asked for, as Maven
  does it. The other conditions of a profile (JDK, operating system,
  property, file) depend on the machine, so they are only reported, never
  evaluated. Modules that only a profile that is not applied adds are found
  too, with the names of these profiles in `only_in_profiles`.
  """

  alias SdmapMaven.Pom

  @max_poms 5_000
  @max_parents 32
  @max_text 1_024

  @typedoc """
  A profile that a module can be built with, with the path of the POM that
  declares it: the module's own, that of a parent, or that of a POM that
  lists it as a module.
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
          only_in_profiles: [String.t()]
        }

  @typedoc """
  A POM that was left out, and why: what `read` said, that it is malformed
  or that it lies outside the project.
  """
  @type problem :: {path :: String.t(), reason :: term()}

  @type t :: %{modules: [maven_module()], poms: [String.t()], problems: [problem()]}

  @doc """
  Finds the modules of the project whose root POM is `pom.xml`.

  `read` returns the content of a file, given its path in the project.
  Option `profiles` lists the profiles to apply. `poms` in the result are
  the paths of all POMs that were read, sorted; `modules` are sorted by
  the path of their POM.
  """
  @spec load((String.t() -> {:ok, binary()} | {:error, term()}), keyword()) :: t()
  def load(read, opts \\ []) do
    asked = Keyword.get(opts, :profiles, [])
    state = %{read: read, asked: asked, poms: %{}, listed: %{}, problems: %{}}
    state = visit([{"pom.xml", nil}], state)
    poms = for {path, {:ok, pom}} <- state.poms, into: %{}, do: {path, pom}

    active = active(state.listed)

    modules =
      for path <- state.listed |> Map.keys() |> Enum.sort(), Map.has_key?(poms, path) do
        maven_module(path, active, poms, state)
      end

    %{
      modules: modules,
      poms: poms |> Map.keys() |> Enum.sort(),
      problems: Enum.sort(state.problems)
    }
  end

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

  # Reads the parents that are in the project, which need not list the POM
  # as a module.
  defp parents(_path, _pom, state, 0), do: state

  defp parents(path, pom, state, left) do
    case parent_path(path, pom) do
      nil ->
        state

      parent when is_map_key(state.poms, parent) ->
        state

      parent ->
        # A parent that is not in the project is no problem: Maven takes it
        # from a repository.
        problems = state.problems

        case pom(parent, state) do
          {{:ok, pom}, state} -> parents(parent, pom, state, left - 1)
          {_, state} -> %{state | problems: problems}
        end
    end
  end

  defp pom(path, state) do
    case state.poms do
      %{^path => pom} ->
        {pom, state}

      poms when map_size(poms) >= @max_poms ->
        {:error, put_in(state.problems[path], :too_many_poms)}

      _ ->
        pom = with {:ok, bytes} <- state.read.(path), do: Pom.parse(bytes)
        state = put_in(state.poms[path], pom)

        case pom do
          {:ok, _} -> {pom, state}
          {:error, reason} -> {pom, put_in(state.problems[path], reason)}
        end
    end
  end

  defp parent_path(_path, %{parent: nil}), do: nil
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

  defp maven_module(path, active, poms, state) do
    chain = chain(path, poms, [])
    pom = poms[path]
    group = first(chain, & &1.group) || (pom.parent && pom.parent.group)
    version = first(chain, & &1.version) || (pom.parent && pom.parent.version)

    properties =
      chain
      |> Enum.reverse()
      |> Enum.reduce(%{}, fn {_, pom}, acc ->
        Enum.reduce([pom | applied_profiles(pom, state.asked)], acc, fn from, acc ->
          Map.merge(acc, from.properties)
        end)
      end)
      |> Map.merge(built_in(path, pom, group, version))

    final_name = setting(chain, :final_name, state.asked) || "${artifactId}-${version}"
    directory = setting(chain, :directory, state.asked) || "target"

    %{
      pom: path,
      group: expand(group, properties),
      artifact: expand(pom.artifact, properties),
      version: expand(version, properties),
      packaging: expand(pom.packaging, properties) || "jar",
      directory: directory |> expand(properties) |> directory(path),
      final_name: expand(final_name, properties),
      profiles: profiles(path, chain, poms, state),
      only_in_profiles: only_in_profiles(path, state.listed, active)
    }
  end

  # The POM and its parents in the project, the nearest first.
  defp chain(path, poms, seen) do
    pom = poms[path]
    seen = [path | seen]
    parent = parent_path(path, pom)

    if parent != nil and parent not in seen and length(seen) < @max_parents and
         parent?(poms[parent], pom.parent),
       do: [{path, pom} | chain(parent, poms, seen)],
       else: [{path, pom}]
  end

  # Maven takes the POM at the relative path only if it is the parent named.
  defp parent?(nil, _named), do: false

  defp parent?(pom, named),
    do: pom.artifact == named.artifact and (pom.group == nil or pom.group == named.group)

  defp first(chain, fun), do: Enum.find_value(chain, fn {_, pom} -> fun.(pom) end)

  # The nearest value; a profile's comes before that of its POM.
  defp setting(chain, key, asked) do
    first(chain, fn pom ->
      (Enum.reverse(applied_profiles(pom, asked)) ++ [pom]) |> Enum.find_value(&Map.get(&1, key))
    end)
  end

  defp built_in(path, pom, group, version) do
    dir = Path.dirname(path)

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
  defp profiles(path, chain, poms, state) do
    own = Enum.map(chain, &elem(&1, 0))

    for declared_in <- Enum.uniq(own ++ listing([path], state.listed, [])),
        pom = poms[declared_in],
        applied = applied(pom, state.asked),
        p <- pom.profiles do
      %{
        id: p.id,
        declared_in: declared_in,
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
