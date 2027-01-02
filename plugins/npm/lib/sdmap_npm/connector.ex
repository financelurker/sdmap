# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Connector do
  @moduledoc """
  Connector `npm`: delivers the sources of a JavaScript or TypeScript
  project, such as an Angular workspace.

  The items of the source are the files that say how the project is built
  (`package.json`, the lock file, `angular.json`, `nx.json`, `project.json`,
  `ng-package.json`, `tsconfig*.json`) and the code that belongs to no
  application or library, each with its path in the project as key. The
  item `projects.json` says what the connector found: each application and
  library with the name of its part.

  Each application and library is a part of type `npm` with its code:
  TypeScript, JavaScript and HTML below its source folder. A part is named
  after the project, with a digest of its folder where the name has
  characters that a part may not have.

  A folder without a `package.json` may hold the result of a build. Then the
  code comes out of its source maps, if they have it, as one part that is
  named after the folder.

  npm, its scripts and the build never run, and the network is never used.
  Installed packages (`node_modules`), hidden folders and the folders
  `dist`, `out-tsc` and `coverage` beside a `package.json` or
  `project.json` are not read, and no symbolic link is followed. What
  cannot be read is a warning.

  ## Options

    * `path` (required): the folder of the root `package.json`, relative to
      the configuration file
    * `configuration`: the configuration of the build that the map
      describes, as in `ng build --configuration`; by default the one that
      the build takes by itself

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is that of
  `SdmapSdk.Connector.revision/1`.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapJs.Json
  alias SdmapNpm.{Files, Lock, Projects, SourceMaps}
  alias SdmapSdk.{Acquisition, Connector, Diagnostic, Item, Options}
  alias SdmapSpec.CanonicalJson

  @found "projects.json"
  @max_file_size 16 * 1024 * 1024
  @max_lock_size 128 * 1024 * 1024
  @named 5

  @doc "The key of the item that says what the connector found."
  @spec projects_key() :: String.t()
  def projects_key, do: "sdmap:" <> @found

  @impl true
  def type, do: "npm"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    {configuration, others} = Map.split(options, ["configuration"])

    case {configuration, Options.check_path(others, "npm connector")} do
      {%{"configuration" => c}, result} when not is_binary(c) or c == "" ->
        {:error, [{"/configuration", "must be a non-empty string"} | errors(result)]}

      {_, result} ->
        result
    end
  end

  defp errors(:ok), do: []
  defp errors({:error, errors}), do: errors

  @doc """
  An npm project: `package.json` in the folder with a build of its own, named by its
  `name`. The source reads the whole project from the folder (`path` `.`).
  """
  @impl true
  def detect(root) do
    with {:ok, content} <- read(root, "package.json", @max_file_size),
         {:ok, object} <- Json.object(content),
         true <- Enum.any?(~w(angular.json .angular.json nx.json), &file?(root, &1)) do
      name = if is_binary(object["name"]) and object["name"] != "", do: object["name"]
      {:ok, %{name: name || Path.basename(root), options: %{"path" => "."}}}
    else
      _ -> :none
    end
  end

  defp file?(root, path), do: match?({:ok, _}, Connector.regular_file(root, path))

  @impl true
  def acquire(source) do
    path = source.options["path"]
    root = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}

    with {:ok, acquisition} <- project(root, path, source, loc),
         revision = Connector.revision(acquisition),
         :ok <- Connector.check_revision(source, revision, "project", loc),
         do: {:ok, acquisition}
  end

  defp project(root, path, source, loc) do
    case read(root, "package.json", @max_file_size) do
      {:ok, _} -> {:ok, sources(root, path, source, loc)}
      {:error, :enoent} -> built(root, path, source, loc)
      {:error, reason} -> {:error, no_project("#{reason(reason)}", loc)}
    end
  end

  defp no_project(reason, loc) do
    message = "cannot read the project's package.json: #{reason}"
    Diagnostic.error(:not_an_npm_project, message, loc)
  end

  defp sources(root, path, source, loc) do
    found = Files.walk(root)
    {small, large} = Enum.split_with(found.files, fn {_, size} -> size <= @max_file_size end)
    paths = for {path, _} <- small, do: path

    {projects, problems} =
      Projects.find(paths, &read(root, &1, @max_file_size), source.options["configuration"])

    parts = named(projects)
    {lock, unread} = lock(root)
    {code, other} = Enum.split_with(paths, &Files.code?/1)
    folders = Map.new(parts, fn {name, project} -> {project.source_root, name} end)
    owned = Enum.group_by(code, &owner(&1, folders))
    shared = owned |> Map.get(nil, []) |> Enum.reject(&(Path.extname(&1) == ".html"))

    {items, failed} = items(lock ++ other ++ shared, root, path)

    {parts, failed} =
      Enum.map_reduce(parts, failed, fn {name, _}, failed ->
        {items, more} = items(Map.get(owned, name, []), root, path)
        {%{name: name, type: "npm", items: items}, more ++ failed}
      end)

    %Acquisition{
      items: [found_item(named(projects), source, path) | items],
      parts: parts,
      diagnostics:
        Enum.map(problems, &problem(&1, loc)) ++
          left_out(:symlink, found.links, "symbolic links are not read", loc) ++
          left_out(:too_large, for({p, _} <- large, do: p), "files are too large", loc) ++
          left_out(:unreadable, Enum.sort(failed), "files cannot be read", loc) ++
          unread(unread, loc) ++ cut(found.cut, loc)
    }
  end

  ## Source maps

  # A folder without a package.json may hold the result of a build.
  defp built(root, path, source, loc) do
    found = Files.walk(root, &(Path.extname(&1) == ".map"))

    {texts, unread} =
      Enum.reduce(found.files, {%{}, []}, fn {file, size}, {texts, unread} ->
        with true <- size <= @max_lock_size,
             {:ok, content} <- read(root, file, @max_lock_size),
             {:ok, sources} <- SourceMaps.sources(content) do
          {Map.merge(Map.new(sources), texts), unread}
        else
          _ -> {texts, [file | unread]}
        end
      end)

    if texts == %{} do
      {:error, no_project("it does not exist, and no source map in the folder has code", loc)}
    else
      name = root |> Path.basename()
      project = Projects.built(name)
      [{part, _}] = parts = named([project])
      items = for {key, text} <- Enum.sort(texts), do: text_item(key, text, path)

      {:ok,
       %Acquisition{
         items: [found_item(parts, source, path)],
         parts: [%{name: part, type: "npm", items: items}],
         diagnostics:
           [
             Diagnostic.warning(
               :from_source_maps,
               "the code comes from the source maps of a build; its packages are unknown",
               loc
             )
           ] ++
             left_out(:unreadable, Enum.sort(unread), "source maps cannot be read", loc) ++
             cut(found.cut, loc)
       }}
    end
  end

  defp text_item(key, text, origin) do
    %Item{
      key: key,
      content: {:binary, text},
      origin: origin,
      revision: "sha256:" <> SdmapSpec.Id.digest(text)
    }
  end

  defp read(root, path, max) do
    with {:ok, size} <- Connector.regular_file(root, path) do
      if size <= max, do: File.read(Path.join(root, path)), else: {:error, :too_large}
    end
  end

  defp reason(:symlink), do: "it is or lies behind a symbolic link, which is not read"
  defp reason(:too_large), do: "it is too large"
  defp reason(:not_a_file), do: "it is not a file"
  defp reason(reason), do: to_string(:file.format_error(reason))

  # The first lock file there is, or why there is none.
  defp lock(root) do
    Enum.reduce_while(Lock.files(), {[], :missing}, fn file, none ->
      case Connector.regular_file(root, file) do
        {:ok, size} when size <= @max_lock_size -> {:halt, {[file], nil}}
        {:ok, _} -> {:halt, {[], {file, :too_large}}}
        {:error, :enoent} -> {:cont, none}
        {:error, reason} -> {:halt, {[], {file, reason}}}
      end
    end)
  end

  ## Parts

  # A package name such as `@demo/lib` is no name of a part.
  defp named(projects) do
    for project <- projects do
      name = String.replace(project.name, ~r/[^A-Za-z0-9._-]+/, "-") |> String.slice(0, 100)

      digest =
        (project.name <> "\n" <> project.root) |> SdmapSpec.Id.digest() |> String.slice(0, 8)

      {if(name == project.name, do: name, else: "#{String.trim(name, "-")}-#{digest}"), project}
    end
  end

  # The project with the deepest source folder that holds the file.
  defp owner(path, folders) do
    path
    |> Stream.iterate(&Path.dirname/1)
    |> Enum.find_value(fn
      "." -> {:found, folders[""]}
      folder -> if name = folders[folder], do: {:found, name}
    end)
    |> elem(1)
  end

  defp items(paths, root, origin) do
    {items, failed} =
      paths
      |> Enum.map(&{&1, Connector.file_item(Path.join(root, &1), &1, Path.join(origin, &1))})
      |> Enum.split_with(&match?({_, {:ok, _}}, &1))

    {for({_, {:ok, item}} <- items, do: item), for({path, _} <- failed, do: path)}
  end

  defp found_item(parts, source, path) do
    json =
      CanonicalJson.encode!(%{
        "configuration" => source.options["configuration"],
        "projects" =>
          for {name, project} <- parts do
            project |> Map.new(fn {k, v} -> {to_string(k), v} end) |> Map.put("part", name)
          end
      })

    text_item(projects_key(), json, path)
  end

  ## Warnings

  defp problem({:invalid, file}, loc),
    do: Diagnostic.warning(:invalid_file, "#{file} cannot be read as JSON and is left out", loc)

  defp problem({:not_built, name}, loc),
    do: Diagnostic.warning(:not_built, "the project #{name} has no build and is left out", loc)

  defp problem({:unknown_configuration, name, configuration}, loc) do
    message = "the build of #{name} has no configuration #{configuration}"
    Diagnostic.warning(:unknown_configuration, message, loc)
  end

  defp left_out(_code, [], _what, _loc), do: []

  defp left_out(code, paths, what, loc) do
    {named, more} = Enum.split(paths, @named)
    more = if more == [], do: "", else: " and #{length(more)} more"
    [Diagnostic.warning(code, "#{what} and left out: #{Enum.join(named, ", ")}#{more}", loc)]
  end

  defp unread(nil, _loc), do: []

  defp unread(:missing, loc) do
    message =
      "the project has no lock file (#{Enum.join(Lock.files(), ", ")}), so the versions of its " <>
        "packages and what they need are unknown"

    [Diagnostic.warning(:missing_lock_file, message, loc)]
  end

  defp unread({file, reason}, loc),
    do: [Diagnostic.warning(:unreadable, "#{file} is left out: #{reason(reason)}", loc)]

  defp cut(false, _loc), do: []

  defp cut(true, loc) do
    message = "the folder has more files or deeper folders than are read; the rest is left out"
    [Diagnostic.warning(:limit_exceeded, message, loc)]
  end
end
