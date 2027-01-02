# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSourceCode.Connector do
  @moduledoc """
  Connector `source_code`: delivers the source files of a project folder or
  of a package of Hex (`.tar`).

  Each file is an item whose key is its path in the folder or package. Only files with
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

  A package is read in memory within the limits of `SdmapFiles.Tar`. Its
  `metadata.config` has the key `hex_metadata.config`, as Mix stores it in
  `deps`. An entry that cannot be read is left out with the warning
  `archive_entry`.

  ## Options

    * `path` (required): the project folder or the package, relative to the
      configuration file

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapFiles.Tar
  alias SdmapSdk.{Acquisition, Connector, Diagnostic, Item, Options}

  @extensions [".ex", ".erl"]
  @described ["mix.exs", "mix.lock", "rebar.config", "rebar.lock", "hex_metadata.config"]
  @skipped ["_build", "deps", "node_modules"]
  @max_files 10_000
  @max_file_size 4 * 1024 * 1024
  @max_depth 32
  # The size of a whole package.
  @max_package_size 256 * 1024 * 1024

  # The files of a package of Hex.
  @contents "contents.tar.gz"
  @metadata "metadata.config"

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

    with {:ok, files, warnings} <- find(root, path, loc),
         {items, more} = items(files, loc),
         :ok <- Connector.check_revision(source, Connector.revision(items), "source code", loc) do
      {:ok, %Acquisition{items: items, diagnostics: warnings ++ more}}
    end
  end

  # The files with their keys, their sizes and how to read them.
  defp find(root, path, loc) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :directory}} ->
        files =
          for {key, size} <- files(root, "", @max_depth) ++ libraries(root),
              do: {key, size, &Connector.file_item(Path.join(root, &1), &1, Path.join(path, &1))}

        {:ok, files, []}

      {:ok, %File.Stat{type: :regular, size: size}} when size <= @max_package_size ->
        package(root, path, loc)

      {:ok, _} ->
        message = "the path is neither a folder nor a package of Hex"
        {:error, Diagnostic.error(:not_a_folder, message, loc)}

      {:error, reason} ->
        message = "cannot read the folder: #{:file.format_error(reason)}"
        {:error, Diagnostic.error(:unreadable, message, loc)}
    end
  end

  # A package of Hex: an archive with the metadata and the archive of the files.
  defp package(file, path, loc) do
    with {:ok, bytes} <- File.read(file),
         {:ok, %{@contents => contents} = outer, _} <-
           Tar.read(bytes, &(&1 in [@contents, @metadata])),
         {:ok, inner, problems} <- Tar.read(contents, &packaged?/1) do
      files =
        case outer do
          %{@metadata => metadata} -> Map.put(inner, "hex_metadata.config", metadata)
          _ -> inner
        end

      {:ok,
       for({key, bytes} <- files, do: {key, byte_size(bytes), &memory_item(&1, bytes, path)}),
       for({entry, reason} <- problems, do: archive_entry(entry, reason, loc))}
    else
      {:ok, _, _} ->
        {:error, Diagnostic.error(:not_a_package, "the file is not a package of Hex", loc)}

      {:error, reason} ->
        message = "the file cannot be read as a package of Hex: #{text(reason)}"
        {:error, Diagnostic.error(:not_a_package, message, loc)}
    end
  end

  defp packaged?(key) do
    {folders, [name]} = key |> String.split("/") |> Enum.split(-1)

    delivered?(name) and length(folders) < @max_depth and not Enum.any?(folders, &skipped?/1)
  end

  defp archive_entry(entry, reason, loc) do
    entry = if is_integer(entry), do: "entry #{entry + 1} of the package", else: entry
    warning(:archive_entry, "#{entry} cannot be read: #{text(reason)}", loc)
  end

  defp text(reason), do: reason |> to_string() |> String.replace("_", " ")

  defp memory_item(key, bytes, path) do
    {:ok,
     %Item{
       key: key,
       content: {:binary, bytes},
       origin: path,
       revision: "sha256:" <> SdmapSpec.Id.digest(bytes)
     }}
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
        if skipped?(name),
          do: [],
          else: files(root, key, depth - 1)

      {:ok, %File.Stat{type: :regular, size: size}} ->
        if delivered?(name), do: [{key, size}], else: []

      _ ->
        []
    end
  end

  defp skipped?(folder), do: folder in @skipped or String.starts_with?(folder, ".")
  defp delivered?(name), do: Path.extname(name) in @extensions or described?(name)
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

  defp items(files, loc) do
    {kept, beyond} =
      files
      |> Enum.sort_by(&{not described?(Path.basename(elem(&1, 0))), elem(&1, 0)})
      |> Enum.split(@max_files)

    {large, small} =
      kept
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.split_with(fn {_key, size, _read} -> size > @max_file_size end)

    read = for {key, _size, read} <- small, do: {key, read.(key)}

    unreadable =
      for {key, {:error, reason}} <- read,
          do: warning(:unreadable, "#{key} cannot be read: #{:file.format_error(reason)}", loc)

    too_large =
      for {key, _size, _read} <- large,
          do: warning(:large_file, "#{key} is larger than 4 MiB", loc)

    limit =
      for {key, _size, _read} <- Enum.take(beyond, 1) do
        message =
          "#{key} and the #{length(beyond) - 1} files after it are beyond the first #{@max_files}"

        warning(:file_limit, message, loc)
      end

    {for({_key, {:ok, item}} <- read, do: item), unreadable ++ too_large ++ limit}
  end

  defp warning(code, message, loc),
    do: Diagnostic.warning(code, message <> "; left out", loc)
end
