# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSourceCode.Connector do
  @moduledoc """
  Connector `source_code`: delivers the source files of a project folder.

  Each file is an item whose key is its path in the folder. Only files with
  the extension of a language that an analyzer reads the source of are
  delivered, `.ex` and `.erl`, and the files that describe a project and
  its libraries: `mix.exs`, `mix.lock`, `rebar.config`, `rebar.lock`,
  `hex_metadata.config` and `*.app.src`.

  Folders with what others wrote or a build made are left out at any depth:
  `_build`, `deps` and `node_modules`, and those whose name begins with
  `.`. Only what describes each library that Mix fetched to `deps` or Rebar
  to `_build/<profile>/lib` is delivered, because it names the licenses. A
  symbolic link is not followed, so that nothing outside the folder is
  read.

  At most #{10_000} files of at most #{4} MiB each are read. A larger file
  is left out with the warning `large_file`, and the files beyond the first
  #{10_000} with the warning `file_limit`: first come those that describe
  the project and its libraries, then the others, each by key.

  ## Options

    * `path` (required): the project folder, relative to the configuration
      file

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapSdk.{Acquisition, Connector, Diagnostic, Options}

  @extensions [".ex", ".erl"]
  @described ["mix.exs", "mix.lock", "rebar.config", "rebar.lock", "hex_metadata.config"]
  @skipped ["_build", "deps", "node_modules"]
  @max_files 10_000
  @max_file_size 4 * 1024 * 1024
  @max_depth 32

  # The files that say a folder is a project of one of the languages.
  @projects ["mix.exs", "rebar.config"]

  @impl true
  def type, do: "source_code"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options), do: Options.check_path(options, "source_code connector")

  @doc """
  The folder itself, if it is a project (`mix.exs` or `rebar.config`) that
  has a release in `_build`: its source adds to what was built and is no map
  of its own.
  """
  @impl true
  def detect(root) do
    if Enum.any?(@projects, &match?({:ok, _}, Connector.regular_file(root, &1))) and
         released?(Path.join(root, "_build")),
       do: {:ok, %{name: Path.basename(root), options: %{"path" => "."}}},
       else: :none
  end

  defp released?(build) do
    with true <- folder?(build),
         {:ok, environments} <- File.ls(build) do
      Enum.any?(environments, fn environment ->
        dir = Path.join(build, environment)
        folder?(dir) and folder?(Path.join(dir, "rel"))
      end)
    else
      _ -> false
    end
  end

  defp folder?(path), do: match?({:ok, %File.Stat{type: :directory}}, File.lstat(path))

  @impl true
  def acquire(source) do
    path = source.options["path"]
    root = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}

    with :ok <- folder(root, loc),
         files = files(root, "", @max_depth) ++ libraries(root),
         {items, warnings} = items(files, root, path, loc),
         :ok <- Connector.check_revision(source, Connector.revision(items), "source code", loc) do
      {:ok, %Acquisition{items: items, diagnostics: warnings}}
    end
  end

  defp folder(root, loc) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :directory}} ->
        :ok

      {:ok, _} ->
        {:error, Diagnostic.error(:not_a_folder, "the path is not a folder", loc)}

      {:error, reason} ->
        message = "cannot read the folder: #{:file.format_error(reason)}"
        {:error, Diagnostic.error(:unreadable, message, loc)}
    end
  end

  # The files to deliver below a folder with their sizes. What is neither a
  # folder nor a regular file, or cannot be read, is skipped.
  defp files(_root, _dir, 0), do: []

  defp files(root, dir, depth) do
    case File.ls(Path.join(root, dir)) do
      {:ok, names} -> Enum.flat_map(names, &entry(root, Path.join(dir, &1), &1, depth))
      _ -> []
    end
  end

  defp entry(root, key, name, depth) do
    case File.lstat(Path.join(root, key)) do
      {:ok, %File.Stat{type: :directory}} ->
        if name in @skipped or String.starts_with?(name, "."),
          do: [],
          else: files(root, key, depth - 1)

      {:ok, %File.Stat{type: :regular, size: size}} ->
        if Path.extname(name) in @extensions or described?(name), do: [{key, size}], else: []

      _ ->
        []
    end
  end

  defp described?(name), do: name in @described or String.ends_with?(name, ".app.src")

  # The files that describe the libraries of others.
  defp libraries(root) do
    built = for profile <- folders(root, "_build"), do: Path.join(profile, "lib")

    for parent <- ["deps" | built],
        library <- folders(root, parent),
        folder <- [library, Path.join(library, "src")],
        {key, _size} = file <- files(root, folder, 1),
        described?(Path.basename(key)),
        do: file
  end

  defp folders(root, parent) do
    with true <- folder?(Path.join(root, parent)),
         {:ok, names} <- File.ls(Path.join(root, parent)) do
      for name <- names,
          folder = Path.join(parent, name),
          folder?(Path.join(root, folder)),
          do: folder
    else
      _ -> []
    end
  end

  defp items(files, root, path, loc) do
    {kept, beyond} =
      files
      |> Enum.sort_by(&{not described?(Path.basename(elem(&1, 0))), &1})
      |> Enum.split(@max_files)

    {large, small} =
      Enum.split_with(Enum.sort(kept), fn {_key, size} -> size > @max_file_size end)

    read =
      for {key, _size} <- small,
          do: {key, Connector.file_item(Path.join(root, key), key, Path.join(path, key))}

    unreadable =
      for {key, {:error, reason}} <- read,
          do: warning(:unreadable, "#{key} cannot be read: #{:file.format_error(reason)}", loc)

    too_large =
      for {key, _size} <- large,
          do: warning(:large_file, "#{key} is larger than 4 MiB", loc)

    limit =
      for {key, _size} <- Enum.take(beyond, 1) do
        message =
          "#{key} and the #{length(beyond) - 1} files after it are beyond the first #{@max_files}"

        warning(:file_limit, message, loc)
      end

    {for({_key, {:ok, item}} <- read, do: item), unreadable ++ too_large ++ limit}
  end

  defp warning(code, message, loc),
    do: Diagnostic.warning(code, message <> "; left out", loc)
end
