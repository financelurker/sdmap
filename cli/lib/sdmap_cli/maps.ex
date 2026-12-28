# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Maps do
  @moduledoc """
  `sdmap ls` and `sdmap open`: the maps of the user, the projects of SDMap
  that `sdmap add` noted (`SdmapCli.Project`).

  `sdmap ls` lists each map with its project folder, when it was built
  last (the time of its newest map in the map cache) and its web map, if
  one is built. The time is the machine's local time; it is shown, never
  written into a map.

  `sdmap open` opens the web map of a map in the browser: the program that
  `$BROWSER` names, else `open` on macOS, else `xdg-open`. With `--print`,
  or without such a program, it prints the path of the web map instead.
  """

  alias SdmapCli.Project
  alias SdmapCore.Config
  alias SdmapSdk.Diagnostic
  alias SdmapSpec.CanonicalJson

  @typedoc "What `sdmap ls` shows of one map."
  @type entry :: %{
          name: String.t(),
          folder: Path.t(),
          built: NaiveDateTime.t() | nil,
          webmap: Path.t() | nil
        }

  @doc "The text of `sdmap ls` in the format `format` (`text` or `json`)."
  @spec list(String.t()) :: {:ok, iodata()} | {:error, Diagnostic.t()}
  def list(format) do
    with {:ok, projects} <- Project.list(),
         {:ok, targets} <- Project.all() do
      entries =
        Enum.zip_with(projects, targets, fn project, {_name, file} -> entry(project, file) end)

      {:ok, render(entries, format)}
    end
  end

  defp entry(project, file) do
    case Config.load(file) do
      {:ok, config} ->
        %{name: project.name, folder: project.path, built: built(config), webmap: webmap(config)}

      {:error, _diagnostics} ->
        %{name: project.name, folder: project.path, built: nil, webmap: nil}
    end
  end

  # The time of the newest map in the map cache, which each build writes.
  defp built(%Config{cache_dir: nil}), do: nil

  defp built(%Config{cache_dir: dir}) do
    case File.ls(dir) do
      {:ok, names} ->
        for name <- names,
            String.starts_with?(name, "map-"),
            {:ok, %File.Stat{type: :regular, mtime: mtime}} <-
              [File.lstat(Path.join(dir, name), time: :local)] do
          NaiveDateTime.from_erl!(mtime)
        end
        |> Enum.max(NaiveDateTime, fn -> nil end)

      {:error, _} ->
        nil
    end
  end

  # The index.html of the first web map output, if it is built.
  defp webmap(config) do
    with %{dir: dir} <- Enum.find(config.outputs, &(&1.type == "webmap")),
         index = Path.join(dir, "index.html"),
         true <- File.regular?(index) do
      index
    else
      _ -> nil
    end
  end

  defp render([], "text"), do: "no maps yet; sdmap add makes a folder a project of SDMap\n"

  defp render(entries, "text") do
    rows =
      [
        ["NAME", "FOLDER", "BUILT", "WEB MAP"]
        | for e <- entries do
            [e.name, home(e.folder), time(e.built), home(e.webmap)]
          end
      ]

    widths =
      rows
      |> Enum.zip_with(& &1)
      |> Enum.map(fn column -> column |> Enum.map(&String.length/1) |> Enum.max() end)

    for row <- rows do
      cells =
        row
        |> Enum.zip(widths)
        |> Enum.map(fn {cell, width} -> String.pad_trailing(cell, width) end)

      [cells |> Enum.join("  ") |> String.trim_trailing(), "\n"]
    end
  end

  defp render(entries, "json") do
    maps =
      for e <- entries do
        %{
          "name" => e.name,
          "folder" => e.folder,
          "built" => e.built && NaiveDateTime.to_iso8601(e.built),
          "webmap" => e.webmap
        }
      end

    [CanonicalJson.encode!(%{"maps" => maps}), "\n"]
  end

  defp time(nil), do: "-"
  defp time(at), do: at |> NaiveDateTime.truncate(:second) |> Calendar.strftime("%Y-%m-%d %H:%M")

  defp home(nil), do: "-"

  defp home(path) do
    case System.get_env("HOME") do
      "/" <> _ = home ->
        if String.starts_with?(path, String.trim_trailing(home, "/") <> "/"),
          do: "~" <> String.replace_prefix(path, String.trim_trailing(home, "/"), ""),
          else: path

      _ ->
        path
    end
  end

  @doc """
  Opens the web map of the configuration at `config`, of the map `name`
  (`nil` for a configuration given with `--config`), in the browser, or
  prints its path if `print` is true or no browser is found.
  """
  @spec open(Path.t(), String.t() | nil, boolean()) :: {:ok, iodata()} | {:error, Diagnostic.t()}
  def open(config, name, print) do
    with {:ok, loaded} <- load(config),
         {:ok, index} <- index(loaded, name) do
      if print, do: {:ok, [index, "\n"]}, else: launch(index)
    end
  end

  defp load(config) do
    case Config.load(config) do
      {:ok, loaded} -> {:ok, loaded}
      {:error, [diagnostic | _]} -> {:error, diagnostic}
    end
  end

  defp index(config, name) do
    run = if name, do: "sdmap run #{name}", else: "sdmap run --config #{config.path}"

    loc = %{"file" => config.path}

    case Enum.find(config.outputs, &(&1.type == "webmap")) do
      nil ->
        {:error, Diagnostic.error(:no_webmap, "the map has no output of type webmap", loc)}

      %{dir: dir} ->
        index = Path.join(dir, "index.html")

        if File.regular?(index),
          do: {:ok, index},
          else:
            {:error,
             Diagnostic.error(
               :not_built,
               "the web map is not built yet; #{run} builds it",
               Map.put(loc, "path", index)
             )}
    end
  end

  defp launch(index) do
    case browser() do
      nil ->
        IO.puts(:stderr, "note: found no browser to open it with; open it yourself")
        {:ok, [index, "\n"]}

      program ->
        case System.cmd(program, [index], stderr_to_stdout: true) do
          {_out, 0} ->
            {:ok, ""}

          {out, code} ->
            {:error,
             Diagnostic.error(
               :no_browser,
               "#{Path.basename(program)} could not open the web map (exit code #{code}): " <>
                 String.trim(out),
               %{"path" => index}
             )}
        end
    end
  end

  # $BROWSER may list several programs, separated by colons.
  defp browser do
    listed =
      System.get_env("BROWSER", "")
      |> String.split(":", trim: true)
      |> Enum.find_value(&System.find_executable/1)

    listed || System.find_executable(if mac?(), do: "open", else: "xdg-open")
  end

  defp mac?, do: match?({:unix, :darwin}, :os.type())
end
