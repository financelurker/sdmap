# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Connector do
  @moduledoc """
  Connector `otp_release`: delivers the files of an OTP release folder, as
  `mix release` or `rebar3 release` builds it, that describe its
  applications and modules.

  Each file is an item whose key is its path in the release:

    * `releases/start_erl.data` and `releases/<version>/<name>.rel`
    * `releases/<version>/sys.config` and `releases/<version>/runtime.exs`,
      the release's configuration
    * `lib/<application>-<version>/ebin/<application>.app`
    * `lib/<application>-<version>/ebin/<module>.beam`
    * `lib/<application>-<version>/priv/**`, the files an application
      ships besides its code, up to #{16} folders deep, of the
      applications that Erlang/OTP and Elixir do not ship
      (`SdmapBeamAnalyzer.Otp`)

  Everything else, such as the Erlang runtime and the `priv/` of
  Erlang/OTP, is not read. A symbolic link among the release files and
  the code is an error, so that nothing outside the release is read; in
  `priv/`, a symbolic link is skipped. At most #{10_000} release and code
  files of at most #{div(64 * 1024 * 1024, 1024 * 1024)} MiB each are
  read, and as many files of `priv/`: a larger file of `priv/` is left
  out with the warning `large_file`, and the files beyond the first
  #{10_000} (by key) with the warning `priv_limit`.

  ## Options

    * `path` (required): the release folder, relative to the configuration
      file

  The revision of each item is `sha256:<digest of the file>`. The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapBeamAnalyzer.Otp
  alias SdmapSdk.{Acquisition, Diagnostic, Item}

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

  @doc """
  A release that `mix release` or `rebar3 release` built in the folder,
  `_build/<environment>/rel/<name>`, named by its release; of several, the
  one of the environment `prod` comes first, then by environment and name.
  """
  @impl true
  def detect(root) do
    built =
      for env <- folders(Path.join(root, "_build")),
          name <- folders(Path.join([root, "_build", env, "rel"])),
          release = Path.join([root, "_build", env, "rel", name]),
          match?({:ok, %File.Stat{type: :directory}}, File.lstat(Path.join(release, "releases"))),
          match?(
            {:ok, %File.Stat{type: :regular}},
            File.lstat(Path.join(release, "releases/start_erl.data"))
          ),
          do: {env, name}

    case Enum.sort_by(built, fn {env, name} -> {env != "prod", env, name} end) do
      [{env, name} | _] -> {:ok, %{name: name, options: %{"path" => "_build/#{env}/rel/#{name}"}}}
      [] -> :none
    end
  end

  # The folders in the folder `dir`, sorted; none if `dir` or they are
  # symbolic links.
  defp folders(dir) do
    with {:ok, %File.Stat{type: :directory}} <- File.lstat(dir),
         {:ok, names} <- File.ls(dir) do
      names
      |> Enum.filter(&match?({:ok, %File.Stat{type: :directory}}, File.lstat(Path.join(dir, &1))))
      |> Enum.sort()
    else
      _ -> []
    end
  end

  @impl true
  def acquire(source) do
    path = source.options["path"]
    root = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}

    with {:ok, keys, priv} <- files(root, loc),
         {:ok, items} <- items(root, path, keys, loc),
         {priv_items, warnings} = priv_items(root, path, priv, loc),
         {:ok, all} <- check_revision(source, Enum.sort_by(items ++ priv_items, & &1.key), loc) do
      if warnings == [],
        do: {:ok, all},
        else: {:ok, %Acquisition{items: all, diagnostics: warnings}}
    end
  end

  # The keys of the release and code files, and those of the files of
  # priv/.
  defp files(root, loc) do
    with :ok <- folder(root, loc),
         {:ok, releases} <- releases(root, loc),
         {:ok, libs, priv} <- libs(root, loc) do
      keys = Enum.sort(releases ++ libs)

      if length(keys) > @max_files,
        do:
          {:error,
           Diagnostic.error(
             :too_many_files,
             "the release has more than #{@max_files} files to read",
             loc
           )},
        else: {:ok, keys, priv}
    end
  end

  defp folder(root, loc) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :directory}} -> :ok
      {:ok, _} -> {:error, Diagnostic.error(:not_a_release, "the path is not a folder", loc)}
      {:error, reason} -> {:error, unreadable("the release folder", reason, loc)}
    end
  end

  # start_erl.data, and the .rel and configuration files of releases/, if
  # it exists.
  defp releases(root, loc) do
    if File.exists?(Path.join(root, "releases")),
      do: release_files(root, loc),
      else: {:ok, []}
  end

  defp release_files(root, loc) do
    with {:ok, entries} <- entries(root, "releases", loc),
         dirs = for({name, :directory} <- entries, do: "releases/" <> name),
         {:ok, rels} <-
           flat_map_ok(dirs, &release_dir(root, &1, loc)) do
      {:ok, for({"start_erl.data", :regular} <- entries, do: "releases/start_erl.data") ++ rels}
    end
  end

  # The .app and .beam files in lib/*/ebin, and the files in lib/*/priv of
  # the applications that Erlang/OTP and Elixir do not ship.
  defp libs(root, loc) do
    with {:ok, entries} <- entries(root, "lib", loc) do
      apps = for {name, :directory} <- entries, do: name
      ebins = for app <- apps, File.exists?(Path.join([root, "lib", app, "ebin"])), do: app

      own =
        for app <- apps, not Otp.app?(Otp.application(app)), do: "lib/" <> app <> "/priv"

      with {:ok, code} <- flat_map_ok(ebins, &ebin(root, &1, loc)) do
        {:ok, code, Enum.flat_map(own, &priv(root, &1, @max_priv_depth))}
      end
    end
  end

  # The files of a folder in priv/ and its subfolders, sorted. Only
  # folders and regular files count: a symbolic link, and anything that
  # cannot be read, is skipped.
  defp priv(_root, _dir, 0), do: []

  defp priv(root, dir, depth) do
    with {:ok, %File.Stat{type: :directory}} <- File.lstat(Path.join(root, dir)),
         {:ok, names} <- File.ls(Path.join(root, dir)) do
      Enum.flat_map(Enum.sort(names), &priv_entry(root, dir <> "/" <> &1, depth))
    else
      _ -> []
    end
  end

  defp priv_entry(root, key, depth) do
    case File.lstat(Path.join(root, key)) do
      {:ok, %File.Stat{type: :directory}} -> priv(root, key, depth - 1)
      {:ok, %File.Stat{type: :regular, size: size}} -> [{key, size}]
      _ -> []
    end
  end

  # The items of the files of priv/, with warnings for those left out.
  defp priv_items(root, path, files, loc) do
    {kept, beyond} = Enum.split(files, @max_files)
    {large, small} = Enum.split_with(kept, fn {_key, size} -> size > @max_file_size end)

    read = for {key, _size} <- small, do: {key, item(root, path, key)}
    items = for {_key, {:ok, item}} <- read, do: item

    unreadable =
      for {key, {:error, reason}} <- read,
          do: priv_warning(:unreadable, key, "cannot be read: #{:file.format_error(reason)}", loc)

    too_large =
      for {key, _size} <- large,
          do:
            priv_warning(
              :large_file,
              key,
              "is larger than #{div(@max_file_size, 1024 * 1024)} MiB",
              loc
            )

    limit =
      for {key, _size} <- Enum.take(beyond, 1),
          do:
            priv_warning(
              :priv_limit,
              key,
              "and the #{length(beyond) - 1} files of priv/ after it are beyond the first #{@max_files}",
              loc
            )

    {items, unreadable ++ too_large ++ limit}
  end

  defp priv_warning(code, key, message, loc),
    do: Diagnostic.warning(code, "#{key} #{message}; it is left out", loc)

  defp matching(root, dir, keep?, loc) do
    with {:ok, entries} <- entries(root, dir, loc) do
      {:ok, for({name, :regular} <- entries, keep?.(name), do: dir <> "/" <> name)}
    end
  end

  defp release_dir(root, dir, loc), do: matching(root, dir, &release_file?/1, loc)

  defp release_file?(name),
    do: Path.extname(name) == ".rel" or name in ["sys.config", "runtime.exs"]

  defp code_file?(name), do: Path.extname(name) in [".app", ".beam"]

  defp ebin(root, app, loc), do: matching(root, "lib/" <> app <> "/ebin", &code_file?/1, loc)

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
           {:ok, item} <- item(root, path, key) do
        {:ok, [item]}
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

  defp item(root, path, key) do
    with {:ok, digest} <- digest(Path.join(root, key)) do
      {:ok,
       %Item{
         key: key,
         content: {:file, Path.join(root, key)},
         origin: Path.join(path, key),
         revision: "sha256:" <> digest
       }}
    end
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
