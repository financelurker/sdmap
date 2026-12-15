# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Build do
  @moduledoc """
  The build step: snapshot + configuration → map → outputs.

  The build reads only the snapshot and the configuration. It never uses the
  network, the clock or the environment, so the same snapshot, configuration
  and SDM version give byte-identical outputs.

  1. Every configured source must have an entry of the same type in the
     snapshot.
  2. Analyzers run one at a time. Every analyzer SDM knows is a candidate,
     except those with `"enabled": false`. In each round the first
     candidate by type runs whose required analyzers have run and that
     is listed in the configuration or applies to what was found so far
     (`c:SdmSdk.Analyzer.applies?/1`), unless it should run after another
     candidate that is also ready (`c:SdmSdk.Analyzer.runs_after/0`); if
     every ready candidate waits for another one, the first by type runs.
     Then the next round starts. Each
     analyzer runs at most once, so the build ends, and the order depends
     only on the input. Each gets the elements and links found so far,
     sorted as in a map. The map records every analyzer with the version
     of its plugin and whether it ran, failed, was skipped (listed, but a
     required analyzer did not run), was excluded or did not apply.
  3. A contribution is checked before it is merged: element ids must match
     type, source and key; sources, parents and link ends must exist; ids
     must be new. Enrichments may only name elements of earlier analyzers
     and only add layers and new attributes (see `SdmSdk.Enrichment`). A
     failing or crashing analyzer, or an invalid contribution, is reported
     and left out; the build goes on. Analyzers that require it are
     skipped.
  4. Each element gets the visibility level of its source, or the level the
     analyzer set on it if that is more restrictive. A level the
     configuration does not know counts as its most restrictive level.

     Steps 2 to 4 are skipped if the map cache (`SdmCore.MapCache`) has
     their result for the same snapshot, configuration and code; otherwise
     their result is put into the cache. Either way the map is the same.
  5. The map is checked against the specification.
  6. Each output gets the map filtered to its `max_visibility`: an element
     is rendered if its level is not more restrictive, its parent is
     rendered and, if it represents others, all of them are rendered; a
     link if both ends are. It also gets the views (see `views/3`).
     `SdmCore.Writer` writes the files.
  """

  require Logger

  @layer_name ~r/\A[a-z][a-z0-9_-]{0,63}\z/

  alias SdmCore.{Config, MapCache, Plugins, Snapshot, Writer}
  alias SdmSdk.Analyzer.{Contribution, Input, SnapshotSource}
  alias SdmSdk.{Diagnostic, Element, Enrichment, Link}

  @typedoc "What happened: the map document, the diagnostics, and the output directories written."
  @type report :: %{map: map(), diagnostics: [Diagnostic.t()], outputs: [Path.t()]}

  @typedoc """
  The map without outputs: the map document, its elements and links (with
  their visibility), the rank of each element (see `ranks/3`) and the
  diagnostics of the analyzers.
  """
  @type built :: %{
          map: map(),
          elements: [Element.t()],
          links: [Link.t()],
          ranks: ranks(),
          diagnostics: [Diagnostic.t()]
        }

  @typedoc """
  For each element id, the position in the configured levels of the least
  restrictive level at which `filter/4` shows the element.
  """
  @type ranks :: %{String.t() => non_neg_integer()}

  @doc """
  Runs the build. Option `cache: false` analyzes the snapshot even if the
  map cache has it, and replaces the cached entry.
  """
  @spec run(Config.t(), Plugins.t(), keyword()) :: {:ok, report()} | {:error, [Diagnostic.t()]}
  def run(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:outputs]),
         {:ok, built} <- map(config, plugins, opts) do
      {written, output_diagnostics} =
        render_outputs(config, plugins, built)

      Logger.info(
        "build finished: #{length(built.elements)} elements, #{length(built.links)} links, " <>
          "#{length(written)} outputs"
      )

      {:ok,
       %{map: built.map, diagnostics: built.diagnostics ++ output_diagnostics, outputs: written}}
    end
  end

  @doc """
  Steps 1 to 5 of the build: the map, without rendering any output. For
  callers that need the map itself, such as a command that writes a single
  diagram; the result is the same as in `run/3`. Takes the option `cache`
  as `run/3` does, and also `cache: :only`: then the map comes only from
  the cache, and a miss is the error `no_map`; nothing is analyzed. Option
  `code` is passed on to `SdmCore.MapCache.key/4`.
  """
  @spec map(Config.t(), Plugins.t(), keyword()) :: {:ok, built()} | {:error, [Diagnostic.t()]}
  def map(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:analyzers]),
         {:ok, manifest} <- manifest(config),
         {:ok, sources} <- snapshot_sources(config, manifest),
         {:ok, analysis, origin, cache_diagnostics} <-
           analysis(config, plugins, manifest, sources, opts) do
      %{elements: elements, links: links} = analysis

      map =
        timed("map document", fn ->
          map_document(config, manifest, analysis.analyzers, elements, links)
        end)

      :ok = timed("map check", fn -> check(map, origin) end)
      put_warnings = put(config, origin, analysis)

      diagnostics =
        cache_diagnostics ++
          put_warnings ++ analysis.diagnostics ++ view_warnings(config, elements, links)

      {:ok,
       %{
         map: map,
         elements: elements,
         links: links,
         ranks: analysis.ranks,
         diagnostics: diagnostics
       }}
    end
  end

  # A map from the cache was checked before it was put there; only its head,
  # which comes from the configuration and the snapshot, is new.
  defp check(map, :cache), do: check_map(%{map | "elements" => [], "links" => []})
  defp check(map, _origin), do: check_map(map)

  # Only a checked map goes into the cache.
  defp put(config, {:analyzed, key}, analysis) do
    case timed("cache write", fn -> MapCache.put(config.cache_dir, key, analysis) end) do
      :ok -> []
      {:error, warning} -> [warning]
    end
  end

  defp put(_config, _origin, _analysis), do: []

  defp timed(step, fun) do
    started = System.monotonic_time(:millisecond)
    result = fun.()
    Logger.info("#{step} took #{System.monotonic_time(:millisecond) - started} ms")
    result
  end

  ## Cache

  # What the analyzers find, from the cache if it has it; otherwise analyzed.
  # Also returns where it came from (`:cache`, `{:analyzed, key}` to put it
  # into the cache once checked, or `:analyzed` without a cache) and the
  # cache's own warnings. With `cache: :only`, a miss is an error instead.
  defp analysis(config, plugins, manifest, sources, opts) do
    cond do
      Keyword.get(opts, :cache) == :only ->
        only_cached(config, plugins, manifest, opts)

      is_nil(config.cache_dir) ->
        {:ok, analyze_snapshot(config, plugins, manifest, sources), :analyzed, []}

      true ->
        cached_analysis(config, plugins, manifest, sources, opts)
    end
  end

  defp only_cached(config, plugins, manifest, opts) do
    key = if config.cache_dir, do: cache_key(config, manifest, plugins, opts)

    case if(key, do: fetch_cached(config.cache_dir, key), else: {:miss, []}) do
      {{:ok, analysis}, []} ->
        {:ok, analysis, :cache, []}

      {:miss, warnings} ->
        {:error,
         warnings ++
           [
             Diagnostic.error(
               :no_map,
               "the map of this snapshot is not built yet; run sdm build (or sdm run) first",
               %{"dir" => config.cache_dir || ""}
             )
           ]}
    end
  end

  defp cached_analysis(config, plugins, manifest, sources, opts) do
    key = cache_key(config, manifest, plugins, opts)

    {fetched, warnings} =
      if Keyword.get(opts, :cache, true),
        do: fetch_cached(config.cache_dir, key),
        else: {:miss, []}

    case fetched do
      {:ok, analysis} ->
        Logger.info("map taken from the cache")
        {:ok, analysis, :cache, warnings}

      :miss ->
        {:ok, analyze_snapshot(config, plugins, manifest, sources), {:analyzed, key}, warnings}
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

  defp analyze_snapshot(config, plugins, manifest, sources) do
    started = System.monotonic_time(:millisecond)
    read = reader(config.snapshot_dir, manifest)
    {elements, links, analyzers, diagnostics} = analyze(config, plugins, sources, read)
    Logger.info("analyzed the snapshot in #{System.monotonic_time(:millisecond) - started} ms")

    elements = assign_visibility(elements, config)

    %{
      elements: elements,
      links: links,
      ranks: timed("ranks", fn -> ranks(elements, links, config.levels) end),
      analyzers: analyzers,
      diagnostics: diagnostics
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

    {sources, errors} =
      Enum.reduce(config.sources, {[], []}, fn %{source: source}, {ok, errors} ->
        case entries[source.id] do
          %{"type" => type} = entry when type == source.type ->
            {[snapshot_source(entry) | ok], errors}

          nil ->
            {ok,
             [missing(source, "the snapshot has no entry for this source; run acquire") | errors]}

          entry ->
            {ok,
             [
               missing(source, "the snapshot entry has type #{entry["type"]}; run acquire")
               | errors
             ]}
        end
      end)

    if errors == [], do: {:ok, Enum.reverse(sources)}, else: {:error, Enum.reverse(errors)}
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

  defp reader(dir, manifest) do
    items = for s <- manifest["sources"], i <- s["items"], into: %{}, do: {{s["id"], i["key"]}, i}

    fn source_id, key ->
      case Map.fetch(items, {source_id, key}) do
        {:ok, item} ->
          Snapshot.read_item(dir, item)

        :error ->
          {:error,
           Diagnostic.error(:unknown_item, "the snapshot has no such item", %{
             "source" => source_id,
             "item" => key
           })}
      end
    end
  end

  ## Analyzers

  defp analyze(config, plugins, sources, read) do
    source_ids = MapSet.new(config.sources, & &1.source.id)
    {enabled, disabled} = Enum.split_with(config.analyzers, & &1.enabled)
    listed = Map.new(enabled, &{&1.type, &1})
    excluded = MapSet.new(disabled, & &1.type)

    # Every analyzer SDM knows, except the excluded ones, sorted by type. An
    # analyzer that is not listed runs with no options and no pointer.
    candidates =
      for type <- plugins.analyzers |> Map.keys() |> Enum.sort(),
          not MapSet.member?(excluded, type),
          do: Map.get(listed, type, %{type: type, options: %{}, pointer: nil})

    initial = %{
      elements: %{},
      links: [],
      diagnostics: [],
      done: MapSet.new(),
      status: Map.new(disabled, &{&1.type, :excluded})
    }

    state = run_rounds(candidates, listed, plugins, sources, read, source_ids, initial)

    elements = state.elements |> Map.values() |> Enum.sort_by(& &1.id)

    analyzers =
      for {type, status} <- Enum.sort(state.status) do
        %{type: type, version: version(Map.fetch!(plugins.analyzers, type)), status: status}
      end

    {elements, sorted_links(state), analyzers, state.diagnostics}
  end

  # Runs, one at a time, the first candidate by type whose requirements have
  # run and that is listed in the configuration or applies to what is found
  # so far, and that need not wait for another such candidate, until none
  # is left. Each analyzer runs at most once, so this ends; the order
  # depends only on the input.
  defp run_rounds(candidates, listed, plugins, sources, read, source_ids, state) do
    probe = input(state, sources, read, %{})

    ready =
      for analyzer <- candidates,
          module = Map.fetch!(plugins.analyzers, analyzer.type),
          Enum.all?(module.requires(), &MapSet.member?(state.done, &1)),
          Map.has_key?(listed, analyzer.type) or applies?(module, probe),
          do: {analyzer, module}

    ready_types = MapSet.new(ready, fn {analyzer, _} -> analyzer.type end)

    next =
      Enum.find(ready, List.first(ready), fn {_, module} ->
        not Enum.any?(runs_after(module), &MapSet.member?(ready_types, &1))
      end)

    case next do
      {analyzer, module} ->
        state = run_analyzer(state, analyzer, module, sources, read, source_ids)
        rest = List.delete(candidates, analyzer)
        run_rounds(rest, listed, plugins, sources, read, source_ids, state)

      nil ->
        Enum.reduce(candidates, state, &leave_out(&1, &2, listed, plugins))
    end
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

  defp runs_after(module) do
    if function_exported?(module, :runs_after, 0), do: module.runs_after(), else: []
  end

  # An analyzer without the optional callback applies only if listed. A
  # crash counts as not applying; the analyzer's own run would report it.
  defp applies?(module, input) do
    function_exported?(module, :applies?, 1) and module.applies?(input) == true
  rescue
    _ -> false
  end

  defp input(state, sources, read, options) do
    %Input{
      sources: sources,
      read: read,
      elements: state.elements |> Map.values() |> Enum.sort_by(& &1.id),
      links: sorted_links(state),
      options: options
    }
  end

  defp sorted_links(state) do
    state.links
    |> Enum.reverse()
    |> List.flatten()
    |> Enum.uniq_by(&Link.sort_key/1)
    |> Enum.sort_by(&Link.sort_key/1)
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

  defp run_analyzer(state, analyzer, module, sources, read, source_ids) do
    input = input(state, sources, read, analyzer.options)
    loc = location(analyzer)
    started = System.monotonic_time(:millisecond)
    result = call_analyzer(module, input, loc)

    Logger.info(
      "analyzer #{analyzer.type} took #{System.monotonic_time(:millisecond) - started} ms"
    )

    with {:ok, contribution} <- result,
         {:ok, new_elements} <- check_contribution(contribution, state.elements, source_ids, loc),
         {:ok, enriched} <- enrich(contribution.enrichments, state.elements, loc) do
      %{
        state
        | elements: state.elements |> Map.merge(enriched) |> Map.merge(new_elements),
          links: [contribution.links | state.links],
          diagnostics: state.diagnostics ++ Enum.map(contribution.diagnostics, &locate(&1, loc)),
          done: MapSet.put(state.done, analyzer.type),
          status: Map.put(state.status, analyzer.type, :ran)
      }
    else
      {:error, diagnostics} ->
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
  rescue
    e ->
      {:error,
       [Diagnostic.error(:analyzer_crashed, "the analyzer failed: #{Exception.message(e)}", loc)]}
  end

  defp locate(%Diagnostic{} = d, loc), do: %{d | location: Map.merge(loc, d.location)}

  defp check_contribution(c, existing, source_ids, loc) do
    with :ok <-
           check(
             Enum.all?(c.elements, &match?(%Element{}, &1)),
             "an element is not an SdmSdk.Element",
             loc
           ),
         :ok <-
           check(Enum.all?(c.links, &match?(%Link{}, &1)), "a link is not an SdmSdk.Link", loc),
         :ok <-
           check(
             Enum.all?(c.diagnostics, &match?(%Diagnostic{}, &1)),
             "a diagnostic is not an SdmSdk.Diagnostic",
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
             Enum.all?(c.elements, &(&1.id == SdmSpec.Id.element_id(&1.type, &1.source, &1.key))),
             "an element id does not match its type, source and key",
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
         :ok <-
           check(
             Enum.all?(c.links, &(Map.has_key?(all, &1.from) and Map.has_key?(all, &1.to))),
             "a link's end does not exist",
             loc
           ) do
      {:ok, new}
    end
  end

  # Applies the enrichments to the elements of earlier analyzers and returns
  # the changed elements, or an error if one of them would change what is
  # already there.
  defp enrich(enrichments, existing, loc) do
    with :ok <-
           check(
             is_list(enrichments) and Enum.all?(enrichments, &match?(%Enrichment{}, &1)),
             "an enrichment is not an SdmSdk.Enrichment",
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
         set = for(e <- enrichments, key <- Map.keys(e.attributes), do: {e.element, key}),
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
      {:ok, Enum.reduce(enrichments, %{}, &apply_enrichment(&1, &2, existing))}
    end
  end

  defp apply_enrichment(enrichment, acc, existing) do
    element = Map.get(acc, enrichment.element, existing[enrichment.element])

    Map.put(acc, element.id, %{
      element
      | layers: (element.layers ++ enrichment.layers) |> Enum.sort() |> Enum.dedup(),
        attributes: Map.merge(element.attributes, enrichment.attributes)
    })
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

  # The source's level, or the element's own level if an analyzer set a more
  # restrictive one. A level the configuration does not know counts as its
  # most restrictive level.
  defp assign_visibility(elements, config) do
    strictest = List.last(config.levels)
    levels = Map.new(config.sources, &{&1.source.id, &1.visibility})
    rank = config.levels |> Enum.with_index() |> Map.new()

    Enum.map(elements, fn e ->
      source_level = Map.get(levels, e.source, strictest)

      own =
        if is_nil(e.visibility) or Map.has_key?(rank, e.visibility),
          do: e.visibility,
          else: strictest

      level =
        if own && rank[own] > rank[source_level], do: own, else: source_level

      %{e | visibility: level}
    end)
  end

  defp map_document(config, manifest, analyzers, elements, links) do
    config
    |> head(manifest)
    |> Map.merge(%{
      "analyzers" =>
        for a <- analyzers do
          %{"type" => a.type, "version" => a.version, "status" => Atom.to_string(a.status)}
        end,
      "elements" => Enum.map(elements, &Element.to_json/1),
      "links" => Enum.map(links, &Link.to_json/1)
    })
  end

  @doc """
  The part of the map document that comes from the configuration and the
  snapshot manifest alone: `spec_version`, `name` and `sources`. It can
  change while the analysis (and so the map cache key) stays the same, for
  example when a source is acquired again without changes.
  """
  @spec head(Config.t(), map()) :: map()
  def head(config, manifest) do
    entries = Map.new(manifest["sources"], &{&1["id"], &1})

    %{
      "spec_version" => SdmSpec.version(),
      "name" => config.name,
      "sources" =>
        for %{source: s} <- config.sources do
          entry = entries[s.id]

          %{
            "id" => s.id,
            "type" => s.type,
            "mode" => entry["mode"],
            "snapshot" => SdmSpec.Id.value_id(entry)
          }
        end
    }
  end

  # The steps above guarantee a valid map; a failure here is a bug.
  defp check_map(map) do
    case SdmSpec.validate(:map, map) do
      :ok ->
        :ok

      {:error, errors} ->
        raise "internal error: the map violates the specification: #{inspect(Enum.take(errors, 5))}"
    end
  end

  ## Outputs

  defp render_outputs(config, plugins, built) do
    %{map: map} = built

    results =
      for output <- config.outputs do
        module = Map.fetch!(plugins.outputs, output.type)
        loc = %{"output" => output.type, "pointer" => output.pointer}
        {visible, visible_links} = visible(built, config.levels, output.max_visibility)

        input = %SdmSdk.Output.Input{
          name: config.name,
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
          elements: visible,
          links: visible_links,
          visibility_levels: config.levels,
          views: views(config.views, visible, visible_links)
        }

        with {:ok, files} <- call_output(module, input, output.options, loc),
             :ok <- Writer.write(output.dir, files, loc) do
          {:ok, output.dir}
        end
      end

    {for({:ok, dir} <- results, do: dir), for({:error, ds} <- results, d <- ds, do: d)}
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
  @spec views([Config.view()] | nil, [Element.t()], [Link.t()]) :: [SdmSdk.Output.Input.view()]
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

  @doc """
  The rank of each element: the position, in `levels`, of the least
  restrictive level at which `filter/4` shows it. Filtering is monotonic (a
  less restrictive level shows a superset), so an element is shown at
  every level from its rank on; this raises if that does not hold, which
  would be a bug.
  """
  @spec ranks([Element.t()], [Link.t()], [String.t()]) :: ranks()
  def ranks(elements, links, levels) do
    {ranks, _previous} =
      levels
      |> Enum.with_index()
      |> Enum.reduce({%{}, MapSet.new()}, fn {level, rank}, {ranks, previous} ->
        {shown, _} = filter(elements, links, levels, level)
        ids = MapSet.new(shown, & &1.id)

        unless MapSet.subset?(previous, ids),
          do:
            raise("internal error: level #{level} hides elements a less restrictive level shows")

        {Enum.reduce(shown, ranks, &Map.put_new(&2, &1.id, rank)), ids}
      end)

    # Shown at no level: never visible.
    Enum.reduce(elements, ranks, &Map.put_new(&2, &1.id, length(levels)))
  end

  @doc """
  What `filter/4` gives for level `max`, from the ranks of the built map
  instead of walking it again.
  """
  @spec visible(
          built() | %{elements: [Element.t()], links: [Link.t()], ranks: ranks()},
          [String.t()],
          String.t()
        ) ::
          {[Element.t()], [Link.t()]}
  def visible(%{elements: elements, links: links, ranks: ranks}, levels, max) do
    limit = Enum.find_index(levels, &(&1 == max)) || raise ArgumentError, "unknown level #{max}"
    shown = Enum.filter(elements, &(Map.fetch!(ranks, &1.id) <= limit))
    ids = MapSet.new(shown, & &1.id)
    {shown, Enum.filter(links, &(MapSet.member?(ids, &1.from) and MapSet.member?(ids, &1.to)))}
  end

  @doc """
  The elements up to visibility level `max` whose parents are visible, and
  that, if they represent others, represent only visible elements, and the
  links between them: what an output with that `max_visibility` gets.
  `levels` are the configured levels, from the least to the most
  restrictive.
  """
  @spec filter([Element.t()], [Link.t()], [String.t()], String.t()) :: {[Element.t()], [Link.t()]}
  def filter(elements, links, levels, max) do
    rank = levels |> Enum.with_index() |> Map.new()
    limit = Map.fetch!(rank, max)
    by_id = Map.new(elements, &{&1.id, &1})

    walk = fn memo ->
      Enum.reduce(elements, memo, fn e, memo ->
        visible?(e.id, by_id, rank, limit, memo) |> elem(1)
      end)
    end

    represents = for %Link{type: "represents"} = l <- links, do: {l.from, l.to}
    visible_ids = hide_representers(walk, represents, %{})

    visible = Enum.filter(elements, &Map.fetch!(visible_ids, &1.id))
    ids = MapSet.new(visible, & &1.id)
    {visible, Enum.filter(links, &(MapSet.member?(ids, &1.from) and MapSet.member?(ids, &1.to)))}
  end

  # An element that represents others is visible only if they all are. A
  # walk with such representers hidden also hides their children; since
  # representers can be represented in turn (a chain), walk again until no
  # more representers are hidden. Each round hides at least one more, and
  # the map's rules forbid circles, so this ends.
  defp hide_representers(walk, represents, hidden) do
    visible_ids = walk.(hidden)

    more =
      for {from, to} <- represents,
          visible_ids[from] and not visible_ids[to],
          into: %{},
          do: {from, false}

    if more == %{},
      do: visible_ids,
      else: hide_representers(walk, represents, Map.merge(hidden, more))
  end

  defp visible?(nil, _by_id, _rank, _limit, memo), do: {true, memo}

  defp visible?(id, by_id, rank, limit, memo) do
    case Map.fetch(memo, id) do
      {:ok, v} ->
        {v, memo}

      :error ->
        e = Map.fetch!(by_id, id)
        own = Map.get(rank, e.visibility, :infinity) <= limit

        {parent, memo} =
          if own, do: visible?(e.parent, by_id, rank, limit, memo), else: {false, memo}

        v = own and parent
        {v, Map.put(memo, id, v)}
    end
  end

  defp call_output(module, input, options, loc) do
    case module.render(input, options) do
      {:ok, files} when is_list(files) ->
        {:ok, files}

      {:error, %Diagnostic{} = d} ->
        {:error, [locate(d, loc)]}

      other ->
        {:error,
         [
           Diagnostic.error(
             :invalid_output_result,
             "the output returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  rescue
    e ->
      {:error,
       [Diagnostic.error(:output_crashed, "the output failed: #{Exception.message(e)}", loc)]}
  end
end
