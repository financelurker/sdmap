# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Server.Maps do
  @moduledoc """
  The maps a server of the user keeps in memory: one `SdmapCore.Server` for
  each map, by name, so that each loads, notices a new build and lets go of
  its map on its own.

  At the start, `load_all/1` loads the maps one after the other, in the
  order of their names, and measures what each takes. With `max_memory`,
  the start fails as soon as the sum is above it, and says what each map
  took (`[max_memory]`).

  Later, a map that is built again is loaded again (`reload/2`, which
  `sdmap build` and `sdmap run` ask for); one that `sdmap add` adds is
  loaded at its first build or question. If a map then no longer fits
  into `max_memory`, it is let go and marked `too_big`: the server
  answers its questions from the query index on disk, as without a
  server, and says so on each of them. `forget/2` lets go of a map that
  `sdmap clean` removed.

  With `only` (`sdmap server start --map NAME`), the server keeps only
  these maps; the others are answered from disk, without a note.
  """

  use GenServer

  require Logger

  alias SdmapCore.Server

  @typedoc "Where the answers of a map come from."
  @type source :: {:loaded, pid()} | {:disk, iodata()}

  @doc """
  Starts the registry. Options: `plugins` (required), `only` (names, or
  `nil` for all maps), `max_memory` (MB, or `nil`) and `project` (as for
  `SdmapCore.Server.start_link/1`).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc """
  Loads the maps of `targets` (`{name, configuration}`, sorted by name) one
  after the other. `:ok`, or `{:error, message}` once they take more than
  `max_memory`.
  """
  @spec load_all(GenServer.server(), [{String.t(), Path.t()}]) :: :ok | {:error, String.t()}
  def load_all(maps, targets) do
    :erlang.garbage_collect()
    base = div(:erlang.memory(:total), 1_048_576)

    Enum.reduce_while(targets, {:ok, [{"(SDMap itself)", base}]}, fn {name, path}, {:ok, taken} ->
      case load(maps, name, path) do
        {:ok, mb} -> {:cont, {:ok, [{name, mb} | taken]}}
        {:too_big, mb, total, max} -> {:halt, {:error, over([{name, mb} | taken], total, max)}}
        :skipped -> {:cont, {:ok, taken}}
      end
    end)
    |> case do
      {:ok, _taken} -> :ok
      error -> error
    end
  end

  # `taken` comes last map first.
  defp over(taken, total, max) do
    taken = Enum.reverse(taken)
    rows = SdmapCli.Columns.align(for {name, mb} <- taken, do: [name, "#{mb} MB"])

    Enum.join(
      ["the server takes #{total} MB with these maps, more than --max-memory #{max}:"] ++
        Enum.map(rows, &("  " <> &1)) ++
        ["start with --map to load fewer, or raise --max-memory [max_memory]"],
      "\n"
    )
  end

  @doc """
  Loads the map `name` (configuration `path`) again, or for the first
  time, and waits for it. Returns a warning if it does not fit into
  `max_memory` and is answered from disk from now on, else `nil`.
  """
  @spec reload(GenServer.server(), String.t(), Path.t()) :: String.t() | nil
  def reload(maps, name, path) do
    case load(maps, name, path) do
      {:too_big, mb, total, max} -> too_big(name, mb, total, max)
      _loaded_or_skipped -> nil
    end
  end

  # Starts the map's server if there is none, waits for its load and
  # checks the memory: `{:ok, mb}`, `{:too_big, mb, total_mb, max_mb}`, or
  # `:skipped` if the map is not kept or not built.
  defp load(maps, name, path) do
    before = :erlang.memory(:total)

    case GenServer.call(maps, {:load, name, path}) do
      {:ok, pid} ->
        loaded? = match?({:ok, _answer}, Server.current(pid))
        :erlang.garbage_collect()
        bytes = if loaded?, do: max(:erlang.memory(:total) - before, 0)
        GenServer.call(maps, {:loaded, name, bytes})

      {:disk, _note} ->
        :skipped
    end
  end

  @doc """
  Where the answers of the map `name` (configuration `path`) come from: its
  server (started on the first question for a map that came later), or
  the disk, with the note to give.
  """
  @spec source(GenServer.server(), String.t(), Path.t()) :: source()
  def source(maps, name, path) do
    case GenServer.call(maps, {:server, name, path}) do
      {:ok, pid} -> {:loaded, pid}
      {:disk, note} -> {:disk, note}
    end
  end

  @doc "Lets go of the map `name`, which `sdmap clean` removed."
  @spec forget(GenServer.server(), String.t()) :: :ok
  def forget(maps, name), do: GenServer.call(maps, {:forget, name})

  @doc """
  The maps for `sdmap server status`: name, the status of its server (see
  `SdmapCore.Server.status/1`), or `:too_big`.
  """
  @spec list(GenServer.server()) :: [{String.t(), map() | :too_big}]
  def list(maps) do
    for {name, entry} <- GenServer.call(maps, :list) do
      case entry do
        %{pid: pid} -> {name, Server.status(pid)}
        :too_big -> {name, :too_big}
      end
    end
  end

  @doc """
  Lets go of the maps that were loaded again by a question since the last
  check (not by `load_all/2` or `reload/3`, which check on their own) if the server takes more than `max_memory`;
  the names of those it let go of.
  """
  @spec check_memory(GenServer.server()) :: [String.t()]
  def check_memory(maps), do: GenServer.call(maps, :check_memory)

  ## Server

  @impl true
  def init(opts) do
    {:ok,
     %{
       plugins: Keyword.fetch!(opts, :plugins),
       project: Keyword.get(opts, :project),
       only: opts[:only],
       max: opts[:max_memory],
       maps: %{}
     }}
  end

  @impl true
  def handle_call({:server, name, path}, _from, state) do
    {answer, state} = server(name, path, state)
    {:reply, answer, state}
  end

  def handle_call({:load, name, path}, {loader, _tag}, state) do
    case server(name, path, state) do
      {{:ok, _pid} = answer, state} ->
        {:reply, answer, put_in(state.maps[name].loader, loader)}

      {answer, state} ->
        {:reply, answer, state}
    end
  end

  def handle_call({:loaded, name, bytes}, _from, state) do
    case state.maps[name] do
      %{pid: _} = entry -> loaded(name, %{entry | loader: nil}, bytes, state)
      _gone -> {:reply, :skipped, state}
    end
  end

  def handle_call({:forget, name}, _from, state) do
    state =
      case state.maps[name] do
        %{pid: pid} -> let_go(state, name, pid)
        _ -> state
      end

    {:reply, :ok, %{state | maps: Map.delete(state.maps, name)}}
  end

  def handle_call(:list, _from, state),
    do: {:reply, Enum.sort_by(state.maps, &elem(&1, 0)), state}

  def handle_call(:check_memory, _from, %{max: nil} = state), do: {:reply, [], state}

  def handle_call(:check_memory, _from, state) do
    if div(:erlang.memory(:total), 1_048_576) > state.max do
      reloaded =
        for {name, %{pid: pid, key: key, loader: loader}} <-
              Enum.sort_by(state.maps, &elem(&1, 0)),
            # One that is being loaded is checked when that is done.
            not (loader != nil and Process.alive?(loader)),
            Server.status(pid).key != key,
            do: {name, pid}

      state = Enum.reduce(reloaded, state, fn {name, pid}, acc -> let_go(acc, name, pid) end)
      {:reply, Enum.map(reloaded, &elem(&1, 0)), state}
    else
      {:reply, [], state}
    end
  end

  defp server(name, path, state) do
    case state.maps[name] do
      %{pid: pid} ->
        {{:ok, pid}, state}

      :too_big ->
        {{:disk, too_big_note(name, state.max)}, state}

      nil ->
        if state.only == nil or name in state.only do
          {:ok, pid} =
            Server.start_link(config: path, plugins: state.plugins, project: state.project)

          {{:ok, pid}, put_in(state.maps[name], %{pid: pid, key: nil, mb: 0, loader: nil})}
        else
          {{:disk, []}, state}
        end
    end
  end

  # `bytes` is nil if there was no map to load.
  defp loaded(name, entry, nil, state), do: {:reply, :skipped, put_in(state.maps[name], entry)}

  defp loaded(name, entry, bytes, state) do
    mb = div(bytes, 1_048_576)
    total = div(:erlang.memory(:total), 1_048_576)

    if state.max != nil and total > state.max do
      Logger.warning("#{name} takes #{mb} MB, more than --max-memory #{state.max} in all")
      {:reply, {:too_big, mb, total, state.max}, let_go(state, name, entry.pid)}
    else
      entry = %{entry | key: Server.status(entry.pid).key, mb: mb}
      {:reply, {:ok, mb}, put_in(state.maps[name], entry)}
    end
  end

  defp let_go(state, name, pid) do
    Process.unlink(pid)
    GenServer.stop(pid)
    :erlang.garbage_collect()
    %{state | maps: Map.put(state.maps, name, :too_big)}
  end

  @doc "The warning that a map no longer fits into the server."
  @spec too_big(String.t(), non_neg_integer(), non_neg_integer(), pos_integer()) :: String.t()
  def too_big(name, mb, total, max),
    do:
      "warning: #{name} no longer fits into the server's --max-memory #{max} " <>
        "(#{total} MB with its #{mb} MB); its queries read it from disk [max_memory]\n"

  defp too_big_note(name, max),
    do:
      "warning: #{name} does not fit into the server's --max-memory #{max}; " <>
        "this answer reads it from disk [max_memory]\n"
end
