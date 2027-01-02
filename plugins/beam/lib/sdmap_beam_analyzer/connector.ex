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
    * `releases/<version>/consolidated/<protocol>.beam`, the protocols of
      Elixir as the release runs them, with all their implementations
    * `releases/COOKIE`, without its content: the file holds a secret, so
      it is never opened
    * `lib/<application>-<version>/ebin/<application>.app`
    * `lib/<application>-<version>/ebin/<module>.beam`
    * `lib/<application>-<version>/priv/**`, the files an application
      ships besides its code, up to #{16} folders deep, of the
      applications that Erlang/OTP and Elixir do not ship
      (`SdmapBeamAnalyzer.Otp`)

  The path may also be a file or folder with the applications alone
  (`SdmapBeamAnalyzer.Delivery`): a release as `.tar.gz`, an escript, an
  `.ez` archive, a folder `_build/<environment>` or that of one application
  in its `lib/`, or its `ebin/`. Their files have the keys that they have in
  a release, and one more item, `delivery.json`, says which form it is, its
  `name` and, of a file, the `sha256` and `size`. In `_build`, the protocols
  with all their implementations are in `lib/<application>/consolidated` or,
  for an umbrella project, in `consolidated`. An entry of an archive that
  cannot be read is left out with the warning `archive_entry`.

  Everything else, such as the Erlang runtime and the `priv/` of
  Erlang/OTP, is not read. A symbolic link among the release files and
  the code is an error, so that nothing outside the release is read; in
  `priv/`, a symbolic link is skipped. At most #{10_000} release and code
  files of at most #{div(64 * 1024 * 1024, 1024 * 1024)} MiB each are
  read, and as many files of `priv/`: a larger file of `priv/` is left
  out with the warning `large_file`, and the files beyond the first
  #{10_000} (by key) with the warning `priv_limit`.

  ## Options

    * `path` (required): the release folder, or a file or folder in one of
      the other forms, relative to the configuration file

  The revision of each item is `sha256:<digest of the file>` (of an empty
  one for `releases/COOKIE`). The revision
  of the source, which mode `pinned` checks, is `sha256:` and the digest of
  the lines `<digest> <key>` of all items, sorted by key.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapBeamAnalyzer.{Delivery, Otp}
  alias SdmapSdk.{Acquisition, Connector, Diagnostic, Item, Options}

  # The file of the secret that the nodes of a cluster share.
  @cookie "releases/COOKIE"
  @max_files 10_000
  @max_file_size 64 * 1024 * 1024
  @max_priv_depth 16
  # The size of a whole archive.
  @max_archive_size 1024 * 1024 * 1024

  @impl true
  def type, do: "otp_release"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options), do: Options.check_path(options, "otp_release connector")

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

    with {:ok, found} <- find(root, path, loc),
         :ok <- check_count(found.code, loc),
         {:ok, items} <- items(found.code, loc),
         {priv_items, warnings} = priv_items(found.priv, loc),
         all = Enum.sort_by(found.about ++ items ++ priv_items, & &1.key),
         :ok <- Connector.check_revision(source, Connector.revision(all), "release", loc) do
      case found.warnings ++ warnings do
        [] -> {:ok, all}
        warnings -> {:ok, %Acquisition{items: all, diagnostics: warnings}}
      end
    end
  end

  # What the path holds: the release and code files and those of priv/, each
  # with its key in a release, its size and how to read it, and the item that
  # describes the delivery.
  defp find(root, path, loc) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :directory}} -> find_folder(root, path, loc)
      {:ok, %File.Stat{type: :regular, size: size}} -> find_archive(root, path, size, loc)
      {:ok, _} -> {:error, Diagnostic.error(:not_a_release, "the path is not a folder", loc)}
      {:error, reason} -> {:error, unreadable("the release", reason, loc)}
    end
  end

  defp check_count(files, loc) do
    if length(files) > @max_files do
      message = "the release has more than #{@max_files} files to read"
      {:error, Diagnostic.error(:too_many_files, message, loc)}
    else
      :ok
    end
  end

  ## An archive

  defp find_archive(root, path, size, loc) do
    with true <- size <= @max_archive_size || :too_large,
         {:ok, content} <- File.read(root),
         {:ok, delivery} <- Delivery.read(content, path) do
      files = for {key, bytes} <- Enum.sort(delivery.files), do: in_memory(key, bytes, path)
      {priv, code} = Enum.split_with(files, fn {key, _, _} -> Delivery.kind(key) == :priv end)

      {:ok,
       %{
         code: code,
         priv: priv,
         about: [about(delivery.about, path)],
         warnings: archive_warnings(delivery.problems, loc)
       }}
    else
      :too_large -> {:error, too_large(path, @max_archive_size, loc)}
      {:error, {code, message}} -> {:error, Diagnostic.error(code, message, loc)}
      {:error, reason} -> {:error, unreadable("the release", reason, loc)}
    end
  end

  defp in_memory(key, bytes, path) do
    bytes = if key == @cookie, do: "", else: bytes
    {key, byte_size(bytes), fn -> {:ok, memory_item(key, bytes, path)} end}
  end

  # One warning for each reason, with the first entry.
  defp archive_warnings(problems, loc) do
    for {reason, [{first, _} | _] = all} <- problems |> Enum.group_by(&elem(&1, 1)) |> Enum.sort() do
      first = if is_integer(first), do: "number #{first + 1}", else: first
      reason = reason |> to_string() |> String.replace("_", " ")

      Diagnostic.warning(
        :archive_entry,
        "#{length(all)} entries of the archive are left out (#{reason}), such as #{first}",
        loc
      )
    end
  end

  # The item that says what the source is, where it is no release folder.
  defp about(about, path),
    do: memory_item(Delivery.key(), SdmapSpec.CanonicalJson.encode!(about), path)

  defp memory_item(key, bytes, path) do
    %Item{
      key: key,
      content: {:binary, bytes},
      origin: path,
      revision: "sha256:" <> SdmapSpec.Id.digest(bytes)
    }
  end

  ## A folder

  defp find_folder(root, path, loc) do
    case File.ls(root) do
      {:ok, names} ->
        cond do
          "ebin" in names -> application(root, path, loc)
          Enum.any?(names, &(Path.extname(&1) == ".app")) -> ebin(root, path, loc)
          true -> release(root, path, "releases" in names, loc)
        end

      {:error, reason} ->
        {:error, unreadable("the release folder", reason, loc)}
    end
  end

  defp release(root, path, released?, loc) do
    with {:ok, releases} <- if(released?, do: releases(root, loc), else: protocols(root, "", loc)),
         {:ok, apps} <- entries(root, "lib", loc),
         apps = for({name, :directory, _} <- apps, do: name),
         {:ok, code} <- flat_map_ok(apps, &app_files(root, "lib/" <> &1, released?, loc)) do
      own = for app <- apps, not Otp.app?(Otp.application(app)), do: "lib/" <> app <> "/priv"
      found(root, path, releases ++ code, own, if(released?, do: nil, else: %{}), & &1, loc)
    end
  end

  # The folder of one application, such as _build/prod/lib/shop.
  defp application(root, path, loc) do
    with {:ok, files} <- app_files(root, "", false, loc),
         {:ok, app} <- app_name(files, loc) do
      found(root, path, files, ["priv"], %{"name" => app}, &("lib/" <> app <> "/" <> &1), loc)
    end
  end

  # Its folder ebin.
  defp ebin(root, path, loc) do
    with {:ok, files} <- matching(root, "", &code_file?/1, loc),
         {:ok, app} <- app_name(files, loc) do
      found(root, path, files, [], %{"name" => app}, &("lib/" <> app <> "/ebin/" <> &1), loc)
    end
  end

  defp app_name(files, loc) do
    case for {file, _size} <- files, Path.extname(file) == ".app", do: Path.basename(file, ".app") do
      [app | _] -> {:ok, app}
      [] -> {:error, Diagnostic.error(:not_a_release, "the folder ebin has no .app file", loc)}
    end
  end

  # `key` gives the path of a file its path in a release.
  defp found(root, path, code, privs, about, key, loc) do
    read = fn {file, size} -> {key.(file), size, fn -> item(root, path, file, key.(file)) end} end
    about = about && Map.put(about, "layout", "otp-applications")

    {:ok,
     %{
       code: code |> Enum.map(read) |> Enum.sort(),
       priv: privs |> Enum.flat_map(&priv(root, &1, @max_priv_depth)) |> Enum.map(read),
       about: if(about, do: [about(about, path)], else: []),
       warnings: priv_links(root, privs, loc)
     }}
  end

  # Mix and Rebar link priv/ of a built application to that of its project.
  defp priv_links(root, privs, loc) do
    case Enum.filter(privs, &match?({:ok, %{type: :symlink}}, File.lstat(Path.join(root, &1)))) do
      [] ->
        []

      [first | _] = links ->
        [
          Diagnostic.warning(
            :priv_link,
            "#{first} is a symbolic link, which is not followed; the map lacks the files of " <>
              "priv/ of #{length(links)} applications, which a release or an archive has",
            loc
          )
        ]
    end
  end

  # start_erl.data and COOKIE, and the .rel, configuration and protocol
  # files of each version.
  defp releases(root, loc) do
    with {:ok, entries} <- entries(root, "releases", loc),
         dirs = for({name, :directory, _} <- entries, do: "releases/" <> name),
         {:ok, files} <- flat_map_ok(dirs, &release_files(root, &1, loc)) do
      {:ok, regular(entries, "releases/") ++ files}
    end
  end

  defp release_files(root, dir, loc) do
    with {:ok, entries} <- entries(root, dir, loc),
         {:ok, protocols} <- protocols(root, dir <> "/", loc),
         do: {:ok, regular(entries, dir <> "/") ++ protocols}
  end

  defp regular(entries, dir) do
    for {name, :regular, size} <- entries,
        Delivery.kind(dir <> name) == :file,
        do: {dir <> name, size}
  end

  # The .app and .beam files of an application, and its protocols as they run.
  defp app_files(root, dir, released?, loc) do
    dir = if dir == "", do: "", else: dir <> "/"

    with {:ok, code} <- folder(root, dir <> "ebin", &code_file?/1, loc),
         {:ok, protocols} <- if(released?, do: {:ok, []}, else: protocols(root, dir, loc)),
         do: {:ok, code ++ protocols}
  end

  defp protocols(root, dir, loc),
    do: folder(root, dir <> "consolidated", &(Path.extname(&1) == ".beam"), loc)

  defp code_file?(name), do: Path.extname(name) in [".app", ".beam"]

  # The files of a folder, if it exists.
  defp folder(root, dir, keep?, loc) do
    if File.exists?(Path.join(root, dir)), do: matching(root, dir, keep?, loc), else: {:ok, []}
  end

  defp matching(root, dir, keep?, loc) do
    with {:ok, entries} <- entries(root, dir, loc) do
      {:ok,
       for({name, :regular, size} <- entries, keep?.(name), do: {Path.join(dir, name), size})}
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
  defp priv_items(files, loc) do
    {kept, beyond} = Enum.split(files, @max_files)
    {large, small} = Enum.split_with(kept, fn {_key, size, _read} -> size > @max_file_size end)

    read = for {key, _size, read} <- small, do: {key, read.()}
    items = for {_key, {:ok, item}} <- read, do: item

    unreadable =
      for {key, {:error, reason}} <- read,
          do: priv_warning(:unreadable, key, "cannot be read: #{:file.format_error(reason)}", loc)

    too_large =
      for {key, _size, _read} <- large,
          do:
            priv_warning(
              :large_file,
              key,
              "is larger than #{div(@max_file_size, 1024 * 1024)} MiB",
              loc
            )

    limit =
      for {key, _size, _read} <- Enum.take(beyond, 1),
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

  # The names in a folder with their types and sizes; a symbolic link is an
  # error.
  defp entries(root, dir, loc) do
    with {:ok, :directory, _} <- type(root, dir, loc),
         {:ok, names} <- list(root, dir, loc) do
      flat_map_ok(Enum.sort(names), &entry(root, dir, &1, loc))
    end
  end

  defp entry(root, dir, name, loc) do
    with {:ok, type, size} <- type(root, Path.join(dir, name), loc),
         do: {:ok, [{name, type, size}]}
  end

  defp type(root, key, loc) do
    case File.lstat(Path.join(root, key)) do
      {:ok, %File.Stat{type: :symlink}} ->
        {:error, Diagnostic.error(:symlink, "#{key} is a symbolic link, which is not read", loc)}

      {:ok, %File.Stat{type: type, size: size}} ->
        {:ok, type, size}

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
    list
    |> Enum.reduce_while([], fn x, acc ->
      case fun.(x) do
        {:ok, more} -> {:cont, [more | acc]}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:error, _} = error -> error
      parts -> {:ok, parts |> Enum.reverse() |> Enum.concat()}
    end
  end

  defp unreadable(what, reason, loc),
    do: Diagnostic.error(:unreadable, "cannot read #{what}: #{:file.format_error(reason)}", loc)

  defp too_large(what, limit, loc) do
    message = "#{what} is larger than #{div(limit, 1024 * 1024)} MiB"
    Diagnostic.error(:too_large, message, loc)
  end

  defp items(files, loc) do
    flat_map_ok(files, fn {key, size, read} ->
      with true <- size <= @max_file_size || :too_large,
           {:ok, item} <- read.() do
        {:ok, [item]}
      else
        :too_large -> {:error, too_large(key, @max_file_size, loc)}
        {:error, reason} -> {:error, unreadable(key, reason, loc)}
      end
    end)
  end

  defp item(_root, path, @cookie, key), do: {:ok, memory_item(key, "", Path.join(path, @cookie))}

  defp item(root, path, file, key),
    do: Connector.file_item(Path.join(root, file), key, Path.join(path, file))
end
