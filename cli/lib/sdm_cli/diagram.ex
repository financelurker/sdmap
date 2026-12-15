# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Diagram do
  @moduledoc """
  `sdm diagram sequence ENTRY`: the Mermaid sequence diagram of an entry
  point or a method, from the built map.

  `--view NAME` picks the view, as for `sdm query`; without it, the first
  one. In a view with abstractions (the default `augmented` of a map with
  Spring beans), the diagram shows the chain from contract to contract
  (`SdmCli.Diagram.Abstract`); in a view without (`code`), every call
  (`SdmUml.Sequence`).

  Without the map server, the map comes from the map cache, or is built if
  the cache does not have it (as `sdm build` would, without outputs). With
  a running map server, it comes from the server's index, and only the
  part of the map the diagram can reach is read (see `served/1`); the
  diagram is the same.
  """

  alias SdmCli.Diagram.Abstract
  alias SdmCore.Query
  alias SdmCore.Query.Index
  alias SdmUml.Sequence

  @typedoc """
  Where the diagram gets its map from: the
  diagnostics of the analysis, whether the map is stale, the starts of an
  entry (`{:ok, starts}`, or an error message) and, for these starts and a
  depth, `{by_id, calls, crossings, dispatches, builders}` as
  `SdmUml.Sequence.mermaid/7` takes them, and for a view name (or `nil`) what the abstract diagram needs:
  `nil` for a view without abstractions, else the whole map (as for
  `SdmCore.Query.chain/4`) and the element that shows an element in the
  view; or why there is no map.
  """
  @type source ::
          (-> {:ok,
               %{
                 diagnostics: [SdmSdk.Diagnostic.t()],
                 stale: boolean(),
                 starts: (String.t() -> {:ok, [Sequence.entry()]} | {:error, String.t()}),
                 graph: ([Sequence.entry()], pos_integer() -> {map(), map(), map(), map(), map()}),
                 abstract: (String.t() | nil -> {:ok, abstract() | nil} | {:error, String.t()})
               }}
              | {:error, [SdmSdk.Diagnostic.t()]})

  @typedoc "The whole map and the element that shows an element in the view."
  @type abstract :: %{
          elements: SdmCore.Query.map_data(),
          links: [SdmSdk.Link.t()],
          owner: (String.t() -> SdmSdk.Element.t() | nil)
        }

  @uses ~w(requests publishes)
  @offers ~w(exposes listens)

  @doc """
  Writes the diagram of `entry`, from the query index in the cache if
  there is one (see `SdmCli.Store`), otherwise as `direct/2` reads the map.
  Returns the exit code, standard output and standard error.
  """
  @spec run(String.t(), keyword(), [module()]) :: {non_neg_integer(), iodata(), iodata()}
  def run(entry, opts, plugins) do
    direct = fn -> execute(entry, opts, direct(plugins, opts)) end

    if Keyword.get(opts, :no_cache, false) do
      direct.()
    else
      SdmCli.Store.answer(
        Keyword.get(opts, :config, "sdm.json"),
        plugins,
        fn store -> execute(entry, opts, served(%{map: store, stale: false})) end,
        direct
      )
    end
  end

  @doc "The map from the cache, or built, for this one diagram."
  @spec direct([module()], keyword()) :: source()
  def direct(plugins, opts) do
    config_path = Keyword.get(opts, :config, "sdm.json")
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    fn ->
      with {:ok, config, built} <- SdmCore.build_map(config_path, plugins, cache) do
        %{elements: elements, links: links} = built

        {:ok,
         %{
           diagnostics: built.diagnostics,
           stale: false,
           starts: fn entry ->
             entries = Sequence.entry_points(elements, links)

             sequence_starts(
               entry,
               named(entries, entry),
               fn -> entries end,
               &methods(elements, &1)
             )
           end,
           graph: fn _starts, _depth ->
             {Map.new(elements, &{&1.id, &1}), Sequence.calls(links),
              Sequence.crossings(elements, links), Sequence.dispatches(elements, links),
              SdmUml.Prepare.builders(elements)}
           end,
           abstract: &direct_abstract(config, elements, links, &1)
         }}
      end
    end
  end

  defp direct_abstract(config, elements, links, view_name) do
    views = SdmCore.Build.views(config.views, elements, links)

    with {:ok, view} <- SdmCli.View.select(views, view_name) do
      if view.abstractions == [] do
        {:ok, nil}
      else
        {shown, _links, shadows} = SdmCli.View.project_with_shadows(elements, links, view)
        by_id = Map.new(shown, &{&1.id, &1})

        {:ok,
         %{
           elements: elements,
           links: links,
           owner: &Map.get(by_id, Map.get(shadows, &1, &1))
         }}
      end
    end
  end

  @doc """
  The map of a map server (see `SdmCore.MapServer`), or of the query index
  in the cache (see `SdmCore.QueryStore`). The starts come from
  the entry links; the graph holds what the diagram can reach from them:
  the methods within the depth (synthetic methods, which are inlined, do
  not count), with all their calls, the contracts they use and every
  method that offers a contract of the same contract id, the classes
  of these methods and the data types that represent them (for the
  calls that prepare a message, see `SdmUml.Prepare`). `SdmUml.Sequence` reads nothing else, so the diagram
  is the same as from the whole map.
  """
  @spec served(SdmCore.MapServer.answer() | %{map: SdmCore.QueryStore.t(), stale: false}) ::
          source()
  def served(%{map: loaded, stale: stale}) do
    fn ->
      index = loaded.index

      # All entry points are read only when the entry is none of them.
      all_entries = fn ->
        entry_links = Index.entry_links(index)
        ends = Index.elements(index, Enum.uniq(Enum.flat_map(entry_links, &[&1.from, &1.to])))
        Sequence.entry_points(ends, entry_links)
      end

      {:ok,
       %{
         diagnostics: loaded.diagnostics,
         stale: stale,
         starts: fn entry ->
           sequence_starts(entry, indexed_entry_points(index, entry), all_entries, fn query ->
             ([Index.element(index, query)] ++ Index.refs(index, :key, query))
             |> Enum.reject(&is_nil/1)
             |> methods(query)
             |> Enum.uniq_by(& &1.id)
             |> Enum.sort_by(& &1.id)
           end)
         end,
         graph: &reachable(index, &1, &2),
         abstract: &served_abstract(loaded, &1)
       }}
    end
  end

  @entry_types ~w(operation channel trigger)
  @entry_links ~w(exposes listens handles)

  # The entry points that `query` names (by name, key or id), as
  # `SdmUml.Sequence.entry_points/2` gives them from the whole map, read
  # from the index: only the named elements and their links.
  defp indexed_entry_points(index, query) do
    named =
      ([Index.element(index, query)] ++
         Index.refs(index, :key, query) ++ Index.refs(index, :name, query))
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(&1.type in @entry_types))
      |> Enum.uniq_by(& &1.id)

    exposed? = exposed(index, named)

    for element <- named,
        exposed?.(element),
        link <- Index.links(index, :in, element.id),
        link.type in @entry_links,
        method = Index.element(index, link.from),
        method != nil and method.type == "method" do
      %{element: element, method: method}
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  # Whether an entry element is exposed (SdmSpec.Contract.exposed/2 over the
  # elements at entry links): a `java` one only if no element of another
  # technology is at an entry link.
  defp exposed(_index, []), do: fn _ -> false end

  defp exposed(index, named) do
    java? = &(get_in(&1.attributes, ["contract", "technology"]) == "java")

    if Enum.any?(named, java?) do
      others? =
        index
        |> Index.entry_heads()
        |> Enum.any?(fn head ->
          head.technology != "java" and
            Enum.any?(
              Index.links(index, :in, head.id) ++ Index.links(index, :out, head.id),
              &(&1.type in @entry_links)
            )
        end)

      &(not (others? and java?.(&1)))
    else
      fn _ -> true end
    end
  end

  defp served_abstract(loaded, view_name) do
    with {:ok, view} <- SdmCli.View.select(Enum.map(loaded.views, & &1.view), view_name) do
      %{index: index} = Enum.find(loaded.views, &(&1.view == view))

      if view.abstractions == [],
        do: {:ok, nil},
        else:
          {:ok,
           %{
             elements: loaded.index,
             links: [],
             owner: &Index.element(index, Index.shadow(index, &1))
           }}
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

    data_types =
      classes
      |> Enum.flat_map(&Index.links(index, :in, &1.id))
      |> Enum.filter(&(&1.type == "represents"))
      |> Enum.map(& &1.from)
      |> Enum.uniq()
      |> then(&Index.elements(index, &1))
      |> Enum.filter(&(&1.type == "data_type"))

    elements = Enum.uniq_by(elements ++ classes, & &1.id)
    links = Enum.sort_by(links, &{&1.from, &1.type, &1.to})

    {Map.new(elements, &{&1.id, &1}), Sequence.calls(links), Sequence.crossings(elements, links),
     Sequence.dispatches(elements, links), SdmUml.Prepare.builders(data_types)}
  end

  defp walk([], _index, budgets, acc), do: {acc, budgets}

  defp walk([method | queue], index, budgets, acc) do
    budget = Map.fetch!(budgets, method.id)
    out = Index.links(index, :out, method.id)
    calls = Enum.filter(out, &(&1.type == "calls"))
    uses = Enum.filter(out, &(&1.type in @uses))

    # A dispatched call may reach every method that overrides or
    # implements the called one, directly or further down.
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

  # The overrides and implements links to `id`, directly or further down.
  defp overriding(index, id, seen) do
    index
    |> Index.links(:in, id)
    |> Enum.filter(&(&1.type in ["overrides", "implements"]))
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

  @doc """
  Writes the diagram of `entry` with the map from `source`. Returns the
  exit code, what goes to standard output and what goes to standard error.
  """
  @spec execute(String.t(), keyword(), source()) :: {non_neg_integer(), iodata(), iodata()}
  def execute(entry, opts, source) do
    case source.() do
      {:ok, found} ->
        case found.abstract.(Keyword.get(opts, :view)) do
          {:ok, nil} -> draw(found, entry, Keyword.get(opts, :depth, 1))
          {:ok, abstract} -> draw_abstract(found, abstract, entry, Keyword.get(opts, :depth, 1))
          {:error, message} -> {2, [], ["error: ", message, "\n"]}
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmCli.format(&1), "\n"])}
    end
  end

  defp draw(found, entry, depth) do
    diagnostics = Enum.map(found.diagnostics, &[SdmCli.format(&1), "\n"])
    stale = SdmCli.Query.stale_warning(found.stale)

    case found.starts.(entry) do
      {:ok, starts} ->
        {by_id, calls, crossings, dispatches, builders} = found.graph.(starts, depth)

        out =
          starts
          |> Enum.map(&Sequence.mermaid(&1, depth, by_id, calls, crossings, dispatches, builders))
          |> Enum.intersperse("\n")

        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, message} ->
        {2, [], [diagnostics, stale, "error: ", message, "\n"]}
    end
  end

  # The chain of `sdm query chain` in the view, drawn: `depth` counts the
  # contracts crossed, so the chain goes two steps (a use and what offers
  # it) further for each.
  defp draw_abstract(found, abstract, entry, depth) do
    diagnostics = Enum.map(found.diagnostics, &[SdmCli.format(&1), "\n"])
    stale = SdmCli.Query.stale_warning(found.stale)
    opts = [depth: 2 * depth + 2, limit: Sequence.max_messages(), abstract: abstract.owner]

    case Query.chain(abstract.elements, abstract.links, entry, opts) do
      {:ok, start, page} ->
        shown = abstract.owner.(start.id) || start
        out = Abstract.mermaid(start, shown, page.items, page.total)
        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, {:not_found, ref}} ->
        message =
          case found.starts.(entry) do
            {:error, message} -> message
            {:ok, _} -> "no element #{inspect(ref)} in the map"
          end

        {2, [], [diagnostics, stale, "error: ", message, "\n"]}

      {:error, {:ambiguous, ref, candidates}} ->
        names = Enum.map_join(candidates, "", &"  #{&1.type} #{SdmCli.Query.text(&1.key)}\n")

        {2, [], [diagnostics, stale, "error: #{inspect(ref)} names several elements:\n", names]}
    end
  end

  # The entry points whose element has the given name, key or id; else the
  # methods with that key or id (`methods`), called by "Caller".
  # `named` are the entry points that `query` names; `entries` gives all
  # of them, needed only when there are none.
  defp sequence_starts(query, named, entries, methods) do
    case named do
      [] ->
        case methods.(query) do
          [] -> {:error, not_found(query, entries.())}
          found -> {:ok, for(m <- found, do: %{element: %{m | name: "Caller"}, method: m})}
        end

      found ->
        {:ok, found}
    end
  end

  defp named(entries, query),
    do: Enum.filter(entries, &(query in [&1.element.name, &1.element.key, &1.element.id]))

  defp not_found(query, entries) do
    names = entries |> Enum.map(& &1.element.name) |> Enum.uniq()
    shown = names |> Enum.take(10) |> Enum.map_join("\n", &("  " <> &1))
    more = if length(names) > 10, do: "\n  … #{length(names) - 10} more", else: ""

    "no entry point and no method #{inspect(query)} in the map" <>
      if(names == [],
        do: "; the map has no entry points",
        else: "; entry points:\n" <> shown <> more
      )
  end
end
