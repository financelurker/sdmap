# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.MapServer do
  @moduledoc """
  `sdmap map-server start|stop|restart|status`: a background process that
  keeps the map of a project in memory (`SdmapCore.MapServer`) and answers
  `sdmap query` and `sdmap diagram` from it in milliseconds.

  **Files** in the cache directory of the configuration:

      map-server.state   port=…, token=…, pid=…, config=… (mode 0600)
      map-server.log     the server's log, when started by `start`

  **Connection.** The server listens on `127.0.0.1` only, on a port the
  system picks. Each request carries the token from the state file, which
  only the owner of the cache directory can read; a request without it is
  refused.

  **Protocol** (version `SDM1`), one request per connection:

      request:  "SDM1" NUL token NUL config NUL argc NUL arg1 NUL … argN NUL
      response: exit-code LF n LF stderr-line-1 LF … stderr-line-n LF stdout…

  `config` is the absolute path of the client's configuration file, or `-`
  for the server's own. The server answers `query` and `diagram`
  for its own configuration, and `map-server status` and `map-server stop`;
  anything else gets exit code #{125}, and the client runs the command
  itself. Standard output follows the stderr lines until the connection
  closes, so a client in Bash can read the lines with `read` and the rest
  with `cat` (see `cli/shell/sdmap.sh`).

  Answers are the same bytes as without the server; an answer from a stale
  map (see `SdmapCore.MapServer`) says so on standard error.
  """

  require Logger

  alias SdmapCore.{Config, MapServer}
  alias SdmapCore.Query.Index

  @protocol "SDM1"
  @unsupported 125
  @not_running 3
  @state_file "map-server.state"
  @log_file "map-server.log"
  @max_request 65_536
  @request_timeout 10_000
  @start_timeout 600_000

  @doc "The exit code that tells the client to run the command itself."
  @spec unsupported() :: pos_integer()
  def unsupported, do: @unsupported

  @doc "The subcommands of `sdmap map-server`."
  @spec commands() :: [String.t()]
  def commands, do: ~w(start stop restart status serve)

  @doc "The options of `sdmap map-server`."
  @spec options() :: keyword()
  def options, do: [config: :string, idle_timeout: :integer, max_memory: :integer]

  ## Commands

  @doc """
  Runs `sdmap map-server SUBCOMMAND` and returns the exit code: `0` done,
  `2` failed, `3` (`status`) not running.
  """
  @spec run(String.t(), keyword(), [module()]) :: non_neg_integer()
  def run(command, opts, plugins) do
    config_path = Path.expand(Keyword.get(opts, :config, "sdmap.json"))

    case load_config(config_path) do
      {:ok, config} -> command(command, config, config_path, opts, plugins)
      {:error, message} -> error(message)
    end
  end

  defp load_config(path) do
    case Config.load(path) do
      {:ok, config} ->
        {:ok, config}

      {:error, diagnostics} ->
        {:error, Enum.map_join(diagnostics, "\n", &SdmapCli.format/1)}
    end
  end

  defp error(message) do
    IO.puts(:stderr, "error: " <> message)
    2
  end

  defp command("status", config, config_path, _opts, _plugins) do
    case call(config, config_path, ["map-server", "status"]) do
      {:ok, {code, out, err}} ->
        IO.write(out)
        IO.write(:stderr, err)
        code

      :unavailable ->
        forget(config)
        IO.puts("map server: not running")
        @not_running
    end
  end

  defp command("stop", config, config_path, _opts, _plugins) do
    case call(config, config_path, ["map-server", "stop"]) do
      {:ok, {_code, out, _err}} ->
        IO.write(out)
        wait_until(fn -> not File.exists?(state_path(config)) end, 10_000)
        0

      :unavailable ->
        forget(config)
        IO.puts("map server: not running")
        0
    end
  end

  defp command("restart", config, config_path, opts, plugins) do
    command("stop", config, config_path, opts, plugins)
    command("start", config, config_path, opts, plugins)
  end

  defp command("start", config, config_path, opts, _plugins) do
    if call(config, config_path, ["map-server", "status"]) != :unavailable do
      IO.puts("map server: already running")
      command("status", config, config_path, opts, nil)
    else
      forget(config)
      start(config, config_path, opts)
    end
  end

  defp command("serve", config, config_path, opts, plugins) do
    if call(config, config_path, ["map-server", "status"]) != :unavailable,
      do: error("a map server for this configuration is already running"),
      else: serve(config, config_path, opts, plugins)
  end

  # Starts `serve` in the background, then waits until the map is loaded.
  defp start(config, config_path, opts) do
    case executable() do
      {:ok, sdmap} ->
        File.mkdir_p!(config.cache_dir)
        log = Path.join(config.cache_dir, @log_file)
        args = ["map-server", "serve", "--config", config_path] ++ serve_options(opts)

        {_, 0} =
          System.cmd("sh", [
            "-c",
            ~s(sdmap="$1"; log="$2"; shift 2; nohup "$sdmap" "$@" >>"$log" 2>&1 </dev/null &),
            "sh",
            sdmap,
            log | args
          ])

        await_ready(config, config_path, log)

      :error ->
        error("sdmap map-server start needs the sdmap release; use sdmap map-server serve")
    end
  end

  # bin/sdmap of the release this runs in. The release's start script sets
  # RELEASE_ROOT; without it (for example under mix), there is none.
  defp executable do
    with root when is_binary(root) <- System.get_env("RELEASE_ROOT"),
         sdmap = Path.join([root, "bin", "sdmap"]),
         true <- File.regular?(sdmap) do
      {:ok, sdmap}
    else
      _ -> :error
    end
  end

  defp serve_options(opts) do
    Enum.flat_map([idle_timeout: "--idle-timeout", max_memory: "--max-memory"], fn {k, flag} ->
      if opts[k], do: [flag, Integer.to_string(opts[k])], else: []
    end)
  end

  defp await_ready(config, config_path, log) do
    ready =
      wait_until(
        fn ->
          case call(config, config_path, ["map-server", "status"]) do
            {:ok, {_code, out, _err}} -> not String.contains?(out, "state     loading")
            :unavailable -> false
          end
        end,
        @start_timeout
      )

    if ready do
      command("status", config, config_path, [], nil)
    else
      error("the map server did not start; see #{log}")
    end
  end

  defp wait_until(check, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      cond do
        check.() -> :yes
        System.monotonic_time(:millisecond) > deadline -> :no
        true -> wait(100)
      end
    end)
    |> Enum.find(&(&1 != :wait))
    |> Kernel.==(:yes)
  end

  defp wait(ms) do
    Process.sleep(ms)
    :wait
  end

  ## Server

  defp serve(config, config_path, opts, plugins) do
    Logger.configure(level: :info)

    {:ok, server} =
      MapServer.start_link(
        config: config_path,
        plugins: plugins,
        project: &SdmapCli.View.project_with_shadows/3
      )

    {:ok, listen} =
      :gen_tcp.listen(0, [
        :binary,
        active: false,
        packet: :raw,
        ip: {127, 0, 0, 1},
        reuseaddr: true,
        backlog: 128
      ])

    {:ok, port} = :inet.port(listen)
    token = :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
    main = self()

    context = %{
      server: server,
      token: token,
      config_path: config_path,
      main: main,
      port: port
    }

    write_state(config, port: port, token: token, pid: System.pid(), config: config_path)

    System.trap_signal(:sigterm, fn ->
      send(main, :stop)
      :ok
    end)

    spawn_link(fn -> accept(listen, context) end)
    Logger.info("map server listening on 127.0.0.1:#{port} for #{config_path}")
    watch_memory(server, opts[:max_memory], main)
    code = loop(server, opts[:idle_timeout])
    forget(config)
    code
  end

  # Ends the server if the loaded map takes more memory than allowed.
  defp watch_memory(_server, nil, _main), do: :ok

  defp watch_memory(server, max_mb, main) do
    spawn_link(fn ->
      _ = MapServer.current(server)
      used = div(:erlang.memory(:total), 1_048_576)

      if used > max_mb do
        Logger.error("the map takes #{used} MB, more than --max-memory #{max_mb}; stopping")
        send(main, {:stop, 1})
      end
    end)
  end

  defp loop(server, idle_timeout) do
    receive do
      :stop -> 0
      {:stop, code} -> code
    after
      60_000 ->
        if idle_timeout && idle_timeout > 0 &&
             MapServer.status(server).idle_s >= idle_timeout * 60 do
          Logger.info("no request for #{idle_timeout} min; stopping")
          0
        else
          loop(server, idle_timeout)
        end
    end
  end

  defp accept(listen, context) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        pid = spawn(fn -> receive(do: (:go -> handle_connection(socket, context))) end)
        :ok = :gen_tcp.controlling_process(socket, pid)
        send(pid, :go)
        accept(listen, context)

      # The server is stopping.
      {:error, :closed} ->
        :ok

      {:error, reason} ->
        Logger.error("map server cannot accept connections: #{inspect(reason)}")
        send(context.main, {:stop, 2})
    end
  end

  defp handle_connection(socket, context) do
    response =
      case read_request(socket, <<>>) do
        {:ok, token, config, argv} ->
          if authorized?(token, context.token),
            do: handle(argv, config, context),
            else: {2, [], "error: the map server refused the request (wrong token)\n"}

        {:error, reason} ->
          {2, [], "error: invalid request to the map server: #{reason}\n"}
      end

    :gen_tcp.send(socket, encode_response(response))
    :gen_tcp.close(socket)
  end

  defp authorized?(given, token),
    do: byte_size(given) == byte_size(token) and :crypto.hash_equals(given, token)

  defp read_request(socket, acc) do
    case parse_request(acc) do
      {:ok, _, _, _} = request ->
        request

      :more when byte_size(acc) < @max_request ->
        case :gen_tcp.recv(socket, 0, @request_timeout) do
          {:ok, data} -> read_request(socket, acc <> data)
          {:error, reason} -> {:error, inspect(reason)}
        end

      :more ->
        {:error, "too large"}

      {:error, _} = error ->
        error
    end
  end

  @doc false
  # Parses a complete request; `:more` if it is not complete yet.
  @spec parse_request(binary()) ::
          {:ok, String.t(), String.t(), [String.t()]} | :more | {:error, String.t()}
  def parse_request(data) do
    case String.split(data, <<0>>) do
      [@protocol | fields] ->
        fields(fields)

      [prefix] ->
        if String.starts_with?(@protocol, prefix) or String.starts_with?(prefix, @protocol),
          do: :more,
          else: {:error, "unknown protocol"}

      _ ->
        {:error, "unknown protocol"}
    end
  end

  # The count is not complete before its terminator.
  defp fields([_token, _config, argc]),
    do: if(argc =~ ~r/\A\d{0,3}\z/, do: :more, else: {:error, "bad argument count"})

  defp fields([token, config, argc | rest]) do
    case Integer.parse(argc) do
      {n, ""} when n in 0..256 -> arguments(token, config, n, rest)
      _ -> {:error, "bad argument count"}
    end
  end

  defp fields(_incomplete), do: :more

  # `rest` ends with "" after the last argument's terminator.
  defp arguments(token, config, n, rest) do
    case Enum.split(rest, n) do
      {args, [""]} ->
        if Enum.all?(args, &String.valid?/1),
          do: {:ok, token, config, args},
          else: {:error, "not UTF-8"}

      {_args, []} ->
        :more

      _ ->
        {:error, "trailing data"}
    end
  end

  defp encode_response({code, out, err}) do
    lines =
      err
      |> IO.iodata_to_binary()
      |> String.split("\n")
      |> then(fn lines -> if List.last(lines) == "", do: Enum.drop(lines, -1), else: lines end)

    ["#{code}\n#{length(lines)}\n", Enum.map(lines, &[&1, "\n"]), out]
  end

  @doc false
  # Answers one request on the server; for tests too.
  @spec handle([String.t()], String.t(), map()) :: {non_neg_integer(), iodata(), iodata()}
  def handle(["map-server", "status"], _config, context) do
    {0, status_text(MapServer.status(context.server), context), []}
  end

  def handle(["map-server", "stop"], _config, context) do
    send(context.main, :stop)
    {0, "map server: stopping\n", []}
  end

  def handle(argv, config, context) do
    if config in ["-", context.config_path],
      do: answer(argv, context),
      else: {@unsupported, [], []}
  rescue
    # A damaged query index: the client answers without the server, and
    # says why.
    SdmapCore.Query.Index.Files.Invalid -> {@unsupported, [], []}
  end

  defp answer(argv, context) do
    case SdmapCli.parse_for_server(argv) do
      {:query, query} ->
        query = %{query | config: context.config_path}
        SdmapCli.Query.execute(query, fn _path, view -> served(context.server, view) end)

      {:diagram, kind, entry, opts} ->
        case MapServer.current(context.server) do
          {:ok, answer} ->
            SdmapCli.Diagram.execute(kind, entry, opts, SdmapCli.Diagram.served(answer))

          {:error, diagnostics} ->
            {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
        end

      :unsupported ->
        {@unsupported, [], []}
    end
  end

  defp served(server, view_name) do
    with {:ok, %{map: loaded, stale: stale}} <- MapServer.current(server),
         {:ok, view} <- SdmapCli.View.select(Enum.map(loaded.views, & &1.view), view_name) do
      %{index: index} = Enum.find(loaded.views, &(&1.view == view))

      {:ok,
       %{
         map: loaded.map,
         view: view,
         views: Enum.map(loaded.views, & &1.view),
         elements: index,
         links: [],
         whole: %{
           elements: loaded.index,
           links: [],
           owner: &Index.element(index, Index.shadow(index, &1))
         },
         stale: stale,
         done: fn -> :ok end
       }}
    end
  end

  defp status_text(status, context) do
    map =
      if status.name,
        do: "#{inspect(status.name)}: #{status.elements} elements, #{status.links} links",
        else: "none"

    lines = [
      {"state", Atom.to_string(status.state)},
      {"stale",
       yes_no(status.stale) <> if(status.reloading, do: " (loading the new map)", else: "")},
      {"map", map},
      {"key", status.key || "none"},
      {"config", status.config},
      {"memory", "#{div(status.memory, 1_048_576)} MB"},
      {"loaded in", loaded_in(status)},
      {"uptime", "#{status.uptime_s} s"},
      {"requests", "#{status.requests} (last #{status.idle_s} s ago)"},
      {"listening", "127.0.0.1:#{context.port}, pid #{System.pid()}"}
    ]

    errors = for d <- status.errors, do: {"error", SdmapCli.format(d)}

    Enum.map(lines ++ errors, fn {k, v} -> String.pad_trailing(k, 10) <> v <> "\n" end)
  end

  defp loaded_in(%{load_ms: nil}), do: "not yet"
  defp loaded_in(%{load_ms: ms, from: nil}), do: "#{ms} ms"
  defp loaded_in(%{load_ms: ms, from: from}), do: "#{ms} ms from the #{from(from)}"

  defp from(:query_index), do: "query index"
  defp from(:map_cache), do: "map cache"

  defp yes_no(true), do: "yes"
  defp yes_no(false), do: "no"

  ## State file

  defp state_path(config), do: Path.join(config.cache_dir, @state_file)

  defp write_state(config, values) do
    File.mkdir_p!(config.cache_dir)
    path = state_path(config)
    tmp = path <> ".#{System.pid()}.tmp"
    File.write!(tmp, "")
    File.chmod!(tmp, 0o600)
    File.write!(tmp, Enum.map(values, fn {k, v} -> "#{k}=#{v}\n" end))
    File.rename!(tmp, path)
  end

  defp read_state(config) do
    with {:ok, text} <- File.read(state_path(config)) do
      values =
        for line <- String.split(text, "\n", trim: true),
            [k, v] = String.split(line, "=", parts: 2),
            into: %{},
            do: {k, v}

      with %{"port" => port, "token" => token} <- values,
           {port, ""} <- Integer.parse(port) do
        {:ok, port, token}
      else
        _ -> :error
      end
    end
  end

  defp forget(config), do: _ = File.rm(state_path(config))

  ## Client

  @doc """
  Sends `argv` to the map server of the configuration at `config_path`,
  if one runs, and writes its answer. `{:ok, exit_code}`, or `:unavailable`
  if there is no server or it leaves the command to the client.
  """
  @spec forward([String.t()], Path.t()) :: {:ok, non_neg_integer()} | :unavailable
  def forward(argv, config_path) do
    config_path = Path.expand(config_path)

    with {:ok, config} <- load_config(config_path),
         {:ok, {code, out, err}} when code != @unsupported <- call(config, config_path, argv) do
      IO.write(out)
      IO.write(:stderr, err)
      {:ok, code}
    else
      _ -> :unavailable
    end
  end

  @doc """
  Stops the map server of the configuration at `config_path`, if one runs,
  without printing anything; for `sdmap clean`.
  """
  @spec stop_quietly(Path.t()) :: :ok
  def stop_quietly(config_path) do
    config_path = Path.expand(config_path)

    with {:ok, config} <- load_config(config_path),
         {:ok, _} <- call(config, config_path, ["map-server", "stop"]) do
      wait_until(fn -> not File.exists?(state_path(config)) end, 10_000)
    end

    :ok
  end

  defp call(config, config_path, argv) do
    with {:ok, port, token} <- read_state(config),
         {:ok, socket} <-
           :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false, packet: :raw], 1_000) do
      request = [
        Enum.intersperse(
          [@protocol, token, config_path, Integer.to_string(length(argv)) | argv],
          <<0>>
        ),
        <<0>>
      ]

      result =
        with :ok <- :gen_tcp.send(socket, request),
             {:ok, data} <- receive_all(socket, []) do
          decode_response(data)
        end

      :gen_tcp.close(socket)
      result
    else
      _ -> :unavailable
    end
  end

  defp receive_all(socket, acc) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, data} -> receive_all(socket, [acc | data])
      {:error, :closed} -> {:ok, IO.iodata_to_binary(acc)}
      {:error, _} -> :unavailable
    end
  end

  defp decode_response(data) do
    with [code, n, rest] <- String.split(data, "\n", parts: 3),
         {code, ""} <- Integer.parse(code),
         {n, ""} <- Integer.parse(n) do
      {lines, out} = take_lines(rest, n, [])
      {:ok, {code, out, Enum.map(lines, &[&1, "\n"])}}
    else
      _ -> :unavailable
    end
  end

  defp take_lines(rest, 0, acc), do: {Enum.reverse(acc), rest}

  defp take_lines(rest, n, acc) do
    case String.split(rest, "\n", parts: 2) do
      [line, rest] -> take_lines(rest, n - 1, [line | acc])
      [line] -> {Enum.reverse([line | acc]), ""}
    end
  end
end
