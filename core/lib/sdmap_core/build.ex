# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Build do
  @moduledoc """
  The build step: snapshot + configuration → map → outputs.

  The build reads only the snapshot and the configuration. It never uses the
  network, the clock or the environment, so the same snapshot, configuration
  and SDMap version give byte-identical outputs.

  1. Every configured source must have an entry of the same type in the
     snapshot.
  2. Analyzers run one at a time. Each gets the dialects
     (`SdmapSdk.Dialect`) SDMap knows, except those with `"enabled": false`,
     sorted by type, with their options from the configuration; an
     analyzer of a base language, such as `html`, runs those of its
     language where they apply. Every analyzer SDMap knows is a candidate,
     except those with `"enabled": false`. They run in the order that
     follows from what each provides, reads and requires
     (`SdmapCore.Order`), together with SDMap's own `matches` links
     (`SdmapCore.Matches`), which join the contracts whose address
     patterns overlap once every analyzer that provides contracts has
     run. When its turn comes, an analyzer runs if its required analyzers
     have run and it is listed in the configuration or applies to what
     was found so far (`c:SdmapSdk.Analyzer.applies?/1`). Each analyzer
     runs at most once, and the order depends only on the analyzers.
     Each gets the elements and links found so far,
     sorted as in a map. The map records every analyzer with the version
     of its plugin and whether it ran, failed, was skipped (listed, but a
     required analyzer did not run), was excluded or did not apply.
  3. A contribution is checked before it is merged: element ids must match
     type, source and key; sources, parents and link ends must exist; ids
     must be new. Enrichments may only name elements of earlier analyzers
     and only add layers, new attributes and entries of `diagnostics`,
     `graph`, `steps`, `containers` and `stored_as` (see `SdmapSdk.Enrichment`). Every element
     type, link type and enriched attribute or layer must be one the analyzer provides
     (`c:SdmapSdk.Analyzer.provides/0`). A
     failing or crashing analyzer (`SdmapCore.Isolated`), or an invalid
     contribution, is reported and left out; the build goes on. Analyzers
     that require it are skipped. What an analyzer reports about the
     application is entered at the element it is about (`SdmapCore.Gaps`).

     Steps 2 and 3 are skipped if the map cache (`SdmapCore.MapCache`) has
     their result for the same snapshot, configuration and code; otherwise
     their result is put into the cache. Either way the map is the same.
     Then the inferencers that the configuration lists estimate what the
     sources do not say for certain (`SdmapCore.Infer`); their estimates go
     into the map's `inferences`, apart from the facts. Without listed
     inferencers, the map has neither `inferencers` nor `inferences`.
  4. The map is checked against the specification.
  5. Each output gets the whole map and the views (see `views/3`).
     `SdmapCore.Writer` writes the files. An output that would write the
     same files again, which its directory still holds, is kept as it is
     (`SdmapCore.OutputCache`). The names of the views go into the cache
     for the shell completion (`SdmapCore.ViewNames`).
  """

  require Logger

  @layer_name ~r/\A[a-z][a-z0-9_-]{0,63}\z/
  # The attributes that an enrichment may add to (see `SdmapSdk.Enrichment`).
  @appendable "diagnostics"
  @joined "graph"
  @steps "steps"
  @containers "containers"
  @stored_as "stored_as"
  # How many bytes of snapshot items the analysis keeps once read.
  @read_cache_bytes 2 * 1024 * 1024 * 1024

  alias SdmapCore.{
    Config,
    DatasetNames,
    Found,
    Gaps,
    Infer,
    Isolated,
    MapCache,
    Matches,
    Order,
    OutputCache,
    Plugins,
    QueryStore,
    Shared,
    Snapshot,
    ViewNames,
    Writer
  }

  alias SdmapSdk.Analyzer.{Contribution, Input, SnapshotSource}
  alias SdmapSdk.{Containers, Diagnostic, Element, Enrichment, Graph, Link, Parallel, Steps, Ui}

  @typedoc """
  What a build reports through its option `progress` as it goes, for a
  progress display; none of it reaches the map or an output:

    * `{:cache, :keyed}` once the key of the map cache is known, then
      `{:cache, :hit | :miss}`: whether the analysis comes from the map
      cache (only with a cache);
    * `{:analyzers, total}`: the number of analyzers that may run, before
      the first one starts; those that do not apply only show at the end;
    * `{:analyzer, type, :started}`, then any number of
      `{:analyzer, type, {:progress, done, total, unit}}` and, for its
      `nested` progress, `{:analyzer, type, {:progress, name, done, total,
      unit}}` (see `SdmapSdk.Analyzer.Input`), then `{:analyzer, type, {:done,
      diagnostics}}` or `{:analyzer, type, {:failed, diagnostics}}`, with
      the analyzer's own diagnostics;
    * `{:map, :started}`: what the calls of the whole map run is found, and
      the map document is built and checked, with
      `{:map, {:checking, done, total}}` over its elements and links (about
      a hundred times at most); then
      `{:map, {:built, elements, links, diagnostics}}` with the numbers of
      its elements and links and all diagnostics of the map so far,
      including those of the analyzers;
    * `{:outputs, total}`, then for each output `{:output, dir, :started}`,
      any number of `{:output, dir, {:progress, done, total, unit}}` from
      the output (see `SdmapSdk.Output.Input`), and `{:output, dir, :written
      | :kept | :failed}`.

  Analyzers that run at the same time (see `SdmapCore.Order.batches/2`)
  report their start and progress as they go, interleaved; their `:done`
  or `:failed` come in the order of the plan. Outputs, too, render at the
  same time and interleave their start and progress; their `:written`,
  `:kept` or `:failed` come in the configured order. The start and
  progress of an analyzer or output may come from any process; the rest
  comes from the process that runs the build.
  """
  @type event ::
          {:cache, :keyed | :hit | :miss}
          | {:analyzers, non_neg_integer()}
          | {:analyzer, String.t(),
             :started
             | {:progress, non_neg_integer(), pos_integer(), String.t()}
             | {:progress, String.t(), non_neg_integer(), pos_integer(), String.t()}
             | {:done | :failed, [Diagnostic.t()]}}
          | {:map,
             :started
             | {:checking, non_neg_integer(), pos_integer()}
             | {:built, non_neg_integer(), non_neg_integer(), [Diagnostic.t()]}}
          | {:outputs, non_neg_integer()}
          | {:output, Path.t(),
             :started
             | {:progress, non_neg_integer(), pos_integer(), String.t()}
             | :written
             | :kept
             | :failed}

  @typedoc """
  What happened: the map document, the diagnostics, the output
  directories written or kept, and of these the ones kept as they were
  (see `SdmapCore.OutputCache`).
  """
  @type report :: %{
          map: map(),
          diagnostics: [Diagnostic.t()],
          outputs: [Path.t()],
          kept: [Path.t()]
        }

  @typedoc """
  The map without outputs: the map document, its elements, links and
  estimates, what its calls run (see `SdmapReach.CallTargets`), the diagnostics of the analyzers and inferencers, and the
  map's cache key (`nil` without a cache).
  """
  @type built :: %{
          map: map(),
          elements: [Element.t()],
          links: [Link.t()],
          call_targets: SdmapReach.CallTargets.t(),
          inferences: [SdmapSdk.Inference.t()],
          key: String.t() | nil,
          diagnostics: [Diagnostic.t()]
        }

  @doc """
  Runs the build. Option `cache: false` analyzes the snapshot even if the
  map cache has it, and replaces the cached entry; it also renders every
  output, even one that `SdmapCore.OutputCache` would keep. Option `progress`
  is a function that gets each `t:event/0` as the build goes; the result
  does not depend on it. Option `project`
  (see `t:SdmapCore.QueryStore.project/0`) also writes the query index of the
  map and its views into the cache, unless it is there already.
  """
  @spec run(Config.t(), Plugins.t(), keyword()) :: {:ok, report()} | {:error, [Diagnostic.t()]}
  def run(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:outputs]),
         {:ok, built} <- map(config, plugins, opts) do
      use_cache = Keyword.get(opts, :cache, true) != false
      # Once checked, only the rest of the document is read: the outputs and the
      # query index read the elements and links themselves.
      {built, shared} =
        share_built(%{built | map: Map.drop(built.map, ["elements", "links"])}, plugins)

      {{written, kept, output_diagnostics}, store_diagnostics} =
        outputs_and_store(config, plugins, built, shared, use_cache, opts)

      Logger.info(
        "build finished: #{length(built.elements)} elements, #{length(built.links)} links, " <>
          "#{length(written)} outputs, #{length(kept)} of them unchanged"
      )

      {:ok,
       %{
         map: Map.merge(built.map, facts(built.elements, built.links)),
         diagnostics: built.diagnostics ++ output_diagnostics ++ store_diagnostics,
         outputs: written,
         kept: kept
       }}
    end
  end

  @doc """
  Steps 1 to 4 of the build: the map, without rendering any output. For
  callers that need the map itself, such as a command that writes a single
  diagram; the result is the same as in `run/3`. Takes the option `cache`
  as `run/3` does, and also `cache: :only`: then the map comes only from
  the cache, and a miss is the error `no_map`; nothing is analyzed. Option
  `code` is passed on to `SdmapCore.MapCache.key/4`, `progress` as in
  `run/3`.
  """
  @spec map(Config.t(), Plugins.t(), keyword()) :: {:ok, built()} | {:error, [Diagnostic.t()]}
  def map(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:analyzers, :inferencers, :dialects]),
         {:ok, manifest} <- manifest(config),
         {:ok, sources} <- snapshot_sources(config, manifest),
         {:ok, analysis, origin, cache_diagnostics} <-
           analysis(config, plugins, manifest, sources, opts) do
      %{elements: elements, links: links} = analysis
      if match?({:cache, _key}, origin), do: progress(opts).({:map, :started})

      map =
        timed("map document", fn ->
          map_document(config, manifest, analysis, elements, links)
        end)

      put_warnings = check_and_put(map, analysis, origin, config, progress(opts))

      diagnostics =
        cache_diagnostics ++
          put_warnings ++ analysis.diagnostics ++ view_warnings(config, elements, links)

      progress(opts).(
        {:map, {:built, length(map["elements"]), length(map["links"]), diagnostics}}
      )

      {:ok,
       %{
         map: map,
         elements: elements,
         links: links,
         call_targets: analysis.call_targets,
         inferences: analysis.inferences,
         diagnostics: diagnostics,
         key: map_key(origin)
       }}
    end
  end

  defp progress(opts), do: Keyword.get(opts, :progress, fn _event -> :ok end)

  defp map_key({_cache_or_analyzed, key}), do: key
  defp map_key(:analyzed), do: nil

  # A map from the cache was checked before it was put there; only its head,
  # which comes from the configuration and the snapshot, is new.
  defp check_and_put(map, _analysis, {:cache, _key}, _config, progress) do
    head = %{Map.delete(map, "inferences") | "elements" => [], "links" => []}
    :ok = timed("map check", fn -> check_map(head, false, progress) end)
    []
  end

  # Only a checked map goes into the cache. If another process copies little of
  # it, it is packed while it is checked.
  defp check_and_put(map, analysis, origin, config, progress) do
    packing = Parallel.async(fn -> pack(origin, analysis) end, analysis.shared?)
    :ok = timed("map check", fn -> check_map(map, analysis.shared?, progress) end)
    put(config, origin, Parallel.await(packing))
  end

  defp pack({:analyzed, key}, analysis), do: MapCache.pack(key, analysis)
  defp pack(:analyzed, _analysis), do: nil

  defp put(config, {:analyzed, key}, packed) do
    case timed("cache write", fn -> MapCache.put(config.cache_dir, key, packed) end) do
      :ok -> []
      {:error, warning} -> [warning]
    end
  end

  defp put(_config, :analyzed, nil), do: []

  defp timed(step, fun) do
    started = System.monotonic_time(:millisecond)
    result = fun.()
    Logger.info("#{step} took #{System.monotonic_time(:millisecond) - started} ms")
    result
  end

  ## Cache

  # What the analyzers find, from the cache if it has it; otherwise analyzed.
  # Also returns where it came from (`{:cache, key}`, `{:analyzed, key}` to put it
  # into the cache once checked, or `:analyzed` without a cache) and the
  # cache's own warnings. With `cache: :only`, a miss is an error instead.
  defp analysis(config, plugins, manifest, sources, opts) do
    cond do
      Keyword.get(opts, :cache) == :only ->
        only_cached(config, plugins, manifest, opts)

      is_nil(config.cache_dir) ->
        {:ok, analyze_snapshot(config, plugins, manifest, sources, progress(opts)), :analyzed, []}

      true ->
        cached_analysis(config, plugins, manifest, sources, opts)
    end
  end

  defp only_cached(config, plugins, manifest, opts) do
    key = if config.cache_dir, do: cache_key(config, manifest, plugins, opts)

    case if(key, do: fetch_cached(config.cache_dir, key), else: {:miss, []}) do
      {{:ok, analysis}, []} ->
        {:ok, analysis, {:cache, key}, []}

      {:miss, warnings} ->
        {:error,
         warnings ++
           [
             Diagnostic.error(
               :no_map,
               "the map of this snapshot is not built yet; run sdmap build (or sdmap run) first",
               %{"dir" => config.cache_dir || ""}
             )
           ]}
    end
  end

  defp cached_analysis(config, plugins, manifest, sources, opts) do
    key = cache_key(config, manifest, plugins, opts)
    progress(opts).({:cache, :keyed})

    {fetched, warnings} =
      if Keyword.get(opts, :cache, true),
        do: fetch_cached(config.cache_dir, key),
        else: {:miss, []}

    case fetched do
      {:ok, analysis} ->
        Logger.info("map taken from the cache")
        progress(opts).({:cache, :hit})
        {:ok, analysis, {:cache, key}, warnings}

      :miss ->
        progress(opts).({:cache, :miss})
        analysis = analyze_snapshot(config, plugins, manifest, sources, progress(opts))
        {:ok, analysis, {:analyzed, key}, warnings}
    end
  end

  defp cache_key(config, manifest, plugins, opts),
    do:
      timed("cache key", fn ->
        MapCache.key(config, manifest, plugins, Keyword.take(opts, [:code]))
      end)

  defp fetch_cached(dir, key) do
    case timed("cache read", fn -> MapCache.fetch(dir, key) end) do
      {:ok, analysis} -> {{:ok, analysis}, []}
      :miss -> {:miss, []}
      {:error, warning} -> {:miss, [warning]}
    end
  end

  defp analyze_snapshot(config, plugins, manifest, sources, progress) do
    started = System.monotonic_time(:millisecond)
    read_cache = :ets.new(:sdmap_read_cache, [:set, :public, read_concurrency: true])
    read = reader(config.snapshot_dir, manifest, read_cache)
    readers = {read, file_reader(plugins, sources, read)}

    {elements, links, targets, shared?, analyzers, diagnostics} =
      try do
        analyze(config, plugins, sources, readers, progress)
      after
        :ets.delete(read_cache)
      end

    Logger.info("analyzed the snapshot in #{System.monotonic_time(:millisecond) - started} ms")
    inferred = Infer.run(config, plugins, elements, links)

    %{
      elements: DatasetNames.qualify(elements),
      links: links,
      call_targets: targets,
      shared?: shared?,
      analyzers: analyzers,
      inferencers: inferred.inferencers,
      inferences: inferred.inferences,
      diagnostics: diagnostics ++ inferred.diagnostics
    }
  end

  ## Snapshot

  defp manifest(config) do
    case Snapshot.read_manifest(config.snapshot_dir) do
      {:ok, manifest} ->
        {:ok, manifest}

      {:error, :missing} ->
        {:error,
         [
           Diagnostic.error(:missing_snapshot, "there is no snapshot yet; run acquire first", %{
             "dir" => config.snapshot_dir
           })
         ]}

      {:error, diagnostics} ->
        {:error, diagnostics}
    end
  end

  defp snapshot_sources(config, manifest) do
    entries = Map.new(manifest["sources"], &{&1["id"], &1})

    errors =
      Enum.flat_map(config.sources, fn %{source: source} ->
        case entries[source.id] do
          %{"type" => type} when type == source.type ->
            []

          nil ->
            [missing(source, "the snapshot has no entry for this source; run acquire")]

          entry ->
            [missing(source, "the snapshot entry has type #{entry["type"]}; run acquire")]
        end
      end)

    if errors == [],
      do: {:ok, Enum.map(configured_entries(config, manifest), &snapshot_source/1)},
      else: {:error, errors}
  end

  # The manifest entries of the configured sources and their parts, sorted
  # by id.
  defp configured_entries(config, manifest) do
    ids = MapSet.new(config.sources, & &1.source.id)

    manifest["sources"]
    |> Enum.filter(&MapSet.member?(ids, Snapshot.source_id(&1)))
    |> Enum.sort_by(& &1["id"])
  end

  defp missing(source, message),
    do: Diagnostic.error(:source_not_in_snapshot, message, %{"source" => source.id})

  defp snapshot_source(entry) do
    %SnapshotSource{
      id: entry["id"],
      type: entry["type"],
      mode: Config.mode(entry["mode"]),
      items:
        for i <- entry["items"] do
          %{
            key: i["key"],
            sha256: i["sha256"],
            size: i["size"],
            origin: i["origin"],
            revision: i["revision"]
          }
        end
    }
  end

  # Reads an item of the snapshot and checks its digest. Every analyzer
  # reads the artifacts it works on, so an item that was read and checked
  # is kept in `cache` for the rest of the analysis, as long as all kept
  # items stay within @read_cache_bytes; it is the same either way.
  defp reader(dir, manifest, cache) do
    items = for s <- manifest["sources"], i <- s["items"], into: %{}, do: {{s["id"], i["key"]}, i}
    :ets.insert(cache, {:bytes, 0})

    fn source_id, key ->
      case {:ets.lookup(cache, {source_id, key}), Map.fetch(items, {source_id, key})} do
        {[{_, bytes}], _} ->
          {:ok, bytes}

        {[], {:ok, item}} ->
          item
          |> then(&Snapshot.read_item(dir, &1))
          |> tap(&keep(cache, {source_id, key}, &1))

        {[], :error} ->
          {:error,
           Diagnostic.error(:unknown_item, "the snapshot has no such item", %{
             "source" => source_id,
             "item" => key
           })}
      end
    end
  end

  defp keep(cache, id, {:ok, bytes}) do
    if :ets.update_counter(cache, :bytes, byte_size(bytes)) <= @read_cache_bytes,
      do: :ets.insert(cache, {id, bytes})
  end

  defp keep(_cache, _id, _error), do: :ok

  # Opens the files of a source, given its id, as the source's connector
  # stored them (`c:SdmapSdk.Connector.file_reader/1`), or else as items.
  defp file_reader(plugins, sources, read) do
    types = Map.new(sources, &{&1.id, &1.type})

    fn source_id ->
      read_item = &read.(source_id, &1)
      connector = Map.get(plugins.connectors, types[source_id])

      if connector != nil and function_exported?(connector, :file_reader, 1),
        do: connector.file_reader(read_item),
        else: {:ok, read_item}
    end
  end

  ## Analyzers

  defp analyze(config, plugins, sources, readers, progress) do
    source_ids = MapSet.new(sources, & &1.id)
    {enabled, disabled} = Enum.split_with(config.analyzers, & &1.enabled)
    listed = Map.new(enabled, &{&1.type, &1})
    excluded = MapSet.new(disabled, & &1.type)

    # Every analyzer SDMap knows, except the excluded ones, sorted by type. An
    # analyzer that is not listed runs with no options and no pointer.
    candidates =
      for type <- plugins.analyzers |> Map.keys() |> Enum.sort(),
          not MapSet.member?(excluded, type),
          do: Map.get(listed, type, %{type: type, options: %{}, pointer: nil})

    progress.({:analyzers, length(candidates)})

    load_modules()
    # What is shared stays until the process that builds ends, or builds again.
    Shared.forget_at_end(for(c <- candidates, do: shared(self(), c.type)), self())

    initial = %{
      dialects: dialects(config, plugins),
      analyzers: Enum.map(candidates, & &1.type),
      found: %Found{},
      diagnostics: [],
      gaps: [],
      done: MapSet.new(),
      status: Map.new(disabled, &{&1.type, :excluded}),
      progress: progress
    }

    {batches, cycles} = plan(candidates, plugins)
    initial = Enum.reduce(cycles, initial, &cycle/2)
    context = {listed, plugins, sources, readers, source_ids}

    state =
      batches
      |> Enum.reduce(initial, fn
        [:matches], state -> add_matches(state)
        batch, state -> run_batch(batch, context, state)
      end)
      |> then(fn state ->
        candidates
        |> Enum.reject(&Map.has_key?(state.status, &1.type))
        |> Enum.reduce(state, &leave_out(&1, &2, listed, plugins))
      end)

    analyzers =
      for {type, status} <- Enum.sort(state.status) do
        %{type: type, version: version(Map.fetch!(plugins.analyzers, type)), status: status}
      end

    # What each entry runs is known once every analyzer has found its links.
    progress.({:map, :started})
    %Found{elements: elements, links: links, by_id: by_id} = state.found

    shared? = shared?(state)

    {elements, links, targets, index} =
      SdmapReach.CallTargets.settled(elements, links, by_id)

    targets =
      SdmapReach.CallTargets.with_given(targets, SdmapReach.Given.find(index, links))

    find = fn -> SdmapReach.Surely.conditional_links(elements, links) end
    conditional = Parallel.async(find, shared?)
    calls = Parallel.async(fn -> SdmapReach.Entries.calls(links, targets, index) end, shared?)
    evaluated = SdmapLifecycle.evaluated(elements, links, targets, index.by_id, shared?)
    {links, cut} = Parallel.await(calls)
    elements = SdmapReach.Errors.settle(elements, links, targets, index.by_id)
    {elements, links} = SdmapLifecycle.usage(elements, links, evaluated, shared?)
    targets = SdmapReach.CallTargets.with_conditional(targets, Parallel.await(conditional))
    cut = Enum.map(cut, &cut(&1, by_id))
    elements = Gaps.put(elements, Enum.map(cut, &{&1, "core"}) ++ state.gaps)
    {elements, links, targets, shared?, analyzers, state.diagnostics ++ cut}
  end

  defp cut(%Link{from: from, to: to}, by_id) do
    Diagnostic.warning(
      :entry_not_followed,
      "#{SdmapSpec.Contract.shown_name(by_id[to])} runs too much code to follow each object there: " <>
        "it may show calls and data of other entries",
      %{"source" => by_id[from].source, "element" => to}
    )
  end

  # The steps in their order (`SdmapCore.Order`): the candidates, which are
  # sorted by type, and the `matches` links.
  # The steps of the plan in batches (see `SdmapCore.Order.batches/2`), each
  # analyzer with its configuration.
  defp plan(candidates, plugins) do
    by_type = Map.new(candidates, &{&1.type, &1})

    declared =
      Enum.map(candidates, fn analyzer ->
        module = Map.fetch!(plugins.analyzers, analyzer.type)

        %{
          type: analyzer.type,
          requires: module.requires(),
          provides: module.provides() ++ fills(module),
          reads: module.reads() ++ fills(module),
          fills: fills(module)
        }
      end)

    {steps, cycles} = Order.plan(declared)

    batches =
      for batch <- Order.batches(steps, declared),
          do: Enum.map(batch, &Map.get(by_type, &1, &1))

    {batches, cycles}
  end

  defp fills(module),
    do: if(function_exported?(module, :fills, 0), do: module.fills(), else: [])

  defp cycle({waiting, first}, state) do
    d =
      Diagnostic.warning(
        :analyzer_cycle,
        "the analyzers #{Enum.join(waiting, ", ")} read what the others provide; " <>
          "#{first} runs first",
        %{"analyzer" => first}
      )

    %{state | diagnostics: state.diagnostics ++ [d]}
  end

  # The `matches` links between the contracts found so far. Every analyzer
  # that provides contracts has run (`SdmapCore.Order`).
  defp add_matches(state) do
    %{state | found: Found.add(state.found, [], %{}, Matches.links(state.found.elements))}
  end

  # Runs an analyzer whose requirements have run and that is listed in the
  # configuration or applies to what is found so far. Any other one is
  # left out at the end.
  # The analyzers of a batch read nothing that the others provide, so all
  # of them see the map as it is before the batch, and run at the same
  # time; their contributions are merged in the order of the plan, as if
  # they ran one after another.
  defp run_batch(batch, {listed, plugins, sources, readers, source_ids}, state) do
    ready =
      for analyzer <- batch,
          module = Map.fetch!(plugins.analyzers, analyzer.type),
          Enum.all?(module.requires(), &MapSet.member?(state.done, &1)),
          do: {analyzer, module}

    asked = for {%{type: type}, module} <- ready, not is_map_key(listed, type), do: module
    applying = applying(asked, input(state, sources, readers, %{}), shared?(state))

    runs =
      for {%{type: type} = analyzer, module} <- ready,
          do: {analyzer, module, is_map_key(listed, type) or module in applying}

    report = state.progress
    build = self()

    running =
      for {analyzer, module, true} <- runs,
          do: {analyzer, module, input(state, sources, readers, analyzer.options)}

    results =
      running
      |> Isolated.map(&analyzer_result(&1, build, report))
      |> Enum.zip_with(running, fn
        {:ok, result}, {analyzer, _, _} -> {analyzer.type, result}
        {:crashed, message}, {analyzer, _, _} -> {analyzer.type, crashed(analyzer, message)}
      end)
      |> Map.new()

    Enum.reduce(runs, state, fn
      {analyzer, module, true}, state ->
        merge_result(state, analyzer, module, results[analyzer.type], source_ids)

      {analyzer, _module, false}, state ->
        %{state | status: Map.put(state.status, analyzer.type, :not_applicable)}
    end)
  end

  # What becomes of a candidate that never got to run: a listed one is
  # skipped and reported, any other one did not apply.
  defp leave_out(analyzer, state, listed, plugins) do
    if Map.has_key?(listed, analyzer.type) do
      missing =
        plugins.analyzers
        |> Map.fetch!(analyzer.type)
        |> then(& &1.requires())
        |> Enum.reject(&MapSet.member?(state.done, &1))

      skip(
        state,
        analyzer,
        "requires the analyzers #{Enum.join(missing, ", ")}, which did not run"
      )
    else
      %{state | status: Map.put(state.status, analyzer.type, :not_applicable)}
    end
  end

  # Those of the modules that apply, asked at the same time if a process copies
  # little of the input. An analyzer without the optional callback applies only if
  # listed. A crash counts as not applying; the analyzer's own run would report it.
  defp applying(modules, input, shared?) do
    modules = Enum.filter(modules, &function_exported?(&1, :applies?, 1))
    ask = & &1.applies?(input)

    answers =
      if shared?, do: Isolated.map(modules, ask), else: Enum.map(modules, &Isolated.run(&1, ask))

    for {module, {:ok, true}} <- Enum.zip(modules, answers), do: module
  end

  # Whether all that was found so far is shared (see `share/2`).
  defp shared?(state),
    do: Enum.all?(state.done, &(:persistent_term.get(shared(self(), &1), nil) != nil))

  # What an analyzer found, read from a persistent term if it fits: then no
  # garbage collection goes through it, and the analyzers that run after it,
  # which start a process for each source, get no copy. It lies there in the
  # order in which it is read.
  defp share({:ok, %Contribution{elements: elements, links: links} = c} = result, key) do
    whole? =
      Enum.all?(elements, &is_struct(&1, Element)) and Enum.all?(links, &is_struct(&1, Link))

    if whole? and Shared.fits?(c) do
      elements = Enum.sort_by(elements, & &1.id)
      links = Enum.sort_by(links, &Link.sort_key/1)
      :persistent_term.put(key, %{c | elements: elements, links: links})
      {:ok, :persistent_term.get(key)}
    else
      result
    end
  end

  defp share(result, _key), do: result

  # Loads the modules of the loaded applications before anything is shared.
  # A module loaded later puts its literals into the literal area next to
  # what is shared, and the VM frees the memory of an erased term only if
  # nothing else is in it.
  defp load_modules do
    modules =
      for {app, _, _} <- Application.loaded_applications(),
          module <- Application.spec(app, :modules),
          do: module

    :code.ensure_modules_loaded(modules)
  end

  # The key of what an analyzer found (see `share/2`).
  defp shared(build, type), do: {__MODULE__, :found, build, type}

  defp input(state, sources, {read, file_reader}, options) do
    %Input{
      sources: sources,
      read: read,
      file_reader: file_reader,
      elements: state.found.elements,
      links: state.found.links,
      options: options,
      dialects: state.dialects,
      analyzers: state.analyzers
    }
  end

  # Every dialect SDMap knows, except the excluded ones, sorted by type, with
  # the options of its configuration entry, if any.
  defp dialects(config, plugins) do
    {enabled, disabled} = Enum.split_with(config.dialects, & &1.enabled)
    options = Map.new(enabled, &{&1.type, &1.options})
    excluded = MapSet.new(disabled, & &1.type)

    for {type, module} <- Enum.sort(plugins.dialects),
        not MapSet.member?(excluded, type),
        do: {module, Map.get(options, type, %{})}
  end

  # The version of the application that the plugin module belongs to.
  defp version(module) do
    with {:ok, app} <- :application.get_application(module),
         vsn when is_list(vsn) <- Application.spec(app, :vsn) do
      List.to_string(vsn)
    else
      _ -> "unknown"
    end
  end

  defp location(analyzer) do
    if analyzer.pointer,
      do: %{"analyzer" => analyzer.type, "pointer" => analyzer.pointer},
      else: %{"analyzer" => analyzer.type}
  end

  defp skip(state, analyzer, message) do
    d =
      Diagnostic.error(
        :analyzer_skipped,
        "analyzer #{analyzer.type} #{message}",
        location(analyzer)
      )

    %{
      state
      | diagnostics: state.diagnostics ++ [d],
        status: Map.put(state.status, analyzer.type, :skipped)
    }
  end

  # Runs an analyzer on its input.
  defp analyzer_result({analyzer, module, input}, build, report) do
    type = analyzer.type
    # What lies apart is forgotten when this process ends: the result is shared then.
    analyzing = self()

    input = %{
      input
      | progress: fn done, total, unit ->
          report.({:analyzer, type, {:progress, done, total, unit}})
          :ok
        end,
        nested: fn name ->
          fn done, total, unit ->
            report.({:analyzer, type, {:progress, name, done, total, unit}})
            :ok
          end
        end,
        apart: &Shared.apart(&1, analyzing)
    }

    report.({:analyzer, type, :started})
    started = System.monotonic_time(:millisecond)
    result = module |> call_analyzer(input, location(analyzer)) |> share(shared(build, type))

    Logger.info(
      "analyzer #{analyzer.type} took #{System.monotonic_time(:millisecond) - started} ms"
    )

    result
  end

  defp crashed(analyzer, message) do
    {:error,
     [
       Diagnostic.error(
         :analyzer_crashed,
         "the analyzer failed: #{message}",
         location(analyzer)
       )
     ]}
  end

  defp merge_result(state, analyzer, module, result, source_ids) do
    type = analyzer.type
    report = state.progress
    loc = location(analyzer)

    with {:ok, contribution} <- result,
         :ok <- check_contribution(contribution, state.found.by_id, source_ids, loc),
         {:ok, enriched, left_out} <- enrich(contribution.enrichments, state.found.by_id, loc),
         :ok <-
           check_provided(
             contribution,
             module.provides() ++ fills(module),
             state.found,
             loc
           ) do
      found = Enum.map(contribution.diagnostics, &locate(&1, loc)) ++ left_out
      report.({:analyzer, type, {:done, found}})

      %{
        state
        | found: Found.add(state.found, contribution.elements, enriched, contribution.links),
          diagnostics: state.diagnostics ++ found,
          gaps: for(d <- contribution.diagnostics, do: {d, type}) ++ state.gaps,
          done: MapSet.put(state.done, analyzer.type),
          status: Map.put(state.status, analyzer.type, :ran)
      }
    else
      {:error, diagnostics} ->
        report.({:analyzer, type, {:failed, diagnostics}})

        %{
          state
          | diagnostics: state.diagnostics ++ diagnostics,
            status: Map.put(state.status, analyzer.type, :failed)
        }
    end
  end

  defp call_analyzer(module, input, loc) do
    case module.analyze(input) do
      {:ok, %Contribution{} = c} ->
        {:ok, c}

      {:error, %Diagnostic{} = d} ->
        {:error, [locate(d, loc)]}

      other ->
        {:error,
         [
           Diagnostic.error(
             :invalid_analyzer_result,
             "the analyzer returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  end

  defp locate(%Diagnostic{} = d, loc), do: %{d | location: Map.merge(loc, d.location)}

  # Every kind of fact in the contribution must be one the analyzer
  # provides, so that the order of the analyzers holds.
  defp check_provided(c, provides, %{by_id: existing, links: links}, loc) do
    completed = completed(c.links, links)
    all = Map.merge(existing, Map.new(c.elements, &{&1.id, &1}))

    kinds =
      Enum.map(c.elements, &kind(&1.type, all[&1.id])) ++
        Enum.map(c.links, &link_kind(&1, all, completed)) ++
        for(
          e <- c.enrichments,
          name <- Map.keys(e.attributes) ++ e.layers,
          do: existing[e.element].type <> "." <> name
        )

    missing =
      kinds
      |> Enum.uniq()
      |> Enum.reject(fn kind -> kind in provides or base_kind(kind) in provides end)
      |> Enum.sort()

    check(
      missing == [],
      "the contribution has #{Enum.join(missing, ", ")}, which the analyzer does not provide",
      loc
    )
  end

  # The kind of an element or link: its type, with the technology of its
  # contract (`requests:grpc`).
  defp kind(type, %Element{attributes: %{"contract" => %{"technology" => t}}}) when is_binary(t),
    do: type <> ":" <> t

  defp kind(type, _), do: type

  defp link_kind(link, all, completed) do
    if link.type == "calls" and Map.has_key?(link.attributes, "persists") and
         without_persists(link) in completed,
       do: "calls.persists",
       else: kind(link.type, contract_end(all, link))
  end

  # The calls on the map that an analyzer gives once more, the same but for
  # `persists`.
  defp completed(given, links) do
    given =
      for %{type: "calls", attributes: %{"persists" => _}} = l <- given,
          into: MapSet.new(),
          do: without_persists(l)

    if given == MapSet.new(),
      do: given,
      else: for(l <- links, l = without_persists(l), l in given, into: MapSet.new(), do: l)
  end

  defp without_persists(link), do: %{link | attributes: Map.delete(link.attributes, "persists")}

  defp base_kind(kind), do: kind |> String.split(":", parts: 2) |> hd()

  defp contract_end(all, link) do
    case {all[link.to], all[link.from]} do
      {%Element{attributes: %{"contract" => _}} = to, _} -> to
      {_, from} -> from
    end
  end

  defp check_contribution(c, existing, source_ids, loc) do
    with :ok <-
           check(
             Enum.all?(c.elements, &match?(%Element{}, &1)),
             "an element is not an SdmapSdk.Element",
             loc
           ),
         :ok <-
           check(Enum.all?(c.links, &match?(%Link{}, &1)), "a link is not an SdmapSdk.Link", loc),
         :ok <-
           check(
             Enum.all?(c.diagnostics, &match?(%Diagnostic{}, &1)),
             "a diagnostic is not an SdmapSdk.Diagnostic",
             loc
           ),
         new = Map.new(c.elements, &{&1.id, &1}),
         :ok <- check(map_size(new) == length(c.elements), "two elements have the same id", loc),
         :ok <-
           check(
             Enum.all?(c.elements, &(not Map.has_key?(existing, &1.id))),
             "an element already exists",
             loc
           ),
         :ok <-
           check(
             c.elements |> Parallel.map(nil, &named_by_content?/2) |> Enum.all?(),
             "an element id does not match its type, source and key",
             loc
           ),
         nameless = for(e <- c.elements, e.name in [nil, ""], do: inspect(e.key)),
         :ok <-
           check(
             nameless == [],
             "elements without a name: #{nameless |> Enum.sort() |> Enum.take(5) |> Enum.join(", ")}",
             loc
           ),
         :ok <-
           check(
             Enum.all?(c.elements, &MapSet.member?(source_ids, &1.source)),
             "an element names a source that is not configured",
             loc
           ),
         all = Map.merge(existing, new),
         :ok <-
           check(
             Enum.all?(c.elements, &(is_nil(&1.parent) or Map.has_key?(all, &1.parent))),
             "an element's parent does not exist",
             loc
           ),
         do:
           check(
             Enum.all?(c.links, &(Map.has_key?(all, &1.from) and Map.has_key?(all, &1.to))),
             "a link's end does not exist",
             loc
           )
  end

  defp named_by_content?(element, _),
    do: element.id == SdmapSpec.Id.element_id(element.type, element.source, element.key)

  # Applies the enrichments to the elements of earlier analyzers and returns
  # the changed elements, or an error if one of them would change what is
  # already there. Entries of `diagnostics` are only added: they are joined
  # with those the element has, without repeats and sorted. So are steps;
  # those that cross one that is there are left out, with a warning, as is
  # what contradicts the `containers` that are there. A class that one
  # analyzer calls an entity stays one (`stored_as`).
  defp enrich(enrichments, existing, loc) do
    with :ok <-
           check(
             is_list(enrichments) and Enum.all?(enrichments, &match?(%Enrichment{}, &1)),
             "an enrichment is not an SdmapSdk.Enrichment",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &Map.has_key?(existing, &1.element)),
             "an enrichment names an element that earlier analyzers did not find",
             loc
           ),
         :ok <-
           check(
             Enum.all?(
               enrichments,
               &(is_list(&1.layers) and
                   Enum.all?(&1.layers, fn l -> is_binary(l) and Regex.match?(@layer_name, l) end))
             ),
             "an enrichment has an invalid layer name",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &is_map(&1.attributes)),
             "an enrichment's attributes are not a map",
             loc
           ),
         :ok <-
           check(
             Enum.all?(
               for(e <- enrichments, key <- [@appendable, @steps], do: e.attributes[key] || []),
               &is_list/1
             ),
             "an enrichment's #{@appendable} or #{@steps} are not a list",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &is_map(Map.get(&1.attributes, @containers, %{}))),
             "an enrichment's #{@containers} are not a map",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &joinable?(&1.attributes, existing[&1.element])),
             "an enrichment's #{@joined} is not of the kind that the element has",
             loc
           ),
         set =
           for(
             e <- enrichments,
             key <- Map.keys(e.attributes),
             key not in [@appendable, @joined, @steps, @containers, @stored_as],
             do: {e.element, key}
           ),
         :ok <-
           check(
             length(Enum.uniq(set)) == length(set),
             "two enrichments set the same attribute of an element",
             loc
           ),
         :ok <-
           check(
             Enum.all?(set, fn {id, key} -> not Map.has_key?(existing[id].attributes, key) end),
             "an enrichment sets an attribute that the element already has",
             loc
           ) do
      {enriched, left_out} =
        Enum.reduce(enrichments, {%{}, []}, &apply_enrichment(&1, &2, existing))

      {:ok, enriched, Enum.map(left_out, &left_out(&1, loc))}
    end
  end

  defp left_out({element, name}, loc) when is_binary(name) do
    Diagnostic.warning(
      :conflicting_container,
      "what #{name} holds was left out: an analyzer before says something else",
      Map.merge(loc, %{"source" => element.source, "element" => element.id})
    )
  end

  defp left_out({element, step}, loc) do
    Diagnostic.warning(
      :crossing_step,
      "a #{step["kind"]} step of layer #{step["layer"]} was left out: " <>
        "it shares only some nodes with a step that is there",
      Map.merge(loc, %{"source" => element.source, "element" => element.id})
    )
  end

  defp joinable?(%{@joined => %{"kind" => kind}}, element),
    do: match?(%{"kind" => ^kind}, Map.get(element.attributes, @joined, %{"kind" => kind}))

  defp joinable?(attributes, _element), do: not Map.has_key?(attributes, @joined)

  defp apply_enrichment(enrichment, {acc, left_out}, existing) do
    element = Map.get(acc, enrichment.element, existing[enrichment.element])
    {new, attributes} = Map.pop(enrichment.attributes, @steps, [])
    {steps, crossing} = Steps.join(Map.get(element.attributes, @steps, []), new)

    {_, conflicts} =
      Containers.join(
        Map.get(element.attributes, @containers, %{}),
        Map.get(attributes, @containers, %{})
      )

    attributes =
      Map.merge(element.attributes, attributes, fn
        @appendable, old, new -> Ui.diagnostics(old ++ new)
        @joined, old, new -> Graph.join([old, new])
        @containers, old, new -> old |> Containers.join(new) |> elem(0)
        @stored_as, old, new -> if "entity" in [old, new], do: "entity", else: old
      end)

    enriched = %{
      element
      | layers: (element.layers ++ enrichment.layers) |> Enum.sort() |> Enum.dedup(),
        attributes: if(steps == [], do: attributes, else: Map.put(attributes, @steps, steps))
    }

    {Map.put(acc, element.id, enriched),
     left_out ++ Enum.map(crossing ++ conflicts, &{element, &1})}
  end

  defp check(true, _message, _loc), do: :ok

  defp check(false, message, loc),
    do:
      {:error,
       [
         Diagnostic.error(
           :invalid_contribution,
           "the analyzer's result was left out: #{message}",
           loc
         )
       ]}

  ## Map

  defp map_document(config, manifest, analysis, elements, links) do
    config
    |> head(manifest)
    |> Map.put("analyzers", Enum.map(analysis.analyzers, &status_json/1))
    |> Map.merge(facts(elements, links))
    |> Map.merge(estimates(config, analysis))
  end

  defp facts(elements, links) do
    %{
      "elements" => Enum.map(elements, &Element.to_json/1),
      "links" => Enum.map(links, &Link.to_json/1)
    }
  end

  # Estimates only where inferencers are listed, so that a map without
  # them is the same as one built before inference existed.
  defp estimates(%Config{inferencers: []}, _analysis), do: %{}

  defp estimates(_config, analysis) do
    %{
      "inferencers" => Enum.map(analysis.inferencers, &status_json/1),
      "inferences" => Enum.map(analysis.inferences, &SdmapSdk.Inference.to_json/1)
    }
  end

  defp status_json(entry),
    do: %{
      "type" => entry.type,
      "version" => entry.version,
      "status" => Atom.to_string(entry.status)
    }

  @doc """
  The part of the map document that comes from the configuration and the
  snapshot manifest alone: `spec_version`, `name`, `sources` and the
  `services` that the configuration names. It can
  change while the analysis (and so the map cache key) stays the same, for
  example when a source is acquired again without changes.
  """
  @spec head(Config.t(), map()) :: map()
  def head(config, manifest) do
    services(config.services)
    |> Map.merge(%{
      "spec_version" => SdmapSpec.version(),
      "name" => config.name,
      "sources" =>
        for entry <- configured_entries(config, manifest) do
          %{
            "id" => entry["id"],
            "type" => entry["type"],
            "mode" => entry["mode"],
            "snapshot" => SdmapSpec.Id.value_id(entry)
          }
        end
    })
  end

  # Only a configuration that names services gives the map `services`.
  defp services(services) when map_size(services) == 0, do: %{}
  defp services(services), do: %{"services" => services}

  # The steps above guarantee a valid map; a failure here is a bug.
  defp check_map(map, shared?, progress) do
    case validate_map(map, shared?, progress) do
      :ok ->
        :ok

      {:error, errors} ->
        raise "internal error: the map violates the specification: #{inspect(Enum.take(errors, 5))}"
    end
  end

  # `SdmapSpec.validate(:map, map)`, one element and link at a time so that
  # it can report its progress: the map without them against the schema,
  # each of them against the schema of its array's items, then the rules, which
  # count only for a map that fits the schema. If another process copies little
  # of the map (`shared?`), the rules are checked at the same time.
  defp validate_map(map, shared?, progress) do
    at_once = &Parallel.stream(&1, fn part -> part.() end)
    rules = Parallel.async(fn -> SdmapSpec.Rules.check(:map, map, at_once) end, shared?)
    schema = SdmapSpec.schema(:map)

    checkers =
      for key <- ["elements", "links"], into: %{} do
        items = Map.put(schema["properties"][key]["items"], "$defs", schema["$defs"])
        {key, SdmapSpec.Schema.compile(items)}
      end

    total = length(map["elements"]) + length(map["links"])
    if total > 0, do: progress.({:map, {:checking, 0, total}})

    # In about a hundred chunks, checked on all schedulers and reported in
    # order as each is done.
    size = max(div(total + 99, 100), 1)

    chunks =
      for key <- ["elements", "links"],
          {chunk, n} <- map[key] |> Enum.chunk_every(size) |> Enum.with_index(),
          do: {key, n * size, chunk}

    item_errors =
      chunks
      |> Task.async_stream(
        fn {key, start, chunk} ->
          {length(chunk),
           for(
             {item, index} <- Enum.with_index(chunk, start),
             error <- schema_errors(checkers[key], item, "/#{key}/#{index}"),
             do: error
           )}
        end,
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map_reduce(0, fn {:ok, {n, errors}}, done ->
        progress.({:map, {:checking, done + n, total}})
        {errors, done + n}
      end)
      |> elem(0)
      |> Enum.concat()

    whole = SdmapSpec.Schema.compile(schema)
    errors = schema_errors(whole, %{map | "elements" => [], "links" => []}, "") ++ item_errors

    case errors do
      [] -> Parallel.await(rules)
      errors -> {:error, errors |> Enum.uniq() |> Enum.sort()}
    end
  end

  defp schema_errors(checker, value, pointer) do
    case SdmapSpec.Schema.check(checker, value) do
      :ok -> []
      {:error, errors} -> for {path, message} <- errors, do: {pointer <> path, message}
    end
  end

  ## Outputs

  # The map as a persistent term, if it fits, with its key. It takes the place
  # of what the analyzers found, which then nothing reads any more.
  defp share_built(built, plugins) do
    if Shared.fits?(built) do
      key = {__MODULE__, :built, self()}
      Shared.forget_at_end([key], self())
      :persistent_term.put(key, built)
      for {type, _} <- plugins.analyzers, do: :persistent_term.erase(shared(self(), type))
      {:persistent_term.get(key), key}
    else
      {built, nil}
    end
  end

  # The outputs and the query index read the map at the same time, if it
  # is shared, so that no task copies it; a larger map is read by one after
  # another in this process.
  defp outputs_and_store(config, plugins, built, nil, use_cache, opts) do
    outputs = render_outputs(config, plugins, {:own, built}, use_cache, progress(opts))
    put_view_names(config, built)
    {outputs, put_store(config, built, false, opts)}
  end

  defp outputs_and_store(config, plugins, built, shared, use_cache, opts) do
    # This process only waits from here on, so it would never let go of its
    # own copy of the map.
    :erlang.garbage_collect()

    # The outputs take longer than the index, so it gives way to them.
    store =
      Task.async(fn ->
        Process.flag(:priority, :low)
        put_store(config, :persistent_term.get(shared), true, opts)
      end)

    outputs = render_outputs(config, plugins, {:shared, shared}, use_cache, progress(opts))
    put_view_names(config, built)
    {outputs, Task.await(store, :infinity)}
  end

  # Each output is rendered and written, unless the output cache finds it
  # unchanged; then its directory stays as it is, or if only the snapshots
  # of the sources are new, an output that can replaces just the files that
  # name them. With a shared map the
  # outputs render at the same time, else in turn; they are written one
  # after another in the configured order, so directories are replaced as
  # if they rendered in turn.
  defp render_outputs(config, plugins, shared, use_cache, progress) do
    progress.({:outputs, length(config.outputs)})

    prepare = &prepare_output(&1, config, plugins, shared, use_cache, progress)

    results =
      case shared do
        {:shared, _} ->
          config.outputs
          |> Task.async_stream(prepare, ordered: true, timeout: :infinity)
          |> Enum.map(fn {:ok, prepared} -> prepared end)

        {:own, _} ->
          Enum.map(config.outputs, prepare)
      end
      |> Enum.map(fn {output, prepared} ->
        result = finish_output(prepared, config, output, progress)
        progress.({:output, output.dir, output_status(result)})
        result
      end)

    {for({status, dir} <- results, status in [:ok, :kept], do: dir),
     for({:kept, dir} <- results, do: dir), for({:error, ds} <- results, d <- ds, do: d)}
  end

  defp prepare_output(output, config, plugins, shared, use_cache, progress) do
    built =
      case shared do
        {:shared, key} -> Map.put(:persistent_term.get(key), :shared, true)
        {:own, built} -> Map.put(built, :shared, false)
      end

    module = Map.fetch!(plugins.outputs, output.type)
    loc = %{"output" => output.type, "pointer" => output.pointer}
    keys = output_keys(config, output, built, module)
    progress.({:output, output.dir, :started})

    prepared =
      case check_output(config, output, keys, use_cache) do
        :fresh ->
          Logger.info("output #{output.type} unchanged, kept #{output.dir}")
          {:kept, output.dir}

        {:sources, files} ->
          with :render <- update_sources(config, output, module, built, keys, files),
               do: render_output(config, output, module, built, {keys, use_cache}, loc, progress)

        :stale ->
          render_output(config, output, module, built, {keys, use_cache}, loc, progress)
      end

    {output, prepared}
  end

  defp check_output(_config, _output, keys, use_cache) when keys == nil or not use_cache,
    do: :stale

  defp check_output(config, output, keys, _use_cache),
    do: OutputCache.check(config.cache_dir, output.pointer, keys, output.dir)

  # The files of an output that name the snapshots of the sources, as the
  # output gives them; `:render` if it cannot, or gives others than it wrote.
  defp update_sources(config, output, module, built, keys, files) do
    paths = MapSet.new(files, & &1.path)

    read = fn path ->
      if MapSet.member?(paths, path), do: File.read(Path.join(output.dir, path)), else: :error
    end

    update = &module.update_sources(&1, output.options, read)

    with true <- function_exported?(module, :update_sources, 3),
         {:ok, {:ok, changed}} when is_list(changed) <-
           Isolated.run(output_input(config, built), update),
         true <- Enum.all?(changed, fn {path, _content} -> MapSet.member?(paths, path) end) do
      {:updated, changed, files, keys}
    else
      _ -> :render
    end
  end

  # The query index, if the caller says how views project the map.
  defp put_store(config, built, at_once, opts) do
    case Keyword.fetch(opts, :project) do
      {:ok, project} ->
        timed("query index", fn -> write_store(config, built, project, at_once) end)

      :error ->
        []
    end
  end

  defp write_store(config, built, project, at_once) do
    case QueryStore.put(config, built, project, at_once) do
      :ok -> []
      {:error, warning} -> [warning]
    end
  end

  # The names of the views, for the shell completion of --view.
  defp put_view_names(%Config{cache_dir: nil}, _built), do: :ok

  defp put_view_names(config, built) do
    views = views(config.views, built.elements, built.links)
    ViewNames.put(config.cache_dir, Enum.map(views, & &1.name))
  end

  defp output_status({:ok, _dir}), do: :written
  defp output_status({:kept, _dir}), do: :kept
  defp output_status({:error, _diagnostics}), do: :failed

  defp output_keys(%Config{cache_dir: nil}, _output, _built, _module), do: nil
  defp output_keys(_config, _output, %{key: nil}, _module), do: nil

  defp output_keys(config, output, built, module),
    do: OutputCache.keys(config, output, built.key, built.map, module)

  defp render_output(config, output, module, built, {keys, use_cache}, loc, progress) do
    if keys, do: OutputCache.delete(config.cache_dir, output.pointer)

    input = %{output_input(config, built) | progress: output_report(output, progress)}
    _ = Code.ensure_loaded(module)

    result =
      if keys != nil and function_exported?(module, :render_after, 3) do
        state = if use_cache, do: OutputCache.state(config.cache_dir, output.pointer, keys)
        render_after(module, input, output.options, state, loc)
      else
        call_output(input, &module.render(&1, output.options), loc)
      end

    case result do
      {:ok, files} -> {:rendered, files, nil, keys, loc}
      {:ok, files, state} -> {:rendered, files, state, keys, loc}
      {:error, _} = error -> error
    end
  end

  # A state that the output cannot use must not fail each build from now on.
  defp render_after(module, input, options, state, loc) do
    result = call_output(input, &module.render_after(&1, options, state), loc)

    if state != nil and match?({:error, _}, result),
      do: render_after(module, input, options, nil, loc),
      else: result
  end

  # The entry goes first: what a build leaves half replaced is rendered whole.
  defp finish_output({:updated, changed, files, keys}, config, output, _progress) do
    OutputCache.delete(config.cache_dir, output.pointer)
    Writer.replace(output.dir, changed)
    new = Map.new(OutputCache.files(changed), &{&1.path, &1})
    files = Enum.map(files, &Map.get(new, &1.path, &1))
    OutputCache.put(config.cache_dir, output.pointer, keys, files)
    {:ok, output.dir}
  end

  defp finish_output({:rendered, files, state, keys, loc}, config, output, progress) do
    with :ok <- Writer.write(output.dir, files, loc, output_report(output, progress)) do
      if keys,
        do: OutputCache.put(config.cache_dir, output.pointer, keys, OutputCache.files(files))

      if state, do: OutputCache.put_state(config.cache_dir, output.pointer, keys, state)

      {:ok, output.dir}
    end
  end

  defp finish_output(result, _config, _output, _progress), do: result

  defp output_report(output, progress) do
    fn done, total, unit ->
      progress.({:output, output.dir, {:progress, done, total, unit}})
      :ok
    end
  end

  defp output_input(config, built) do
    %{map: map} = built

    %SdmapSdk.Output.Input{
      name: config.name,
      shared: built.shared,
      sources:
        for s <- map["sources"] do
          %{
            id: s["id"],
            type: s["type"],
            mode: Config.mode(s["mode"]),
            snapshot: s["snapshot"]
          }
        end,
      analyzers:
        for a <- map["analyzers"] do
          %{type: a["type"], version: a["version"], status: status(a["status"])}
        end,
      elements: built.elements,
      links: built.links,
      call_targets: built.call_targets,
      inferencers:
        if map["inferencers"] do
          for i <- map["inferencers"] do
            %{type: i["type"], version: i["version"], status: status(i["status"])}
          end
        end,
      inferences: built.inferences,
      views: views(config.views, built.elements, built.links)
    }
  end

  defp status("ran"), do: :ran
  defp status("failed"), do: :failed
  defp status("skipped"), do: :skipped
  defp status("excluded"), do: :excluded
  defp status("not_applicable"), do: :not_applicable

  @doc """
  The views an output offers, with their layers and abstractions resolved,
  for the elements and links it gets.

  `configured` are the configuration's views, or `nil` for the default
  views: `augmented` (all layers and all abstractions), if the elements
  have abstractions, then `code` (all layers, no abstractions). The
  abstractions are the layers of the elements that represent others (the
  `from` of a `represents` link). A view without `layers` selects all
  layers of `elements`, sorted; `abstractions: :all` selects all
  abstractions, sorted.
  """
  @spec views([Config.view()] | nil, [Element.t()], [Link.t()]) :: [SdmapSdk.Output.Input.view()]
  def views(configured, elements, links) do
    all = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    abstractions = abstractions(elements, links)

    for v <- configured || default_views(abstractions) do
      %{
        name: v.name,
        layers: v.layers || all,
        abstractions: if(v.abstractions == :all, do: abstractions, else: v.abstractions)
      }
    end
  end

  # The layers of representing elements, sorted.
  defp abstractions(elements, links) do
    representing =
      for %Link{type: "represents", from: from} <- links, into: MapSet.new(), do: from

    elements
    |> Enum.filter(&MapSet.member?(representing, &1.id))
    |> Enum.flat_map(& &1.layers)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp default_views([]), do: [%{name: "code", layers: nil, abstractions: []}]

  defp default_views(_abstractions) do
    [
      %{name: "augmented", layers: nil, abstractions: :all},
      %{name: "code", layers: nil, abstractions: []}
    ]
  end

  # A configured view whose layers no element has, or that names an
  # abstraction no representing element has, is offered all the same; say so.
  defp view_warnings(%Config{views: nil}, _elements, _links), do: []

  defp view_warnings(%Config{views: views}, elements, links) do
    present = elements |> Enum.flat_map(& &1.layers) |> MapSet.new()
    abstractions = elements |> abstractions(links) |> MapSet.new()

    empty =
      for %{layers: [_ | _] = layers} = v <- views,
          not Enum.any?(layers, &MapSet.member?(present, &1)) do
        Diagnostic.warning(
          :empty_view,
          "no element of the map has a layer of view #{v.name}: #{Enum.join(layers, ", ")}",
          %{"pointer" => v.pointer <> "/layers"}
        )
      end

    unknown =
      for %{abstractions: [_ | _] = names} = v <- views,
          missing = Enum.reject(names, &MapSet.member?(abstractions, &1)),
          missing != [] do
        Diagnostic.warning(
          :unknown_abstraction,
          "no representing element of the map has a layer of view #{v.name}: " <>
            Enum.join(missing, ", "),
          %{"pointer" => v.pointer <> "/abstractions"}
        )
      end

    empty ++ unknown
  end

  defp call_output(input, render, loc) do
    case Isolated.run(input, render) do
      {:ok, {:ok, files}} when is_list(files) ->
        {:ok, files}

      {:ok, {:ok, files, state}} when is_list(files) and is_binary(state) ->
        {:ok, files, state}

      {:ok, {:error, %Diagnostic{} = d}} ->
        {:error, [locate(d, loc)]}

      {:crashed, message} ->
        {:error, [Diagnostic.error(:output_crashed, "the output failed: #{message}", loc)]}

      {:ok, other} ->
        {:error,
         [
           Diagnostic.error(
             :invalid_output_result,
             "the output returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  end
end
