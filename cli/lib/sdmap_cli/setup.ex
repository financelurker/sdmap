# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Setup do
  @moduledoc """
  `sdmap init` and `sdmap add`: the user configuration and the projects of
  SDMap (see `SdmapCli.Project`).

  `sdmap add [PATH]` makes the folder `PATH` (default: the current one) a
  project of SDMap. Its configuration comes from, in this order:

    1. `sdmap.json` in the folder, which it takes over; the snapshot, cache
       and output paths below `sdmap/`, the old defaults, are left out, so
       that these files go to the user's folders from now on,
    2. the sources that `--source TYPE:PATH` names,
    3. what the connectors find in the folder (`c:SdmapSdk.Connector.detect/1`),
       such as a Maven project or a built OTP release; each becomes a source
       whose id is the connector's type.

  The project's name is `--name`, or else the name that the configuration
  or the first source found gives, or the folder's name, made to fit:
  lowercase letters, digits and `-`. A name that another project has is an
  error that asks for `--name`. Without `sdmap.json`, the project gets the
  output `webmap`.

  `sdmap init --engine podman|docker|native` sets how the shell function
  of `shell/sdmap.sh` runs SDMap. Without `--engine`, in a terminal, it asks.
  """

  alias SdmapCli.{Dirs, Project}
  alias SdmapCore.Plugins
  alias SdmapSpec.CanonicalJson

  @engines ~w(podman docker native)

  @doc "The engines that `sdmap init` takes."
  @spec engines() :: [String.t()]
  def engines, do: @engines

  @doc """
  Runs `sdmap add` for the folder `path` (relative to `cwd`) with the
  parsed options. Returns the exit code and what goes to standard output.
  """
  @spec add(Path.t(), keyword(), [module()], Path.t()) :: {0 | 2, iodata()}
  def add(path, opts, plugins, cwd) do
    root = Path.expand(path, cwd)

    with :ok <- folder(root),
         {:ok, dirs} <- Dirs.current(),
         {:ok, user} <- user_config(dirs),
         :ok <- not_added(user, root),
         {:ok, doc, found} <- configuration(root, opts, Plugins.new(plugins)),
         {:ok, name} <- name(opts[:name], found, root),
         :ok <- free(user, name, dirs) do
      write(dirs, user, name, root, doc)

      {0,
       [
         "added project #{name}: #{root}\n",
         Enum.map(
           doc["sources"],
           &"  source #{&1["id"]}: #{&1["type"]} #{&1["options"]["path"]}\n"
         ),
         "  configuration: #{project_file(dirs, name)}\n",
         Enum.map(old_maps(doc), &"  note: #{&1}\n")
       ]}
    else
      {:error, message} -> {2, "error: #{message}\n"}
    end
  end

  @doc """
  Runs `sdmap init` with the engine `engine` (`nil`: ask, if `ask` can).
  `ask` reads the answer to a question, or is `nil` without a terminal.
  """
  @spec init(String.t() | nil, (String.t() -> String.t()) | nil) :: {0 | 2, iodata()}
  def init(engine, ask) do
    with {:ok, engine} <- engine(engine, ask),
         {:ok, dirs} <- Dirs.current(),
         {:ok, user} <- user_config(dirs) do
      write_user_config(dirs, Map.put(user, "engine", engine))
      {0, "engine: #{engine} (#{config_file(dirs)})\n"}
    else
      {:error, message} -> {2, "error: #{message}\n"}
    end
  end

  defp engine(engine, _ask) when engine in @engines, do: {:ok, engine}

  defp engine(nil, nil),
    do: {:error, "init needs --engine #{Enum.join(@engines, "|")} without a terminal"}

  defp engine(nil, ask) do
    default = default_engine()
    answer = ask.("Engine (#{Enum.join(@engines, ", ")}) [#{default}]: ") |> String.trim()
    engine(if(answer == "", do: default, else: answer), nil)
  end

  defp engine(other, _ask),
    do: {:error, "unknown engine #{other}; choose one of #{Enum.join(@engines, ", ")}"}

  # Podman if installed, else Docker, as the shell function chooses.
  defp default_engine do
    cond do
      System.find_executable("podman") -> "podman"
      System.find_executable("docker") -> "docker"
      true -> "native"
    end
  end

  defp folder(root) do
    if File.dir?(root), do: :ok, else: {:error, "#{root} is not a folder"}
  end

  # The user configuration as it is, once it is valid.
  defp user_config(dirs) do
    case Project.projects(dirs) do
      {:ok, _projects} ->
        case File.read(config_file(dirs)) do
          {:ok, source} -> {:ok, JSON.decode!(source)}
          {:error, _} -> {:ok, %{"config_version" => "0.1.0"}}
        end

      {:error, [diagnostic | _]} ->
        {:error, diagnostic.message}
    end
  end

  defp not_added(user, root) do
    case Enum.find(Map.get(user, "projects", []), &(&1["path"] == root)) do
      nil -> :ok
      project -> {:error, "#{root} is already the project #{project["name"]}"}
    end
  end

  # The configuration of the project, and the name it suggests.
  defp configuration(root, opts, plugins) do
    sdmap_json = Path.join(root, "sdmap.json")
    sources = Keyword.get_values(opts, :source)

    cond do
      File.regular?(sdmap_json) -> taken_over(sdmap_json)
      sources != [] -> named(sources, plugins)
      true -> detected(root, plugins)
    end
  end

  defp taken_over(file) do
    with {:ok, doc} <- decoded(file),
         :ok <- valid(doc, file) do
      doc =
        doc
        |> Map.reject(fn {key, value} -> key in ["snapshot", "cache"] and default?(value) end)
        |> Map.put("outputs", outputs(doc["outputs"]))

      {:ok, doc, doc["name"]}
    end
  end

  defp decoded(file) do
    case JSON.decode(File.read!(file)) do
      {:ok, doc} -> {:ok, doc}
      {:error, _} -> {:error, "#{file} is no JSON"}
    end
  end

  defp valid(doc, file) do
    case SdmapSpec.validate(:config, doc) do
      :ok -> :ok
      {:error, [{pointer, message} | _]} -> {:error, "#{file}: #{pointer} #{message}"}
    end
  end

  # A map that a source reads from the old place of another project's
  # outputs moves once that project is added too; this link would break.
  defp old_maps(doc) do
    for %{"type" => "sdmap", "options" => %{"path" => path}} = source <- doc["sources"],
        "sdmap" in Path.split(path) do
      "source #{source["id"]} reads #{path}, an output in the folder sdmap/ of a project; " <>
        "once that project is added, its outputs go to its data folder: change the path then"
    end
  end

  # The outputs without their old default paths; of two outputs of a type,
  # only one can do without a path, so both keep theirs.
  defp outputs(outputs) do
    unplaced = Enum.map(outputs, &unplaced/1)

    counts =
      unplaced |> Enum.reject(&Map.has_key?(&1, "path")) |> Enum.frequencies_by(& &1["type"])

    Enum.zip_with(unplaced, outputs, fn new, old ->
      if Map.get(counts, new["type"], 0) > 1, do: old, else: new
    end)
  end

  defp unplaced(%{"path" => path} = output) do
    if default?(path), do: Map.delete(output, "path"), else: output
  end

  defp unplaced(output), do: output

  defp default?(path), do: String.starts_with?(path, "sdmap/")

  defp named(sources, plugins) do
    parsed =
      for source <- sources do
        case String.split(source, ":", parts: 2) do
          [type, path] when path != "" ->
            {type, %{"path" => path}}

          _ ->
            {:error,
             "--source takes TYPE:PATH, a type of source and a path in the folder: #{source}"}
        end
      end

    with nil <- Enum.find(parsed, &match?({:error, _}, &1)),
         :ok <- known(parsed, plugins) do
      {:ok, document(parsed), nil}
    end
  end

  defp known(parsed, plugins) do
    Enum.find_value(parsed, :ok, fn {type, options} -> known(type, options, plugins) end)
  end

  defp known(type, options, plugins) do
    case Map.fetch(plugins.connectors, type) do
      :error ->
        types = plugins.connectors |> Map.keys() |> Enum.sort() |> Enum.join(", ")
        {:error, "no source type #{type}; the types are #{types}"}

      {:ok, connector} ->
        case connector.validate_options(options) do
          :ok -> nil
          {:error, [{_, message} | _]} -> {:error, "--source #{type}: #{message}"}
        end
    end
  end

  defp detected(root, plugins) do
    found =
      for {type, connector} <- Enum.sort(plugins.connectors),
          function_exported?(connector, :detect, 1),
          {:ok, detection} <- [connector.detect(root)],
          do: {type, detection}

    case found do
      [] ->
        {:error,
         "found no project in #{root} that SDMap reads by itself; name its sources " <>
           "with --source TYPE:PATH"}

      [{_, first} | _] ->
        {:ok, document(for({type, d} <- found, do: {type, d.options})), first.name}
    end
  end

  # A configuration with these sources, refreshed on each run, and a web map.
  defp document(sources) do
    counts = Enum.frequencies_by(sources, &elem(&1, 0))

    {sources, _} =
      Enum.map_reduce(sources, %{}, fn {type, options}, seen ->
        n = Map.get(seen, type, 0) + 1
        id = if counts[type] > 1, do: "#{type}-#{n}", else: type

        {%{"id" => id, "type" => type, "mode" => "refreshed", "options" => options},
         Map.put(seen, type, n)}
      end)

    %{
      "config_version" => "0.1.0",
      "sources" => sources,
      "outputs" => [%{"type" => "webmap"}]
    }
  end

  @name ~r/\A[a-z0-9][a-z0-9-]{0,63}\z/

  defp name(given, _found, _root) when is_binary(given) do
    if given =~ @name,
      do: {:ok, given},
      else: {:error, "--name takes lowercase letters, digits and -, at most 64: #{given}"}
  end

  defp name(nil, found, root) do
    case fitted(found || Path.basename(root)) do
      "" ->
        {:error, "cannot make a name of #{found || Path.basename(root)}; give one with --name"}

      name ->
        {:ok, name}
    end
  end

  defp fitted(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 64)
    |> String.trim_trailing("-")
  end

  defp free(user, name, dirs) do
    cond do
      project = Enum.find(Map.get(user, "projects", []), &(&1["name"] == name)) ->
        {:error,
         "the name #{name} is the project in #{project["path"]}; choose another with --name"}

      File.exists?(project_file(dirs, name)) ->
        {:error, "#{project_file(dirs, name)} exists already; choose another name with --name"}

      true ->
        :ok
    end
  end

  defp write(dirs, user, name, root, doc) do
    # Other maps reach the application under the name of its map, unless
    # the configuration says otherwise (see `services`), by each technology
    # whose namespace names a service.
    doc =
      doc
      |> Map.put_new("name", name)
      |> Map.put_new(
        "services",
        Map.new(SdmapSpec.Contract.service_technologies(), &{&1, [name]})
      )

    file = project_file(dirs, name)
    File.mkdir_p!(Path.dirname(file))
    write_atomically(file, CanonicalJson.encode!(doc) <> "\n")

    projects =
      [%{"name" => name, "path" => root} | Map.get(user, "projects", [])]
      |> Enum.sort_by(& &1["name"])

    write_user_config(dirs, Map.put(user, "projects", projects))
  end

  defp write_user_config(dirs, user) do
    File.mkdir_p!(dirs.config)
    write_atomically(config_file(dirs), CanonicalJson.encode!(user) <> "\n")
  end

  defp write_atomically(file, content) do
    tmp = file <> ".#{System.pid()}.tmp"
    File.write!(tmp, content)
    File.rename!(tmp, file)
  end

  defp project_file(dirs, name), do: Path.join([dirs.config, "projects", name <> ".json"])
  defp config_file(dirs), do: Path.join(dirs.config, "config.json")
end
