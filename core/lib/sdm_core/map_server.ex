# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.MapServer do
  @moduledoc """
  Keeps the map of one configuration in memory, so that questions to it are
  answered in milliseconds instead of loading the map for each of them.

  The map comes only from the map cache (`SdmCore.MapCache`), as for
  `SdmCore.Build.map/3` with `cache: :only`. It is kept as one
  `SdmCore.Query.Index` for all visibility levels, together with the head of
  the map document (name, sources, analyzers) and the diagnostics of the
  analysis. The first load happens in the background; questions asked
  meanwhile wait for it.

  Before each question, the server compares the content of the
  configuration file and the snapshot manifest with what it saw last. If they changed, it computes the cache key again (the code
  part of the key is computed once, since the code of a running SDM does
  not change). If the key differs from the loaded one, the map is
  **stale**: the server keeps answering from the loaded map, marks the
  answer stale, and loads the new map in the background as soon as the
  cache has it.

  The loaded map is kept in `:persistent_term`, so that the processes that
  answer questions read it without copying it; the rows of the index are
  in an ETS table, of which a question copies only the rows it reads.

  The server holds no network connection; `SdmCli.MapServer` puts one in
  front of it. Answers from it are the same as without it: it only keeps
  what `SdmCore.Build.map/3` and `SdmCore.Build.filter/4` would compute.
  """

  use GenServer, restart: :temporary

  require Logger

  alias SdmCore.{Build, Config, MapCache, Plugins, Snapshot}
  alias SdmCore.Query.Index

  @typedoc """
  The loaded map: its cache key, the configuration it was loaded with, the
  head of the map document, the diagnostics of the analysis, the index
  and the number of elements and links.
  """
  @type loaded :: %{
          key: String.t(),
          config: Config.t(),
          map: map(),
          diagnostics: [SdmSdk.Diagnostic.t()],
          index: Index.t(),
          elements: non_neg_integer(),
          links: non_neg_integer()
        }

  @typedoc "What a question gets: the loaded map, at the rank of the level asked for, and whether it is stale."
  @type answer :: %{map: loaded(), stale: boolean()}

  ## API

  @doc """
  Starts the server for the configuration at `config_path`. Options:
  `plugins` (the plugin modules, required), `name`.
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
          {:ok, answer()} | {:error, [SdmSdk.Diagnostic.t()]}
  def current(server, timeout \\ :infinity) do
    with {:ok, stale, holder, fresh} <- GenServer.call(server, :current, timeout) do
      loaded = :persistent_term.get({__MODULE__, holder})

      loaded =
        if fresh,
          do: %{loaded | map: Map.merge(loaded.map, fresh.head), config: fresh.config},
          else: loaded

      {:ok, %{map: loaded, stale: stale}}
    end
  end

  @doc """
  What the server is doing, for `sdm map-server status`: `state`
  (`:loading`, `:ready` or `:failed`), `stale`, `reloading`, the loaded
  map's `key`, `name`, `elements` and `links`, `memory` (bytes of the whole
  VM), the `config` path, `load_ms` (the last load), `uptime_s`,
  `requests`, `idle_s` (since the last question) and `errors` (why the
  first load failed). Run metadata, never part of an answer.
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
      loaded: nil,
      state: :loading,
      errors: [],
      waiting: [],
      loader: nil,
      stamps: nil,
      wanted_key: nil,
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
      :ready -> reply_current(state)
    end
  end

  def handle_call(:status, _from, state) do
    loaded = state.loaded

    status = %{
      state: state.state,
      stale: state.loaded != nil and state.wanted_key != nil and state.wanted_key != loaded.key,
      reloading: state.loader != nil and state.loaded != nil,
      key: loaded && loaded.key,
      name: loaded && loaded.map["name"],
      elements: loaded && loaded.elements,
      links: loaded && loaded.links,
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
  def handle_info({ref, result}, %{loader: %Task{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    state = %{state | loader: nil, load_ms: now() - state.load_started}

    case result do
      {:ok, loaded, stamps} ->
        old = state.loaded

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
            fresh: nil
        }

        :persistent_term.put({__MODULE__, self()}, loaded)
        # Questions that started with the old map may still read it.
        if old, do: Process.send_after(self(), {:drop, old.index}, 60_000)
        reply_waiting(state)

      {:error, errors} when state.loaded == nil ->
        Logger.error("map not loaded: #{Enum.map_join(errors, "; ", & &1.message)}")
        state = %{state | state: :failed, errors: errors, stamps: stamps(state.config_path)}
        Enum.each(state.waiting, &GenServer.reply(&1, {:error, errors}))
        {:noreply, %{state | waiting: []}}

      {:error, errors} ->
        # A failed reload keeps the loaded map; the answers stay stale.
        Logger.warning("map not reloaded: #{Enum.map_join(errors, "; ", & &1.message)}")
        {:noreply, state}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{loader: %Task{ref: ref}} = state) do
    error =
      SdmSdk.Diagnostic.error(:map_server, "loading the map crashed: #{inspect(reason)}", %{})

    handle_info({ref, {:error, [error]}}, state)
  end

  def handle_info({:drop, index}, state) do
    Index.delete(index)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, _state) do
    :persistent_term.erase({__MODULE__, self()})
    :ok
  end

  # After a failed first load, a question loads again once the cache has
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

  defp reply_waiting(state) do
    {reply, state} =
      case reply_current(state) do
        {:reply, reply, state} -> {reply, state}
      end

    Enum.each(state.waiting, &GenServer.reply(&1, reply))
    {:noreply, %{state | waiting: []}}
  end

  defp reply_current(state) do
    state = check(state)
    {:reply, {:ok, state.wanted_key != state.loaded.key, self(), state.fresh}, state}
  end

  # Compares the files the map depends on with what was seen last; on a
  # change, computes the key again. While the wanted map is not the loaded
  # one, loads it as soon as the cache has it (for example after a build,
  # which changes neither file).
  defp check(state) do
    stamps = stamps(state.config_path)

    state =
      if stamps == state.stamps do
        state
      else
        case wanted(%{state | stamps: stamps}) do
          {:ok, key, config, manifest} ->
            %{state | stamps: stamps, wanted_key: key, wanted_config: config}
            |> refresh_head(key, config, manifest)

          :error ->
            %{state | stamps: stamps}
        end
      end

    if state.wanted_key != state.loaded.key and state.loader == nil and
         cached?(state.wanted_config, state.wanted_key),
       do: start_load(state),
       else: state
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

  defp start_load(state) do
    %{config_path: path, plugins: plugins, code: code} = state
    server = self()
    task = Task.async(fn -> load(path, plugins, code, server) end)
    %{state | loader: task, load_started: now()}
  end

  # Runs in the loader task; the index's table is given to the server.
  defp load(path, plugins, code, server) do
    do_load(path, plugins, code, server)
  rescue
    e ->
      {:error,
       [
         SdmSdk.Diagnostic.error(
           :map_server,
           "loading the map failed: #{Exception.message(e)}",
           %{}
         )
       ]}
  end

  defp do_load(path, plugins, code, server) do
    stamps = stamps(path)

    with {:ok, config} <- Config.load(path),
         {:ok, built} <- Build.map(config, plugins, cache: :only, code: code) do
      %{elements: elements, links: links} = built
      index = Index.new(elements, links, &Map.fetch!(built.ranks, &1))
      :ets.give_away(index.table, server, :index)

      loaded = %{
        key:
          MapCache.key(config, elem(Snapshot.read_manifest(config.snapshot_dir), 1), plugins,
            code: code
          ),
        config: config,
        map: Map.take(built.map, ["spec_version", "name", "sources", "analyzers"]),
        diagnostics: built.diagnostics,
        index: index,
        elements: length(elements),
        links: length(links)
      }

      {:ok, loaded, stamps}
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
