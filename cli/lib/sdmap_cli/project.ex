# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Project do
  @moduledoc """
  Which project a command works on, and where its files are.

  A project of SDMap has its configuration in `projects/<name>.json` of the
  configuration folder (`SdmapCli.Dirs`), and its folder in `config.json`
  there (the user configuration of the specification):

      {"config_version": "0.1.0",
       "projects": [{"name": "shop", "path": "/home/dev/src/shop"}]}

  Paths in its configuration are relative to that folder, and SDMap keeps
  its files in folders of the user (see `locations/1`).

  A command finds its configuration in this order (`config_path/2`):

    1. the file that `--config` names,
    2. the project whose folder holds the current folder, the innermost one
       if they nest,
    3. `sdmap.json` in the current folder or the nearest one above it.

  A configuration found by `--config` or as `sdmap.json` keeps everything
  relative to its own folder, as before.
  """

  alias SdmapCli.Dirs
  alias SdmapSdk.Diagnostic

  @typedoc "A project of SDMap: its name and its folder."
  @type project :: %{name: String.t(), path: Path.t()}

  @doc """
  The path of the configuration to use in the folder `cwd`, with
  `config` the value of `--config`, if given.
  """
  @spec config_path(Path.t() | nil, Path.t()) :: {:ok, Path.t()} | {:error, Diagnostic.t()}
  def config_path(config, _cwd) when is_binary(config), do: {:ok, Path.expand(config)}

  def config_path(nil, cwd) do
    cwd = Path.expand(cwd)

    with :none <- added(cwd),
         :none <- nearest(cwd, "sdmap.json") do
      {:error,
       Diagnostic.error(
         :no_project,
         "no project of SDMap holds this folder, and there is no sdmap.json here or " <>
           "above; name a configuration with --config",
         %{"folder" => cwd}
       )}
    end
  end

  @doc """
  The locations of the configuration at `path` (see `SdmapCore.Config`):
  for the configuration of a project of SDMap, its folder and the folders
  SDMap keeps for it; for any other configuration, none. The core calls it
  to load a configuration.
  """
  @spec locations(Path.t()) :: {:ok, SdmapCore.Config.locations()} | {:error, [Diagnostic.t()]}
  def locations(path) do
    with {:ok, dirs} <- Dirs.current(),
         true <- Path.dirname(path) == projects_dir(dirs),
         name = Path.basename(path, ".json"),
         {:ok, projects} <- projects(dirs) do
      case Enum.find(projects, &(&1.name == name)) do
        nil ->
          {:error,
           [
             Diagnostic.error(
               :unknown_project,
               "the project #{name} has no folder in #{config_file(dirs)}",
               %{"file" => path}
             )
           ]}

        project ->
          {:ok, project_locations(dirs, project)}
      end
    else
      {:error, [%Diagnostic{} | _]} = error -> error
      _not_a_project -> {:ok, %{}}
    end
  end

  @doc "The locations of a project of SDMap in the folders `dirs`."
  @spec project_locations(Dirs.t(), project()) :: SdmapCore.Config.locations()
  def project_locations(dirs, %{name: name, path: path}) do
    %{
      root: path,
      snapshot: Path.join([dirs.state, name, "snapshot"]),
      cache: Path.join(dirs.cache, name),
      data: Path.join(dirs.data, name),
      state: Path.join(dirs.log, name),
      runtime: Path.join(dirs.runtime, name)
    }
  end

  @doc "The projects of SDMap in the folders `dirs`, from the user configuration."
  @spec projects(Dirs.t()) :: {:ok, [project()]} | {:error, [Diagnostic.t()]}
  def projects(dirs) do
    file = config_file(dirs)
    loc = %{"file" => file}

    with {:ok, source} <- read(file),
         {:ok, doc} <- decode(source, loc),
         :ok <- validate(doc, loc) do
      {:ok, for(p <- Map.get(doc, "projects", []), do: %{name: p["name"], path: p["path"]})}
    end
  end

  defp read(file) do
    case File.read(file) do
      {:ok, source} ->
        {:ok, source}

      {:error, :enoent} ->
        {:ok, ~s({"config_version": "0.1.0"})}

      {:error, reason} ->
        {:error,
         [
           Diagnostic.error(
             :unreadable_config,
             "cannot read the user configuration: #{:file.format_error(reason)}",
             %{"file" => file}
           )
         ]}
    end
  end

  defp decode(source, loc) do
    case JSON.decode(source) do
      {:ok, doc} ->
        {:ok, doc}

      {:error, _} ->
        {:error,
         [Diagnostic.error(:invalid_config, "the user configuration is not valid JSON", loc)]}
    end
  end

  defp validate(doc, loc) do
    case SdmapSpec.validate(:user_config, doc) do
      :ok ->
        :ok

      {:error, errors} ->
        {:error,
         for {pointer, message} <- errors do
           Diagnostic.error(
             :invalid_config,
             "user configuration #{pointer}: #{message}",
             Map.put(loc, "pointer", pointer)
           )
         end}
    end
  end

  # The innermost project whose folder is `cwd` or holds it.
  defp added(cwd) do
    with {:ok, dirs} <- Dirs.current(),
         {:ok, projects} <- projects(dirs),
         [_ | _] = holding <- Enum.filter(projects, &within?(cwd, &1.path)) do
      project = Enum.max_by(holding, &String.length(&1.path))
      {:ok, Path.join(projects_dir(dirs), project.name <> ".json")}
    else
      {:error, [%Diagnostic{} = diagnostic | _]} -> {:error, diagnostic}
      _none -> :none
    end
  end

  defp nearest(dir, name) do
    file = Path.join(dir, name)

    cond do
      File.regular?(file) -> {:ok, file}
      Path.dirname(dir) == dir -> :none
      true -> nearest(Path.dirname(dir), name)
    end
  end

  defp within?(dir, root),
    do: dir == root or String.starts_with?(dir, String.trim_trailing(root, "/") <> "/")

  defp projects_dir(dirs), do: Path.join(dirs.config, "projects")
  defp config_file(dirs), do: Path.join(dirs.config, "config.json")
end
