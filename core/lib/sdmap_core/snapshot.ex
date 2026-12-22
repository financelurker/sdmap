# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Snapshot do
  @moduledoc """
  Reads and writes snapshot directories (see the specification's
  `snapshots.md`).

      snapshot/
        manifest.json
        blobs/sha256/<2 hex digits>/<62 hex digits>

  Blob file names come only from digests, so no name from a source ever
  becomes a path. Reading a blob checks its size and digest.
  """

  alias SdmapSdk.Diagnostic
  alias SdmapSpec.{CanonicalJson, Id}

  @manifest "manifest.json"
  @chunk 65_536

  @typedoc "A decoded manifest, as in `snapshot.schema.json`."
  @type manifest :: map()

  @doc "An empty manifest."
  @spec empty() :: manifest()
  def empty, do: %{"snapshot_version" => SdmapSpec.version(), "sources" => []}

  @doc "The id of the configured source that a manifest entry, or a part of it, belongs to."
  @spec source_id(map()) :: String.t()
  def source_id(%{"id" => id}), do: id |> String.split("/", parts: 2) |> hd()

  @doc """
  Reads and validates the manifest of the snapshot in `dir`. A missing
  manifest is `{:error, :missing}`.
  """
  @spec read_manifest(Path.t()) :: {:ok, manifest()} | {:error, :missing | [Diagnostic.t()]}
  def read_manifest(dir) do
    path = Path.join(dir, @manifest)
    loc = %{"file" => path}

    with {:ok, source} <- File.read(path),
         {:ok, doc} <- JSON.decode(source),
         :ok <- SdmapSpec.validate(:snapshot, doc) do
      {:ok, doc}
    else
      {:error, :enoent} ->
        {:error, :missing}

      {:error, [{_, _} | _] = errors} ->
        {:error,
         for(
           {p, m} <- errors,
           do: Diagnostic.error(:invalid_snapshot, "#{p}: #{m}", Map.put(loc, "pointer", p))
         )}

      {:error, reason} ->
        {:error,
         [
           Diagnostic.error(
             :invalid_snapshot,
             "cannot read the manifest: #{inspect(reason)}",
             loc
           )
         ]}
    end
  end

  @doc "Writes the manifest canonically, replacing the old one atomically."
  @spec write_manifest(Path.t(), manifest()) :: :ok
  def write_manifest(dir, manifest) do
    :ok = SdmapSpec.validate(:snapshot, manifest)
    File.mkdir_p!(dir)
    tmp = Path.join(dir, @manifest <> ".tmp")
    File.write!(tmp, CanonicalJson.encode!(manifest) <> "\n")
    File.rename!(tmp, Path.join(dir, @manifest))
  end

  @doc """
  Stores content in the snapshot and returns its digest and size. Files are
  copied in chunks, so large items never need to fit in memory.
  """
  @spec store(Path.t(), {:binary, binary()} | {:file, Path.t()}) ::
          {:ok, %{sha256: String.t(), size: non_neg_integer()}} | {:error, String.t()}
  def store(dir, {:binary, data}) do
    sha = Id.digest(data)
    path = blob_path(dir, sha)
    File.mkdir_p!(Path.dirname(path))
    unless File.exists?(path), do: File.write!(path, data)
    {:ok, %{sha256: sha, size: byte_size(data)}}
  end

  def store(dir, {:file, source}) do
    tmp_dir = Path.join(dir, "blobs/incoming")
    File.mkdir_p!(tmp_dir)
    tmp = Path.join(tmp_dir, "item")

    {hash, size} =
      File.open!(tmp, [:write, :binary], fn out ->
        source
        |> File.stream!(@chunk)
        |> Enum.reduce({:crypto.hash_init(:sha256), 0}, fn chunk, {hash, size} ->
          IO.binwrite(out, chunk)
          {:crypto.hash_update(hash, chunk), size + byte_size(chunk)}
        end)
      end)

    sha = hash |> :crypto.hash_final() |> Base.encode16(case: :lower)
    path = blob_path(dir, sha)
    File.mkdir_p!(Path.dirname(path))
    if File.exists?(path), do: File.rm!(tmp), else: File.rename!(tmp, path)
    File.rmdir(tmp_dir)
    {:ok, %{sha256: sha, size: size}}
  rescue
    e in File.Error -> {:error, Exception.message(e)}
  end

  @doc "Reads an item's bytes and checks them against the manifest."
  @spec read_item(Path.t(), map()) :: {:ok, binary()} | {:error, Diagnostic.t()}
  def read_item(dir, %{"sha256" => sha, "size" => size, "key" => key}) do
    loc = %{"item" => key, "blob" => sha}

    case File.read(blob_path(dir, sha)) do
      {:ok, data} when byte_size(data) == size ->
        if Id.digest(data) == sha,
          do: {:ok, data},
          else:
            {:error, Diagnostic.error(:corrupt_snapshot, "a blob does not match its digest", loc)}

      {:ok, _} ->
        {:error, Diagnostic.error(:corrupt_snapshot, "a blob does not match its size", loc)}

      {:error, reason} ->
        {:error,
         Diagnostic.error(
           :corrupt_snapshot,
           "cannot read a blob: #{:file.format_error(reason)}",
           loc
         )}
    end
  end

  @doc "Deletes blobs that the manifest does not reference."
  @spec prune(Path.t(), manifest()) :: :ok
  def prune(dir, manifest) do
    keep =
      MapSet.new(for s <- manifest["sources"], i <- s["items"], do: blob_path(dir, i["sha256"]))

    root = Path.join(dir, "blobs/sha256")

    for sub <- ls(root), sub_dir = Path.join(root, sub), file <- ls(sub_dir) do
      path = Path.join(sub_dir, file)
      unless MapSet.member?(keep, path), do: File.rm!(path)
    end

    for sub <- ls(root), do: File.rmdir(Path.join(root, sub))
    :ok
  end

  @doc "The path of the blob with the given digest."
  @spec blob_path(Path.t(), String.t()) :: Path.t()
  def blob_path(dir, <<prefix::binary-size(2), rest::binary-size(62)>>),
    do: Path.join([dir, "blobs", "sha256", prefix, rest])

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.sort(names)
      {:error, _} -> []
    end
  end
end
