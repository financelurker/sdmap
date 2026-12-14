# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli do
  @moduledoc """
  Command line interface of the Software Documentation Map (SDM).

      sdm acquire [--config FILE] [--verbose]
      sdm build   [--config FILE] [--verbose] [--no-cache]
      sdm run     [--config FILE] [--verbose] [--no-cache]
      sdm clean   [--config FILE]
      sdm query find TERM | show ELEMENT | links ELEMENT | entries [options]
      sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL]
                  [--config FILE] [--verbose] [--no-cache]
      sdm diagnose map [--config FILE] [--output PATH] [--seed N]...
                  [--steps N] [--slowdown N] [--browser PATH]
      sdm update
      sdm version
      sdm help

  `acquire` reads the configured sources into the snapshot; `build` turns
  the snapshot into the map and writes the configured outputs, offline.
  `run` does both in one go: acquire, then build. The two steps stay
  separate; the build still reads only the snapshot. If acquire does
  nothing (exit code 2), the build does not run; if single sources fail,
  the build runs with their previous snapshot entries. The exit code of
  `run` is the higher one of the two steps. The configuration defaults to
  `sdm.json` in the current directory.

  `build`, `run` and `diagram` take what the analyzers found from the map
  cache (see `SdmCore.MapCache`) if the snapshot, the configuration and
  SDM are the same as when it was written, and analyze otherwise.
  `--no-cache` analyzes in any case and replaces the cached map. The
  result is the same either way. `--verbose` logs whether the cache was
  used and how long each analyzer took.

  `clean` removes what SDM wrote for the project: the output directories
  (only those with SDM's marker file), the map cache and the snapshot,
  including the entries of frozen sources. It prints what it removed. The
  sources themselves are never touched.

  `query` answers small questions about the built map, read only from the
  map cache, without analyzing: `find` elements by name or key, `show` one
  element, follow its `links`, list the `entries` (endpoints, jobs,
  channels, remote endpoints). See `SdmCli.Query`.

  `diagram sequence` builds the map from the snapshot like `build`,
  offline, but writes no outputs: it prints the Mermaid sequence diagram of
  one entry point to standard output (see `SdmUml.Sequence`). `ENTRY` is
  the name, key or id of the entry element (such as `"GET /owners/{id}"` or
  a scheduled job) or the key or id of a method. `--depth` is how many
  levels of calls it shows, 1 to #{20}, default 1. `--max-visibility` is
  the most restrictive visibility level the diagram may show, default the
  least restrictive (most public) configured level. If an entry element is
  served by several methods, their diagrams follow each other, separated by
  an empty line. The same snapshot, configuration, entry and options give
  the same text.

  `diagnose map` measures how smoothly the UML view of the built web map
  runs: it drives a headless Chromium, Chrome or Edge along random but
  repeatable paths (zoom, pinch, pan, jumps, levels, views, Fit) and prints frame
  times (see `SdmWebmap.Fuzz`). The map is the `webmap` output of the
  configuration; with several, `--output` picks one by its configured
  `path`. Each `--seed` is one path, default #{Enum.join(SdmWebmap.Fuzz.default_seeds(), ", ")};
  `--steps` per path, 1 to #{1000}, default 60; `--slowdown` of the CPU, 1
  (none) to #{20}, default 4. `--browser` names the browser; else the
  environment variable `SDM_BROWSER`, else the first one found on the
  `PATH`. The output holds only numbers and step names, nothing of the
  map's content or paths, so it can be passed on from a confidential
  project. It needs a POSIX shell (Linux or macOS). Frame times depend on
  the machine: compare runs on the same machine. It changes nothing.

  `update` does nothing here: it exists so that the Bash function `sdm` in
  `cli/shell/sdm.sh`, which runs the container image, can offer
  `sdm update` (pull the repository, rebuild the image, reload the
  function). The CLI prints a hint and exits with code 2, whatever
  arguments follow.

  Exit codes:

    * `0`: done; warnings may have been printed
    * `1`: done, but with errors (for example a source that could not be
      read, or an analyzer that failed); the rest was still processed
    * `2`: nothing was done (wrong usage, invalid configuration, missing
      snapshot)

  Problems are printed to standard error, a summary to standard output.

  The CLI bundles the built-in plugins: connector and analyzer `jar`
  (`SdmJar`), analyzer `spring` (`SdmSpring`), connector and analyzer
  `sdm_map` (`SdmMap`) and outputs `webmap`
  (`SdmWebmap`), `mermaid` (`SdmMermaid`) and `json` (`SdmJson`).
  """

  alias SdmSdk.Diagnostic

  @usage """
  Usage:
    sdm acquire [--config FILE] [--verbose]   read the sources into the snapshot
    sdm build   [--config FILE] [--verbose] [--no-cache]
                                              build the map and its outputs, offline
    sdm run     [--config FILE] [--verbose] [--no-cache]
                                              acquire, then build
    sdm clean   [--config FILE]               remove the outputs, the map cache and
                                              the snapshot
    sdm query find TERM [--type T]... [--limit N]
                                              elements whose name or key contains TERM
    sdm query show ELEMENT                    one element: attributes, parents, links
    sdm query links ELEMENT [--direction in|out|both] [--type LINK]... [--depth N] [--limit N]
                                              elements linked to ELEMENT
    sdm query entries [--type T]... [--limit N]
                                              endpoints, jobs, channels, remote endpoints
                     query options: [--format text|json] [--max-visibility LEVEL]
                     [--config FILE]; reads only the map that build or run cached
    sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL] [--config FILE]
                     [--verbose] [--no-cache]
                                              print the Mermaid sequence diagram of an
                                              entry point (endpoint, job) or a method
    sdm diagnose map [--config FILE] [--output PATH] [--seed N]... [--steps N]
                     [--slowdown N] [--browser PATH]
                                              measure how smoothly the UML view of the
                                              web map runs (needs Chromium, Chrome or
                                              Edge); prints only numbers
    sdm update                                does nothing; see cli/shell/sdm.sh
    sdm version                               print the version
    sdm help                                  print this help

  The configuration defaults to sdm.json in the current directory. build, run
  and diagram reuse the map cache when nothing changed; --no-cache analyzes again.
  """

  @doc "The commands of the CLI, in the order of the usage text."
  @spec commands() :: [String.t()]
  def commands, do: ~w(acquire build run clean query diagram diagnose update version help)

  @update_hint """
  sdm update does nothing in this installation. It is a command of the Bash
  function sdm in cli/shell/sdm.sh of the SDM repository, which pulls the
  repository, rebuilds the container image and reloads itself. Source that
  file from your shell, or define your own alias or function to update sdm.
  """

  @doc "The plugin modules the CLI bundles."
  @spec plugins() :: [module()]
  def plugins,
    do:
      SdmJar.plugins() ++
        SdmSpring.plugins() ++ SdmMap.plugins() ++ [SdmWebmap, SdmMermaid, SdmJson]

  @doc "Entry point of the escript."
  @spec main([String.t()]) :: no_return()
  def main(args), do: args |> run() |> System.halt()

  @doc "Runs a command and returns its exit code."
  @spec run([String.t()]) :: non_neg_integer()
  def run(args) do
    case parse(args) do
      {:ok, {"diagram", kind, entry}, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))
        diagram(kind, entry, opts)

      {:ok, {"query", query}} ->
        Logger.configure(level: :warning)
        SdmCli.Query.run(query, plugins(), &print/1)

      {:ok, {"diagnose", "map"}, opts} ->
        Logger.configure(level: :warning)
        diagnose_map(opts)

      {:ok, command, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))
        command(command, opts)

      {:error, message} ->
        IO.puts(:stderr, "error: #{message}\n\n#{@usage}")
        2
    end
  end

  @max_depth 20

  defp parse(["diagram" | rest]) do
    strict = [
      config: :string,
      verbose: :boolean,
      depth: :integer,
      max_visibility: :string,
      no_cache: :boolean
    ]

    case OptionParser.parse(rest, strict: strict) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, ["sequence", entry], []} ->
        depth = Keyword.get(opts, :depth, 1)

        if depth in 1..@max_depth,
          do: {:ok, {"diagram", "sequence", entry}, opts},
          else: {:error, "--depth must be from 1 to #{@max_depth}"}

      {_opts, ["sequence" | _], []} ->
        {:error, "diagram sequence needs exactly one ENTRY"}

      {_opts, _args, []} ->
        {:error, "diagram needs a kind of diagram: sequence"}
    end
  end

  @max_steps 1000
  @max_slowdown 20

  defp parse(["diagnose" | rest]) do
    strict = [
      config: :string,
      output: :string,
      seed: [:integer, :keep],
      steps: :integer,
      slowdown: :integer,
      browser: :string
    ]

    case OptionParser.parse(rest, strict: strict) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, ["map"], []} ->
        check_diagnose(opts)

      {_opts, _args, []} ->
        {:error, "diagnose needs exactly one thing to diagnose: map"}
    end
  end

  defp parse(["query" | rest]) do
    case OptionParser.parse(rest, strict: SdmCli.Query.options()) do
      {_opts, _args, [{option, _} | _]} ->
        {:error, "unknown or invalid option #{option}"}

      {opts, args, []} ->
        with {:ok, query} <- SdmCli.Query.check(opts, args), do: {:ok, {"query", query}}
    end
  end

  defp parse(["clean" | rest]) do
    case OptionParser.parse(rest, strict: [config: :string]) do
      {opts, [], []} -> {:ok, "clean", opts}
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
      {_opts, [arg | _], []} -> {:error, "clean takes no arguments: #{arg}"}
    end
  end

  defp parse(args) do
    strict = [config: :string, verbose: :boolean, help: :boolean, no_cache: :boolean]

    case OptionParser.parse(args, strict: strict) do
      {opts, ["acquire"], []} ->
        if opts[:no_cache],
          do: {:error, "unknown option --no-cache"},
          else: {:ok, "acquire", opts}

      {opts, [command], []} when command in ["build", "run"] ->
        {:ok, command, opts}

      {_opts, [command], []} when command in ["version", "help"] ->
        {:ok, command, []}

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
    IO.write(@usage)
    0
  end

  defp command("update", _opts) do
    IO.write(:stderr, @update_hint)
    2
  end

  defp command("version", _opts) do
    IO.puts("sdm #{version()} (specification #{SdmSpec.version()}, SDK #{SdmSdk.version()})")
    0
  end

  defp command("acquire", opts), do: acquire(config_path(opts))
  defp command("build", opts), do: build(config_path(opts), opts)

  defp command("run", opts) do
    case acquire(config_path(opts)) do
      2 -> 2
      code -> max(code, build(config_path(opts), opts))
    end
  end

  defp command("clean", opts) do
    finish(SdmCore.clean(config_path(opts)), fn report ->
      if report.removed == [],
        do: "nothing to remove",
        else: "removed " <> Enum.join(report.removed, ", ")
    end)
  end

  defp config_path(opts), do: Keyword.get(opts, :config, "sdm.json")

  defp cache_option(opts), do: [cache: not Keyword.get(opts, :no_cache, false)]

  defp acquire(config) do
    finish(SdmCore.acquire(config, plugins()), fn report ->
      acquired = report.sources |> Enum.filter(fn {_, s} -> s == :acquired end) |> length()
      kept = report.sources |> Enum.filter(fn {_, s} -> s == :kept end) |> length()
      "acquired #{acquired} source(s), kept #{kept} frozen source(s)"
    end)
  end

  defp build(config, opts) do
    finish(SdmCore.build(config, plugins(), cache_option(opts)), fn report ->
      outputs = Enum.map_join(report.outputs, ", ", &Path.relative_to_cwd/1)

      "built map #{inspect(report.map["name"])}: #{length(report.map["elements"])} elements, " <>
        "#{length(report.map["links"])} links; wrote #{if outputs == "", do: "no output", else: outputs}"
    end)
  end

  # The diagram goes to standard output, everything else to standard error.
  defp diagram("sequence", entry, opts) do
    config_path = Keyword.get(opts, :config, "sdm.json")

    with {:ok, config, built} <- SdmCore.build_map(config_path, plugins(), cache_option(opts)),
         Enum.each(built.diagnostics, &print/1),
         {:ok, max} <- max_visibility(opts, config.levels),
         {elements, links} = SdmCore.Build.filter(built.elements, built.links, config.levels, max),
         {:ok, starts} <- sequence_starts(entry, elements, links) do
      by_id = Map.new(elements, &{&1.id, &1})
      calls = SdmUml.Sequence.calls(links)
      depth = Keyword.get(opts, :depth, 1)

      starts
      |> Enum.map(&SdmUml.Sequence.mermaid(&1, depth, by_id, calls))
      |> Enum.intersperse("\n")
      |> IO.write()

      if Enum.any?(built.diagnostics, &(&1.severity == :error)), do: 1, else: 0
    else
      {:error, diagnostics} when is_list(diagnostics) ->
        Enum.each(diagnostics, &print/1)
        2

      {:error, message} ->
        IO.puts(:stderr, "error: " <> message)
        2
    end
  end

  # The report goes to standard output, problems to standard error. Neither
  # names the map's content or paths.
  defp diagnose_map(opts) do
    with {:ok, config} <- SdmCore.Config.load(Keyword.get(opts, :config, "sdm.json")),
         {:ok, dir} <- webmap_dir(config.outputs, opts[:output]),
         {:ok, report} <-
           SdmWebmap.Fuzz.run(dir,
             seeds: Keyword.get_values(opts, :seed) |> default_seeds(),
             steps: Keyword.get(opts, :steps, 60),
             slowdown: Keyword.get(opts, :slowdown, 4),
             browser: opts[:browser]
           ) do
      IO.write(SdmWebmap.Fuzz.format(report))
      if Enum.any?(report.runs, &Map.has_key?(&1, :error)), do: 1, else: 0
    else
      {:error, diagnostics} when is_list(diagnostics) ->
        Enum.each(diagnostics, &print/1)
        2

      {:error, message} when is_binary(message) ->
        IO.puts(:stderr, "error: " <> message)
        2

      {:error, reason} ->
        IO.puts(:stderr, "error: " <> SdmWebmap.Fuzz.reason(reason))
        2
    end
  end

  defp default_seeds([]), do: SdmWebmap.Fuzz.default_seeds()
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

  defp max_visibility(opts, levels) do
    case Keyword.get(opts, :max_visibility, hd(levels)) do
      level when is_binary(level) ->
        if level in levels,
          do: {:ok, level},
          else: {:error, "--max-visibility must be one of #{Enum.join(levels, ", ")}"}
    end
  end

  # The entry points whose element has the given name, key or id; else the
  # method with that key or id, called by "Caller".
  defp sequence_starts(query, elements, links) do
    entries = SdmUml.Sequence.entry_points(elements, links)

    case Enum.filter(entries, &(query in [&1.element.name, &1.element.key, &1.element.id])) do
      [] ->
        case Enum.filter(elements, &(&1.type == "method" and query in [&1.key, &1.id])) do
          [] -> {:error, not_found(query, entries)}
          methods -> {:ok, for(m <- methods, do: %{element: %{m | name: "Caller"}, method: m})}
        end

      found ->
        {:ok, found}
    end
  end

  defp not_found(query, entries) do
    names = entries |> Enum.map(& &1.element.name) |> Enum.uniq()
    shown = names |> Enum.take(10) |> Enum.map_join("\n", &("  " <> &1))
    more = if length(names) > 10, do: "\n  … #{length(names) - 10} more", else: ""

    "no entry point and no method #{inspect(query)} in the map (within the visibility shown)" <>
      if(names == [],
        do: "; the map has no entry points",
        else: "; entry points:\n" <> shown <> more
      )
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
    case Application.spec(:sdm_cli, :vsn) do
      nil -> "unknown"
      vsn -> List.to_string(vsn)
    end
  end
end
