# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli do
  @moduledoc """
  Command line interface of the Software Documentation Map (SDM).

      sdm acquire [--config FILE] [--verbose]
      sdm build   [--config FILE] [--verbose]
      sdm run     [--config FILE] [--verbose]
      sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL]
                  [--config FILE] [--verbose]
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
    sdm build   [--config FILE] [--verbose]   build the map and its outputs, offline
    sdm run     [--config FILE] [--verbose]   acquire, then build
    sdm diagram sequence ENTRY [--depth N] [--max-visibility LEVEL] [--config FILE] [--verbose]
                                              print the Mermaid sequence diagram of an
                                              entry point (endpoint, job) or a method
    sdm update                                does nothing; see cli/shell/sdm.sh
    sdm version                               print the version
    sdm help                                  print this help

  The configuration defaults to sdm.json in the current directory.
  """

  @doc "The commands of the CLI, in the order of the usage text."
  @spec commands() :: [String.t()]
  def commands, do: ~w(acquire build run diagram update version help)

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

      {:ok, command, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))
        command(command, Keyword.get(opts, :config, "sdm.json"))

      {:error, message} ->
        IO.puts(:stderr, "error: #{message}\n\n#{@usage}")
        2
    end
  end

  @max_depth 20

  defp parse(["diagram" | rest]) do
    strict = [config: :string, verbose: :boolean, depth: :integer, max_visibility: :string]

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

  defp parse(args) do
    case OptionParser.parse(args, strict: [config: :string, verbose: :boolean, help: :boolean]) do
      {opts, [command], []} when command in ["acquire", "build", "run"] -> {:ok, command, opts}
      {_opts, [command], []} when command in ["version", "help"] -> {:ok, command, []}
      {_opts, ["update" | _], _invalid} -> {:ok, "update", []}
      {_opts, [], []} -> {:ok, "help", []}
      {_opts, _args, [{option, _} | _]} -> {:error, "unknown option #{option}"}
      {_opts, [command | _], []} -> {:error, "unknown command or extra arguments: #{command}"}
    end
  end

  defp command("help", _config) do
    IO.write(@usage)
    0
  end

  defp command("update", _config) do
    IO.write(:stderr, @update_hint)
    2
  end

  defp command("version", _config) do
    IO.puts("sdm #{version()} (specification #{SdmSpec.version()}, SDK #{SdmSdk.version()})")
    0
  end

  defp command("acquire", config), do: acquire(config)
  defp command("build", config), do: build(config)

  defp command("run", config) do
    case acquire(config) do
      2 -> 2
      code -> max(code, build(config))
    end
  end

  defp acquire(config) do
    finish(SdmCore.acquire(config, plugins()), fn report ->
      acquired = report.sources |> Enum.filter(fn {_, s} -> s == :acquired end) |> length()
      kept = report.sources |> Enum.filter(fn {_, s} -> s == :kept end) |> length()
      "acquired #{acquired} source(s), kept #{kept} frozen source(s)"
    end)
  end

  defp build(config) do
    finish(SdmCore.build(config, plugins()), fn report ->
      outputs = Enum.map_join(report.outputs, ", ", &Path.relative_to_cwd/1)

      "built map #{inspect(report.map["name"])}: #{length(report.map["elements"])} elements, " <>
        "#{length(report.map["links"])} links; wrote #{if outputs == "", do: "no output", else: outputs}"
    end)
  end

  # The diagram goes to standard output, everything else to standard error.
  defp diagram("sequence", entry, opts) do
    config_path = Keyword.get(opts, :config, "sdm.json")

    with {:ok, config, built} <- SdmCore.build_map(config_path, plugins()),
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
