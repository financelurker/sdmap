# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Connector do
  @moduledoc """
  Connector `jar`: delivers one JAR file as the item `artifact`.

  ## Options

    * `path` (required): the JAR, relative to the configuration file

  The revision of the item is `sha256:<digest of the file>`. In mode
  `pinned`, the source's `revision` must be exactly that.

  The files of the source are the entries of the JAR: `file_reader/1`
  reads one by its full name in the archive (the `path` of a
  `resource_file`), within the limits of `SdmapJavaArchive.Zip`, so that
  analyzers of a file's content need not know how a JAR is built.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Diagnostic, Item}

  @impl true
  def type, do: "jar"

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
          do: {"/" <> key, "is not an option of the jar connector"}

    if errors ++ unknown == [], do: :ok, else: {:error, errors ++ unknown}
  end

  @impl true
  def acquire(source) do
    path = source.options["path"]
    file = Path.expand(path, source.base_dir)
    loc = %{"source" => source.id, "path" => path}

    with {:ok, %File.Stat{type: :regular}} <- File.stat(file),
         {:ok, digest} <- digest(file) do
      revision = "sha256:" <> digest

      if source.mode == :pinned and source.revision != revision do
        {:error,
         Diagnostic.error(
           :revision_mismatch,
           "the JAR does not match the pinned revision (it is #{revision})",
           loc
         )}
      else
        {:ok, [%Item{key: "artifact", content: {:file, file}, origin: path, revision: revision}]}
      end
    else
      {:ok, %File.Stat{}} ->
        {:error, Diagnostic.error(:not_a_file, "the path is not a regular file", loc)}

      {:error, reason} ->
        {:error,
         Diagnostic.error(:unreadable, "cannot read the JAR: #{:file.format_error(reason)}", loc)}
    end
  end

  @doc """
  Opens the JAR of the item `artifact` and returns a function that reads
  an entry by its full name, such as `BOOT-INF/classes/static/index.html`.
  """
  @impl true
  def file_reader(read_item) do
    loc = %{"item" => "artifact"}

    with {:ok, bytes} <- read_item.("artifact"),
         {:ok, entries, _problems} <- entries(bytes, loc) do
      by_name = Map.new(entries, &{&1.name, &1})
      {:ok, &read_entry(bytes, by_name, &1, loc)}
    end
  end

  defp entries(bytes, loc) do
    case Zip.entries(bytes) do
      {:ok, entries, problems} ->
        {:ok, entries, problems}

      {:error, reason} ->
        {:error, Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", loc)}
    end
  end

  defp read_entry(bytes, by_name, name, loc) do
    with {:ok, entry} <- Map.fetch(by_name, name),
         {:ok, content} <- Zip.read(bytes, entry) do
      {:ok, content}
    else
      :error ->
        {:error,
         Diagnostic.error(:unknown_entry, "the JAR has no such file", Map.put(loc, "entry", name))}

      {:error, reason} ->
        {:error,
         Diagnostic.warning(
           :skipped_entry,
           "skipped an entry: #{reason}",
           Map.put(loc, "entry", name)
         )}
    end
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
