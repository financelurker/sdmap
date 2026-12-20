# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMapReferences.Connector do
  @moduledoc """
  Connector `sdmap`: delivers the map of another project.

  ## Options

    * `path` (required): the map document, relative to the configuration
      file. A directory stands for the file `map.json` in it, so the output
      directory of the other project's `json` output can be named directly.
      The path may lead out of this project (`../other/sdmap/json`), but must
      not be absolute, because it is recorded in the map.
    * `include`: `reference` (the default) or `bundle`; see the
      specification's "References between maps".

  ## Items

    * `map`: the map document. Its revision is `sha256:<digest of the
      file>`; in mode `pinned`, the source's `revision` must be exactly that.
    * `reference`: the options that the analyzer records, `path` and
      `include`, as canonical JSON. They are part of the snapshot, so a
      `frozen` source keeps the options it was acquired with.

  Locations by URL will follow; the option `url` is refused until then.
  """

  @behaviour SdmapSdk.Connector

  alias SdmapSdk.{Diagnostic, Item}

  @includes ["reference", "bundle"]

  @impl true
  def type, do: "sdmap"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    errors = path_errors(options) ++ include_errors(options) ++ unknown_errors(options)
    if errors == [], do: :ok, else: {:error, errors}
  end

  defp path_errors(options) do
    case Map.fetch(options, "path") do
      {:ok, path} when is_binary(path) and path != "" ->
        if Path.type(path) == :relative,
          do: [],
          else: [{"/path", "must be a path relative to the configuration file"}]

      {:ok, _} ->
        [{"/path", "must be a non-empty string"}]

      :error ->
        [{"", "is missing the member path"}]
    end
  end

  defp include_errors(options) do
    case Map.fetch(options, "include") do
      {:ok, include} when include in @includes -> []
      {:ok, _} -> [{"/include", "must be reference or bundle"}]
      :error -> []
    end
  end

  defp unknown_errors(options) do
    for key <- Enum.sort(Map.keys(options)), key not in ["path", "include"] do
      if key == "url",
        do: {"/url", "is not supported yet; name the map with path"},
        else: {"/" <> key, "is not an option of the sdmap connector"}
    end
  end

  @doc "The value of the option `include`, with its default."
  @spec include(map()) :: String.t()
  def include(options), do: Map.get(options, "include", "reference")

  @impl true
  def acquire(source) do
    path = source.options["path"]
    loc = %{"source" => source.id, "path" => path}

    with {:ok, file} <- locate(Path.expand(path, source.base_dir), loc),
         {:ok, digest} <- digest(file, loc) do
      revision = "sha256:" <> digest

      if source.mode == :pinned and source.revision != revision do
        {:error,
         Diagnostic.error(
           :revision_mismatch,
           "the map does not match the pinned revision (it is #{revision})",
           loc
         )}
      else
        reference =
          SdmapSpec.CanonicalJson.encode!(%{"include" => include(source.options), "path" => path})

        {:ok,
         [
           %Item{key: "map", content: {:file, file}, origin: path, revision: revision},
           %Item{
             key: "reference",
             content: {:binary, reference},
             origin: "options",
             revision: "sha256:" <> SdmapSpec.Id.digest(reference)
           }
         ]}
      end
    end
  end

  defp locate(file, loc) do
    case File.stat(file) do
      {:ok, %File.Stat{type: :directory}} ->
        locate_file(Path.join(file, "map.json"), loc)

      _ ->
        locate_file(file, loc)
    end
  end

  defp locate_file(file, loc) do
    max = SdmapMapReferences.max_size()

    case File.stat(file) do
      {:ok, %File.Stat{type: :regular, size: size}} when size <= max ->
        {:ok, file}

      {:ok, %File.Stat{type: :regular}} ->
        {:error, Diagnostic.error(:too_large, "the map is larger than #{max} bytes", loc)}

      {:ok, %File.Stat{}} ->
        {:error, Diagnostic.error(:not_a_file, "the path is not a map file or directory", loc)}

      {:error, reason} ->
        {:error,
         Diagnostic.error(:unreadable, "cannot read the map: #{:file.format_error(reason)}", loc)}
    end
  end

  defp digest(file, loc) do
    hash =
      file
      |> File.stream!(65_536)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    {:ok, Base.encode16(hash, case: :lower)}
  rescue
    e in File.Error ->
      {:error,
       Diagnostic.error(:unreadable, "cannot read the map: #{:file.format_error(e.reason)}", loc)}
  end
end
