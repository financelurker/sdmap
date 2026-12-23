# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMaven.Resolution do
  @moduledoc """
  Which libraries a module needs, directly or through others, as Maven
  resolves them.

  Of several versions of a library the one nearest to the module wins, and
  of the equally near ones the first. The module's dependency management
  sets the version and scope of what others need, and exclusions cut off
  what lies behind a dependency. What a library needs only for its tests,
  as `provided` or optionally is not needed by those who use it.
  """

  alias SdmapMaven.Project

  # From the widest to the narrowest.
  @scopes ["compile", "runtime", "provided", "system", "test"]

  # Types whose file is a JAR.
  @jars ["bundle", "ejb", "maven-plugin", "test-jar"]

  # Types that contain what they need, so that it is not needed beside them.
  @complete ["war", "ear", "rar", "par"]

  @typedoc "Group, artifact, extension and classifier: only one version of these is used."
  @type key :: {String.t(), String.t(), String.t(), String.t() | nil}

  @typedoc """
  A library, or another module of the project. `declared` has group,
  artifact, type and classifier of the dependencies of the module that lead
  to it; they differ from its own if it was published under another name
  since. `needs` lists what it needs itself, each with the scope it has
  there. The `version` is `nil` if it is unknown.
  """
  @type node_ :: %{
          key: key(),
          version: String.t() | nil,
          scope: String.t(),
          declared: [{String.t(), String.t(), String.t(), String.t() | nil}],
          licenses: [SdmapMaven.Pom.license()],
          needs: [{key(), scope :: String.t()}]
        }

  @typedoc "What the POM of a dependency says, or nil if it is unknown."
  @type description ::
          %{
            dependencies: [Project.dependency()],
            licenses: [SdmapMaven.Pom.license()],
            relocation: map() | nil
          }
          | nil

  @doc """
  Resolves the `dependencies` of the module `root`, in the order of their
  declaration, those of the scope `test` included.

  `managed` is the module's dependency management. `describe` returns what
  the POM of a dependency says, and the changed `state`. The result is
  sorted and has no libraries that only tests need.
  """
  @spec resolve(
          key(),
          [Project.dependency()],
          %{key() => map()},
          (Project.dependency(), state -> {description(), state}),
          state
        ) :: {[node_()], state}
        when state: term()
  def resolve(root, dependencies, managed, describe, state) do
    managed = Map.new(managed, fn {_, d} -> {key(d), d} end)
    items = for d <- dependencies, do: {{:declared, declared(d)}, d, []}
    acc = %{nodes: %{root => nil}, edges: [], state: state}
    acc = level(items, managed, describe, acc)
    nodes = Map.delete(acc.nodes, root)
    edges = for {from, to, scope} <- acc.edges, is_map_key(nodes, to), do: {from, to, scope}

    # Of several ways to declare the same, the first counts.
    direct = for {{:declared, _}, to, scope} <- edges, into: %{}, do: {to, scope}
    used = for {to, scope} <- scopes(direct, edges), scope != "test", into: %{}, do: {to, scope}

    needs =
      for({from, to, scope} <- edges, is_map_key(used, to), do: {from, {to, scope}})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    resolved =
      for {key, scope} <- Enum.sort(used) do
        Map.merge(nodes[key], %{
          key: key,
          scope: scope,
          declared: Enum.sort(for {{:declared, as}, ^key, _} <- edges, do: as),
          needs: needs |> Map.get(key, []) |> Enum.sort() |> Enum.uniq()
        })
      end

    {resolved, acc.state}
  end

  @doc "The key of a dependency."
  @spec key(map()) :: key()
  def key(%{type: type} = d) when type in @jars do
    classifier = d.classifier || if type == "test-jar", do: "tests"
    {d.group, d.artifact, "jar", classifier}
  end

  def key(d), do: declared(d)

  defp declared(d), do: {d.group, d.artifact, d.type, d.classifier}

  # The dependencies at the same distance from the module: the first of
  # each key wins, and only what the winners need is followed.
  defp level([], _managed, _describe, acc), do: acc

  defp level(items, managed, describe, acc) do
    {next, acc} = Enum.flat_map_reduce(items, acc, &item(&1, describe, &2))

    next
    |> Enum.map(fn {from, d, excluded} -> {from, manage(d, managed), excluded} end)
    |> level(managed, describe, acc)
  end

  defp item({from, d, _} = item, describe, acc, moves \\ 4) do
    key = key(d)

    if is_map_key(acc.nodes, key) do
      {[], edge(acc, from, key, d)}
    else
      {described, state} = describe.(d, acc.state)
      described = described || %{dependencies: [], licenses: [], relocation: nil}
      followed(item, described, describe, %{acc | state: state}, moves)
    end
  end

  # Published under another name since.
  defp followed({from, d, excluded}, %{relocation: %{} = to}, describe, acc, moves)
       when moves > 0,
       do: item({from, Map.merge(d, to), excluded}, describe, acc, moves - 1)

  defp followed({from, d, excluded}, described, _describe, acc, _moves) do
    key = key(d)
    node = %{version: d.version, licenses: described.licenses}
    excluded = d.exclusions ++ excluded
    complete = d.scope == "system" or d.type in @complete

    next =
      for n <- described.dependencies, not complete, needed?(n, excluded), do: {key, n, excluded}

    {next, edge(put_in(acc.nodes[key], node), from, key, d)}
  end

  defp edge(acc, from, to, d), do: update_in(acc.edges, &[{from, to, d.scope} | &1])

  defp needed?(d, excluded) do
    d.profiles == [] and not d.optional and d.scope not in ["test", "provided"] and
      not Enum.any?(excluded, fn {group, artifact} ->
        group in ["*", d.group] and artifact in ["*", d.artifact]
      end)
  end

  defp manage(d, managed) do
    case managed[key(d)] do
      nil ->
        d

      m ->
        %{
          d
          | version: m.version || d.version,
            scope: m.scope || d.scope,
            exclusions: m.exclusions ++ d.exclusions
        }
    end
  end

  # The scope of each dependency: as declared by the module, or else the
  # widest that a way to it gives.
  defp scopes(direct, edges), do: scopes(direct, direct, edges)

  defp scopes(known, direct, edges) do
    next =
      for {from, to, scope} <- edges, parent = known[from], reduce: known do
        acc -> Map.update(acc, to, derived(parent, scope), &widest(&1, derived(parent, scope)))
      end

    next = Map.merge(next, direct)
    if next == known, do: known, else: scopes(next, direct, edges)
  end

  defp derived(_parent, scope) when scope in ["system", "test"], do: scope
  defp derived("compile", scope), do: scope
  defp derived(parent, _scope) when parent in ["runtime", "test"], do: parent
  defp derived(_parent, _scope), do: "provided"

  defp widest(a, b), do: Enum.min_by([a, b], &Enum.find_index(@scopes, fn s -> s == &1 end))
end
