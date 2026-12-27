# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer.Connector do
  @moduledoc """
  Connector `maven`: delivers the POMs of a Maven project and the artifacts
  its modules were built into.

  The items of the source are the POMs of all modules, and of their parents
  in the project, with their path in the project as key. Parents and
  imported BOMs that are not in the project come from the local Maven
  repository, with the key `repository:<group>:<artifact>:<version>`. The
  item `modules.json` says what the connector found: the `profiles` it
  applied and the `parts`, the name of each module's part by the path of
  its POM.

  Each module that builds an artifact (every packaging but `pom`) is a part:

    * of type `jar` with the item `artifact`, if the artifact is in the
      module's build folder, as `mvn package` leaves it there: the file
      with the module's `finalName`, or else the only JAR, WAR or EAR whose
      `pom.properties` name the module
    * of type `maven` without items if it is not there

  A part is named after the module's `artifactId`, with a digest of the path
  of its POM if two modules share it.

  Maven never runs and the network is never used. Outside the project
  folder, only POMs of the local repository are read, and in neither a
  symbolic link is followed. What cannot be read, apart from the root POM,
  is a warning.

  ## Options

    * `path` (required): the folder of the root `pom.xml`, relative to the
      configuration file
    * `profiles`: the ids of the Maven profiles the project is built with,
      as in `mvn -P`; profiles that are active by default need not be named
    * `repository`: the local Maven repository, relative to the
      configuration file if it is neither absolute nor begins with `~/`;
      by default `~/.m2/repository`. Maven's `settings.xml` is not read

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key; the key of a
  part's item begins with the name of the part and a `/`.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapJavaArchive.{Properties, Zip}
  alias SdmapMaven.Project
  alias SdmapSdk.{Acquisition, Diagnostic, Item}
  alias SdmapSpec.CanonicalJson

  @modules "modules.json"
  @max_pom_size 4 * 1024 * 1024
  @max_candidates 50
  @named_poms 5
  @repository "~/.m2/repository"
  @coordinate ~r/\A[A-Za-z0-9_-][A-Za-z0-9._-]{0,199}\z/
  @other_artifacts ~r/-(sources|javadoc|tests|test-sources|test-javadoc)\.[a-z]+\z/

  @doc "The key of the item that says what the connector found."
  @spec modules_key() :: String.t()
  def modules_key, do: @modules

  @doc "The key of the item with a POM of the repository."
  @spec repository_key(Project.coordinates()) :: String.t()
  def repository_key({group, artifact, version}), do: "repository:#{group}:#{artifact}:#{version}"

  @impl true
  def type, do: "maven"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    missing = if Map.has_key?(options, "path"), do: [], else: [{"", "is missing the member path"}]

    case missing ++ Enum.flat_map(Enum.sort(options), &option_error/1) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp option_error({"path", path}) when is_binary(path) and path != "" do
    if Path.type(path) == :relative and ".." not in Path.split(path),
      do: [],
      else: [{"/path", "must be a relative path without .. segments"}]
  end

  defp option_error({"path", _}), do: [{"/path", "must be a non-empty string"}]

  defp option_error({"profiles", profiles}) do
    if is_list(profiles) and Enum.all?(profiles, &(is_binary(&1) and &1 != "")),
      do: [],
      else: [{"/profiles", "must be a list of non-empty strings"}]
  end

  defp option_error({"repository", path}) when is_binary(path) and path != "", do: []
  defp option_error({"repository", _}), do: [{"/repository", "must be a non-empty string"}]
  defp option_error({key, _}), do: [{"/" <> key, "is not an option of the maven connector"}]

  @doc """
  A Maven project: `pom.xml` in the folder, named by its `artifactId`. The
  source reads the whole project from the folder (`path` `.`).
  """
  @impl true
  def detect(root) do
    with {:ok, bytes} <- read_pom(root, "pom.xml"),
         {:ok, %{artifact: artifact}} when is_binary(artifact) and artifact != "" <-
           SdmapMaven.Pom.parse(bytes) do
      {:ok, %{name: artifact, options: %{"path" => "."}}}
    else
      _ -> :none
    end
  end

  @impl true
  def acquire(source) do
    path = source.options["path"]
    root = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}
    asked = source.options |> Map.get("profiles", []) |> Enum.uniq() |> Enum.sort()
    repository = Map.get(source.options, "repository", @repository)
    repository_root = Path.expand(repository, source.base_dir)

    project =
      Project.load(&read_pom(root, &1),
        profiles: asked,
        repository: &read_repository(repository_root, &1)
      )

    from_repository =
      for coordinates <- project.repository,
          do: {repository_key(coordinates), repository_path(coordinates)}

    with :ok <- root_pom(project, loc),
         {:ok, parts, warnings} <- parts(project, root, path, loc),
         {:ok, poms} <- items(Enum.map(project.poms, &{&1, &1}), root, path, loc),
         {:ok, more} <- items(from_repository, repository_root, repository, loc) do
      acquisition = %Acquisition{
        items: [modules_item(asked, parts, path) | poms ++ more],
        parts: Enum.map(parts, &Map.delete(&1, :pom)),
        diagnostics:
          problems(project, repository, loc) ++ unknown_profiles(project, asked, loc) ++ warnings
      }

      check_revision(source, acquisition, loc)
    end
  end

  defp root_pom(project, loc) do
    case List.keyfind(project.problems, "pom.xml", 0) do
      nil ->
        :ok

      {_, reason} ->
        {:error,
         Diagnostic.error(
           :not_a_maven_project,
           "cannot read the project's pom.xml: #{reason(reason)}",
           loc
         )}
    end
  end

  defp problems(project, repository, loc) do
    {missing, unreadable} =
      Enum.split_with(project.problems, &(elem(&1, 1) == :not_in_repository))

    for({pom, reason} <- unreadable) do
      Diagnostic.warning(:unreadable_pom, "#{pom} is left out: #{reason(reason)}", loc)
    end ++ missing(Enum.map(missing, &elem(&1, 0)), repository, loc)
  end

  defp missing([], _repository, _loc), do: []

  defp missing(poms, repository, loc) do
    {named, more} = Enum.split(poms, @named_poms)
    more = if more == [], do: "", else: " and #{length(more)} more"

    message =
      "the local repository #{repository} does not have the POMs #{Enum.join(named, ", ")}#{more}; what " <>
        "they say, such as versions and further dependencies, is unknown. Building the project " <>
        "with Maven puts them there"

    [Diagnostic.warning(:missing_pom, message, loc)]
  end

  defp unknown_profiles(project, asked, loc) do
    known = for m <- project.modules, p <- m.profiles, into: MapSet.new(), do: p.id

    for id <- asked, id not in known do
      Diagnostic.warning(:unknown_profile, "no POM of the project has the profile #{id}", loc)
    end
  end

  defp reason(:outside), do: "it is not in the project folder"
  defp reason(:symlink), do: "it is or lies behind a symbolic link, which is not read"
  defp reason(:too_large), do: "it is larger than #{div(@max_pom_size, 1024 * 1024)} MiB"
  defp reason(:enoent), do: "it does not exist"
  defp reason(:not_a_pom), do: "it is not a POM"
  defp reason(reason) when is_atom(reason), do: reason |> to_string() |> String.replace("_", " ")
  defp reason(reason), do: inspect(reason)

  ## Files

  defp read_pom(root, key) do
    with {:ok, size} <- regular(root, key) do
      if size > @max_pom_size, do: {:error, :too_large}, else: File.read(Path.join(root, key))
    end
  end

  defp read_repository(root, coordinates) do
    if Enum.all?(Tuple.to_list(coordinates), &(&1 =~ @coordinate)) do
      with {:error, :enoent} <- read_pom(root, repository_path(coordinates)),
           do: {:error, :not_in_repository}
    else
      {:error, :invalid_coordinates}
    end
  end

  defp repository_path({group, artifact, version}) do
    Path.join([String.replace(group, ".", "/"), artifact, version, "#{artifact}-#{version}.pom"])
  end

  # The size of a regular file that no symbolic link below the root leads to.
  defp regular(root, key) do
    key
    |> Path.split()
    |> Enum.scan(&Path.join(&2, &1))
    |> Enum.reduce_while({:error, :enoent}, fn path, _ ->
      case File.lstat(Path.join(root, path)) do
        {:ok, %File.Stat{type: :symlink}} -> {:halt, {:error, :symlink}}
        {:ok, %File.Stat{type: :regular, size: size}} -> {:cont, {:ok, size}}
        {:ok, _} -> {:cont, {:error, :not_a_file}}
        error -> {:halt, error}
      end
    end)
  end

  defp items(files, root, path, loc) do
    Enum.reduce_while(files, {:ok, []}, fn {key, file}, {:ok, acc} ->
      case digest(Path.join(root, file)) do
        {:ok, digest} ->
          item = %Item{
            key: key,
            content: {:file, Path.join(root, file)},
            origin: Path.join(path, file),
            revision: "sha256:" <> digest
          }

          {:cont, {:ok, acc ++ [item]}}

        {:error, reason} ->
          message = "cannot read #{file}: #{:file.format_error(reason)}"
          {:halt, {:error, Diagnostic.error(:unreadable, message, loc)}}
      end
    end)
  end

  defp digest(file) do
    hash =
      file
      |> File.stream!(65_536)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    {:ok, Base.encode16(hash, case: :lower)}
  rescue
    e in File.Error -> {:error, e.reason}
  end

  defp modules_item(asked, parts, path) do
    json =
      CanonicalJson.encode!(%{
        "profiles" => asked,
        "parts" => Map.new(parts, &{&1.pom, &1.name})
      })

    %Item{
      key: @modules,
      content: {:binary, json},
      origin: path,
      revision: "sha256:" <> SdmapSpec.Id.digest(json)
    }
  end

  ## Parts

  defp parts(project, root, path, loc) do
    modules = Enum.reject(project.modules, &(&1.packaging == "pom"))
    count = Enum.frequencies_by(modules, &name/1)

    Enum.reduce_while(modules, {:ok, [], []}, fn module, {:ok, parts, warnings} ->
      name = name(module)
      name = if count[name] > 1, do: name <> "-" <> short_digest(module.pom), else: name
      {file, found} = artifact(module, root, loc)

      case part(name, module.pom, file, &items(&1, root, path, loc)) do
        {:ok, part} -> {:cont, {:ok, parts ++ [part], warnings ++ found}}
        error -> {:halt, error}
      end
    end)
  end

  defp part(name, pom, nil, _items),
    do: {:ok, %{name: name, type: "maven", items: [], pom: pom}}

  defp part(name, pom, file, items) do
    with {:ok, items} <- items.([{"artifact", file}]),
         do: {:ok, %{name: name, type: "jar", items: items, pom: pom}}
  end

  defp name(module) do
    (module.artifact || Path.basename(Path.dirname(module.pom)))
    |> String.replace(~r/[^A-Za-z0-9._-]/, "-")
    |> String.slice(0, 100)
  end

  defp short_digest(text), do: text |> SdmapSpec.Id.digest() |> String.slice(0, 8)

  # The file a module was built into, or nil, and warnings.
  defp artifact(%{directory: nil}, _root, _loc), do: {nil, []}

  defp artifact(module, root, loc) do
    extension = if module.packaging in ["war", "ear"], do: "." <> module.packaging, else: ".jar"
    file = module.final_name && Project.inside(module.directory, module.final_name <> extension)

    if file not in [nil, :outside] and match?({:ok, _}, regular(root, file)),
      do: {file, []},
      else: root |> candidates(module, extension) |> only(module, loc)
  end

  defp only([], _module, _loc), do: {nil, []}
  defp only([file], _module, _loc), do: {file, []}

  defp only(files, module, loc) do
    message =
      "#{module.pom} was built into several files, so none is read: #{Enum.join(files, ", ")}"

    {nil, [Diagnostic.warning(:ambiguous_artifact, message, loc)]}
  end

  # The archives in the build folder whose pom.properties name the module.
  defp candidates(root, module, extension) do
    case File.ls(Path.join(root, module.directory)) do
      {:ok, names} ->
        names
        |> Enum.filter(&(String.ends_with?(&1, extension) and not (&1 =~ @other_artifacts)))
        |> Enum.sort()
        |> Enum.take(@max_candidates)
        |> Enum.map(&Path.join(module.directory, &1))
        |> Enum.filter(&(match?({:ok, _}, regular(root, &1)) and names?(root, &1, module)))

      _ ->
        []
    end
  end

  defp names?(root, file, %{group: group, artifact: artifact} = module)
       when is_binary(group) and is_binary(artifact) do
    entry = "META-INF/maven/#{group}/#{artifact}/pom.properties"

    with {:ok, bytes} <- File.read(Path.join(root, file)),
         {:ok, entries, _} <- Zip.entries(bytes),
         %{} = entry <- Enum.find(entries, &(&1.name == entry)),
         {:ok, properties} <- Zip.read(bytes, entry) do
      module.version in [nil, Properties.parse_properties(properties)["version"]]
    else
      _ -> false
    end
  end

  defp names?(_root, _file, _module), do: false

  ## Revision

  defp check_revision(%{mode: :pinned, revision: pinned}, acquisition, loc) do
    revision = revision(acquisition)

    if pinned == revision,
      do: {:ok, acquisition},
      else:
        {:error,
         Diagnostic.error(
           :revision_mismatch,
           "the project does not match the pinned revision (it is #{revision})",
           loc
         )}
  end

  defp check_revision(_source, acquisition, _loc), do: {:ok, acquisition}

  @doc "The revision of a project (see the module documentation)."
  @spec revision(Acquisition.t()) :: String.t()
  def revision(acquisition) do
    parts = for p <- acquisition.parts, i <- p.items, do: {"#{p.name}/#{i.key}", i.revision}

    lines =
      for {key, "sha256:" <> digest} <-
            Enum.sort(parts ++ Enum.map(acquisition.items, &{&1.key, &1.revision})),
          do: [digest, " ", key, "\n"]

    "sha256:" <> SdmapSpec.Id.digest(lines)
  end
end
