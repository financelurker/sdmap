# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.OutputCache do
  @moduledoc """
  Remembers what each output wrote, so that a build that would write the
  same files again leaves them as they are.

  Reading an unchanged source again gives a new snapshot of the same content.
  Then only the files that name the snapshots change: the entry also has the
  digest without them (`t:keys/0`), and `check/4` says so.

  An output's files depend only on the map, the head of the map document
  (name, sources with their snapshots, analyzers), the configured views,
  the output's own configuration and the code that renders it. Their
  digest is the output's key (`keys/5`). After writing an output, the build
  records the key and the files it wrote, with their size and SHA-256, in
  the cache directory:

      cache/
        output-<id>.json   one per output, named by the output's place
                           in the configuration
        output-<id>.state  what the output keeps for its next rendering, if it
                           does (see `c:SdmapSdk.Output.render_after/3`)

  The next build with the same key checks the output directory: if it
  holds exactly these files (and the marker `.sdmap-output`) with these
  digests, the output is not rendered again (`check/4`). Any other
  content, a file changed by hand, removed or added, renders it again, as
  does a different key. The digests are computed from the files each
  time, so a change is found whatever the file times say.

  An entry is JSON written by SDMap; one that cannot be read or does not
  have the expected form counts as no entry. Nothing in it is ever loaded
  as code.

  The state of an output is for any map, but only for the same code and options of the
  output (`t:keys/0`, `state`). The file has this key, the SHA-256 of the state, and the
  state.
  """

  alias SdmapCore.{Config, MapCache}
  alias SdmapSpec.{CanonicalJson, Id}

  @format 2
  @marker ".sdmap-output"

  @typedoc "A file an output wrote: its path in the directory, its size and SHA-256."
  @type file :: %{path: String.t(), size: non_neg_integer(), sha256: String.t()}

  @typedoc """
  The key of an output (`all`), its key without the snapshots of the
  sources (`content`), and without the map (`state`).
  """
  @type keys :: %{all: Id.t(), content: Id.t(), state: Id.t()}

  @doc """
  The keys of `output`. `all` is the digest of the canonical JSON of the entry
  format, the map's cache key `map_key`, the `head` of the map document
  (`name`, `sources`, `analyzers`, `services`), the configured views, the output's
  type, path and options, and the code of SDMap's core and of the output's
  plugin (`code/1`).
  """
  @spec keys(Config.t(), Config.output(), String.t(), map(), module()) :: keys()
  def keys(config, output, map_key, head, module) do
    {snapshots, sources} = Enum.map(head["sources"], &Map.pop(&1, "snapshot")) |> Enum.unzip()

    code = code(module)

    content =
      Id.value_id(%{
        "format" => @format,
        "map" => map_key,
        "head" =>
          Map.merge(Map.take(head, ["services"]), %{
            "name" => head["name"],
            "sources" => sources,
            "analyzers" => head["analyzers"]
          }),
        "views" => views(config.views),
        "output" => %{"type" => output.type, "path" => output.path, "options" => output.options},
        "code" => code
      })

    state =
      Id.value_id(%{"type" => output.type, "options" => output.options, "code" => code})

    all = Id.value_id(%{"content" => content, "snapshots" => snapshots})
    %{all: all, content: content, state: state}
  end

  defp views(nil), do: nil

  defp views(views) do
    for v <- views do
      %{
        "name" => v.name,
        "layers" => v.layers,
        "abstractions" => if(v.abstractions == :all, do: "all", else: v.abstractions)
      }
    end
  end

  @doc """
  The code an output's files depend on: the MD5 of every module of SDMap's
  core, of the output plugin's application and of the `sdmap_` applications
  they depend on (see `SdmapCore.MapCache.code_of/1`).
  """
  @spec code(module()) :: [[String.t()]]
  def code(module), do: MapCache.code_of([module])

  @doc "The files and their digests, as an entry records them."
  @spec files([{String.t(), iodata()}]) :: [file()]
  def files(files) do
    files
    |> Enum.map(fn {path, content} ->
      %{path: path, size: IO.iodata_length(content), sha256: sha256(content)}
    end)
    |> Enum.sort_by(& &1.path)
  end

  @doc """
  Whether the output at `pointer`, with the keys `keys`, can stay as it is
  in `dir`: `:fresh` if the entry in `cache_dir` has these keys, and `dir`
  holds exactly its files and the marker, with the same sizes and digests.
  `{:sources, files}` if all of this holds except for the snapshots of the
  sources, else `:stale`.
  """
  @spec check(Path.t(), String.t(), keys(), Path.t()) :: :fresh | {:sources, [file()]} | :stale
  def check(cache_dir, pointer, %{content: content} = keys, dir) do
    with {:ok, %{content: ^content, all: all}, files} <- read(cache_dir, pointer),
         true <- same_files?(dir, files) do
      if all == keys.all, do: :fresh, else: {:sources, files}
    else
      _ -> :stale
    end
  end

  @doc """
  Records in `cache_dir` that the output at `pointer` wrote `files` with
  the keys `keys`. Written under a temporary name and renamed, like the map
  cache. A failure is ignored: the next build renders the output again.
  """
  @spec put(Path.t(), String.t(), keys(), [file()]) :: :ok
  def put(cache_dir, pointer, keys, files) do
    entry = %{
      "format" => @format,
      "key" => keys.all,
      "content" => keys.content,
      "files" => for(f <- files, do: %{"path" => f.path, "size" => f.size, "sha256" => f.sha256})
    }

    write(cache_dir, entry_path(cache_dir, pointer), CanonicalJson.encode!(entry))
  end

  @doc "The state that the output at `pointer` kept for the keys `keys`, `nil` if there is none."
  @spec state(Path.t(), String.t(), keys()) :: binary() | nil
  def state(cache_dir, pointer, %{state: key}) do
    size = byte_size(key)

    with {:ok, <<^key::binary-size(^size), sha256::binary-size(32), state::binary>>} <-
           File.read(state_path(cache_dir, pointer)),
         true <- :crypto.hash(:sha256, state) == sha256 do
      state
    else
      _ -> nil
    end
  end

  @doc "Keeps the state of the output at `pointer` for its next rendering, like `put/4`."
  @spec put_state(Path.t(), String.t(), keys(), binary()) :: :ok
  def put_state(cache_dir, pointer, keys, state) do
    content = [keys.state, :crypto.hash(:sha256, state), state]
    write(cache_dir, state_path(cache_dir, pointer), content)
  end

  @doc "Writes the file at `path` in the cache at once; a failure leaves nothing behind."
  @spec write(Path.t(), Path.t(), iodata()) :: :ok
  def write(cache_dir, path, content) do
    tmp = path <> ".#{System.unique_integer([:positive])}.tmp"

    with :ok <- File.mkdir_p(cache_dir),
         :ok <- File.write(tmp, content),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      _ ->
        _ = File.rm(tmp)
        :ok
    end
  end

  @doc "Removes the entry of the output at `pointer`, so that it is rendered next time."
  @spec delete(Path.t(), String.t()) :: :ok
  def delete(cache_dir, pointer) do
    _ = File.rm(entry_path(cache_dir, pointer))
    :ok
  end

  @doc "Whether `name` is the name of an entry file, for `sdmap clean`."
  @spec entry_file?(String.t()) :: boolean()
  def entry_file?(name),
    do: Regex.match?(~r/\Aoutput-[0-9a-f]{64}\.(json|state)(\.\d+\.tmp)?\z/, name)

  defp entry_path(cache_dir, pointer), do: path(cache_dir, pointer, "json")
  defp state_path(cache_dir, pointer), do: path(cache_dir, pointer, "state")

  defp path(cache_dir, pointer, extension),
    do: Path.join(cache_dir, "output-#{Id.value_id(%{"output" => pointer})}.#{extension}")

  defp read(cache_dir, pointer) do
    with {:ok, data} <- File.read(entry_path(cache_dir, pointer)),
         {:ok, %{"format" => @format, "key" => key, "content" => content, "files" => files}}
         when is_list(files) <- JSON.decode(data),
         {:ok, files} <- entry_files(files) do
      {:ok, %{all: key, content: content}, files}
    else
      _ -> :none
    end
  end

  defp entry_files(files) do
    if Enum.all?(files, &entry_file_ok?/1),
      do: {:ok, Enum.map(files, &%{path: &1["path"], size: &1["size"], sha256: &1["sha256"]})},
      else: :error
  end

  defp entry_file_ok?(%{"path" => p, "size" => s, "sha256" => h}),
    do: is_binary(p) and is_integer(s) and s >= 0 and is_binary(h)

  defp entry_file_ok?(_), do: false

  # The directory holds exactly the files and the marker, with the same
  # sizes and digests. Sizes are compared first, so that a changed file of
  # another size costs no digest.
  defp same_files?(dir, files) do
    paths = Enum.map(files, & &1.path)
    expected = MapSet.new([@marker | paths] ++ Enum.flat_map(paths, &folders/1))

    with {:ok, found} <- listing(dir),
         true <- MapSet.new(found) == expected do
      Enum.all?(files, &same_file?(dir, &1))
    else
      _ -> false
    end
  end

  # The folders a path lies in, each as `folder/`.
  defp folders(path) do
    path
    |> String.split("/")
    |> Enum.drop(-1)
    |> Enum.scan(&(&2 <> "/" <> &1))
    |> Enum.map(&(&1 <> "/"))
  end

  defp same_file?(dir, file) do
    path = Path.join(dir, file.path)

    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular, size: size}} when size == file.size ->
        file_sha256(path) == file.sha256

      _ ->
        false
    end
  end

  # The regular files and folders below `dir`, by their path relative to it
  # (a folder with a trailing `/`); anything else (a link, a device) makes
  # the listing unusable.
  defp listing(dir) do
    case File.lstat(dir) do
      {:ok, %File.Stat{type: :directory}} -> walk(dir, "", [])
      _ -> :error
    end
  end

  defp walk(dir, prefix, acc) do
    case File.ls(Path.join(dir, prefix)) do
      {:ok, names} -> Enum.reduce_while(names, {:ok, acc}, &visit(dir, prefix, &1, &2))
      {:error, _} -> :error
    end
  end

  defp visit(dir, prefix, name, {:ok, acc}) do
    rel = if prefix == "", do: name, else: prefix <> "/" <> name

    case File.lstat(Path.join(dir, rel)) do
      {:ok, %File.Stat{type: :regular}} ->
        {:cont, {:ok, [rel | acc]}}

      {:ok, %File.Stat{type: :directory}} ->
        case walk(dir, rel, [rel <> "/" | acc]) do
          {:ok, acc} -> {:cont, {:ok, acc}}
          :error -> {:halt, :error}
        end

      _ ->
        {:halt, :error}
    end
  end

  defp file_sha256(path) do
    path
    |> File.stream!(1_048_576)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp sha256(content), do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
end
