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

  `acquire`, `build`, `run` and `clean` work on the maps they name, or on
  all with `--all` (`named/1`, `all/0`); `query`, `diagram` and `server`
  on the project whose folder holds the current folder, the innermost one
  if they nest (`config_path/2`). `--config FILE` takes a configuration
  file instead, whose paths and files stay relative to its own folder.
  `sdmap.json` is no longer looked for: `sdmap add` takes it over.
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

    with :none <- added(cwd) do
      case nearest(cwd, "sdmap.json") do
        {:ok, file} ->
          {:error,
           Diagnostic.error(
             :not_added,
             "SDMap no longer reads sdmap.json by itself; sdmap add #{Path.dirname(file)} " <>
               "makes its folder a project of SDMap, or name it with --config",
             %{"file" => file}
           )}

        :none ->
          {:error,
           Diagnostic.error(
             :no_project,
             "no project of SDMap holds this folder; sdmap ls lists them, sdmap add adds " <>
               "this one, or name a configuration with --config",
             %{"folder" => cwd}
           )}
      end
    end
  end

  @typedoc "A map to work on: its name (none for `--config`) and its configuration file."
  @type target :: {String.t() | nil, Path.t()}

  @doc """
  The maps called `names`, in that order, each once; an unknown name is an
  error that lists the known ones.
  """
  @spec named([String.t()]) :: {:ok, [target()]} | {:error, Diagnostic.t()}
  def named(names) do
    with {:ok, dirs, projects} <- current() do
      known = MapSet.new(projects, & &1.name)

      case Enum.reject(names, &MapSet.member?(known, &1)) do
        [] ->
          {:ok, for(name <- Enum.uniq(names), do: {name, project_file(dirs, name)})}

        [unknown | _] ->
          {:error,
           Diagnostic.error(
             :unknown_map,
             "no map is called #{unknown}; " <> known_maps(projects),
             %{"map" => unknown}
           )}
      end
    end
  end

  @doc "All maps, sorted by name."
  @spec all() :: {:ok, [target()]} | {:error, Diagnostic.t()}
  def all do
    with {:ok, dirs, projects} <- current() do
      {:ok, for(p <- Enum.sort_by(projects, & &1.name), do: {p.name, project_file(dirs, p.name)})}
    end
  end

  @doc "The projects of SDMap of the current user, sorted by name."
  @spec list() :: {:ok, [project()]} | {:error, Diagnostic.t()}
  def list do
    with {:ok, _dirs, projects} <- current(), do: {:ok, Enum.sort_by(projects, & &1.name)}
  end

  defp current do
    with {:ok, dirs} <- dirs(),
         {:ok, projects} <- first_error(projects(dirs)),
         do: {:ok, dirs, projects}
  end

  defp dirs do
    case Dirs.current() do
      {:ok, dirs} -> {:ok, dirs}
      {:error, message} -> {:error, Diagnostic.error(:no_folders, message, %{})}
    end
  end

  defp first_error({:error, [diagnostic | _]}), do: {:error, diagnostic}
  defp first_error(ok), do: ok

  defp known_maps([]), do: "there are none yet; sdmap add adds one"

  defp known_maps(projects),
    do: "the maps are " <> (projects |> Enum.map(& &1.name) |> Enum.sort() |> Enum.join(", "))

  @doc """
  The name of the project of SDMap whose configuration is at `path`, or
  `nil` for any other configuration (one given with `--config`).
  """
  @spec name_of(Path.t() | nil) :: String.t() | nil
  def name_of(nil), do: nil

  def name_of(path) do
    with {:ok, dirs} <- Dirs.current(),
         true <- Path.dirname(path) == projects_dir(dirs) do
      Path.basename(path, ".json")
    else
      _other -> nil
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
      {:ok, project_file(dirs, project.name)}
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
  defp project_file(dirs, name), do: Path.join(projects_dir(dirs), name <> ".json")
  defp config_file(dirs), do: Path.join(dirs.config, "config.json")
end
