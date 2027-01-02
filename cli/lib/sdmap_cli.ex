# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli do
  @moduledoc """
  Command line interface of the Software Documentation Map (SDMap).

      sdmap init | add [options]
      sdmap ls [options]
      sdmap acquire | build | run | clean MAP... | --all [options]
      sdmap open MAP [options]
      sdmap query find TERM | show ELEMENT | links ELEMENT | entries | chain ELEMENT | views [options]
      sdmap diagram sequence ENTRY | structure ENTRY [options]
      sdmap diagnose map [options]
      sdmap update | version
      sdmap help [COMMAND]

  `sdmap help` prints the overview of all commands and the exit codes;
  `sdmap help COMMAND` or `sdmap COMMAND --help` prints the usage, description
  and options of one command. The help is kept in `SdmapCli.Help`, the one
  place that describes the commands and their options.

  `acquire` reads the configured sources into the snapshot; `build` turns
  the snapshot into the map and writes the configured outputs, offline;
  `run` does both. These and `clean` work on the maps they name, or on all
  with `--all` (see `SdmapCli.Project`); `ls` lists the maps and `open` opens
  the web map of one (see `SdmapCli.Maps`). `build`, `run` and `diagram` take what the analyzers
  found from the map cache (see `SdmapCore.MapCache`) when nothing changed.
  `clean` removes what SDMap wrote. `query` answers small questions about the
  built map from the cache (see `SdmapCli.Query`). `diagram sequence` prints
  the Mermaid sequence diagram of an entry point (see `SdmapUml.Sequence`),
  with `--structures` also the class diagram of each data structure it
  passes; `diagram structure` the class diagram of one method's, class's or
  data type's structure (see `SdmapUml.Structure`).
  `diagnose map` measures how smoothly the UML view of the web map runs
  (see `SdmapWebmap.Fuzz`). `update` only exists for the Bash function in
  `cli/shell/sdmap.sh` and prints a hint here.

  Exit codes:

    * `0`: done; warnings may have been printed
    * `1`: done, but with errors (for example a source that could not be
      read, or an analyzer that failed); the rest was still processed
    * `2`: nothing was done (wrong usage, invalid configuration, missing
      snapshot)

  Problems are printed to standard error, a summary to standard output. A
  usage error prints the error, the usage of the command and where to find
  its help, not the whole help.

  The CLI bundles the built-in plugins: connector and analyzer `jar`
  (`SdmapJar`), analyzers `spring` (`SdmapSpring`), `flyway` (`SdmapFlyway`),
  `html` (`SdmapHtmlAnalyzer`) with the dialects `thymeleaf` (`SdmapThymeleaf`),
  `thymeleaf_spring` (`SdmapThymeleafSpring`) and `htmx` (`SdmapHtmx`),
  `js` (`SdmapJsAnalyzer`), `ui` (`SdmapUi`) and `jpa` (`SdmapJpa`), `java_io`, `java_http`, `java_jdbc`, `java_kafka`, `java_queue`, `java_external` and `java_cli` (`SdmapJavaIo`), `neo4j` (`SdmapNeo4j`), `reactor` (`SdmapReactor`), `grpc_java` and `grpc_fallback` (`SdmapGrpcJava`), `grpc_spring`
  (`SdmapGrpcSpring`), `lognet_grpc` (`SdmapLognetGrpc`), connector
  `otp_release` and analyzers `beam` (`SdmapBeamAnalyzer`) and `beam_io`
  (`SdmapBeamIo`),
  connector and analyzer `maven` (`SdmapMavenAnalyzer`),
  connector and analyzer
  `sdmap` (`SdmapMapReferences`), inferencers `similarity` (`SdmapSimilarity`) and
  `match` (`SdmapSimilarity.Match`), which run only if the configuration
  lists them, and outputs `webmap`
  (`SdmapWebmap`), `mermaid` (`SdmapMermaid`) and `json` (`SdmapJson`).
  """

  alias SdmapSdk.Diagnostic

  alias SdmapCli.{Help, Steps}

  @doc "The commands of the CLI, in the order of the help."
  @spec commands() :: [String.t()]
  defdelegate commands, to: Help

  @update_hint """
  sdmap update does nothing in this installation. It is a command of the Bash
  function sdmap in cli/shell/sdmap.sh of the SDMap repository, which pulls the
  repository, rebuilds the container image or, with SDMAP_ENGINE=native, the
  release, and reloads itself. Source that file from your shell to use it.
  """

  @doc "The plugin modules the CLI bundles."
  @spec plugins() :: [module()]
  def plugins,
    do:
      SdmapJar.plugins() ++
        SdmapSpring.plugins() ++
        SdmapFlyway.plugins() ++
        SdmapHtmlAnalyzer.plugins() ++
        SdmapThymeleaf.plugins() ++
        SdmapThymeleafSpring.plugins() ++
        SdmapHtmx.plugins() ++
        SdmapJsAnalyzer.plugins() ++
        SdmapUi.plugins() ++
        SdmapJpa.plugins() ++
        SdmapJavaIo.plugins() ++
        SdmapNeo4j.plugins() ++
        SdmapReactor.plugins() ++
        SdmapGrpcJava.plugins() ++
        SdmapGrpcSpring.plugins() ++
        SdmapLognetGrpc.plugins() ++
        SdmapBeamAnalyzer.plugins() ++
        SdmapBeamIo.plugins() ++
        SdmapMavenAnalyzer.plugins() ++
        SdmapMapReferences.plugins() ++
        [SdmapSimilarity, SdmapSimilarity.Match, SdmapWebmap, SdmapMermaid, SdmapJson]

  @doc """
  Entry point of the `sdmap` command of the release (`bin/sdmap`, see
  `cli/rel/sdmap`): starts the CLI's applications, runs the command and ends
  the VM with its exit code.

  The release evaluates this on a VM that has loaded the applications but
  started none, so they are started first. Standard output and standard
  error take UTF-8 in any locale.
  """
  @spec main([String.t()]) :: no_return()
  def main(args) do
    # Text is UTF-8 whatever the locale: with a locale that is not, the VM
    # would write characters above U+00FF as `\x{…}` escapes.
    :ok = :io.setopts(:standard_io, encoding: :unicode)
    :ok = :io.setopts(:standard_error, encoding: :unicode)
    {:ok, _} = Application.ensure_all_started(:sdmap_cli)
    :ok = log_to_stderr()
    args |> run() |> System.halt()
  end

  # Logs go to standard error, one line each, so that standard output holds
  # only what a command answers.
  defp log_to_stderr do
    {:ok, handler} = :logger.get_handler_config(:default)
    :ok = :logger.remove_handler(:default)

    formatter =
      Logger.Formatter.new(format: "$time [$level] $message\n", colors: [enabled: false])

    config = Map.put(handler.config, :type, :standard_error)

    :logger.add_handler(:default, :logger_std_h, %{handler | config: config, formatter: formatter})
  end

  @doc "Runs a command and returns its exit code."
  @spec run([String.t()]) :: non_neg_integer()
  def run(args) do
    # Configurations of projects of SDMap have their files in the user's
    # folders (SdmapCli.Project); the core asks for them when it loads one.
    Application.put_env(:sdmap_core, :locations, {SdmapCli.Project, :locations})

    case help_request(args) do
      {:help, topic} ->
        IO.write(Help.render(topic, Help.terminal(:stdio)))
        0

      {:error, message} ->
        usage_error(message, nil)

      nil ->
        run_command(args)
    end
  end

  defp run_command(args) do
    case parse(args) do
      {:ok, {"diagram", kind, entry}, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))

        diagram_maps(args, kind, entry, opts)

      {:ok, {"query", query}} ->
        Logger.configure(level: :warning)
        query(args, query)

      {:ok, {"server", command}, opts} ->
        Logger.configure(level: :warning)
        SdmapCli.Server.run(command, opts, plugins())

      {:ok, {"diagnose", "map"}, opts} ->
        Logger.configure(level: :warning)
        with_config(opts, &diagnose_map/1)

      {:ok, command, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))
        plain_command(command, opts)

      {:error, message} ->
        usage_error(message, List.first(args))
    end
  end

  # acquire, build, run and clean work on the maps they name, or on all of
  # them with --all, one after the other; open on the one it names. The
  # exit code is the worst of them. The other commands work on no map.
  defp plain_command(command, opts)
       when command in ["acquire", "build", "run", "clean", "open"] do
    names = Keyword.get(opts, :names, [])

    case targets(command, opts[:config], names, opts[:all] == true) do
      {:ok, targets} ->
        run_each(command, Keyword.drop(opts, [:names, :all]), targets)

      {:error, %SdmapSdk.Diagnostic{} = diagnostic} ->
        print(diagnostic)
        2

      {:error, message} ->
        usage_error(message, command)
    end
  end

  defp plain_command(command, opts), do: command(command, opts)

  defp run_each(_command, _opts, []) do
    IO.puts(:stderr, "note: no maps yet; sdmap add makes a folder a project of SDMap")
    0
  end

  defp run_each(command, opts, [{name, path}]),
    do: command(command, Keyword.merge(opts, config: path, map: name))

  defp run_each(command, opts, targets) do
    Enum.reduce(targets, 0, fn {name, path}, code ->
      IO.puts(:stderr, "== #{name}")
      max(code, command(command, Keyword.merge(opts, config: path, map: name)))
    end)
  end

  # The maps of the configuration `config` (--config), of `names`, or all.
  defp targets(_command, config, names, all) when is_binary(config) and (names != [] or all),
    do: {:error, "--config names the map itself; leave out the names and --all"}

  defp targets(_command, config, [], false) when is_binary(config),
    do: {:ok, [{nil, Path.expand(config)}]}

  defp targets(_command, _config, [_ | _], true),
    do: {:error, "name maps or pass --all, not both"}

  defp targets(_command, _config, [], true), do: SdmapCli.Project.all()

  defp targets(command, _config, [], false),
    do: {:error, "#{command} needs the names of maps, or --all (sdmap ls lists them)"}

  defp targets(_command, _config, names, false), do: SdmapCli.Project.named(names)

  # A query asks all maps, those of --map or the configuration of --config
  # (see SdmapCli.Query.targets/1): the server of the user, or of the
  # configuration, answers if it runs.
  defp query(args, query) do
    {args, query} = SdmapCli.Query.with_color(args, query)

    with_targets(SdmapCli.Query.targets(query), "query", fn targets ->
      served_or(args, query.config, fn -> query_here(query, targets) end)
    end)
  end

  defp query_here(query, [{_name, path}]),
    do: SdmapCli.Query.run(%{query | config: path}, plugins(), &print/1)

  defp query_here(query, several), do: SdmapCli.Query.run_maps(query, several, plugins())

  # A diagram is drawn from the one map that has its entry: each map is
  # asked, and the one that draws it answers.
  defp diagram_maps(args, kind, entry, opts) do
    names = Keyword.get_values(opts, :map)
    opts = Keyword.delete(opts, :map)

    targets =
      SdmapCli.Query.targets(%{config: opts[:config], maps: Enum.uniq(names)})

    with_targets(targets, "diagram", fn targets ->
      served_or(args, opts[:config], fn -> diagram_here(kind, entry, opts, targets) end)
    end)
  end

  defp diagram_here(kind, entry, opts, [{_name, path}]),
    do: diagram(kind, entry, Keyword.put(opts, :config, path))

  defp diagram_here(kind, entry, opts, several) do
    {code, out, err} = SdmapCli.Diagram.run_maps(kind, entry, opts, several, plugins())
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  defp with_targets({:ok, []}, _command, _fun) do
    IO.puts(:stderr, "error: no maps yet; sdmap add makes a folder a project of SDMap [no_map]")
    2
  end

  defp with_targets({:ok, targets}, _command, fun), do: fun.(targets)

  defp with_targets({:error, %SdmapSdk.Diagnostic{} = diagnostic}, _command, _fun) do
    print(diagnostic)
    2
  end

  defp with_targets({:error, message}, command, _fun), do: usage_error(message, command)

  # Runs `fun` with `:config` in `opts` set to the configuration to use
  # (see SdmapCli.Project), or says that there is none.
  defp with_config(opts, fun) do
    case SdmapCli.Project.config_path(opts[:config], File.cwd!()) do
      {:ok, path} ->
        fun.(Keyword.put(opts, :config, path))

      {:error, diagnostic} ->
        print(diagnostic)
        2
    end
  end

  # A running server (of the user, or of the configuration of --config)
  # answers; otherwise the command runs here. Options that only make sense
  # here (--no-cache, and --verbose but for a query, whose notes it lists) skip the server.
  defp served_or(args, config, run_here) do
    if "--no-cache" in args or ("--verbose" in args and hd(args) != "query") do
      run_here.()
    else
      case SdmapCli.Server.forward(args, config) do
        {:ok, code} -> code
        :unavailable -> run_here.()
      end
    end
  end

  @doc false
  # How the server takes a command line: a query, a sequence diagram,
  # or something it leaves to the client.
  @spec parse_for_server([String.t()]) ::
          {:query, map()} | {:diagram, String.t(), String.t(), keyword()} | :unsupported
  def parse_for_server(args) do
    case help_request(args) do
      nil ->
        case parse(args) do
          # The server keeps no estimates: these run in the client.
          {:ok, {"query", %{command: c}}} when c in ["similar", "family"] -> :unsupported
          {:ok, {"query", query}} -> {:query, query}
          {:ok, {"diagram", kind, entry}, opts} -> served_diagram(kind, entry, opts)
          _ -> :unsupported
        end

      _ ->
        :unsupported
    end
  end

  defp served_diagram(kind, entry, opts) do
    if opts[:similar], do: :unsupported, else: {:diagram, kind, entry, opts}
  end

  defp usage_error(message, command) do
    IO.write(:stderr, Help.usage_error(message, command, Help.terminal(:stderr)))
    2
  end

  @help_flags ["-h", "--help"]

  # `sdmap`, `sdmap help [COMMAND]`, `sdmap --help` and `sdmap COMMAND ... --help`
  # print the help instead of running anything. `update` takes any
  # arguments, so its --help is left to it.
  defp help_request([]), do: {:help, :overview}
  defp help_request(["help"]), do: {:help, :overview}
  defp help_request([flag | _]) when flag in @help_flags, do: {:help, :overview}

  defp help_request(["help", flag]) when flag in @help_flags, do: {:help, "help"}

  defp help_request(["help", command]) do
    if Help.command?(command),
      do: {:help, command},
      else: {:error, "unknown command: #{command}"}
  end

  defp help_request(["help" | _]), do: {:error, "help takes at most one command"}
  defp help_request(["update" | _]), do: nil

  defp help_request([command | rest]) do
    if Help.command?(command) and Enum.any?(rest, &(&1 in @help_flags)),
      do: {:help, command},
      else: nil
  end

  @max_depth 20

  @doc false
  # The options each command accepts, for OptionParser. A test checks that
  # the help lists exactly these. acquire, build, run and version share one
  # parser, which rejects --no-cache for acquire.
  @spec strict(String.t()) :: keyword()
  def strict("diagram"),
    do: [
      config: :string,
      map: [:string, :keep],
      verbose: :boolean,
      depth: :integer,
      no_cache: :boolean,
      view: :string,
      structures: :boolean,
      similar: :boolean,
      no_cross: :boolean
    ]

  def strict("diagnose"),
    do: [
      config: :string,
      output: :string,
      seed: [:integer, :keep],
      steps: :integer,
      slowdown: :integer,
      browser: :string
    ]

  def strict("query"), do: SdmapCli.Query.options()
  def strict("server"), do: SdmapCli.Server.options()
  def strict("clean"), do: [config: :string, all: :boolean]
  def strict("ls"), do: [format: :string]
  def strict("open"), do: [config: :string, print: :boolean]
  def strict("add"), do: [name: :string, source: :keep]
  def strict("init"), do: [engine: :string]

  def strict("acquire"),
    do: [config: :string, all: :boolean, verbose: :boolean, details: :boolean]

  def strict(_build_or_run),
    do: [config: :string, all: :boolean, verbose: :boolean, details: :boolean, no_cache: :boolean]

  defp diagram_sequence(entry, opts) do
    depth = Keyword.get(opts, :depth, 1)

    cond do
      Keyword.has_key?(opts, :similar) ->
        {:error, "diagram sequence takes no --similar"}

      depth in 1..@max_depth ->
        {:ok, {"diagram", "sequence", entry}, opts}

      true ->
        {:error, "--depth must be from 1 to #{@max_depth}"}
    end
  end

  defp diagram_structure(entry, opts) do
    cond do
      Keyword.has_key?(opts, :structures) or Keyword.has_key?(opts, :depth) ->
        {:error, "diagram structure takes neither --structures nor --depth"}

      Keyword.get(opts, :similar, false) and Keyword.has_key?(opts, :view) ->
        {:error, "diagram structure --similar takes no --view: it shows the whole map"}

      true ->
        {:ok, {"diagram", "structure", entry}, opts}
    end
  end

  defp parse(["diagram" | rest]) do
    case OptionParser.parse(rest, strict: strict("diagram")) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, ["sequence", entry], []} ->
        diagram_sequence(entry, opts)

      {opts, ["structure", entry], []} ->
        diagram_structure(entry, opts)

      {_opts, [kind | _], []} when kind in ["sequence", "structure"] ->
        {:error, "diagram #{kind} needs exactly one ENTRY"}

      {_opts, _args, []} ->
        {:error, "diagram needs a kind of diagram: sequence or structure"}
    end
  end

  @max_steps 1000
  @max_slowdown 20

  defp parse(["diagnose" | rest]) do
    case OptionParser.parse(rest, strict: strict("diagnose")) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, ["map"], []} ->
        check_diagnose(opts)

      {_opts, _args, []} ->
        {:error, "diagnose needs exactly one thing to diagnose: map"}
    end
  end

  defp parse(["query" | rest]) do
    case OptionParser.parse(rest, strict: strict("query")) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, args, []} ->
        with {:ok, query} <- SdmapCli.Query.check(opts, args), do: {:ok, {"query", query}}
    end
  end

  defp parse(["server" | rest]) do
    case OptionParser.parse(rest, strict: strict("server")) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, [command], []} ->
        cond do
          command not in SdmapCli.Server.commands() ->
            {:error, "server needs one of: start, stop, restart, status"}

          Keyword.get(opts, :idle_timeout, 0) < 0 ->
            {:error, "--idle-timeout must be 0 or more minutes"}

          Keyword.get(opts, :max_memory, 1) < 1 ->
            {:error, "--max-memory must be at least 1 MB"}

          true ->
            {:ok, {"server", command}, opts}
        end

      {_opts, _args, []} ->
        {:error, "server needs one of: start, stop, restart, status"}
    end
  end

  defp parse(["add" | rest]) do
    case OptionParser.parse(rest, strict: strict("add")) do
      {opts, [], []} -> {:ok, "add", opts}
      {opts, [path], []} -> {:ok, "add", [{:path, path} | opts]}
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
      {_opts, [_, arg | _], []} -> {:error, "add takes one folder: #{arg}"}
    end
  end

  defp parse(["init" | rest]) do
    case OptionParser.parse(rest, strict: strict("init")) do
      {opts, [], []} -> {:ok, "init", opts}
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
      {_opts, [arg | _], []} -> {:error, "init takes no arguments: #{arg}"}
    end
  end

  defp parse(["clean" | rest]) do
    case OptionParser.parse(rest, strict: strict("clean")) do
      {opts, names, []} -> {:ok, "clean", [{:names, names} | opts]}
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
    end
  end

  defp parse(["ls" | rest]) do
    case OptionParser.parse(rest, strict: strict("ls")) do
      {opts, [], []} ->
        if opts[:format] in [nil, "text", "json"],
          do: {:ok, "ls", opts},
          else: {:error, "--format takes text or json"}

      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown option #{option}"}

      {_opts, [arg | _], []} ->
        {:error, "ls takes no arguments: #{arg}"}
    end
  end

  defp parse(["open" | rest]) do
    case OptionParser.parse(rest, strict: strict("open")) do
      {opts, [name], []} -> {:ok, "open", [{:names, [name]} | opts]}
      {opts, [], []} -> open_config(opts)
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
      {_opts, [_, arg | _], []} -> {:error, "open takes one map: #{arg}"}
    end
  end

  defp parse(args) do
    case OptionParser.parse(args, strict: strict("build")) do
      {opts, ["acquire" | names], []} ->
        if opts[:no_cache],
          do: {:error, "unknown option --no-cache"},
          else: {:ok, "acquire", [{:names, names} | opts]}

      {opts, [command | names], []} when command in ["build", "run"] ->
        {:ok, command, [{:names, names} | opts]}

      {_opts, ["version"], []} ->
        {:ok, "version", []}

      {_opts, ["update" | _], _invalid} ->
        {:ok, "update", []}

      {_opts, [], []} ->
        {:ok, "help", []}

      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown option #{option}"}

      {_opts, [command | _], []} ->
        {:error, "unknown command or extra arguments: #{command}"}
    end
  end

  defp open_config(opts) do
    if Keyword.has_key?(opts, :config),
      do: {:ok, "open", [{:names, []} | opts]},
      else: {:error, "open takes the name of a map (sdmap ls lists them)"}
  end

  defp check_diagnose(opts) do
    seeds = Keyword.get_values(opts, :seed)

    cond do
      not Enum.all?(seeds, &(&1 in 1..4_294_967_295)) ->
        {:error, "--seed must be from 1 to 4294967295"}

      Keyword.get(opts, :steps, 60) not in 1..@max_steps ->
        {:error, "--steps must be from 1 to #{@max_steps}"}

      Keyword.get(opts, :slowdown, 4) not in 1..@max_slowdown ->
        {:error, "--slowdown must be from 1 to #{@max_slowdown}"}

      true ->
        {:ok, {"diagnose", "map"}, opts}
    end
  end

  defp command("help", _opts) do
    IO.write(Help.render(:overview, Help.terminal(:stdio)))
    0
  end

  defp command("update", _opts) do
    IO.write(:stderr, @update_hint)
    2
  end

  defp command("add", opts) do
    {code, out} =
      SdmapCli.Setup.add(Keyword.get(opts, :path, "."), opts, plugins(), File.cwd!())

    IO.write(if(code == 0, do: :stdio, else: :stderr), out)
    code
  end

  defp command("init", opts) do
    {code, out} = SdmapCli.Setup.init(opts[:engine], if(Help.tty?(:stdio), do: &answer/1))
    IO.write(if(code == 0, do: :stdio, else: :stderr), out)
    code
  end

  defp command("ls", opts) do
    case SdmapCli.Maps.list(Keyword.get(opts, :format, "text")) do
      {:ok, out} ->
        IO.write(out)
        0

      {:error, diagnostic} ->
        print(diagnostic)
        2
    end
  end

  defp command("open", opts) do
    case SdmapCli.Maps.open(config_path(opts), opts[:map], opts[:print] || false) do
      {:ok, out} ->
        IO.write(out)
        0

      {:error, diagnostic} ->
        print(diagnostic)
        2
    end
  end

  defp command("version", _opts) do
    IO.puts(
      "sdmap #{version()} (specification #{SdmapSpec.version()}, SDK #{SdmapSdk.version()})"
    )

    0
  end

  defp command("acquire", opts), do: steps(opts, &acquire(&1, config_path(opts)))

  defp command("build", opts),
    do: opts |> steps(&build(&1, config_path(opts), opts)) |> update_server(opts)

  defp command("run", opts) do
    steps(opts, fn steps ->
      case acquire(steps, config_path(opts)) do
        2 -> 2
        code -> max(code, build(steps, config_path(opts), opts))
      end
    end)
    |> update_server(opts)
  end

  defp command("clean", opts) do
    # A running server would keep answering from a map that is gone.
    case opts[:map] do
      nil -> :ok = SdmapCli.Server.stop_quietly(config_path(opts))
      name -> IO.write(:stderr, SdmapCli.Server.notify("forget", name))
    end

    :ok = SdmapCli.Across.forget(config_path(opts))
    cleaned = SdmapCore.clean(config_path(opts))
    across(opts)

    finish(cleaned, fn report ->
      if report.removed == [],
        do: "nothing to remove",
        else: "removed " <> Enum.join(report.removed, ", ")
    end)
  end

  # After a build, the running server loads the map again (a server of
  # --config notices it itself). After an update of SDMap, a server that
  # still runs would answer from the maps of the old one: it is replaced.
  # Returns the exit code of the build.
  defp update_server(2, _opts), do: 2

  defp update_server(code, opts) do
    across(opts)

    case SdmapCli.Server.replace_outdated(server_of(opts), plugins()) do
      :replaced ->
        IO.puts(:stderr, "note: the server now runs this version of SDMap")

      :stopped ->
        IO.puts(
          :stderr,
          "warning: the server of another version of SDMap is no longer used, and no new " <>
            "one could be started: sdmap server start [outdated_server]"
        )

      :current ->
        if opts[:map], do: IO.write(:stderr, SdmapCli.Server.notify("reload", opts[:map]))

      :asked ->
        :ok
    end

    code
  end

  # The server of a map: the user's for a map by name, else that of --config.
  defp server_of(opts), do: if(opts[:map], do: nil, else: config_path(opts))

  defp answer(question) do
    case IO.gets(question) do
      text when is_binary(text) -> text
      _eof_or_error -> ""
    end
  end

  defp config_path(opts), do: Keyword.fetch!(opts, :config)

  # The contracts that meet across the user's maps, paired again now
  # rather than by the next question, and the files beside the web maps
  # that link them; a map of --config links to none.
  defp across(opts) do
    if opts[:map],
      do: SdmapCli.Across.ensure(plugins()),
      else: SdmapCli.Across.alone(config_path(opts))
  end

  defp cache_option(opts), do: [cache: not Keyword.get(opts, :no_cache, false)]

  # acquire, build and run report step by step on standard error (see
  # SdmapCli.Steps); progress only in a terminal and without --verbose.
  defp steps(opts, fun) do
    settings = %{
      progress: Help.tty?(:stderr) and not Keyword.get(opts, :verbose, false),
      color: Help.terminal(:stderr).color,
      details: Keyword.get(opts, :details, false),
      width: Help.terminal(:stderr).width
    }

    steps = Steps.start(settings, config_path(opts))
    Steps.finish(steps, fun.(steps))
  end

  defp acquire(steps, config) do
    result = SdmapCore.acquire(config, plugins(), progress: Steps.progress(steps))
    Steps.acquired(steps, result, config)
  end

  defp build(steps, config, opts) do
    build_opts =
      cache_option(opts) ++
        [project: &SdmapCli.View.project_with_shadows/3, progress: Steps.progress(steps)]

    :ok = Steps.building(steps)
    Steps.built(steps, SdmapCore.build(config, plugins(), build_opts))
  end

  # The diagram goes to standard output, everything else to standard error.
  defp diagram(kind, entry, opts) do
    {code, out, err} = SdmapCli.Diagram.run(kind, entry, opts, plugins())
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  # The report goes to standard output, problems to standard error. Neither
  # names the map's content or paths.
  defp diagnose_map(opts) do
    with {:ok, config} <- SdmapCore.Config.load(Keyword.fetch!(opts, :config)),
         {:ok, dir} <- webmap_dir(config.outputs, opts[:output]),
         {:ok, report} <-
           SdmapWebmap.Fuzz.run(dir,
             seeds: Keyword.get_values(opts, :seed) |> default_seeds(),
             steps: Keyword.get(opts, :steps, 60),
             slowdown: Keyword.get(opts, :slowdown, 4),
             browser: opts[:browser]
           ) do
      IO.write(SdmapWebmap.Fuzz.format(report))
      if Enum.any?(report.runs, &Map.has_key?(&1, :error)), do: 1, else: 0
    else
      {:error, diagnostics} when is_list(diagnostics) ->
        Enum.each(diagnostics, &print/1)
        2

      {:error, message} when is_binary(message) ->
        IO.puts(:stderr, "error: " <> message)
        2

      {:error, reason} ->
        IO.puts(:stderr, "error: " <> SdmapWebmap.Fuzz.reason(reason))
        2
    end
  end

  defp default_seeds([]), do: SdmapWebmap.Fuzz.default_seeds()
  defp default_seeds(seeds), do: seeds

  defp webmap_dir(outputs, wanted) do
    case {Enum.filter(outputs, &(&1.type == "webmap")), wanted} do
      {[], _} ->
        {:error, "the configuration has no webmap output"}

      {[output], nil} ->
        {:ok, output.dir}

      {_several, nil} ->
        {:error, "the configuration has several webmap outputs; pick one with --output PATH"}

      {webmaps, path} ->
        case Enum.find(webmaps, &(&1.path == path)) do
          nil -> {:error, "no webmap output with that --output path in the configuration"}
          output -> {:ok, output.dir}
        end
    end
  end

  defp finish({:error, diagnostics}, _summary) do
    Enum.each(diagnostics, &print/1)
    2
  end

  defp finish({:ok, report}, summary) do
    Enum.each(report.diagnostics, &print/1)
    IO.puts(summary.(report))
    if Enum.any?(report.diagnostics, &(&1.severity == :error)), do: 1, else: 0
  end

  @doc "Formats a diagnostic as one line."
  @spec format(Diagnostic.t()) :: String.t()
  def format(%Diagnostic{} = d) do
    where =
      d.location
      |> Enum.sort()
      |> Enum.map_join(", ", fn {k, v} -> "#{k}=#{v}" end)

    "#{d.severity}: #{d.message} [#{d.code}]" <> if(where == "", do: "", else: " (#{where})")
  end

  defp print(d), do: IO.puts(:stderr, format(d))

  defp version do
    case Application.spec(:sdmap_cli, :vsn) do
      nil -> "unknown"
      vsn -> List.to_string(vsn)
    end
  end
end
