# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Connector do
  @moduledoc """
  Connector `otp_release`: delivers the files of an OTP release folder, as
  `mix release` or `rebar3 release` builds it, that describe its
  applications and modules.

  Each file is an item whose key is its path in the release:

    * `releases/start_erl.data` and `releases/<version>/<name>.rel`
    * `lib/<application>-<version>/ebin/<application>.app`
    * `lib/<application>-<version>/ebin/<module>.beam`
    * `lib/<application>-<version>/priv/**/*.json`, such as the JSON
      schemas an application ships, up to #{16} folders deep

  Everything else, such as the Erlang runtime, native code and the other
  files of `priv/`, is not read. A symbolic link among these files or
  folders is an error, so that nothing outside the release is read; in
  `priv/`, a symbolic link is skipped. At most #{10_000} files of at most
  #{div(64 * 1024 * 1024, 1024 * 1024)} MiB each are read.

  ## Options

    * `path` (required): the release folder, relative to the configuration
      file

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapSdk.{Diagnostic, Item}

  @max_files 10_000
  @max_file_size 64 * 1024 * 1024
  @max_priv_depth 16

  @impl true
  def type, do: "otp_release"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    errors =
      case Map.fetch(options, "path") do
        {:ok, path} when is_binary(path) and path != "" ->
          if Path.type(path) == :relative and ".." not in Path.split(path),
            do: [],
            else: [{"/path", "must be a relative path without .. segments"}]

        {:ok, _} ->
          [{"/path", "must be a non-empty string"}]

        :error ->
          [{"", "is missing the member path"}]
      end

    unknown =
      for key <- Enum.sort(Map.keys(options)),
          key != "path",
          do: {"/" <> key, "is not an option of the otp_release connector"}

    if errors ++ unknown == [], do: :ok, else: {:error, errors ++ unknown}
  end

  @impl true
  def acquire(source) do
    path = source.options["path"]
    root = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}

    with {:ok, keys} <- files(root, loc),
         {:ok, items} <- items(root, path, keys, loc) do
      check_revision(source, items, loc)
    end
  end

  defp files(root, loc) do
    with :ok <- folder(root, loc),
         {:ok, releases} <- releases(root, loc),
         {:ok, libs} <- libs(root, loc) do
      keys = Enum.sort(releases ++ libs)

      if length(keys) > @max_files,
        do:
          {:error,
           Diagnostic.error(
             :too_many_files,
             "the release has more than #{@max_files} files to read",
             loc
           )},
        else: {:ok, keys}
    end
  end

  defp folder(root, loc) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :directory}} -> :ok
      {:ok, _} -> {:error, Diagnostic.error(:not_a_release, "the path is not a folder", loc)}
      {:error, reason} -> {:error, unreadable("the release folder", reason, loc)}
    end
  end

  # start_erl.data and the .rel files of releases/, if it exists.
  defp releases(root, loc) do
    if File.exists?(Path.join(root, "releases")),
      do: release_files(root, loc),
      else: {:ok, []}
  end

  defp release_files(root, loc) do
    with {:ok, entries} <- entries(root, "releases", loc),
         dirs = for({name, :directory} <- entries, do: "releases/" <> name),
         {:ok, rels} <- flat_map_ok(dirs, &matching(root, &1, [".rel"], loc)) do
      {:ok, for({"start_erl.data", :regular} <- entries, do: "releases/start_erl.data") ++ rels}
    end
  end

  # The .app and .beam files in lib/*/ebin, and the JSON files in lib/*/priv.
  defp libs(root, loc) do
    with {:ok, entries} <- entries(root, "lib", loc) do
      apps = for {name, :directory} <- entries, do: "lib/" <> name
      ebins = for dir <- apps, File.exists?(Path.join([root, dir, "ebin"])), do: dir <> "/ebin"

      with {:ok, code} <- flat_map_ok(ebins, &matching(root, &1, [".app", ".beam"], loc)) do
        {:ok, code ++ Enum.flat_map(apps, &priv_json(root, &1 <> "/priv", @max_priv_depth))}
      end
    end
  end

  # The JSON files of a folder in priv/ and its subfolders, sorted. Only
  # folders and regular files count: a symbolic link, and anything that
  # cannot be read, is skipped.
  defp priv_json(_root, _dir, 0), do: []

  defp priv_json(root, dir, depth) do
    with {:ok, %File.Stat{type: :directory}} <- File.lstat(Path.join(root, dir)),
         {:ok, names} <- File.ls(Path.join(root, dir)) do
      Enum.flat_map(Enum.sort(names), &priv_entry(root, dir <> "/" <> &1, depth))
    else
      _ -> []
    end
  end

  defp priv_entry(root, key, depth) do
    case File.lstat(Path.join(root, key)) do
      {:ok, %File.Stat{type: :directory}} -> priv_json(root, key, depth - 1)
      {:ok, %File.Stat{type: :regular}} -> if Path.extname(key) == ".json", do: [key], else: []
      _ -> []
    end
  end

  defp matching(root, dir, extensions, loc) do
    with {:ok, entries} <- entries(root, dir, loc) do
      {:ok,
       for({name, :regular} <- entries, Path.extname(name) in extensions, do: dir <> "/" <> name)}
    end
  end

  # The names in a folder with their types; a symbolic link is an error.
  defp entries(root, dir, loc) do
    with {:ok, :directory} <- type(root, dir, loc),
         {:ok, names} <- list(root, dir, loc) do
      flat_map_ok(Enum.sort(names), &entry(root, dir, &1, loc))
    end
  end

  defp entry(root, dir, name, loc) do
    with {:ok, type} <- type(root, dir <> "/" <> name, loc), do: {:ok, [{name, type}]}
  end

  defp type(root, key, loc) do
    case File.lstat(Path.join(root, key)) do
      {:ok, %File.Stat{type: :symlink}} ->
        {:error, Diagnostic.error(:symlink, "#{key} is a symbolic link, which is not read", loc)}

      {:ok, %File.Stat{type: type}} ->
        {:ok, type}

      {:error, :enoent} ->
        {:error, Diagnostic.error(:not_found, "#{key} does not exist", loc)}

      {:error, reason} ->
        {:error, unreadable(key, reason, loc)}
    end
  end

  defp list(root, key, loc) do
    case File.ls(Path.join(root, key)) do
      {:ok, names} -> {:ok, names}
      {:error, reason} -> {:error, unreadable(key, reason, loc)}
    end
  end

  defp flat_map_ok(list, fun) do
    Enum.reduce_while(list, {:ok, []}, fn x, {:ok, acc} ->
      case fun.(x) do
        {:ok, more} -> {:cont, {:ok, acc ++ more}}
        error -> {:halt, error}
      end
    end)
  end

  defp unreadable(what, reason, loc),
    do: Diagnostic.error(:unreadable, "cannot read #{what}: #{:file.format_error(reason)}", loc)

  defp items(root, path, keys, loc) do
    flat_map_ok(keys, fn key ->
      file = Path.join(root, key)

      with {:ok, %File.Stat{size: size}} <- File.stat(file),
           true <- size <= @max_file_size || :too_large,
           {:ok, digest} <- digest(file) do
        {:ok,
         [
           %Item{
             key: key,
             content: {:file, file},
             origin: Path.join(path, key),
             revision: "sha256:" <> digest
           }
         ]}
      else
        :too_large ->
          {:error,
           Diagnostic.error(
             :too_large,
             "#{key} is larger than #{div(@max_file_size, 1024 * 1024)} MiB",
             loc
           )}

        {:error, reason} ->
          {:error, unreadable(key, reason, loc)}
      end
    end)
  end

  defp check_revision(%{mode: :pinned, revision: pinned}, items, loc) do
    revision = revision(items)

    if pinned == revision,
      do: {:ok, items},
      else:
        {:error,
         Diagnostic.error(
           :revision_mismatch,
           "the release does not match the pinned revision (it is #{revision})",
           loc
         )}
  end

  defp check_revision(_source, items, _loc), do: {:ok, items}

  @doc """
  The revision of a release: `sha256:` and the digest of the lines
  `<digest> <key>` of its items, sorted by key.
  """
  @spec revision([Item.t()]) :: String.t()
  def revision(items) do
    lines =
      for item <- Enum.sort_by(items, & &1.key),
          do: [String.trim_leading(item.revision, "sha256:"), " ", item.key, "\n"]

    "sha256:" <> SdmapSpec.Id.digest(lines)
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
end
