# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Help do
  @moduledoc """
  The help of the CLI: an overview of all commands (`sdmap help`) and the
  usage, description and options of each command (`sdmap help COMMAND`).

  The help is kept as data here and laid out by `render/2`, a pure function
  of the topic, the width and whether to use colors. Only `terminal/1`
  looks at the environment: it tells the width of the terminal and whether
  it takes colors, so that the help fills a wide terminal and stays at 80
  columns, without colors, when it goes to a pipe or a file.

  Paragraphs wrap at #{100} columns at most, so that they stay readable in
  a very wide terminal; tables use the full width.

  In text, a word in backticks is a literal (a command or an option) or a
  placeholder (`FILE`, `<command>`); `(default: …)` is dimmed.
  """

  @typedoc "What to print: the overview of all commands, or one command."
  @type topic() :: :overview | String.t()

  @typedoc """
  How to lay out the help: `:width` in columns (at least #{40}) and
  `:color`, whether to use ANSI colors.
  """
  @type layout() :: %{width: pos_integer(), color: boolean()}

  @min_width 40
  @max_paragraph 100
  @default_width 80
  @gap 3

  @config {"--config FILE", "Configuration file (default: that of the project here)"}
  @map_option {"--map NAME",
               "Ask only this map (repeatable; default: all maps, wherever you are)"}
  @one_config {"--config FILE", "A configuration file instead of the maps"}
  @maps_about "Without names or `--all`, it does nothing; `sdmap ls` lists the maps. " <>
                "With several, it works on one after the other, in the order given (with " <>
                "`--all` by name); the exit code is the highest."
  @map_config {"--config FILE", "A configuration file instead of named maps"}
  @all {"--all", "All maps"}
  @verbose {"--verbose", "Log what happens, such as whether the map cache was used"}
  @no_cache {"--no-cache", "Analyze in any case and replace the cached map"}
  @details {"--details",
            "Show each source and analyzer, full class names and where each warning comes from"}
  @help {"-h, --help", "Print this help"}

  @groups [
    {"Set up", ~w(init add ls)},
    {"Build the map", ~w(acquire build run clean)},
    {"Use the map", ~w(open query diagram server)},
    {"Check and maintain", ~w(diagnose update version help)}
  ]

  @commands %{
    "init" => %{
      summary: "Choose how the shell function runs SDMap",
      usage: ["sdmap init [options]"],
      about: [
        "Writes the engine that the shell function `sdmap` of `cli/shell/sdmap.sh` " <>
          "runs SDMap with into the user configuration, `config.json` in the " <>
          "configuration folder (`$XDG_CONFIG_HOME/sdmap`, by default " <>
          "`~/.config/sdmap`). In a terminal, it asks if `--engine` is not given."
      ],
      options: [
        {"--engine ENGINE",
         "`podman` or `docker` for the container image, `native` for the release of a checkout"},
        @help
      ],
      examples: ["sdmap init", "sdmap init --engine native"]
    },
    "add" => %{
      summary: "Make a folder a project of SDMap",
      usage: ["sdmap add [FOLDER] [options]"],
      about: [
        "Makes `FOLDER` (default: the current one) a project of SDMap, so that every " <>
          "command works on it from the folder and any folder below it. Its " <>
          "configuration goes to `projects/NAME.json` in the configuration folder; " <>
          "its snapshot, map cache and outputs go to the user's folders, not into " <>
          "the project.",
        "The configuration comes from `sdmap.json` in the folder, which it takes " <>
          "over; else from `--source`; else from what the connectors of SDMap find " <>
          "in the folder, such as the project of a build tool or a built release " <>
          "(see docs/usage.md). The name comes from there too, or from the folder."
      ],
      options: [
        {"--name NAME", "The project's name: lowercase letters, digits and `-`"},
        {"--source TYPE:PATH",
         "A source of the type, with the path relative to the folder; repeatable"},
        @help
      ],
      examples: [
        "sdmap add",
        "sdmap add ~/src/shop --name shop"
      ]
    },
    "acquire" => %{
      summary: "Read the configured sources into the snapshot",
      usage: ["sdmap acquire MAP... [options]", "sdmap acquire --all [options]"],
      about: [
        "Reads the configured sources of the maps into their snapshots. This is the only " <>
          "step that reads the sources; `build` then works offline from the snapshot. If " <>
          "single sources fail, their previous snapshot entries are kept and the errors are " <>
          "reported.",
        @maps_about
      ],
      options: [@all, @map_config, {"--verbose", "Log what happens"}, @details, @help],
      examples: ["sdmap acquire shop", "sdmap acquire --config release/sdmap.json"]
    },
    "build" => %{
      summary: "Build the map and its outputs from the snapshot, offline",
      usage: ["sdmap build MAP... [options]", "sdmap build --all [options]"],
      about: [
        "Turns the snapshot into the map and writes the configured outputs, offline.",
        "It takes what the analyzers found from the map cache if the snapshot, the " <>
          "configuration and SDMap are the same as when it was written, and analyzes " <>
          "otherwise. The result is the same either way.",
        @maps_about
      ],
      options: [
        @all,
        @map_config,
        {"--verbose", "Log whether the map cache was used and how long each analyzer took"},
        @details,
        @no_cache,
        @help
      ],
      examples: ["sdmap build shop", "sdmap build shop --no-cache --verbose"]
    },
    "run" => %{
      summary: "Acquire, then build",
      usage: ["sdmap run MAP... [options]", "sdmap run --all [options]"],
      about: [
        "Runs `acquire`, then `build`. The two steps stay separate: the build still " <>
          "reads only the snapshot. If acquire does nothing (exit code 2), the build " <>
          "does not run; if single sources fail, the build runs with their previous " <>
          "snapshot entries. The exit code is the higher one of the two steps.",
        "Like `acquire` and `build`, it writes each step as a line on standard error, " <>
          "each warning as soon as it is found, and in a terminal a progress display " <>
          "that disappears at the end. Standard output stays empty.",
        @maps_about
      ],
      options: [@all, @map_config, @verbose, @details, @no_cache, @help],
      examples: ["sdmap run shop", "sdmap run shop billing", "sdmap run --all"]
    },
    "clean" => %{
      summary: "Remove the outputs, the map cache and the snapshot",
      usage: ["sdmap clean MAP... [options]", "sdmap clean --all [options]"],
      about: [
        "Removes what SDMap wrote for the maps: the output directories (only those " <>
          "with SDMap's marker file), the map cache and the snapshot, including the " <>
          "entries of frozen sources. It prints what it removed. The sources themselves " <>
          "are never touched.",
        @maps_about
      ],
      options: [@all, @map_config, @help],
      examples: ["sdmap clean shop", "sdmap clean --all"]
    },
    "ls" => %{
      summary: "List the maps",
      usage: ["sdmap ls [options]"],
      about: [
        "Lists the maps that `sdmap add` noted, by name: the project folder, when the " <>
          "map was built last (local time) and its web map, if one is built."
      ],
      options: [{"--format FORMAT", "`text` (default) or `json`"}, @help],
      examples: ["sdmap ls", "sdmap ls --format json"]
    },
    "open" => %{
      summary: "Open the web map of a map in the browser",
      usage: ["sdmap open MAP [options]"],
      about: [
        "Opens the web map of the map in the browser: the program that `$BROWSER` names, " <>
          "else `open` on macOS, else `xdg-open`. Without such a program, it prints the " <>
          "path of the web map. The map needs an output of type `webmap` that is built."
      ],
      options: [
        @map_config,
        {"--print", "Print the path of the web map instead of opening it"},
        @help
      ],
      examples: ["sdmap open shop", "sdmap open shop --print"]
    },
    "query" => %{
      summary: "Query the built map: find, links, chain, impact, path and more",
      usage: [
        "sdmap query find TERM [options]",
        "sdmap query show ELEMENT [options]",
        "sdmap query links ELEMENT [options]",
        "sdmap query entries [options]",
        "sdmap query chain ELEMENT [options]",
        "sdmap query impact ELEMENT [options]",
        "sdmap query path FROM TO [options]",
        "sdmap query aspects ELEMENT [options]",
        "sdmap query views [options]",
        "sdmap query similar ELEMENT [options]",
        "sdmap query family ELEMENT [options]",
        "sdmap query complete WORD [options]"
      ],
      about: [
        "Answers small questions about the built map, read only from the map cache " <>
          "that `build` and `run` fill. It never analyzes: without a cached map it fails " <>
          "at once with exit code 2.",
        "`ELEMENT` is an id, a unique id prefix of at least 8 digits, `TYPE:KEY`, " <>
          "`TYPE:NAME`, a key or a name.",
        "It asks all maps (`sdmap ls` lists them), wherever it runs; `--map` names those " <>
          "to ask. With several maps, a list shows the results of each under its name, and " <>
          "`--limit` holds for each; a question about an element is answered by the one map " <>
          "that has it, and fails if several have it; for `path`, `--from-map` and " <>
          "`--to-map` name the maps of its two elements. `chain`, `impact` and `path` follow " <>
          "a flow into the other maps where a contract it leaves through is offered, and " <>
          "`similar` names the structures of other maps that the contracts carrying ELEMENT " <>
          "meet (`--no-cross` stays in one map). Maps that are not built are skipped."
      ],
      table:
        {"Queries",
         [
           {"find TERM", "Elements whose name or key contains `TERM`, ignoring case"},
           {"show ELEMENT", "One element: attributes, parents, links"},
           {"links ELEMENT", "Elements linked to `ELEMENT`"},
           {"entries",
            "Entry points: endpoints, jobs, channels, remote endpoints; a library's public " <>
              "API (Java, BEAM) if the map has none of these"},
           {"chain ELEMENT",
            "What happens from `ELEMENT` on: calls, and across contracts to the code on " <>
              "the other side; in a view with abstractions, from contract to contract, with " <>
              "the conditions under which each is used"},
           {"impact ELEMENT",
            "What sets off `ELEMENT` (a method, a contract, or a class, bean or data type " <>
              "for its methods or operations) and what it sets off, as Markdown over the " <>
              "whole map: the entries it is reached from (`triggered by`) and every " <>
              "contract it reads, writes, calls and sends to (`effects`, in the order of " <>
              "the code, those behind a request, message or table indented); for a class, " <>
              "data type or table also " <>
              "where its data meets a human (`shown to users`). A section shows only if it " <>
              "has items"},
           {"path FROM TO",
            "What lies between two elements, such as a trigger and an effect of `impact`: " <>
              "the effects on the way, the decisions that must hold, and the branches that " <>
              "leave the way"},
           {"aspects ELEMENT",
            "Cross-cutting behaviour, from the whole map: what intercepts `ELEMENT` (a " <>
              "method, a contract, or a class or bean for its methods), from the outside in " <>
              "with stage and phase, and where `ELEMENT` intercepts if it is such code (an " <>
              "advice method or a framework interceptor). `chain`, `impact` and `path` pass " <>
              "this code too"},
           {"views",
            "The views of the map, the default first, with their layers and abstractions"},
           {"similar ELEMENT",
            "Classes, tables and messages that hold the same data as `ELEMENT`: proven by " <>
              "links first, then estimated (`~ 0.83`: how well the fields match, not a " <>
              "probability), from the whole map; then those of other maps that a contract " <>
              "carrying `ELEMENT` meets (`across`, `possible` if the contracts only may meet), " <>
              "their fields paired by name"},
           {"family ELEMENT",
            "The families of structures that hold `ELEMENT`, estimated: their structures and " <>
              "a matrix of their meanings, the field of each structure in each meaning"},
           {"complete WORD",
            "For the Bash completion: the names and keys that start with `WORD`, ignoring " <>
              "case, as they are; if cut, a last line `#` with, after a tab, their common prefix"}
         ]},
      options: [
        {"--type T",
         "`find`, `entries`: only elements of type `T`; `links`: only links of type `T`. " <>
           "Repeatable"},
        {"--technology T",
         "`entries`: only contracts of technology `T`, such as `http`; `java` or `beam` for " <>
           "the public API of Java or BEAM code. Repeatable"},
        {"--exported", "`entries`: only Java API in packages that the module exports"},
        {"--limit N", "At most `N` results, 1 to 1000 (default: 50); not for `show`"},
        {"--direction in|out|both", "`links`: which links to follow (default: out)"},
        {"--depth N",
         "`links`: how many steps to follow, 1 to 5 (default: 1); `chain`, `path`: how " <>
           "many links to follow, calls included, 1 to 20 (default: 8)"},
        {"--color auto|always|never",
         "`impact`, `path`: ANSI colors in the text; `auto` when standard output is a " <>
           "terminal, `NO_COLOR` is unset and `TERM` is not `dumb` (default: auto)"},
        {"--details",
         "`impact`: also the methods each item comes through (`via`), its id and its key, " <>
           "in double quotes, to copy into other queries"},
        {"--notes",
         "`chain`, `impact`, `path`: each note of the analysis; without it, the calls of " <>
           "libraries whose effects are not known are one line. JSON always has each"},
        {"--no-cross",
         "`chain`, `impact`, `path`, `similar`: stay in the map of `ELEMENT`; without it, a " <>
           "flow goes on in the other maps where a contract it leaves through is offered, " <>
           "under `→ map NAME`, `path` finds a way into another map, or out of its map and " <>
           "back, and `similar` names the same data in other maps"},
        {"--from-map NAME",
         "`path`: look for `FROM` in this map only, where several maps have it"},
        {"--to-map NAME", "`path`: look for `TO` in this map only, where several maps have it"},
        {"--view NAME",
         "The view of the map, as in the web map, such as `augmented` or `code` " <>
           "(default: the first view); only public and protected code is shown; not for `views`, " <>
           "`similar` and `family`"},
        {"--format text|json",
         "`text`: one line per element, in aligned columns; `json`: one canonical JSON " <>
           "document (default: text)"},
        @map_option,
        @one_config,
        @help
      ],
      examples: [
        "sdmap query find Owner --type unit",
        "sdmap query entries --map shop",
        "sdmap query find welcome --view code",
        "sdmap query links 'GET /owners/{id}' --direction out --depth 2",
        "sdmap query entries --format json",
        "sdmap query entries --technology java --exported",
        "sdmap query chain 'GET /owners/{id}'",
        "sdmap query impact 'POST /orders'",
        "sdmap query impact 'POST /orders' --details",
        "sdmap query path 'POST /orders' 'kafka orders.placed'",
        "sdmap query aspects unit:org.example.OrderService",
        "sdmap query views",
        "sdmap query similar unit:org.example.Owner",
        "sdmap query family unit:org.example.Owner"
      ]
    },
    "diagram" => %{
      summary: "Print Mermaid sequence diagrams and data structures",
      usage: ["sdmap diagram sequence ENTRY [options]", "sdmap diagram structure ENTRY [options]"],
      about: [
        "Builds the map from the snapshot like `build`, offline, but writes no outputs: " <>
          "it prints a Mermaid diagram to standard output. It looks for `ENTRY` in all maps, " <>
          "or in those of `--map`; the one map that has it draws the diagram, and standard " <>
          "error names it.",
        "`sequence`: the sequence diagram of one entry point. `ENTRY` is the name, key or id " <>
          "of an entry element (such as an endpoint or a scheduled job) or the key or id of a " <>
          "method. If an entry element is served by several methods, their diagrams follow " <>
          "each other, separated by an empty line. Messages to methods show the names and " <>
          "types of the parameters and the result, such as `findById(id: long): Optional<Owner>`.",
        "In a view with abstractions (the default `augmented` of a map with Spring beans), " <>
          "the diagram shows the beans and the contracts they use, from contract to " <>
          "contract, with `opt` and `alt` for the conditions of each use and notes for the " <>
          "calls in between. In a view without (`code`), it shows every call.",
        "With `--structures`, the output is Markdown: each sequence diagram under a heading, " <>
          "then a class diagram for each data structure a message passes, each once, in the " <>
          "order of the messages.",
        "`structure`: the class diagram of the data structure of one method (its parameters " <>
          "and result), class or data type: every class of the map it reaches, once, with " <>
          "its fields and associations. `ENTRY` is the id, key or name of the element, or a " <>
          "method as `Class#method`.",
        "With `--similar`, `structure` prints Markdown instead: a table of a class, table or " <>
          "message and the structures that hold the same data, a column each, proven ones " <>
          "first, then estimated ones by value (`~ 0.83`: how well the fields match, not a " <>
          "probability), then those of other maps that the contracts carrying it meet; a row " <>
          "per meaning. It reads the whole map, with its estimates."
      ],
      options: [
        {"--depth N",
         "How many levels of calls to show, 1 to 20 (default: 1); in a view with " <>
           "abstractions, how many contracts to follow further (default: to the end; " <>
           "sequence only)"},
        {"--view NAME", "The view of the map, as in the web map (default: the first view)"},
        {"--structures",
         "Also print the class diagram of each data structure, as Markdown (sequence only)"},
        {"--similar",
         "Compare the structure with those that hold the same data, as a Markdown table " <>
           "(structure only)"},
        {"--no-cross",
         "Stay in the map of `ENTRY`; without it, in a view with abstractions, the diagram " <>
           "goes on in the other maps that offer what it requests or publishes, each in a box " <>
           "named after its map (sequence), and `--similar` adds the structures of other maps " <>
           "that the contracts carrying `ENTRY` meet (structure)"},
        @map_option,
        @one_config,
        @verbose,
        @no_cache,
        @help
      ],
      examples: [
        "sdmap diagram sequence 'GET /owners/{id}' --depth 3",
        "sdmap diagram sequence CleanupJob.run > cleanup.mmd",
        "sdmap diagram sequence 'GET /owners/{id}' --view code --depth 3 --structures > owners.md",
        "sdmap diagram structure 'OwnerRepository#findById'",
        "sdmap diagram structure owners --similar > owners.md"
      ]
    },
    "server" => %{
      summary: "Keep the maps in memory, so that query and diagram answer at once",
      usage: [
        "sdmap server start [options]",
        "sdmap server stop [options]",
        "sdmap server restart [options]",
        "sdmap server status [options]"
      ],
      about: [
        "Starts, stops or shows a background process that keeps your maps in memory, " <>
          "read from the map cache: all of them, or those of `--map`, one server for " <>
          "you, from any directory. While it runs, `query` and `diagram` are answered " <>
          "by it in milliseconds instead of reading the cache, for any maps they ask; " <>
          "the answers are the same. It never starts by itself.",
        "It listens on 127.0.0.1 only, with a token in `server.state` that only you " <>
          "can read. After `build` or `run` of a map, it loads that map again, and a " <>
          "map built for the first time too; meanwhile it answers from the old one, " <>
          "with a `[stale_map]` warning. `clean` takes the map out of it. `status` " <>
          "lists the maps and exits with code 3 if it does not run. With `--config`, " <>
          "a server of its own keeps the map of that file."
      ],
      options: [
        {"--map NAME", "`start`, `restart`: keep only this map (repeatable; default: all)"},
        {"--idle-timeout MIN",
         "`start`, `restart`: stop after `MIN` minutes without a request; 0 never " <>
           "(default: 0)"},
        {"--max-memory MB",
         "`start`, `restart`: do not start if the maps take more than `MB` megabytes; a " <>
           "map that grows past it later is answered from disk, with a warning"},
        @config,
        @help
      ],
      examples: [
        "sdmap server start",
        "sdmap server status",
        "sdmap server start --map shop --idle-timeout 60"
      ]
    },
    "diagnose" => %{
      summary: "Measure how smoothly the UML view of the web map runs",
      usage: ["sdmap diagnose map [options]"],
      about: [
        "Drives a headless Chromium, Chrome or Edge along random but repeatable paths " <>
          "through the UML view of the built web map (zoom, pinch, pan, jumps, Fit) " <>
          "and prints frame times. It changes nothing.",
        "The output holds only numbers and step names, nothing of the map's content or " <>
          "paths, so it can be passed on from a confidential project. Frame times depend " <>
          "on the machine: compare runs on the same machine. Needs a POSIX shell (Linux " <>
          "or macOS)."
      ],
      options: [
        {"--output PATH",
         "The `webmap` output to measure, by its configured path; needed only with several"},
        {"--seed N",
         "One path per seed, 1 to 4294967295; repeatable (default: " <>
           Enum.join(SdmapWebmap.Fuzz.default_seeds(), ", ") <> ")"},
        {"--steps N", "Steps per path, 1 to 1000 (default: 60)"},
        {"--slowdown N", "CPU slowdown, 1 (none) to 20 (default: 4)"},
        {"--browser PATH",
         "The browser to drive (default: `$SDMAP_BROWSER`, else the first one on the `PATH`)"},
        @config,
        @help
      ],
      examples: ["sdmap diagnose map", "sdmap diagnose map --seed 1 --seed 2 --slowdown 1"]
    },
    "update" => %{
      summary: "Update sdmap (only in the shell function of cli/shell/sdmap.sh)",
      usage: ["sdmap update"],
      about: [
        "Does nothing here: it exists so that the Bash function `sdmap` in " <>
          "`cli/shell/sdmap.sh`, which runs the container image or the release, can offer " <>
          "`sdmap update`. There it pulls the repository, rebuilds the image or the " <>
          "release and reloads the function. " <>
          "The CLI itself prints a hint and exits with code 2, whatever arguments follow."
      ],
      options: [],
      examples: []
    },
    "version" => %{
      summary: "Print the version",
      usage: ["sdmap version"],
      about: ["Prints the version of sdmap, of the specification and of the plugin SDK."],
      options: [@help],
      examples: []
    },
    "help" => %{
      summary: "Print this help, or the help of one command",
      usage: ["sdmap help [<command>]"],
      about: [
        "Prints the overview of all commands or the help of one command, as wide as " <>
          "the terminal. `sdmap <command> --help` does the same."
      ],
      options: [],
      examples: ["sdmap help query"]
    }
  }

  @exit_codes [
    {"0", "Done; warnings may have been printed"},
    {"1", "Done, but with errors; the rest was still processed"},
    {"2", "Nothing was done: wrong usage, invalid configuration, missing snapshot"},
    {"3", "`server status`: the server does not run"}
  ]

  @doc "The commands of the CLI, in the order of the overview."
  @spec commands() :: [String.t()]
  def commands, do: Enum.flat_map(@groups, &elem(&1, 1))

  @doc """
  The options of `command` as the help lists them, such as
  `["--config", "--verbose", "--help"]`.
  """
  @spec options(String.t()) :: [String.t()]
  def options(command) do
    for {names, _} <- @commands[command].options,
        name <- String.split(names, [", ", " "]),
        String.starts_with?(name, "-"),
        do: name
  end

  @doc """
  Tells how to lay out text for `device` (`:stdio` or `:stderr`).

  If the device is a terminal, the width is the terminal's and colors are on
  unless the environment variable `NO_COLOR` is set or `TERM` is `dumb`.
  Otherwise the width is `COLUMNS` if set, else #{@default_width}, and colors
  are off. The width is at least #{@min_width}.
  """
  @spec terminal(:stdio | :stderr) :: layout()
  def terminal(device) do
    tty? = tty?(device)

    width =
      with true <- tty?, {:ok, columns} <- :io.columns(io_device(device)) do
        columns
      else
        _ -> env_columns()
      end

    color? =
      tty? and System.get_env("NO_COLOR", "") == "" and System.get_env("TERM") != "dumb"

    %{width: max(width, @min_width), color: color?}
  end

  defp io_device(:stdio), do: :standard_io
  defp io_device(:stderr), do: :standard_error

  @doc """
  Whether `device` (`:stdio` or `:stderr`) is a terminal. The standard I/O
  server knows; other group leaders, such as a StringIO in tests, do not.
  """
  @spec tty?(:stdio | :stderr) :: boolean()
  def tty?(device) do
    key = if device == :stdio, do: :stdout, else: :stderr

    case :io.getopts(:standard_io) do
      opts when is_list(opts) -> Keyword.get_lazy(opts, key, fn -> isatty(opts, key) end) == true
      _ -> false
    end
  end

  # The standard I/O server of Erlang/OTP 26 has the option `terminal`, but
  # not yet one for each device.
  defp isatty(opts, key), do: Keyword.has_key?(opts, :terminal) and :prim_tty.isatty(key)

  defp env_columns do
    case Integer.parse(System.get_env("COLUMNS", "")) do
      {columns, ""} when columns > 0 -> columns
      _ -> @default_width
    end
  end

  @doc """
  Lays out the help of `topic` for `layout`. Raises for an unknown command;
  check it with `command?/1` first.
  """
  @spec render(topic(), layout()) :: String.t()
  def render(topic, %{width: width, color: color}) when width >= @min_width do
    topic |> lines(width) |> Enum.map_join("", &(paint(&1, color) <> "\n"))
  end

  @doc "Whether `name` is a command that has a help."
  @spec command?(String.t()) :: boolean()
  def command?(name), do: Map.has_key?(@commands, name)

  @doc """
  The short message for a usage error of `command` (or `nil` if the command
  is not known): the error, the usage of the command and where to find
  more. Ends with a newline.
  """
  @spec usage_error(String.t(), String.t() | nil, layout()) :: String.t()
  def usage_error(message, command, %{width: width, color: color}) do
    hint =
      if command?(command || ""),
        do: [{:h, "Usage:"} | usage_lines(command, width)],
        else: []

    more = if command?(command || ""), do: "sdmap help #{command}", else: "sdmap help"
    what = if command?(command || ""), do: "for its options.", else: "for the commands."

    lines =
      [[{:e, "error:"}, {:p, " " <> message}], []] ++
        merge_usage(hint) ++ [[{:p, "Run "}, {:l, more}, {:p, " " <> what}]]

    Enum.map_join(lines, "", &(paint(&1, color) <> "\n"))
  end

  # A line is a list of segments {style, text}: :p plain, :h heading,
  # :l literal (command, option), :m placeholder, :d dimmed, :e error.

  defp lines(:overview, width) do
    names = commands()
    w = names |> Enum.map(&String.length/1) |> Enum.max()

    groups =
      Enum.flat_map(@groups, fn {title, commands} ->
        rows = for c <- commands, do: {[{:l, c}], c, @commands[c].summary}
        [[{:h, title}] | table(rows, w, width)] ++ [[]]
      end)

    paragraph("sdmap builds a map of a software release from its sources.", width) ++
      [
        [],
        [
          {:h, "Usage:"},
          {:p, " "},
          {:l, "sdmap"},
          {:p, " "},
          {:m, "<command>"},
          {:p, " [options]"}
        ],
        []
      ] ++
      groups ++
      [[{:h, "Exit codes"}]] ++
      named_table(@exit_codes, width) ++
      [[]] ++
      paragraph(
        "acquire, build, run, clean and open work on the maps they name, which " <>
          "`sdmap ls` lists, or on all with `--all`; query and diagram ask all maps, or " <>
          "those of `--map`, wherever they run, as does the one server that keeps them " <>
          "in memory. `--config FILE` takes a configuration file " <>
          "instead. Run `sdmap help <command>` for its usage and options.",
        width
      )
  end

  defp lines(command, width) do
    help = Map.fetch!(@commands, command)

    usage = merge_usage([{:h, "Usage:"} | usage_lines(command, width)])
    about = Enum.flat_map(help.about, &[[] | paragraph(&1, width)])

    table =
      case help[:table] do
        {title, rows} -> [[], [{:h, title}] | named_table(rows, width)]
        nil -> []
      end

    options =
      if help.options == [],
        do: [],
        else: [[], [{:h, "Options"}] | named_table(help.options, width)]

    examples =
      if help.examples == [],
        do: [],
        else: [[], [{:h, "Examples"}] | Enum.map(help.examples, &[{:p, "  "}, {:d, &1}])]

    usage ++ about ++ table ++ options ++ examples
  end

  # The usage lines of a command, each wrapped with a hanging indent under
  # the first word after "Usage: ". Returns the lines without the heading;
  # merge_usage/1 puts the heading in front of the first.
  defp usage_lines(command, width) do
    @commands[command].usage
    |> Enum.flat_map(fn usage ->
      [first | rest] = usage |> String.split(" ") |> Enum.map(&word/1)
      wrap([first | rest], width - 7, 4)
    end)
  end

  defp merge_usage([{:h, heading} | [first | rest]]) do
    [[{:h, heading}, {:p, " "} | first] | Enum.map(rest, &[{:p, "       "} | &1])]
  end

  defp merge_usage(_), do: []

  # Rows of {name, text}; the name is styled word by word.
  defp named_table(rows, width) do
    w = rows |> Enum.map(fn {name, _} -> String.length(name) end) |> Enum.max()
    table(for({name, text} <- rows, do: {name_segments(name), name, text}), w, width)
  end

  # Rows of {segments, plain name, text} with the name column `w` wide. If
  # the text column would be narrower than 20, the text goes below the name.
  defp table(rows, w, width) do
    col = 2 + w + @gap

    Enum.flat_map(rows, fn {segments, name, text} ->
      words = text_words(text)

      if width - col >= 20 do
        [first | rest] = wrap(words, width - col, 0)
        pad = String.duplicate(" ", w - String.length(name) + @gap)
        indent = String.duplicate(" ", col)
        [[{:p, "  "} | segments] ++ [{:p, pad} | first] | Enum.map(rest, &[{:p, indent} | &1])]
      else
        indent = String.duplicate(" ", 6)
        [[{:p, "  "} | segments] | Enum.map(wrap(words, width - 6, 0), &[{:p, indent} | &1])]
      end
    end)
  end

  defp paragraph(text, width), do: wrap(text_words(text), min(width, @max_paragraph), 0)

  defp name_segments(name) do
    name
    |> String.split(" ")
    |> Enum.map(&word/1)
    |> Enum.intersperse([{:p, " "}])
    |> List.flatten()
  end

  # Styles one word of a usage line or a name: options and lowercase words
  # are literals, upper case words, <words> and alternatives are
  # placeholders, [words] are plain.
  defp word(w) do
    cond do
      String.starts_with?(w, "[") -> [{:p, w}]
      String.ends_with?(w, ",") -> word(String.trim_trailing(w, ",")) ++ [{:p, ","}]
      String.starts_with?(w, "-") -> [{:l, w}]
      String.starts_with?(w, "<") or String.contains?(w, "|") -> [{:m, w}]
      w =~ ~r/^\$?[A-Z][A-Z_:]*$/ -> [{:m, w}]
      true -> [{:l, w}]
    end
  end

  # Splits text into words, each a list of segments: words in backticks are
  # styled with word/1, "(default: …)" is dimmed, the rest is plain.
  defp text_words(text) do
    ~r/`[^`]*`|\(default:[^)]*\)|[^`\s]+/
    |> Regex.scan(text)
    |> Enum.flat_map(fn [token] ->
      cond do
        String.starts_with?(token, "`") ->
          token |> String.trim("`") |> String.split(" ") |> Enum.map(&word/1)

        String.starts_with?(token, "(default:") ->
          token |> String.replace("`", "") |> String.split(" ") |> Enum.map(&[{:d, &1}])

        true ->
          [[{:p, token}]]
      end
    end)
    |> glue_punctuation()
  end

  # Joins a word of punctuation (such as the comma after a backtick word)
  # to the word before it, and a word to an opening parenthesis before it.
  defp glue_punctuation(words) do
    words
    |> Enum.reduce([], fn
      [{:p, <<c, _::binary>>} | _] = word, [prev | acc] when c in ~c",.;:)" ->
        [prev ++ word | acc]

      word, [[{:p, "("} = open] | acc] ->
        [[open | word] | acc]

      word, acc ->
        [word | acc]
    end)
    |> Enum.reverse()
  end

  # Greedy word wrap: words (lists of segments) into lines of at most
  # `width` columns, the first line at `width`, the others indented by
  # `indent` within it. A word longer than a line gets a line of its own.
  defp wrap(words, width, indent) do
    {lines, current, _} =
      Enum.reduce(words, {[], nil, 0}, fn word, {lines, current, len} ->
        wlen = seg_length(word)

        cond do
          current == nil ->
            {lines, word, wlen}

          len + 1 + wlen <= width ->
            {lines, current ++ [{:p, " "} | word], len + 1 + wlen}

          true ->
            pad = String.duplicate(" ", indent)
            {[current | lines], [{:p, pad} | word], indent + wlen}
        end
      end)

    case current do
      nil -> [[]]
      _ -> Enum.reverse([current | lines])
    end
  end

  defp seg_length(segments), do: segments |> Enum.map(&String.length(elem(&1, 1))) |> Enum.sum()

  # Colors: headings bold green, literals bold cyan, placeholders cyan,
  # defaults and examples dim, errors bold red. Only the 16 standard colors,
  # so that the terminal's own scheme decides the shades.
  @styles %{
    h: "\e[1;32m",
    l: "\e[1;36m",
    m: "\e[36m",
    d: "\e[2m",
    e: "\e[1;31m"
  }

  defp paint(segments, color) do
    segments
    |> merge_plain()
    |> Enum.map_join(fn
      {:p, text} -> text
      {style, text} -> if color, do: @styles[style] <> text <> "\e[0m", else: text
    end)
  end

  # Joins neighbouring segments of the same style, and a space between two
  # segments of the same style, so that each colored run is one escape.
  defp merge_plain(segments) do
    segments
    |> Enum.reduce([], fn
      {s, t}, [{s, prev} | acc] -> [{s, prev <> t} | acc]
      {s, t}, [{:p, " "}, {s, prev} | acc] -> [{s, prev <> " " <> t} | acc]
      seg, acc -> [seg | acc]
    end)
    |> Enum.reverse()
  end
end
