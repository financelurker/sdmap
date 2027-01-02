# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Diagram do
  @moduledoc """
  `sdmap diagram sequence ENTRY`: the Mermaid sequence diagram of an entry
  point or a method, from the built map. With `--structures`, the output
  is Markdown instead: each sequence diagram under a heading, then, for
  each method it sends a message to whose parameters or result refer to
  classes of the map, the class diagram of that data structure
  (`SdmapUml.Structure`), each once, in the order of their first message.

  `sdmap diagram structure ENTRY`: the Mermaid class diagram of the data
  structure of one method, class or data type, named by id, key or name,
  or a method as `Class#method` (the class by key or name, the method by
  name with or without parameter types).

  `sdmap diagram structure ENTRY --similar`: Markdown instead, a table of a
  class, table or message and the structures that hold the same data,
  proven or estimated, a column each ("compare all", see
  `SdmapCli.Similar.table/3`). It reads the whole map, with its estimates,
  from the map cache, or builds it; the server leaves it to the client.

  `--view NAME` picks the view, as for `sdmap query`; without it, the first
  one. In a view with abstractions (the default `augmented` of a map with
  Spring beans), the diagram shows the chain from contract to contract
  (`SdmapCli.Diagram.Abstract`); in a view without (`code`), every call
  (`SdmapUml.Sequence`).

  Without the server, the map comes from the map cache, or is built if
  the cache does not have it (as `sdmap build` would, without outputs). With
  a running server, it comes from the server's index, and only the
  part of the map the diagram can reach is read (see `served/1`); the
  diagram is the same.
  """

  import SdmapCli.Query.Impact, only: [gap_texts: 3]

  alias SdmapCli.Diagram.Abstract
  alias SdmapCore.Query
  alias SdmapCore.Query.{Dispatched, Index, Maps, Steps}
  alias SdmapSdk.Element
  alias SdmapUml.{Mermaid, Sequence, Signature, Structure}

  # How many entries an unknown entry lists.
  @listed 10

  @typedoc """
  Where the diagram gets its map from: the
  diagnostics of the analysis, whether the map is stale, whether some of what it
  describes was not read (`unread`), the starts of an
  entry (`{:ok, starts}`, or an error message) and, for these starts and a
  depth, `{by_id, calls, crossings, dispatches, builders, aspects}` as
  `SdmapUml.Sequence.mermaid/8` takes them, and for a view name (or `nil`) what the abstract diagram needs:
  `nil` for a view without abstractions, else the whole map (as for
  `SdmapCore.Query.chain/4`) and the element that shows an element in the
  view; or why there is no map.
  """
  @type source ::
          (-> {:ok,
               %{
                 diagnostics: [SdmapSdk.Diagnostic.t()],
                 stale: boolean(),
                 unread: boolean(),
                 starts: (String.t() -> {:ok, [Sequence.entry()]} | {:error, String.t()}),
                 graph: ([Sequence.entry()], pos_integer() ->
                           {map(), map(), map(), map(), map(), Sequence.interceptors() | nil}),
                 abstract: (String.t() | nil -> {:ok, abstract() | nil} | {:error, String.t()}),
                 structures: (-> structures())
               }}
              | {:error, [SdmapSdk.Diagnostic.t()]})

  @typedoc "The whole map and the element that shows an element in the view."
  @type abstract :: %{
          elements: SdmapCore.Query.map_data(),
          links: [SdmapSdk.Link.t()],
          owner: (String.t() -> SdmapSdk.Element.t() | nil)
        }

  @typedoc """
  What structures need of the map: the methods, classes and data types an
  entry names (`find`), the resolver of `SdmapUml.Structure`, and an
  element by id.
  """
  @type structures :: %{
          find: (String.t() -> [Element.t()]),
          resolve: Structure.resolver(),
          element: (String.t() -> Element.t() | nil)
        }

  @structure_types ~w(function unit data_type)

  @uses ~w(publishes reads requests requires uses writes)

  @doc """
  Writes the diagram of `entry`, from the query index in the cache if
  there is one (see `SdmapCli.Store`), otherwise as `direct/2` reads the map.
  Returns the exit code, standard output and standard error.
  """
  @spec run(String.t(), String.t(), keyword(), [module()]) ::
          {non_neg_integer(), iodata(), iodata()}
  def run("structure", entry, opts, plugins) do
    if Keyword.get(opts, :similar, false),
      do: similar(entry, opts, plugins),
      else: run_diagram("structure", entry, opts, plugins)
  end

  def run(kind, entry, opts, plugins),
    do: crossing(kind, opts, plugins, &run_diagram(kind, entry, &1, plugins))

  # A sequence diagram follows the flow into the other maps of the user
  # (see `SdmapCli.Query.crossing/3`), which stay open until it is drawn.
  # They come from where `:maps_from` says, as for a query: a server
  # passes the maps it keeps; else the disk.
  defp crossing(kind, opts, plugins, fun) do
    if kind == "sequence" and not Keyword.has_key?(opts, :across) do
      query = %{
        command: "chain",
        cross: not Keyword.get(opts, :no_cross, false),
        config: opts[:config],
        across: nil
      }

      source_of = Keyword.get(opts, :maps_from, fn _name, _path -> {:disk, []} end)
      query = SdmapCli.Query.crossing(query, plugins, source_of)
      SdmapCli.Query.crossed(query, fn -> fun.(Keyword.put(opts, :across, query.across)) end)
    else
      fun.(opts)
    end
  end

  @typedoc """
  Where a map draws from: the map a server keeps (`SdmapCore.Server.current/1`
  of it), or the disk, with a note for standard error.
  """
  @type map_source ::
          {:loaded, (-> {:ok, SdmapCore.Server.answer()} | {:error, [SdmapSdk.Diagnostic.t()]})}
          | {:disk, iodata()}

  @doc """
  The diagram of one map, from `source` (see `map_source/0`), or as `run/4`
  draws it: exit code, standard output and standard error.
  """
  @spec answer_one(String.t(), String.t(), keyword(), [module()], map_source()) ::
          {non_neg_integer(), iodata(), iodata()}
  def answer_one(kind, entry, opts, plugins, {:loaded, current}) do
    if opts[:similar] do
      run(kind, entry, opts, plugins)
    else
      case current.() do
        {:ok, answer} ->
          crossing(kind, opts, plugins, &execute(kind, entry, &1, served(answer)))

        {:error, diagnostics} ->
          {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
      end
    end
  end

  def answer_one(kind, entry, opts, plugins, {:disk, note}) do
    {code, out, err} = run(kind, entry, opts, plugins)
    {code, out, [note, err]}
  end

  @doc """
  Draws the diagram from the one of several maps, `[{name, configuration}]`
  sorted by name, that has its entry: each map is asked as `run/4` asks
  one (see `SdmapCore.Query.Maps`). Standard error names the map. If
  several maps have the entry, or none, nothing is drawn and the error
  says so; a map that is not built is skipped and named.
  """
  @spec run_maps(
          String.t(),
          String.t(),
          keyword(),
          [{String.t(), Path.t()}],
          [module()],
          (String.t(), Path.t() -> map_source())
        ) :: {non_neg_integer(), iodata(), iodata()}
  def run_maps(kind, entry, opts, targets, plugins, source_of \\ fn _, _ -> {:disk, []} end),
    do: crossing(kind, opts, plugins, &drawn_maps(kind, entry, &1, targets, plugins, source_of))

  defp drawn_maps(kind, entry, opts, targets, plugins, source_of) do
    outcomes =
      for {name, path} <- targets do
        opts = Keyword.put(opts, :config, path)
        {name, outcome(answer_one(kind, entry, opts, plugins, source_of.(name, path)))}
      end

    skipped = for {name, :skipped} <- outcomes, do: name

    note =
      if skipped == [],
        do: [],
        else: ["note: not built yet, skipped: ", Enum.join(skipped, ", "), "\n"]

    case Maps.pick(outcomes) do
      {:ok, name, {code, out, err}} ->
        {code, out, [note, "note: from the map ", name, "\n", prefixed(name, err)]}

      {:error, {:several, names}} ->
        {2, [],
         [
           note,
           "error: #{inspect(entry)} is an entry of several maps: ",
           Enum.join(names, ", "),
           "; name one with --map [ambiguous_element]\n"
         ]}

      _none when length(skipped) == length(outcomes) ->
        {2, [],
         "error: no map is built yet; sdmap run MAP builds one (sdmap ls lists them) [no_map]\n"}

      # Each map that fails says why, not only the first.
      {:error, {_name, {:failed, _err}}} ->
        {2, [], [note, failed(outcomes)]}

      {:error, :not_found} ->
        {2, [],
         [
           note,
           "error: #{not_in(kind, opts)} #{inspect(entry)} in any map [unknown_element]\n"
         ]}
    end
  end

  defp failed(outcomes),
    do: for({name, {:error, {:failed, err}}} <- outcomes, do: prefixed(name, err))

  defp not_in("sequence", _opts), do: "no entry point and no method"

  defp not_in("structure", opts),
    do: if(opts[:similar], do: "no element", else: "no method, class or data type")

  defp prefixed(name, err),
    do: for(line <- String.split(err, "\n", trim: true), do: [name, ": ", line, "\n"])

  defp outcome({code, out, err}) do
    err = IO.iodata_to_binary(err)

    cond do
      code < 2 -> {:ok, {code, out, err}}
      err =~ "[no_map]" or err =~ "[missing_snapshot]" -> :skipped
      err =~ "[unknown_element]" -> {:error, {:not_found, err}}
      true -> {:error, {:failed, err}}
    end
  end

  defp run_diagram(kind, entry, opts, plugins) do
    direct = fn -> execute(kind, entry, opts, direct(plugins, opts)) end

    if Keyword.get(opts, :no_cache, false) do
      direct.()
    else
      SdmapCli.Store.answer(
        Keyword.fetch!(opts, :config),
        plugins,
        fn store -> execute(kind, entry, opts, served(%{map: store, stale: false})) end,
        direct
      )
    end
  end

  # The table of a structure and its partners, from the whole map.
  defp similar(entry, opts, plugins) do
    config_path = Keyword.fetch!(opts, :config)
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    case SdmapCore.build_map(config_path, plugins, cache) do
      {:ok, _config, built} ->
        code = if Enum.any?(built.diagnostics, &(&1.severity == :error)), do: 1, else: 0

        query = %{
          command: "similar",
          cross: not Keyword.get(opts, :no_cross, false),
          config: config_path,
          across: nil
        }

        source_of = Keyword.get(opts, :maps_from, fn _name, _path -> {:disk, []} end)
        query = SdmapCli.Query.crossing(query, plugins, source_of)

        SdmapCli.Query.crossed(query, fn ->
          similar_table(built, entry, code, query)
        end)

      {:error, diagnostics} ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  defp similar_table(built, entry, code, query) do
    case Query.resolve(built.elements, entry) do
      {:ok, element} ->
        if SdmapCli.Similar.structure?(element),
          do:
            {code, similar_markdown(built, element, query),
             [reported(built, [element]), no_estimates(built.map, query)]},
          else:
            {2, [],
             [
               reported(built, []),
               "error: #{inspect(entry)} is no class, table or message of the map\n"
             ]}

      {:error, {:not_found, _}} ->
        {2, [],
         [
           reported(built, []),
           "error: no element #{inspect(entry)} in the map [unknown_element]\n"
         ]}

      {:error, {:ambiguous, _, candidates}} ->
        {2, [], [reported(built, []), SdmapCli.Query.ambiguous_text(entry, candidates)]}
    end
  end

  defp similar_markdown(built, element, query) do
    by_id = Map.new(built.elements, &{&1.id, &1})

    partners =
      SdmapCli.Similar.partners(element, by_id, built.links, built.inferences) ++
        SdmapCli.Query.similar_across(query, element, built.links)

    SdmapCli.Similar.table(element, partners, &SdmapCli.Query.text/1)
  end

  defp no_estimates(%{"inferencers" => [_ | _]}, %{across: %{}}),
    do:
      "note: estimates compare the structures of this map only; structures of " <>
        "other maps are proven by contracts [estimates_per_map]\n"

  defp no_estimates(%{"inferencers" => [_ | _]}, _query), do: []

  defp no_estimates(_map, _query),
    do:
      "note: the map has no estimates; list the similarity inferencer in the " <>
        "configuration to estimate similar structures [no_inferencers]\n"

  @doc "The map from the cache, or built, for this one diagram."
  @spec direct([module()], keyword()) :: source()
  def direct(plugins, opts) do
    config_path = Keyword.fetch!(opts, :config)
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    fn ->
      with {:ok, config, built} <- SdmapCore.build_map(config_path, plugins, cache) do
        %{elements: elements, links: links} = built

        {:ok,
         %{
           diagnostics: built.diagnostics,
           stale: false,
           unread: SdmapReach.Words.unread?(elements),
           starts: fn entry ->
             entries = Sequence.entry_points(elements, links)

             sequence_starts(
               entry,
               named(entries, entry),
               fn -> listed(Query.entries(elements, links, [], @listed)) end,
               &methods(elements, &1)
             )
           end,
           graph: fn _starts, _depth ->
             {targets, elements, links, _of} =
               SdmapReach.CallTargets.apart(built.call_targets, elements, links)

             {Map.new(elements, &{&1.id, &1}), Sequence.calls(links),
              Sequence.crossings(elements, links), Sequence.dispatches(elements, links, targets),
              SdmapUml.Prepare.builders(elements), Sequence.aspects(elements, links, targets)}
           end,
           abstract: &direct_abstract(config, built, &1),
           structures: fn -> direct_structures(elements, links) end
         }}
      end
    end
  end

  defp direct_structures(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    %{
      find: fn query ->
        case Enum.filter(elements, &(&1.type in @structure_types and query in names(&1))) do
          [] ->
            with {:ok, class_ref, method} <- member_query(query) do
              classes =
                for e <- elements,
                    e.type == "unit",
                    class_ref in names(e),
                    into: MapSet.new(),
                    do: e.id

              Enum.filter(
                elements,
                &(&1.type == "function" and MapSet.member?(classes, &1.parent) and
                    method_named?(&1, method))
              )
            end

          found ->
            found
        end
        |> List.wrap()
      end,
      resolve: Structure.resolver(elements, links),
      element: &Map.get(by_id, &1)
    }
  end

  defp names(element), do: [element.id, element.key, element.name]

  # `Class#method`: the class and the method.
  defp member_query(query) do
    case String.split(query, "#") do
      [class, method] when class != "" and method != "" -> {:ok, class, method}
      _ -> []
    end
  end

  # A method by its name, with or without its parameter types.
  defp method_named?(method, name),
    do: name in [method.name, method.name |> String.split("(", parts: 2) |> hd()]

  defp direct_abstract(config, %{elements: elements, links: links} = built, view_name) do
    views = SdmapCore.Build.views(config.views, elements, links)

    with {:ok, view} <- SdmapCli.View.select(views, view_name) do
      if view.abstractions == [] do
        {:ok, nil}
      else
        {shown, _links, shadows} = SdmapCli.View.project_with_shadows(elements, links, view)
        by_id = Map.new(shown, &{&1.id, &1})

        {:ok,
         %{
           elements: elements,
           # With what the dispatched calls reach, as the query index has it.
           links: Dispatched.mark(links, built.call_targets),
           owner: &Map.get(by_id, Map.get(shadows, &1, &1))
         }}
      end
    end
  end

  @doc """
  The map of a server (see `SdmapCore.Server`), or of the query index
  in the cache (see `SdmapCore.QueryStore`). The starts come from
  the entry links; the graph holds what the diagram can reach from them:
  the methods within the depth (synthetic methods, which are inlined, do
  not count), with all their calls, the contracts they use and the
  methods that offer them (`SdmapReach.offerers/2`), the classes
  of these methods and the data types that represent them (for the
  calls that prepare a message, see `SdmapUml.Prepare`). `SdmapUml.Sequence` reads nothing else, so the diagram
  is the same as from the whole map.
  """
  @spec served(SdmapCore.Server.answer() | %{map: SdmapCore.QueryStore.t(), stale: false}) ::
          source()
  def served(%{map: loaded, stale: stale}) do
    fn ->
      index = loaded.index

      # Entries are read only when the entry is none of them.
      all_entries = fn -> listed(Query.entries(index, [], [], @listed)) end

      {:ok,
       %{
         diagnostics: loaded.diagnostics,
         stale: stale,
         unread: Index.unread?(index),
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
         abstract: &served_abstract(loaded, &1),
         structures: fn -> served_structures(index) end
       }}
    end
  end

  @entry_types ~w(operation channel trigger)
  @entry_links ~w(exposes listens handles)

  # The entry points that `query` names (by name, key or id), as
  # `SdmapUml.Sequence.entry_points/2` gives them from the whole map, read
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
        method != nil and method.type == "function" do
      Sequence.entry(link, element, method)
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  # Whether an entry element is exposed (SdmapSpec.Contract.exposed/2 over the
  # elements at entry links): one of the API of code (`java`, `beam`) only if
  # no element of another technology is at an entry link.
  defp exposed(_index, []), do: fn _ -> false end

  defp exposed(index, named) do
    api? = &SdmapSpec.Contract.api?(get_in(&1.attributes, ["contract", "technology"]))

    if Enum.any?(named, api?) do
      others? =
        index
        |> Index.entry_heads()
        |> Enum.any?(fn head ->
          not SdmapSpec.Contract.api?(head.technology) and
            Enum.any?(
              Index.links(index, :in, head.id) ++ Index.links(index, :out, head.id),
              &(&1.type in @entry_links)
            )
        end)

      &(not (others? and api?.(&1)))
    else
      fn _ -> true end
    end
  end

  # The same as direct_structures/2, from the index: a method by
  # `Class#method` through the search of keys (`pkg.Class#method(`).
  defp served_structures(index) do
    named = fn query ->
      ([Index.element(index, query)] ++
         Index.refs(index, :key, query) ++ Index.refs(index, :name, query))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)
    end

    %{
      find: fn query ->
        case Enum.filter(named.(query), &(&1.type in @structure_types)) do
          [] ->
            with {:ok, class_ref, method} <- member_query(query) do
              simple = method |> String.split("(", parts: 2) |> hd()

              for class <- named.(class_ref),
                  class.type == "unit",
                  {id, _key, _lk, _ln} <-
                    Index.candidates(index, String.downcase("#{class.key}##{simple}("), [
                      "function"
                    ]),
                  m = Index.element(index, id),
                  m != nil and m.parent == class.id and method_named?(m, method),
                  do: m
            end

          found ->
            found
        end
        |> List.wrap()
      end,
      resolve: fn
        {:key, key} ->
          index
          |> Index.refs(:key, key)
          |> Enum.filter(&(&1.type in ["unit", "data_type"]))
          |> Enum.min_by(& &1.id, fn -> nil end)

        {:represented, id} ->
          index
          |> Index.links(:in, id)
          |> Enum.filter(&(&1.type == "represents"))
          |> Enum.map(&Index.element(index, &1.from))
          |> Enum.reject(&is_nil/1)
          |> Enum.min_by(& &1.id, fn -> nil end)

        {:represents, id} ->
          index
          |> Index.links(:out, id)
          |> Enum.filter(&(&1.type == "represents"))
          |> Enum.map(&Index.element(index, &1.to))
          |> Enum.filter(&match?(%Element{type: "unit"}, &1))
          |> Enum.sort_by(&{&1.key, &1.id})

        {:container, name} ->
          Index.containers(index)[name]

        {:part, _id} ->
          nil
      end,
      element: &Index.element(index, &1)
    }
  end

  defp served_abstract(loaded, view_name) do
    with {:ok, view} <- SdmapCli.View.select(Enum.map(loaded.views, & &1.view), view_name) do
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
    do: Enum.filter(elements, &(&1.type == "function" and query in [&1.key, &1.id]))

  # The part of the map the diagrams of `starts` can reach, `depth` deep.
  defp reachable(index, starts, depth) do
    budgets = Map.new(starts, &{&1.method.id, depth})
    queue = Enum.map(starts, & &1.method)
    access = Index.aspect_access(index)
    {links, _budgets} = walk(queue, {index, access}, budgets, [])

    # The accesses through the life of entity objects of every method
    # called, also below the depth: their callbacks run there.
    {accesses, callbacks} =
      links
      |> Enum.filter(&(&1.type == "calls"))
      |> Enum.map(& &1.to)
      |> Enum.concat(Enum.map(starts, & &1.method.id))
      |> Enum.uniq()
      |> Enum.flat_map(&Index.followed(index, &1))
      |> lifecycle(access)

    links = Enum.uniq(links ++ callbacks)
    reached = reached(index, links)

    # What intercepts steps of the methods that the diagrams show.
    at_steps =
      links
      |> Enum.map(& &1.from)
      |> Enum.concat(Enum.map(starts, & &1.method.id))
      |> Enum.uniq()
      |> Enum.flat_map(access.intercepts_to)
      |> Enum.filter(&SdmapSdk.Aspect.Index.at_steps?/1)

    # What calls that leave code pass: what intercepts their clients and
    # their contracts with side "out" (rule 7).
    leaving =
      for l <- links,
          l.type in ["requests", "publishes"],
          o <- SdmapSdk.Aspect.Index.outgoing(access, l),
          do: o

    # What intercepts the methods reached, the elements that start, and the
    # code that intercepts.
    interceptors =
      (links ++ leaving ++ at_steps)
      |> Enum.flat_map(&[&1.from, &1.to])
      |> Enum.concat(reached |> Map.values() |> Enum.concat())
      |> Enum.concat(Enum.flat_map(starts, &[&1.method.id, &1.element.id]))
      |> interceptors(access, %{})
      |> Map.reject(fn {_, l} -> l == [] end)

    links = Enum.uniq(links ++ Enum.concat(Map.values(interceptors)) ++ leaving ++ at_steps)

    ends =
      links
      |> Enum.flat_map(&[&1.from, &1.to])
      |> Enum.concat(Enum.map(starts, & &1.method.id))
      |> Enum.concat(reached |> Map.values() |> Enum.concat())

    elements = Index.elements(index, Enum.uniq(ends))

    classes =
      elements
      |> Enum.filter(&(&1.type == "function" and &1.parent != nil))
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
    by_id = Map.new(elements, &{&1.id, &1})
    callbacks = SdmapUml.Aspects.callbacks(by_id, accesses ++ links, access)
    implementations = SdmapReach.Dispatch.implementations(elements, links)

    reached =
      Map.new(reached, fn {call, ids} ->
        {call, ids |> Enum.map(&by_id[&1]) |> Enum.sort_by(&{&1.key, &1.id})}
      end)

    begins = Sequence.begins(links)

    aspects =
      if interceptors == %{} and callbacks == %{} and leaving == [] and at_steps == [] and
           begins == %{},
         do: nil,
         else: %{
           interceptors: &Map.get(interceptors, &1, []),
           callbacks: callbacks,
           outgoing: &SdmapSdk.Aspect.Index.outgoing(access, &1),
           proceeds: Sequence.proceeds(elements, links),
           at_steps: Sequence.at_steps(elements, links, callbacks),
           object: object(index, links, implementations, reached),
           access: Map.put(access, :resolve, &Map.get(interceptors, &1, [])),
           possible: SdmapReach.Returns.possible(links),
           begins: begins
         }

    {by_id, Sequence.calls(links), Sequence.crossings(elements, links),
     Sequence.dispatches(links, by_id, implementations, reached),
     SdmapUml.Prepare.builders(data_types), aspects}
  end

  defp interceptors([], _access, found), do: found

  defp interceptors(ids, access, found) do
    found =
      ids
      |> Enum.uniq()
      |> Enum.reject(&is_map_key(found, &1))
      |> Enum.reduce(found, &Map.put(&2, &1, SdmapSdk.Aspect.Index.resolve(access, &1)))

    ids
    |> Enum.flat_map(&Enum.map(found[&1], fn l -> l.from end))
    |> Enum.uniq()
    |> Enum.reject(&is_map_key(found, &1))
    |> interceptors(access, found)
  end

  # The objects that the calls among links are made on, as
  # `SdmapReach.Passing.find/2` has them from the whole map, also for the
  # methods that a dispatched call reaches.
  defp object(index, links, implementations, reached) do
    objects =
      for %{type: "calls"} = l <- links,
          object = Index.object(index, l.from, l.to),
          into: %{},
          do: {{l.from, l.to}, object}

    behind =
      for {{_from, to}, methods} <- reached,
          reduce: implementations,
          do: (acc -> Map.update(acc, to, methods, &Enum.uniq(methods ++ &1)))

    SdmapReach.Passing.lookup(objects, behind)
  end

  # The ids of the methods that the dispatched calls among links reach, as
  # `SdmapReach.CallTargets.methods/2` has them from the whole map.
  defp reached(index, links) do
    for %{type: "calls", attributes: %{"dispatch" => true}} = l <- links,
        ids = Index.reaches(index, l.from, l.to),
        ids != nil,
        Enum.any?(Index.links(index, :in, l.to), &(&1.type in ["overrides", "implements"])),
        into: %{},
        do: {{l.from, l.to}, ids}
  end

  defp walk([], _index, budgets, acc), do: {acc, budgets}

  defp walk([method | queue], {index, access} = read, budgets, acc) do
    budget = Map.fetch!(budgets, method.id)

    advice = advice(index, access, method.id)

    out = Index.followed(index, method.id)
    {_accesses, callbacks} = lifecycle(out, access)
    calls = Enum.filter(out, &(&1.type == "calls"))
    uses = Enum.filter(out, &(&1.type in @uses))

    {reached, overrides} = dispatched(index, calls)

    {offers, matches} = offers(index, uses)

    next =
      for(
        id <-
          Enum.map(calls, & &1.to) ++
            Enum.map(overrides, & &1.from) ++
            reached ++ advice ++ callback_methods(index, callbacks),
        target = Index.element(index, id),
        do: {target, if(synthetic?(target), do: budget, else: budget - 1)}
      ) ++
        for({_o, target} <- offers, do: {target, budget - 1})

    {queue, budgets} =
      Enum.reduce(next, {queue, budgets}, fn {target, b}, {queue, budgets} ->
        if b > 0 and b > Map.get(budgets, target.id, 0),
          do: {queue ++ [target], Map.put(budgets, target.id, b)},
          else: {queue, budgets}
      end)

    # The uses of the called methods tell a call of a declarative client
    # (such as a Feign method) from one of a method without code, also at
    # the last level.
    called_uses = for l <- calls, u <- Index.followed(index, l.to), u.type in @uses, do: u

    # What is called, or offers a contract, at the last level says whether it goes on.
    last = if budget == 1, do: for({target, 0} <- next, uniq: true, do: target.id), else: []
    goes_on = Enum.flat_map(last, &goes_on(index, &1))

    offers = Enum.map(offers, &elem(&1, 0)) ++ matches
    links = calls ++ overrides ++ uses ++ called_uses ++ goes_on ++ offers
    walk(queue, read, budgets, links ++ acc)
  end

  # The uses of a method, and one of its calls.
  defp goes_on(index, id) do
    links = Index.followed(index, id)
    uses = Enum.filter(links, &(&1.type in @uses))
    uses ++ Enum.take(Enum.filter(links, &(&1.type == "calls")), 1)
  end

  # The links that offer the contracts of `uses`, each with its method, and
  # what joins these contracts with those of another id.
  defp offers(index, uses) do
    contracts = for l <- uses, do: Index.element(index, l.to)

    offers =
      for contract <- contracts,
          {o, target, _possible} <- SdmapReach.offerers(contract, Steps.reach(index)),
          do: {o, target}

    matches =
      for contract <- contracts,
          c <- Index.contracts(index, Index.contract_id(contract)),
          l <- Index.links(index, :in, c.id) ++ Index.links(index, :out, c.id),
          l.type == "matches",
          do: l

    {offers, matches}
  end

  # The ids of the methods that the dispatched calls reach, where the index
  # has them, and for the others the links of every method that overrides
  # or implements the called one, directly or further down.
  defp dispatched(index, calls) do
    found =
      for l <- calls,
          Map.get(l.attributes, "dispatch") == true,
          do: {l.to, Index.reaches(index, l.from, l.to)}

    {for({_to, ids} <- found, id <- ids || [], do: id),
     for({to, nil} <- found, o <- index |> overriding(to, MapSet.new([to])) |> elem(1), do: o)}
  end

  # The accesses through the life of entity objects among links, and the
  # callbacks that run there.
  defp lifecycle(out, access) do
    accesses =
      Enum.filter(out, &(&1.type in ["reads", "writes"] and is_list(&1.attributes["lifecycle"])))

    callbacks =
      Enum.flat_map(accesses, fn l ->
        {before, later} = SdmapSdk.Aspect.Index.lifecycle(access, l)
        before ++ later
      end)

    if callbacks == [], do: {[], []}, else: {accesses, Enum.uniq(callbacks)}
  end

  # The callback methods among callbacks: they run at the level of the
  # method that accesses.
  defp callback_methods(index, callbacks) do
    for l <- callbacks,
        target = Index.element(index, l.from),
        target != nil and target.type == "function",
        do: target.id
  end

  # The methods that intercept the method `id`, which run at its level, and
  # those that intercept its steps.
  defp advice(index, access, id) do
    at_steps = Enum.filter(access.intercepts_to.(id), &SdmapSdk.Aspect.Index.at_steps?/1)

    for l <- SdmapSdk.Aspect.Index.resolve(access, id) ++ at_steps,
        target = Index.element(index, l.from),
        target != nil and target.type == "function",
        do: target.id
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
  @spec execute(String.t(), String.t(), keyword(), source()) ::
          {non_neg_integer(), iodata(), iodata()}
  def execute("structure", entry, _opts, source) do
    case source.() do
      {:ok, found} ->
        draw_structure(found, entry)

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  def execute("sequence", entry, opts, source) do
    depth = Keyword.get(opts, :depth, 1)
    structures? = Keyword.get(opts, :structures, false)

    case source.() do
      {:ok, found} ->
        case found.abstract.(Keyword.get(opts, :view)) do
          {:ok, nil} -> draw(found, entry, depth, structures?)
          {:ok, abstract} -> draw_abstract(found, abstract, entry, opts)
          {:error, message} -> {2, [], ["error: ", message, "\n"]}
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  # What the build reports, for a diagram of `shown`: errors, what is about no element
  # of the map, such as an artifact that cannot be read, and what is about one of these
  # elements or its class. The rest is about code that the diagram does not show.
  defp reported(found, shown) do
    shown =
      for %Element{} = e <- shown, ref <- [e.id, e.key, e.parent], into: MapSet.new(), do: ref

    for %{location: at} = d <- found.diagnostics,
        about = at["element"] || at["method"] || at["class"],
        d.severity == :error or about == nil or about in shown,
        do: [SdmapCli.format(d), "\n"]
  end

  defp draw(found, entry, depth, structures?) do
    stale = SdmapCli.Query.stale_warning(found.stale)

    case found.starts.(entry) do
      {:ok, starts} ->
        graph = found.graph.(starts, depth)
        out = sequences(found, starts, depth, graph, structures?)
        shown = Enum.flat_map(starts, &[&1.element | methods(&1, depth, graph)])
        diagnostics = reported(found, shown)
        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, message} ->
        {2, [], [reported(found, []), stale, "error: ", message, "\n"]}
    end
  end

  # The diagrams of the starts; with structures, as Markdown.
  defp sequences(found, starts, depth, graph, structures?) do
    {by_id, calls, crossings, dispatches, builders, aspects} = graph

    sequence = fn start ->
      start = Map.put(start, :unread, found.unread)
      Sequence.mermaid(start, depth, by_id, calls, crossings, dispatches, builders, aspects)
    end

    if structures? do
      levels = if depth == 1, do: "1 level deep", else: "#{depth} levels deep"
      methods = Enum.flat_map(starts, &methods(&1, depth, graph))

      starts
      |> Enum.map(&section("#", &1.element.name, ": sequence, " <> levels, sequence.(&1)))
      |> Enum.intersperse("\n")
      |> Enum.concat(structure_sections(methods, found.structures.()))
    else
      starts |> Enum.map(sequence) |> Enum.intersperse("\n")
    end
  end

  defp methods(start, depth, {by_id, calls, crossings, dispatches, builders, aspects}),
    do: Sequence.methods(start, depth, by_id, calls, crossings, dispatches, builders, aspects)

  # The chain of `sdmap query chain` in the view, drawn: to its end, or
  # with `depth` as many contracts further, so two steps (a use and what offers
  # it) for each (`steps/1`). What is more than a diagram holds is left out.
  defp draw_abstract(found, abstract, entry, diagram_opts) do
    structures? = Keyword.get(diagram_opts, :structures, false)
    stale = SdmapCli.Query.stale_warning(found.stale)

    opts = [
      depth: steps(diagram_opts[:depth]),
      limit: :all,
      abstract: abstract.owner,
      label: &Signature.label/1
    ]

    case Query.chain(abstract.elements, abstract.links, entry, opts) do
      {:ok, start, page} ->
        shown = abstract.owner.(start.id) || start
        steps = across_steps(diagram_opts, start, page.items, opts)
        out = Abstract.mermaid(start, shown, steps, gaps(abstract, start))

        items = Enum.take(page.items, Sequence.max_messages())
        elements = [start | Enum.flat_map(items, &[Map.get(&1, :via), &1.element])]
        diagnostics = reported(found, elements)

        out =
          if structures? do
            methods =
              elements
              |> Enum.filter(&match?(%Element{type: "function"}, &1))
              |> Enum.uniq_by(& &1.id)

            [section("#", start.name, ": sequence", out)] ++
              structure_sections(methods, found.structures.())
          else
            out
          end

        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, {:not_found, ref}} ->
        message =
          case found.starts.(entry) do
            {:error, message} -> message
            {:ok, _} -> "no element #{inspect(ref)} in the map [unknown_element]"
          end

        {2, [], [reported(found, []), stale, "error: ", message, "\n"]}

      {:error, {:ambiguous, ref, candidates}} ->
        {2, [], [reported(found, []), stale, SdmapCli.Query.ambiguous_text(ref, candidates)]}
    end
  end

  defp steps(nil), do: :all
  defp steps(depth), do: 2 * depth + 2

  # What the analysis could not tell of the code behind the diagram.
  defp gaps(abstract, start) do
    abstract.elements
    |> Query.gaps(abstract.links, start)
    |> gap_texts(&in_class(&1, abstract.elements), "sdmap query chain --verbose")
  end

  # A method with its class, as in the answers of `query`.
  defp in_class(method, elements) do
    [name | _] = String.split(method.name, "(")

    case Query.resolve(elements, method.parent || "") do
      {:ok, class} -> class.name <> "." <> name
      _ -> name
    end
  end

  # The steps of the chain, followed into the other maps that meet its
  # contracts, each drawn from that map's whole map in its first view.
  defp across_steps(diagram_opts, start, items, opts) do
    case diagram_opts[:across] do
      nil ->
        items

      across ->
        ask = &other_chain(across, &1, &2, opts)

        SdmapCli.Query.across_steps(across, diagram_opts[:config], start, items, ask)
    end
  end

  defp other_chain(across, map, id, opts) do
    with {:ok, found} <- across.open.(map, across.paths[map]),
         whole = found.whole,
         {:ok, _start, page} <-
           Query.chain(whole.elements, whole.links, id, Keyword.put(opts, :abstract, whole.owner)) do
      {:ok, page.items}
    end
  end

  # The class diagram of the structure that `entry` names.
  defp draw_structure(found, entry) do
    stale = SdmapCli.Query.stale_warning(found.stale)
    code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
    access = found.structures.()

    shown =
      entry
      |> access.find.()
      |> Enum.map(&(represented(&1, access) || &1))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{&1.key, &1.id})

    diagnostics = reported(found, shown)

    case shown do
      [] ->
        {2, [],
         [
           diagnostics,
           stale,
           "error: no method, class or data type #{inspect(entry)} in the map [unknown_element]\n"
         ]}

      [element] ->
        case Structure.of(element, access.resolve) do
          nil ->
            {2, [],
             [
               diagnostics,
               stale,
               "error: #{inspect(entry)} takes and gives no class of the map\n"
             ]}

          structure ->
            {code, Mermaid.structure(structure), [diagnostics, stale]}
        end

      several ->
        {2, [], [diagnostics, stale, SdmapCli.Query.ambiguous_text(entry, several)]}
    end
  end

  defp represented(%Element{type: "unit", id: id}, access),
    do: access.resolve.({:represented, id})

  defp represented(_element, _access), do: nil

  # A Markdown section for each method with a structure, each once.
  defp structure_sections(methods, access) do
    for method <- Enum.uniq_by(methods, & &1.id),
        structure = Structure.of(method, access.resolve),
        structure != nil do
      class =
        case method.parent && access.element.(method.parent) do
          %Element{type: "unit"} = class -> class
          _ -> nil
        end

      [
        "\n"
        | section(
            "## Structure:",
            Structure.title(method, class),
            "",
            Mermaid.structure(structure)
          )
      ]
    end
  end

  # A heading, with the name from the map as a code span so that it is not
  # read as Markdown or HTML, and a fenced Mermaid block.
  defp section(head, name, tail, mermaid) do
    name = String.replace(name, ["`", "\n", "\r"], " ")
    [head, " `", name, "`", tail, "\n\n```mermaid\n", mermaid, "```\n"]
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

  # The entries an error lists: the first of `sdmap query entries`, as
  # it chooses and sorts them, and how many there are.
  defp listed(page), do: {Enum.map(page.items, & &1.element.name), page.total}

  defp not_found(query, {names, total}) do
    shown = Enum.map_join(names, "\n", &("  " <> &1))

    more =
      if total > length(names),
        do: "\n  … #{total - length(names)} more; sdmap query entries lists them",
        else: ""

    "no entry point and no method #{inspect(query)} in the map [unknown_element]" <>
      if(total == 0,
        do: "; the map has no entry points",
        else: "\nentry points:\n" <> shown <> more
      )
  end
end
