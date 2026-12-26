# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.MapServer do
  @moduledoc """
  Keeps the map of one configuration in memory, so that questions to it are
  answered in milliseconds instead of loading the map for each of them.

  The map comes only from the cache. With option `project`, the server
  first reads the query index a build wrote next to the map cache
  (`SdmapCore.QueryStore`) into memory, which takes about as long as
  reading its files once: questions then read its rows without touching
  the disk. Without it, or if it cannot be used, the server reads the map
  cache (`SdmapCore.MapCache`), as for `SdmapCore.Build.map/3` with
  `cache: :only`, and keeps it as one `SdmapCore.Query.Index` in memory.
  Either way it keeps the head of the map document (name, sources,
  analyzers) and the diagnostics of the analysis. A load happens in the
  background; questions asked meanwhile wait for it.

  Before each question, the server compares the content of the
  configuration file and the snapshot manifest with what it saw last. If they changed, it computes the cache key again (the code
  part of the key is computed once, since the code of a running SDMap does
  not change). If the key differs from the loaded one, the map is
  **stale**: the server keeps answering from the loaded map and marks the
  answer stale until the cache has the new map. Then it lets go of the
  loaded map before it loads the new one, so that only one of them is in
  memory; questions wait for the new one.

  The loaded map is kept in `:persistent_term`, so that the processes that
  answer questions read it without copying it; the rows of the index are
  in the content of its files or in an ETS table, of which a question
  reads only the rows it needs.

  The server holds no network connection; `SdmapCli.MapServer` puts one in
  front of it. Answers from it are the same as without it: it only keeps
  what `SdmapCore.Build.map/3` would compute.
  """

  use GenServer, restart: :temporary

  require Logger

  alias SdmapCore.{Build, Config, MapCache, Plugins, QueryStore, Snapshot}
  alias SdmapCore.Query.{Dispatched, Index}

  @typedoc """
  The loaded map: its cache key, the configuration it was loaded with, the
  head of the map document, the diagnostics of the analysis, the index,
  an index per view, with the elements it shadows as rows (see
  `start_link/1`, option `project`, and `SdmapCore.Query.Index.shadow/2`), the
  configured views they were computed for, the number of elements and
  links, and where the map was loaded from.
  """
  @type loaded :: %{
          key: String.t(),
          config: Config.t(),
          map: map(),
          diagnostics: [SdmapSdk.Diagnostic.t()],
          index: Index.t(),
          views: [
            %{view: SdmapSdk.Output.Input.view(), index: Index.t()}
          ],
          view_config: [Config.view()] | nil,
          elements: non_neg_integer(),
          links: non_neg_integer(),
          from: :query_index | :map_cache
        }

  @typedoc "What a question gets: the loaded map and whether it is stale."
  @type answer :: %{map: loaded(), stale: boolean()}

  ## API

  @doc """
  Starts the server for the configuration at `config_path`. Options:
  `plugins` (the plugin modules, required), `name`, and `project`: a
  function that gives the elements and links of the map in one view (see
  `SdmapCore.Build.views/3`), and optionally, as a third element, the
  elements the view shadows (id to the id of the element that shows it).
  With it, the server keeps an index per view of
  the map, computed once per load; the views come from the configuration,
  so a change of `views` loads the map again. Without it, `views` is empty.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  The loaded map, after checking that it is current (see the module
  documentation). Waits for the first load. `{:error, diagnostics}` if the
  first load failed, for example because the map is not in the cache.
  """
  @spec current(GenServer.server(), timeout()) ::
          {:ok, answer()} | {:error, [SdmapSdk.Diagnostic.t()]}
  def current(server, timeout \\ :infinity) do
    with {:ok, stale, holder, fresh} <- GenServer.call(server, :current, timeout) do
      case :persistent_term.get({__MODULE__, holder}, nil) do
        # Let go of since the reply, for a new map: wait for that one.
        nil -> current(server, timeout)
        loaded -> {:ok, %{map: refreshed(loaded, fresh), stale: stale}}
      end
    end
  end

  defp refreshed(loaded, nil), do: loaded

  defp refreshed(loaded, fresh),
    do: %{loaded | map: Map.merge(loaded.map, fresh.head), config: fresh.config}

  @doc """
  What the server is doing, for `sdmap map-server status`: `state`
  (`:loading`, `:ready` or `:failed`), `stale`, the loaded
  map's `key`, `name`, `elements`, `links` and where it came `from`
  (`:query_index` or `:map_cache`), `memory` (bytes of the whole
  VM), the `config` path, `load_ms` (the last load), `uptime_s`,
  `requests`, `idle_s` (since the last question) and `errors` (why the
  last load failed). Run metadata, never part of an answer.
  """
  @spec status(GenServer.server()) :: map()
  def status(server), do: GenServer.call(server, :status)

  ## Server

  @impl true
  def init(opts) do
    config_path = Path.expand(Keyword.fetch!(opts, :config))
    plugins = Plugins.new(Keyword.fetch!(opts, :plugins))
    now = System.monotonic_time(:millisecond)

    state = %{
      config_path: config_path,
      plugins: plugins,
      code: MapCache.code(plugins),
      project: Keyword.get(opts, :project),
      loaded: nil,
      state: :loading,
      errors: [],
      waiting: [],
      loader: nil,
      stamps: nil,
      wanted_key: nil,
      wanted_views: nil,
      wanted_config: nil,
      fresh: nil,
      load_started: now,
      load_ms: nil,
      started: now,
      requests: 0,
      last_request: now
    }

    {:ok, start_load(state)}
  end

  @impl true
  def handle_call(:current, from, state) do
    state = %{state | requests: state.requests + 1, last_request: now()}

    case state.state do
      :loading -> {:noreply, %{state | waiting: [from | state.waiting]}}
      :failed -> retry(from, state)
      :ready -> state |> check() |> reply_or_wait(from)
    end
  end

  def handle_call(:status, _from, state) do
    loaded = state.loaded

    status = %{
      state: state.state,
      stale: state.loaded != nil and state.wanted_key != nil and outdated?(state),
      key: loaded && loaded.key,
      name: loaded && loaded.map["name"],
      elements: loaded && loaded.elements,
      links: loaded && loaded.links,
      from: loaded && loaded.from,
      memory: :erlang.memory(:total),
      config: state.config_path,
      load_ms: state.load_ms,
      uptime_s: div(now() - state.started, 1000),
      requests: state.requests,
      idle_s: div(now() - state.last_request, 1000),
      errors: state.errors
    }

    {:reply, status, state}
  end

  @impl true
  def handle_info({ref, result}, %{loader: %{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    state = %{state | loader: nil, load_ms: now() - state.load_started}

    case result do
      {:ok, loaded, stamps} ->
        Logger.info(
          "map loaded: #{loaded.elements} elements, #{loaded.links} links in #{state.load_ms} ms"
        )

        state = %{
          state
          | loaded: loaded,
            state: :ready,
            errors: [],
            stamps: stamps,
            wanted_key: loaded.key,
            wanted_views: loaded.view_config,
            fresh: nil
        }

        :persistent_term.put({__MODULE__, self()}, loaded)
        reply_waiting(state)

      {:error, errors} ->
        Logger.error("map not loaded: #{Enum.map_join(errors, "; ", & &1.message)}")
        state = %{state | state: :failed, errors: errors, stamps: stamps(state.config_path)}
        Enum.each(state.waiting, &GenServer.reply(&1, {:error, errors}))
        {:noreply, %{state | waiting: []}}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{loader: %{ref: ref}} = state) do
    error =
      SdmapSdk.Diagnostic.error(:map_server, "loading the map crashed: #{inspect(reason)}", %{})

    handle_info({ref, {:error, [error]}}, state)
  end

  def handle_info(:load, state) do
    :erlang.garbage_collect()
    {:noreply, start_load(state)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, _state) do
    :persistent_term.erase({__MODULE__, self()})
    :ok
  end

  # After a failed load, a question loads again once the cache has
  # the map of the current configuration and snapshot (for example after a
  # build); checking costs a few milliseconds.
  defp retry(from, state) do
    stamps = stamps(state.config_path)

    with {:ok, key, config, _manifest} <- wanted(%{state | stamps: stamps}),
         true <- cached?(config, key) do
      state = start_load(%{state | state: :loading, stamps: stamps})
      {:noreply, %{state | waiting: [from | state.waiting]}}
    else
      _ -> {:reply, {:error, state.errors}, %{state | stamps: stamps}}
    end
  end

  # The questions that waited for a load; if yet another map is there by
  # now, they wait for that one.
  defp reply_waiting(state) do
    state = check(state)

    if state.state == :ready do
      Enum.each(state.waiting, &GenServer.reply(&1, answer(state)))
      {:noreply, %{state | waiting: []}}
    else
      {:noreply, state}
    end
  end

  defp reply_or_wait(%{state: :ready} = state, _from), do: {:reply, answer(state), state}
  defp reply_or_wait(state, from), do: {:noreply, %{state | waiting: [from | state.waiting]}}

  defp answer(state), do: {:ok, outdated?(state), self(), state.fresh}

  # Whether the loaded map is not the wanted one: another map, or the same
  # map with other views.
  defp outdated?(state) do
    state.wanted_key != state.loaded.key or state.wanted_views != state.loaded.view_config
  end

  defp indexes(loaded), do: [loaded.index | Enum.map(loaded.views, & &1.index)]

  # Compares the files the map depends on with what was seen last; on a
  # change, computes the key again. While the wanted map is not the loaded
  # one, loads it in its place as soon as the cache has it (for example
  # after a build, which changes neither file).
  defp check(state) do
    stamps = stamps(state.config_path)

    state =
      if stamps == state.stamps do
        state
      else
        case wanted(%{state | stamps: stamps}) do
          {:ok, key, config, manifest} ->
            %{
              state
              | stamps: stamps,
                wanted_key: key,
                wanted_views: config.views,
                wanted_config: config
            }
            |> refresh_head(key, config, manifest)

          :error ->
            %{state | stamps: stamps}
        end
      end

    if outdated?(state) and state.loader == nil and built?(state),
      do: unload(state),
      else: state
  end

  # Whether the cache has the wanted map. A build writes the query index after
  # the map; loading the map without it would take far more memory and time,
  # so the server waits for it, but for a map that only has other views.
  defp built?(%{wanted_config: config, wanted_key: key} = state) do
    cached?(config, key) and
      (state.project == nil or key == state.loaded.key or QueryStore.written?(config, key))
  end

  # Lets go of the loaded map, so that the new one is not loaded next to it.
  # The load starts with a message of its own: until a callback returns, the
  # process still holds the state it was called with, and so the old map.
  # A question that still reads it keeps what it reads from files until it
  # is done; one that reads the tables of a map from the map cache fails,
  # and the client then answers it without the server.
  defp unload(state) do
    :persistent_term.erase({__MODULE__, self()})
    Enum.each(indexes(state.loaded), &Index.delete/1)
    send(self(), :load)
    %{state | state: :loading, loaded: nil, fresh: nil}
  end

  defp wanted(state) do
    with {:ok, config} <- Config.load(state.config_path),
         {:ok, manifest} <- Snapshot.read_manifest(config.snapshot_dir) do
      {:ok, MapCache.key(config, manifest, state.plugins, code: state.code), config, manifest}
    else
      _ -> :error
    end
  end

  # The same map can come with another head: a renamed map, or a source
  # acquired again without changes (a new snapshot id). Answers from the
  # loaded map then take the head of the current files, as without the
  # server. A stale map keeps its own head.
  defp refresh_head(%{loaded: %{key: key}} = state, key, config, manifest),
    do: %{state | fresh: %{head: Build.head(config, manifest), config: config}}

  defp refresh_head(state, _key, _config, _manifest), do: state

  defp cached?(%Config{cache_dir: dir}, key), do: MapCache.has?(dir, key)

  # Loads in a task: the query index if it can, otherwise the map cache.
  defp start_load(state) do
    %{config_path: path, plugins: plugins, code: code, project: project} = state
    server = self()

    task =
      Task.async(fn ->
        with :none <- load_store(path, plugins, code, project),
             do: load(path, plugins, code, project, server)
      end)

    %{state | loader: task, load_started: now()}
  end

  defp load_store(_path, _plugins, _code, nil), do: :none

  defp load_store(path, plugins, code, _project) do
    stamps = stamps(path)

    with {:ok, config} <- Config.load(path),
         {:ok, store} <- QueryStore.open(config, plugins, code: code, memory: true) do
      {:ok,
       %{
         key: store.key,
         config: config,
         map: Map.take(store.map, ["spec_version", "name", "sources", "analyzers"]),
         diagnostics: store.diagnostics,
         index: store.index,
         views: store.views,
         view_config: config.views,
         elements: store.elements,
         links: store.links,
         from: :query_index
       }, stamps}
    else
      {:error, %SdmapSdk.Diagnostic{message: message}} ->
        Logger.warning(message)
        :none

      _ ->
        :none
    end
  end

  # Runs in the loader task; the index's table is given to the server.
  defp load(path, plugins, code, project, server) do
    do_load(path, plugins, code, project, server)
  rescue
    e ->
      {:error,
       [
         SdmapSdk.Diagnostic.error(
           :map_server,
           "loading the map failed: #{Exception.message(e)}",
           %{}
         )
       ]}
  end

  defp do_load(path, plugins, code, project, server) do
    stamps = stamps(path)

    with {:ok, config} <- Config.load(path),
         {:ok, built} <- Build.map(config, plugins, cache: :only, code: code) do
      %{elements: elements, links: links} = built
      marked = Dispatched.mark(links, built.call_targets)
      index = Index.new(elements, marked)
      :ets.give_away(index.table, server, :index)
      views = view_indexes(project, config, elements, marked, server)

      loaded = %{
        key:
          MapCache.key(config, elem(Snapshot.read_manifest(config.snapshot_dir), 1), plugins,
            code: code
          ),
        config: config,
        map: Map.take(built.map, ["spec_version", "name", "sources", "analyzers"]),
        diagnostics: built.diagnostics,
        index: index,
        views: views,
        view_config: config.views,
        elements: length(elements),
        links: length(links),
        from: :map_cache
      }

      {:ok, loaded, stamps}
    end
  end

  defp view_indexes(nil, _config, _elements, _links, _server), do: []

  defp view_indexes(project, config, elements, links, server) do
    for view <- Build.views(config.views, elements, links) do
      {in_view, view_links, shadows} =
        case project.(elements, links, view) do
          {in_view, view_links} -> {in_view, view_links, %{}}
          {_, _, _} = projected -> projected
        end

      index =
        Index.new(in_view, view_links, for({id, shown} <- shadows, do: {{:shadow, id}, shown}))

      :ets.give_away(index.table, server, :index)
      %{view: view, index: index}
    end
  end

  defp stamps(config_path) do
    config = file_stamp(config_path)

    manifest =
      case Config.load(config_path) do
        {:ok, c} -> file_stamp(Path.join(c.snapshot_dir, "manifest.json"))
        _ -> nil
      end

    {config, manifest}
  end

  # The content's digest: a file changed within the same second, with the
  # same size, still counts as changed. Both files are small.
  defp file_stamp(path) do
    case File.read(path) do
      {:ok, data} -> :crypto.hash(:sha256, data)
      {:error, _} -> nil
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
