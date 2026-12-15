# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Diagram do
  @moduledoc """
  `sdm diagram sequence ENTRY`: the Mermaid sequence diagram of an entry
  point or a method, from the built map.

  Without the map server, the map comes from the map cache, or is built if
  the cache does not have it (as `sdm build` would, without outputs). With
  a running map server, it comes from the server's index, and only the
  part of the map the diagram can reach is read (see `served/1`); the
  diagram is the same.
  """

  alias SdmCore.Query.Index
  alias SdmUml.Sequence

  @typedoc """
  Where the diagram gets its map from, at the `--max-visibility` level: the
  diagnostics of the analysis, whether the map is stale, the starts of an
  entry (`{:ok, starts}`, or an error message) and, for these starts and a
  depth, `{by_id, calls, crossings}` as `SdmUml.Sequence.mermaid/5` takes
  them; or why there is no map.
  """
  @type source ::
          (String.t() | nil ->
             {:ok,
              %{
                diagnostics: [SdmSdk.Diagnostic.t()],
                stale: boolean(),
                starts: (String.t() -> {:ok, [Sequence.entry()]} | {:error, String.t()}),
                graph: ([Sequence.entry()], pos_integer() -> {map(), map(), map(), map()})
              }}
             | {:error, [SdmSdk.Diagnostic.t()] | {[SdmSdk.Diagnostic.t()], String.t()}})

  @uses ~w(requests publishes)
  @offers ~w(exposes listens)

  @doc "The map from the cache, or built, for this one diagram."
  @spec direct([module()], keyword()) :: source()
  def direct(plugins, opts) do
    config_path = Keyword.get(opts, :config, "sdm.json")
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    fn max_visibility ->
      with {:ok, config, built} <- SdmCore.build_map(config_path, plugins, cache),
           {:ok, max} <- level(max_visibility, config.levels, built.diagnostics) do
        {elements, links} = SdmCore.Build.visible(built, config.levels, max)

        {:ok,
         %{
           diagnostics: built.diagnostics,
           stale: false,
           starts: fn entry ->
             sequence_starts(
               entry,
               Sequence.entry_points(elements, links),
               &methods(elements, &1)
             )
           end,
           graph: fn _starts, _depth ->
             {Map.new(elements, &{&1.id, &1}), Sequence.calls(links),
              Sequence.crossings(elements, links), Sequence.dispatches(elements, links)}
           end
         }}
      end
    end
  end

  @doc """
  The map of a map server (see `SdmCore.MapServer`). The starts come from
  the entry links; the graph holds what the diagram can reach from them:
  the methods within the depth (synthetic methods, which are inlined, do
  not count), with all their calls, the contracts they use and every
  method that offers a contract of the same contract id, and the classes
  of these methods. `SdmUml.Sequence` reads nothing else, so the diagram
  is the same as from the whole map.
  """
  @spec served(SdmCore.MapServer.answer()) :: source()
  def served(%{map: loaded, stale: stale}) do
    fn max_visibility ->
      levels = loaded.config.levels

      with {:ok, max} <- level(max_visibility, levels, loaded.diagnostics) do
        index = Index.at(loaded.index, Enum.find_index(levels, &(&1 == max)))
        entry_links = Index.entry_links(index)
        ends = Index.elements(index, Enum.uniq(Enum.flat_map(entry_links, &[&1.from, &1.to])))

        {:ok,
         %{
           diagnostics: loaded.diagnostics,
           stale: stale,
           starts: fn entry ->
             sequence_starts(entry, Sequence.entry_points(ends, entry_links), fn query ->
               ([Index.element(index, query)] ++ Index.refs(index, :key, query))
               |> Enum.reject(&is_nil/1)
               |> methods(query)
               |> Enum.uniq_by(& &1.id)
               |> Enum.sort_by(& &1.id)
             end)
           end,
           graph: &reachable(index, &1, &2)
         }}
      end
    end
  end

  defp methods(elements, query),
    do: Enum.filter(elements, &(&1.type == "method" and query in [&1.key, &1.id]))

  # The part of the map the diagrams of `starts` can reach, `depth` deep.
  defp reachable(index, starts, depth) do
    budgets = Map.new(starts, &{&1.method.id, depth})
    queue = Enum.map(starts, & &1.method)
    {links, _budgets} = walk(queue, index, budgets, [])
    links = Enum.uniq(links)

    ends =
      links |> Enum.flat_map(&[&1.from, &1.to]) |> Enum.concat(Enum.map(starts, & &1.method.id))

    elements = Index.elements(index, Enum.uniq(ends))

    classes =
      elements
      |> Enum.filter(&(&1.type == "method" and &1.parent != nil))
      |> Enum.map(& &1.parent)
      |> Enum.uniq()
      |> then(&Index.elements(index, &1))

    elements = Enum.uniq_by(elements ++ classes, & &1.id)
    links = Enum.sort_by(links, &{&1.from, &1.type, &1.to})

    {Map.new(elements, &{&1.id, &1}), Sequence.calls(links), Sequence.crossings(elements, links),
     Sequence.dispatches(elements, links)}
  end

  defp walk([], _index, budgets, acc), do: {acc, budgets}

  defp walk([method | queue], index, budgets, acc) do
    budget = Map.fetch!(budgets, method.id)
    out = Index.links(index, :out, method.id)
    calls = Enum.filter(out, &(&1.type == "calls"))
    uses = Enum.filter(out, &(&1.type in @uses))

    # A dispatched call may reach every method that overrides the called
    # one, directly or further down.
    overrides =
      for l <- calls,
          Map.get(l.attributes, "dispatch") == true,
          o <- index |> overriding(l.to, MapSet.new([l.to])) |> elem(1),
          do: o

    offers =
      for l <- uses,
          contract = Index.element(index, l.to),
          c <- Index.contracts(index, Index.contract_id(contract)),
          o <- Index.links(index, :in, c.id),
          o.type in @offers,
          do: o

    next =
      for(
        id <- Enum.map(calls, & &1.to) ++ Enum.map(overrides, & &1.from),
        target = Index.element(index, id),
        do: {target, if(synthetic?(target), do: budget, else: budget - 1)}
      ) ++
        for o <- offers,
            target = Index.element(index, o.from),
            target.type == "method",
            do: {target, budget - 1}

    {queue, budgets} =
      Enum.reduce(next, {queue, budgets}, fn {target, b}, {queue, budgets} ->
        if b > 0 and b > Map.get(budgets, target.id, 0),
          do: {queue ++ [target], Map.put(budgets, target.id, b)},
          else: {queue, budgets}
      end)

    walk(queue, index, budgets, calls ++ overrides ++ uses ++ offers ++ acc)
  end

  # The overrides links to `id`, directly or further down.
  defp overriding(index, id, seen) do
    index
    |> Index.links(:in, id)
    |> Enum.filter(&(&1.type == "overrides"))
    |> Enum.reduce({seen, []}, fn l, {seen, acc} ->
      if MapSet.member?(seen, l.from) do
        {seen, [l | acc]}
      else
        {seen, below} = overriding(index, l.from, MapSet.put(seen, l.from))
        {seen, below ++ [l | acc]}
      end
    end)
  end

  defp synthetic?(element), do: "synthetic" in Map.get(element.attributes, "access", [])

  # The diagnostics of the analysis come first, also before a wrong level.
  defp level(max, levels, diagnostics) do
    case SdmCli.Query.max_visibility(max, levels) do
      {:ok, level} -> {:ok, level}
      {:error, message} -> {:error, {diagnostics, message}}
    end
  end

  @doc """
  Writes the diagram of `entry` with the map from `source`. Returns the
  exit code, what goes to standard output and what goes to standard error.
  """
  @spec execute(String.t(), keyword(), source()) :: {non_neg_integer(), iodata(), iodata()}
  def execute(entry, opts, source) do
    case source.(opts[:max_visibility]) do
      {:ok, found} ->
        draw(found, entry, Keyword.get(opts, :depth, 1))

      {:error, {diagnostics, message}} ->
        {2, [], [Enum.map(diagnostics, &[SdmCli.format(&1), "\n"]), "error: ", message, "\n"]}

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmCli.format(&1), "\n"])}
    end
  end

  defp draw(found, entry, depth) do
    diagnostics = Enum.map(found.diagnostics, &[SdmCli.format(&1), "\n"])
    stale = SdmCli.Query.stale_warning(found.stale)

    case found.starts.(entry) do
      {:ok, starts} ->
        {by_id, calls, crossings, dispatches} = found.graph.(starts, depth)

        out =
          starts
          |> Enum.map(&Sequence.mermaid(&1, depth, by_id, calls, crossings, dispatches))
          |> Enum.intersperse("\n")

        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, message} ->
        {2, [], [diagnostics, stale, "error: ", message, "\n"]}
    end
  end

  # The entry points whose element has the given name, key or id; else the
  # methods with that key or id (`methods`), called by "Caller".
  defp sequence_starts(query, entries, methods) do
    case Enum.filter(entries, &(query in [&1.element.name, &1.element.key, &1.element.id])) do
      [] ->
        case methods.(query) do
          [] -> {:error, not_found(query, entries)}
          found -> {:ok, for(m <- found, do: %{element: %{m | name: "Caller"}, method: m})}
        end

      found ->
        {:ok, found}
    end
  end

  defp not_found(query, entries) do
    names = entries |> Enum.map(& &1.element.name) |> Enum.uniq()
    shown = names |> Enum.take(10) |> Enum.map_join("\n", &("  " <> &1))
    more = if length(names) > 10, do: "\n  … #{length(names) - 10} more", else: ""

    "no entry point and no method #{inspect(query)} in the map (within the visibility shown)" <>
      if(names == [],
        do: "; the map has no entry points",
        else: "; entry points:\n" <> shown <> more
      )
  end
end
