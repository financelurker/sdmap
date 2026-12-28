# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Server do
  @moduledoc """
  `sdmap server start|stop|restart|status`: a background process that
  keeps maps in memory (`SdmapCore.Server`) and answers `sdmap query` and
  `sdmap diagram` from them in milliseconds.

  **Which maps.** Without `--config`, there is one server for the user. It
  keeps all maps of the user (`sdmap ls`), or those of `--map NAME`
  (`SdmapCli.Server.Maps`), and answers questions about any of them, as
  many as a question asks, from wherever it is asked. With `--config FILE`
  (pipelines), a server keeps the map of that one file.

  **Files**, mode 0600:

      server.state   port=…, token=…, pid=…, code=… and the options, in the
                     runtime folder of the user (SdmapCli.Dirs), or of the
                     configuration of --config
      server.log     the server's log, when started by `start`, in the log
                     folder of the user, or the state folder of the
                     configuration

  **Connection.** The server listens on `127.0.0.1` only, on a port the
  system picks. Each request carries the token from the state file, which
  only its owner can read; a request without it is refused.

  **Protocol** (version `SDM2`), one request per connection:

      request:  "SDM2" NUL token NUL target NUL argc NUL arg1 NUL … argN NUL
      response: exit-code LF n LF stderr-line-1 LF … stderr-line-n LF stdout…

  `target` is `-`, or for a server of `--config` the absolute path of the
  client's configuration file. The server answers `query` and `diagram`,
  and `server status` and `server stop`; the server of the user also
  `server reload NAME` (after a build of the map `NAME`) and `server
  forget NAME` (after `sdmap clean NAME`). Anything else gets exit code
  #{125}, and the client runs the command itself. Standard output follows
  the stderr lines until the connection closes, so a client in Bash can
  read the lines with `read` and the rest with `cat` (see `cli/shell/sdmap.sh`).

  **Updates.** `code` in the state file is a digest of the code the server
  runs. A server of an older SDMap never finds the map that a newer one
  builds, so `sdmap build` and `sdmap run` stop it and start a new one
  with the same options (`replace_outdated/2`), one after the other, so
  that only one of them has maps in memory. Meanwhile commands run without
  a server, then wait until the new one has loaded the maps. With the
  container image, the shell function does it, since a build in a container
  cannot. A server also stops by itself once the state file is no longer
  its own, for one that a build could not reach.

  Answers are the same bytes as without the server; an answer from a stale
  map (see `SdmapCore.Server`) says so on standard error.
  """

  require Logger

  alias SdmapCli.Server.Maps
  alias SdmapCore.{Config, MapCache, Server}
  alias SdmapCore.Query.Index

  @protocol "SDM2"
  @unsupported 125
  @not_running 3
  @state_file "server.state"
  @log_file "server.log"
  @max_request 65_536
  @request_timeout 10_000
  @start_timeout 600_000
  @check_interval 60_000
  # How long a server whose start failed waits for a client to read why.
  @failed_grace 60_000

  @doc "The exit code that tells the client to run the command itself."
  @spec unsupported() :: pos_integer()
  def unsupported, do: @unsupported

  @doc "The subcommands of `sdmap server`."
  @spec commands() :: [String.t()]
  def commands, do: ~w(start stop restart status serve)

  @doc "The options of `sdmap server`."
  @spec options() :: keyword()
  def options,
    do: [config: :string, map: [:string, :keep], idle_timeout: :integer, max_memory: :integer]

  @typedoc """
  Where a server keeps its files and what it serves: the maps of the user
  (`:maps`), or the configuration of `--config`.
  """
  @type place :: %{
          target: :maps | Path.t(),
          runtime_dir: Path.t(),
          log_dir: Path.t()
        }

  ## Commands

  @doc """
  Runs `sdmap server SUBCOMMAND` and returns the exit code: `0` done,
  `2` failed, `3` (`status`) not running.
  """
  @spec run(String.t(), keyword(), [module()]) :: non_neg_integer()
  def run(command, opts, plugins) do
    if opts[:config] && Keyword.has_key?(opts, :map) do
      error("--config names the map itself; leave out --map")
    else
      case place(opts[:config]) do
        {:ok, place} -> command(command, place, opts, plugins)
        {:error, message} -> error(message)
      end
    end
  end

  @doc """
  The place of the server of the user (`nil`), or of the configuration at
  `config_path`.
  """
  @spec place(Path.t() | nil) :: {:ok, place()} | {:error, String.t()}
  def place(nil) do
    case SdmapCli.Dirs.current() do
      {:ok, dirs} -> {:ok, %{target: :maps, runtime_dir: dirs.runtime, log_dir: dirs.log}}
      {:error, message} -> {:error, message}
    end
  end

  def place(config_path) do
    config_path = Path.expand(config_path)

    case Config.load(config_path) do
      {:ok, config} ->
        {:ok, %{target: config_path, runtime_dir: config.runtime_dir, log_dir: config.state_dir}}

      {:error, diagnostics} ->
        {:error, Enum.map_join(diagnostics, "\n", &SdmapCli.format/1)}
    end
  end

  defp error(message) do
    IO.puts(:stderr, "error: " <> message)
    2
  end

  defp command("status", place, _opts, _plugins) do
    case call(place, ["server", "status"]) do
      {:ok, {code, out, err}} ->
        IO.write(out)
        IO.write(:stderr, err)
        code

      :unavailable ->
        forget(place)
        IO.puts("server: not running")
        @not_running
    end
  end

  defp command("stop", place, _opts, _plugins) do
    case call(place, ["server", "stop"]) do
      {:ok, {_code, out, _err}} ->
        IO.write(out)
        wait_until(fn -> not File.exists?(state_path(place)) end, 10_000)
        0

      :unavailable ->
        forget(place)
        IO.puts("server: not running")
        0
    end
  end

  defp command("restart", place, opts, plugins) do
    command("stop", place, opts, plugins)
    command("start", place, opts, plugins)
  end

  defp command("start", place, opts, _plugins) do
    if call(place, ["server", "status"]) != :unavailable do
      IO.puts("server: already running")
      command("status", place, opts, nil)
    else
      forget(place)
      start(place, opts)
    end
  end

  defp command("serve", place, opts, plugins) do
    if call(place, ["server", "status"]) != :unavailable,
      do: error("a server is already running"),
      else: serve(place, opts, plugins)
  end

  # Starts `serve` in the background, then waits until the maps are loaded.
  defp start(place, opts) do
    case spawn_server(place, opts) do
      {:ok, _pid, log} ->
        await_ready(place, log)

      :error ->
        error("sdmap server start needs the sdmap release; use sdmap server serve")
    end
  end

  # Runs `serve` in the background; its process id and log.
  defp spawn_server(place, opts) do
    with {:ok, sdmap} <- executable() do
      File.mkdir_p!(place.log_dir)
      log = Path.join(place.log_dir, @log_file)
      args = ["server", "serve"] ++ target_args(place) ++ serve_options(opts)

      {pid, 0} =
        System.cmd("sh", [
          "-c",
          ~s(sdmap="$1"; log="$2"; shift 2; nohup "$sdmap" "$@" >>"$log" 2>&1 </dev/null & echo $!),
          "sh",
          sdmap,
          log | args
        ])

      {:ok, String.trim(pid), log}
    end
  end

  defp target_args(%{target: :maps}), do: []
  defp target_args(%{target: path}), do: ["--config", path]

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
    maps = for name <- Keyword.get_values(opts, :map), arg <- ["--map", name], do: arg

    maps ++
      Enum.flat_map([idle_timeout: "--idle-timeout", max_memory: "--max-memory"], fn {k, flag} ->
        if opts[k], do: [flag, Integer.to_string(opts[k])], else: []
      end)
  end

  # Waits until the server has loaded its maps, then prints its status; a
  # start that failed (for example over --max-memory) prints why.
  defp await_ready(place, log) do
    deadline = System.monotonic_time(:millisecond) + @start_timeout

    case first_status(place, deadline) do
      {:ok, {0, out, err}} ->
        IO.write(out)
        IO.write(:stderr, err)
        0

      {:ok, {_failed, _out, err}} ->
        IO.write(:stderr, err)
        wait_until(fn -> not File.exists?(state_path(place)) end, 10_000)
        2

      :timeout ->
        error("the server did not start; see #{log}")
    end
  end

  # The first status of the server that is not loading.
  defp first_status(place, deadline) do
    case call(place, ["server", "status"]) do
      {:ok, {_code, out, _err} = status} ->
        if loading?(out), do: again(place, deadline), else: {:ok, status}

      :unavailable ->
        again(place, deadline)
    end
  end

  defp again(place, deadline) do
    if System.monotonic_time(:millisecond) > deadline do
      :timeout
    else
      Process.sleep(100)
      first_status(place, deadline)
    end
  end

  defp loading?(status), do: String.starts_with?(IO.iodata_to_binary(status), "state     loading")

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

  defp serve(place, opts, plugins) do
    Logger.configure(level: :info)
    main = self()
    {maps, watch} = start_maps(place, opts, plugins, main)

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
    {:ok, phase} = Agent.start_link(fn -> :loading end)

    context = %{
      maps: maps,
      plugins: plugins,
      target: place.target,
      token: token,
      main: main,
      port: port,
      phase: phase,
      max_memory: opts[:max_memory],
      requests: :counters.new(2, [:atomics]),
      started: now()
    }

    write_state(
      place,
      [port: port, token: token, pid: System.pid(), code: code(plugins)] ++
        maps_option(opts) ++ Keyword.take(opts, [:idle_timeout, :max_memory])
    )

    System.trap_signal(:sigterm, fn ->
      send(main, :stop)
      :ok
    end)

    spawn_link(fn -> accept(listen, context) end)
    Logger.info("server listening on 127.0.0.1:#{port}")
    watch.(phase)
    interval = Keyword.get(opts, :check_interval, @check_interval)
    code = loop(context, opts[:idle_timeout], interval, fn -> own_state?(place, token) end)
    # Another server may have started since.
    if own_state?(place, token), do: forget(place)
    code
  end

  defp maps_option(opts) do
    case Keyword.get_values(opts, :map) do
      [] -> []
      names -> [maps: names |> Enum.uniq() |> Enum.join(",")]
    end
  end

  # The maps the server keeps, and what starts their loading once the
  # server listens: all maps of the user (or those of --map) one after the
  # other, or the map of --config.
  defp start_maps(%{target: :maps}, opts, plugins, main) do
    only = with [] <- Keyword.get_values(opts, :map), do: nil

    {:ok, maps} =
      Maps.start_link(
        plugins: plugins,
        only: only,
        max_memory: opts[:max_memory],
        project: &SdmapCli.View.project_with_shadows/3
      )

    watch = fn phase -> spawn_link(fn -> loaded(phase, load_maps(maps, only), main) end) end
    {{:maps, maps}, watch}
  end

  defp start_maps(%{target: path}, opts, plugins, main) do
    {:ok, server} =
      Server.start_link(
        config: path,
        plugins: plugins,
        project: &SdmapCli.View.project_with_shadows/3
      )

    watch = fn phase ->
      spawn_link(fn -> loaded(phase, load_config(server, opts[:max_memory]), main) end)
    end

    {{:config, path, server}, watch}
  end

  defp load_maps(maps, only) do
    case kept_targets(only) do
      {:ok, targets} -> Maps.load_all(maps, targets)
      {:error, diagnostic} -> {:error, SdmapCli.format(diagnostic)}
    end
  end

  defp load_config(server, max_mb) do
    _ = Server.current(server)
    used = div(:erlang.memory(:total), 1_048_576)

    if max_mb && used > max_mb,
      do:
        {:error,
         "the map takes #{used} MB, more than --max-memory #{max_mb}; " <>
           "raise --max-memory [max_memory]"},
      else: :ok
  end

  defp kept_targets(nil), do: SdmapCli.Project.all()
  defp kept_targets(names), do: SdmapCli.Project.named(names)

  # The end of the first load: ready, or failed, which the next status
  # tells before the server stops.
  defp loaded(phase, :ok, _main), do: Agent.update(phase, fn _ -> :ready end)

  defp loaded(phase, {:error, message}, main) do
    Logger.error(message)
    Agent.update(phase, fn _ -> {:failed, message} end)
    Process.send_after(main, {:stop, 2}, @failed_grace)
  end

  defp loop(context, idle_timeout, interval, own_state?) do
    receive do
      :stop -> 0
      {:stop, code} -> code
    after
      interval ->
        cond do
          not own_state?.() ->
            Logger.info("the state file is gone or of another server; stopping")
            0

          idle_timeout && idle_timeout > 0 && idle_s(context) >= idle_timeout * 60 ->
            Logger.info("no request for #{idle_timeout} min; stopping")
            0

          true ->
            check_memory(context)
            loop(context, idle_timeout, interval, own_state?)
        end
    end
  end

  defp check_memory(%{maps: {:maps, maps}}) do
    for name <- Maps.check_memory(maps),
        do: Logger.warning("#{name} no longer fits into --max-memory; answered from disk")
  end

  defp check_memory(_context), do: []

  defp idle_s(context) do
    last = :counters.get(context.requests, 2)
    div(now() - if(last == 0, do: context.started, else: last), 1000)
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
        Logger.error("server cannot accept connections: #{inspect(reason)}")
        send(context.main, {:stop, 2})
    end
  end

  defp handle_connection(socket, context) do
    SdmapCli.Store.make_room()

    response =
      case read_request(socket, <<>>) do
        {:ok, token, target, argv} ->
          if authorized?(token, context.token),
            do: handle(argv, target, context),
            else: {2, [], "error: the server refused the request (wrong token)\n"}

        {:error, reason} ->
          {2, [], "error: invalid request to the server: #{reason}\n"}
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
  defp fields([_token, _target, argc]),
    do: if(argc =~ ~r/\A\d{0,3}\z/, do: :more, else: {:error, "bad argument count"})

  defp fields([token, target, argc | rest]) do
    case Integer.parse(argc) do
      {n, ""} when n in 0..256 -> arguments(token, target, n, rest)
      _ -> {:error, "bad argument count"}
    end
  end

  defp fields(_incomplete), do: :more

  # `rest` ends with "" after the last argument's terminator.
  defp arguments(token, target, n, rest) do
    case Enum.split(rest, n) do
      {args, [""]} ->
        if Enum.all?(args, &String.valid?/1),
          do: {:ok, token, target, args},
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
  def handle(["server", "status"], _target, context) do
    case Agent.get(context.phase, & &1) do
      {:failed, message} ->
        send(context.main, {:stop, 2})
        {2, [], ["error: ", message, "\n"]}

      phase ->
        {0, status_text(phase, context), []}
    end
  end

  def handle(["server", "stop"], _target, context) do
    send(context.main, :stop)
    {0, "server: stopping\n", []}
  end

  def handle(["server", "reload", name], "-", %{maps: {:maps, maps}}) do
    case SdmapCli.Project.named([name]) do
      {:ok, [{^name, path}]} -> {0, [], Maps.reload(maps, name, path) || []}
      {:error, _unknown} -> {0, [], []}
    end
  end

  def handle(["server", "forget", name], "-", %{maps: {:maps, maps}}) do
    :ok = Maps.forget(maps, name)
    {0, [], []}
  end

  def handle(argv, target, context) do
    :counters.add(context.requests, 1, 1)
    :counters.put(context.requests, 2, now())

    if serves?(target, context.maps),
      do: answer(argv, context),
      else: {@unsupported, [], []}
  rescue
    # A damaged query index: the client answers without the server, and
    # says why.
    SdmapCore.Query.Index.Files.Invalid -> {@unsupported, [], []}
  end

  defp serves?("-", _maps), do: true
  defp serves?(path, {:config, path, _server}), do: true
  defp serves?(_target, _maps), do: false

  # A question asks the maps it names (or all), as the client would: one
  # map answers alone, several together (see SdmapCli.Query and
  # SdmapCli.Diagram). Errors in naming maps are left to the client.
  defp answer(argv, context) do
    case SdmapCli.parse_for_server(argv) do
      {:query, query} ->
        with_targets(context, query, fn
          [{name, path}] ->
            query = %{query | config: path}

            SdmapCli.Query.answer_one(
              query,
              context.plugins,
              query_source(context, name, path),
              &query_source(context, &1, &2)
            )

          several ->
            SdmapCli.Query.answer_maps(
              query,
              several,
              context.plugins,
              &query_source(context, &1, &2)
            )
        end)

      {:diagram, kind, entry, opts} ->
        asked = %{config: opts[:config], maps: Keyword.get_values(opts, :map)}

        opts =
          opts
          |> Keyword.delete(:map)
          |> Keyword.put(:maps_from, &query_source(context, &1, &2))

        with_targets(context, asked, fn
          [{name, path}] ->
            opts = Keyword.put(opts, :config, path)
            source = diagram_source(context, name, path)
            SdmapCli.Diagram.answer_one(kind, entry, opts, context.plugins, source)

          several ->
            SdmapCli.Diagram.run_maps(
              kind,
              entry,
              opts,
              several,
              context.plugins,
              &diagram_source(context, &1, &2)
            )
        end)

      _unsupported ->
        {@unsupported, [], []}
    end
  end

  # The server of --config answers for its file (also when the question
  # names none), that of the user for its maps; anything else is left to
  # the client.
  defp with_targets(%{maps: {:config, path, _server}}, %{config: nil, maps: []}, fun),
    do: fun.([{nil, path}])

  defp with_targets(%{maps: {:config, path, _server}}, %{config: config, maps: []}, fun),
    do: if(Path.expand(config) == path, do: fun.([{nil, path}]), else: {@unsupported, [], []})

  defp with_targets(%{maps: {:maps, _maps}}, %{config: nil, maps: names}, fun) do
    case SdmapCli.Query.targets(%{config: nil, maps: Enum.uniq(names)}) do
      {:ok, [_ | _] = targets} -> fun.(targets)
      _none_or_error -> {@unsupported, [], []}
    end
  end

  defp with_targets(_context, _asked, _fun), do: {@unsupported, [], []}

  defp query_source(context, name, path) do
    case map_source(context, name, path) do
      {:loaded, server} -> {:loaded, fn _path, view -> served(server, view) end}
      disk -> disk
    end
  end

  defp diagram_source(context, name, path) do
    case map_source(context, name, path) do
      {:loaded, server} -> {:loaded, fn -> Server.current(server) end}
      disk -> disk
    end
  end

  defp map_source(%{maps: {:config, _path, server}}, _name, _path2), do: {:loaded, server}
  defp map_source(%{maps: {:maps, maps}}, name, path), do: Maps.source(maps, name, path)

  defp served(server, view_name) do
    with {:ok, answer} <- Server.current(server), do: served_view(answer, view_name)
  end

  @doc false
  # A loaded map in the view of a query, as a source of SdmapCli.Query.
  @spec served_view(Server.answer(), String.t() | nil) ::
          {:ok, map()} | {:error, [SdmapSdk.Diagnostic.t()] | String.t()}
  def served_view(%{map: loaded, stale: stale}, view_name) do
    with {:ok, view} <- SdmapCli.View.select(Enum.map(loaded.views, & &1.view), view_name) do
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

  ## Status

  defp status_text(phase, context) do
    memory = div(:erlang.memory(:total), 1_048_576)
    limit = if context.max_memory, do: "#{context.max_memory} MB", else: "none"
    requests = :counters.get(context.requests, 1)

    head = [
      {"state", Atom.to_string(phase)},
      {"memory", "#{memory} MB (limit #{limit})"},
      {"uptime", "#{div(now() - context.started, 1000)} s"},
      {"requests", "#{requests} (last #{idle_s(context)} s ago)"},
      {"listening", "127.0.0.1:#{context.port}, pid #{System.pid()}"}
    ]

    rows = map_rows(context.maps)

    table =
      SdmapCli.Columns.align([
        ["NAME", "STATE", "ELEMENTS", "LINKS", "STALE", "LOADED"]
        | for({name, row, _errors} <- rows, do: [name | row])
      ])

    errors =
      for {name, _row, errors} <- rows,
          d <- errors,
          do: {"error", "#{name}: #{SdmapCli.format(d)}"}

    [
      Enum.map(head, &line/1),
      "maps\n",
      Enum.map(table, &["  ", String.trim_trailing(&1), "\n"]),
      Enum.map(errors, &line/1)
    ]
  end

  defp line({k, v}), do: [String.pad_trailing(k, 10), v, "\n"]

  # A row for each map: those the server keeps, and the other maps of the
  # user that it would keep.
  defp map_rows({:config, path, server}) do
    status = Server.status(server)
    [row(status.name || Path.basename(path), status)]
  end

  defp map_rows({:maps, maps}) do
    kept = Maps.list(maps)
    known = MapSet.new(kept, &elem(&1, 0))

    others =
      case SdmapCli.Project.list() do
        {:ok, projects} -> for p <- projects, p.name not in known, do: {p.name, :not_loaded}
        {:error, _} -> []
      end

    (kept ++ others)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {name, status} -> row(name, status) end)
  end

  defp row(name, :too_big), do: {name, ["too big", "-", "-", "-", "answered from disk"], []}
  defp row(name, :not_loaded), do: {name, ["not loaded", "-", "-", "-", "-"], []}

  defp row(name, %{state: :failed, errors: errors}) do
    if Enum.any?(errors, &(&1.code in [:no_map, :missing_snapshot])),
      do: {name, ["not built", "-", "-", "-", "-"], []},
      else: {name, ["failed", "-", "-", "-", "-"], errors}
  end

  defp row(name, %{state: :loading}), do: {name, ["loading", "-", "-", "-", "-"], []}

  defp row(name, status) do
    {name,
     [
       Atom.to_string(status.state),
       Integer.to_string(status.elements),
       Integer.to_string(status.links),
       yes_no(status.stale),
       loaded_in(status)
     ], []}
  end

  defp loaded_in(%{load_ms: nil}), do: "not yet"
  defp loaded_in(%{load_ms: ms, from: nil}), do: "#{ms} ms"
  defp loaded_in(%{load_ms: ms, from: from}), do: "#{ms} ms from the #{from(from)}"

  defp from(:query_index), do: "query index"
  defp from(:map_cache), do: "map cache"

  defp yes_no(true), do: "yes"
  defp yes_no(false), do: "no"

  defp now, do: System.monotonic_time(:millisecond)

  ## State file

  defp state_path(place), do: Path.join(place.runtime_dir, @state_file)

  defp write_state(place, values) do
    File.mkdir_p!(place.runtime_dir)
    path = state_path(place)
    tmp = path <> ".#{System.pid()}.tmp"
    File.write!(tmp, "")
    File.chmod!(tmp, 0o600)
    File.write!(tmp, Enum.map(values, fn {k, v} -> "#{k}=#{v}\n" end))
    File.rename!(tmp, path)
  end

  defp read_state(place) do
    with {:ok, %{"port" => port, "token" => token}} <- read_values(place),
         {port, ""} <- Integer.parse(port) do
      {:ok, port, token}
    else
      _ -> :error
    end
  end

  defp read_values(place) do
    with {:ok, text} <- File.read(state_path(place)) do
      {:ok,
       for(
         line <- String.split(text, "\n", trim: true),
         [k, v] <- [String.split(line, "=", parts: 2)],
         into: %{},
         do: {k, v}
       )}
    end
  end

  defp own_state?(place, token), do: match?({:ok, _port, ^token}, read_state(place))

  # The digest of the code of the command line tool and everything it bundles.
  defp code(plugins), do: SdmapSpec.Id.value_id(MapCache.code_of([SdmapCli | plugins]))

  defp forget(place), do: _ = File.rm(state_path(place))

  ## Client

  @doc """
  Sends `argv` to the server of the user (`nil`), or of the configuration
  at `config_path`, if one runs, and writes its answer. `{:ok, exit_code}`,
  or `:unavailable` if there is no server or it leaves the command to the
  client.
  """
  @spec forward([String.t()], Path.t() | nil) :: {:ok, non_neg_integer()} | :unavailable
  def forward(argv, config_path) do
    with {:ok, place} <- place(config_path),
         {:ok, {code, out, err}} when code != @unsupported <- call(place, argv) do
      IO.write(out)
      IO.write(:stderr, err)
      {:ok, code}
    else
      _ -> :unavailable
    end
  end

  @doc """
  Tells the server of the user, if one runs, that the map `name` was built
  again (`reload`) or removed (`forget`), for `sdmap build`, `run` and
  `clean`; waits until it has loaded the map and returns what it says on
  standard error (a map that no longer fits into its memory). With
  `SDMAP_SERVER=shell`, the shell function tells it instead.
  """
  @spec notify(String.t(), String.t()) :: iodata()
  def notify(command, name) when command in ["reload", "forget"] do
    # In a container, the shell function tells the server (see sdmap.sh).
    with false <- System.get_env("SDMAP_SERVER") == "shell",
         {:ok, place} <- place(nil),
         {:ok, {_code, _out, err}} <- call(place, ["server", command, name], :infinity) do
      err
    else
      _ -> []
    end
  end

  @doc """
  Stops the server of the configuration at `config_path`, if one runs,
  without printing anything; for `sdmap clean --config`.
  """
  @spec stop_quietly(Path.t() | nil) :: :ok
  def stop_quietly(config_path) do
    with {:ok, place} <- place(config_path), do: stop_quietly_at(place)
    :ok
  end

  @doc """
  Replaces the server of the user (`nil`), or of the configuration at
  `config_path`, if it runs other code than this SDMap, for `sdmap build`
  and `sdmap run`: after an update it would go on answering from the maps
  it has (see the module documentation). Waits until the new server has
  loaded the maps.

  `:current`: there is none or it runs this code; `:replaced`; `:asked`:
  the shell function, which set `SDMAP_SERVER=shell`, finds `replace=yes`
  in the state file and does it; `:stopped`: the old one is gone, and no
  new one could be started.
  """
  @spec replace_outdated(Path.t() | nil, [module()]) ::
          :current | :replaced | :asked | :stopped
  def replace_outdated(config_path, plugins) do
    with {:ok, place} <- place(config_path),
         {:ok, values} <- read_values(place),
         true <- values["code"] != code(plugins) do
      if System.get_env("SDMAP_SERVER") == "shell" do
        File.write!(state_path(place), "replace=yes\n", [:append])
        :asked
      else
        replace(place, values)
      end
    else
      _ -> :current
    end
  end

  defp replace(place, values) do
    opts =
      for(
        key <- [:idle_timeout, :max_memory],
        {n, ""} <- [Integer.parse(values[Atom.to_string(key)] || "")],
        do: {key, n}
      ) ++ for(name <- String.split(values["maps"] || "", ",", trim: true), do: {:map, name})

    running? = call(place, ["server", "status"]) != :unavailable
    stop_quietly_at(place)
    forget(place)

    with true <- running?,
         {:ok, pid, _log} <- spawn_server(place, opts),
         true <- loaded?(place, pid) do
      :replaced
    else
      _ ->
        stop_quietly_at(place)
        :stopped
    end
  end

  defp stop_quietly_at(place) do
    with {:ok, _} <- call(place, ["server", "stop"]) do
      wait_until(fn -> not File.exists?(state_path(place)) end, 10_000)
    end
  end

  # Waits until the server with this process id has loaded its maps.
  defp loaded?(place, pid) do
    wait_until(fn -> state(place, pid) != "loading" end, @start_timeout)
    state(place, pid) == "ready"
  end

  defp state(place, pid) do
    case call(place, ["server", "status"]) do
      {:ok, {0, status, _err}} -> status |> IO.iodata_to_binary() |> state_of()
      {:ok, _failed} -> "failed"
      :unavailable -> if alive?(pid), do: "loading", else: "gone"
    end
  end

  defp state_of("state     " <> state), do: state |> String.split("\n") |> hd()
  defp state_of(_status), do: "gone"

  defp alive?(pid),
    do: match?({_, 0}, System.cmd("sh", ["-c", ~s(kill -0 "$1" 2>/dev/null), "sh", pid]))

  defp call(place, argv, timeout \\ :infinity) do
    with {:ok, port, token} <- read_state(place),
         {:ok, socket} <-
           :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false, packet: :raw], 1_000) do
      target = if place.target == :maps, do: "-", else: place.target

      request = [
        Enum.intersperse(
          [@protocol, token, target, Integer.to_string(length(argv)) | argv],
          <<0>>
        ),
        <<0>>
      ]

      result =
        with :ok <- :gen_tcp.send(socket, request),
             {:ok, data} <- receive_all(socket, [], timeout) do
          decode_response(data)
        end

      :gen_tcp.close(socket)
      result
    else
      _ -> :unavailable
    end
  end

  defp receive_all(socket, acc, timeout) do
    case :gen_tcp.recv(socket, 0, timeout) do
      {:ok, data} -> receive_all(socket, [acc | data], timeout)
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
