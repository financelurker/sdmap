# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli do
  @moduledoc """
  Command line interface of the Software Documentation Map (SDM).

      sdm acquire [--config FILE] [--verbose]
      sdm build   [--config FILE] [--verbose]
      sdm run     [--config FILE] [--verbose]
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
    sdm update                                does nothing; see cli/shell/sdm.sh
    sdm version                               print the version
    sdm help                                  print this help

  The configuration defaults to sdm.json in the current directory.
  """

  @doc "The commands of the CLI, in the order of the usage text."
  @spec commands() :: [String.t()]
  def commands, do: ~w(acquire build run update version help)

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
      {:ok, command, opts} ->
        Logger.configure(level: if(opts[:verbose], do: :info, else: :warning))
        command(command, Keyword.get(opts, :config, "sdm.json"))

      {:error, message} ->
        IO.puts(:stderr, "error: #{message}\n\n#{@usage}")
        2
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
