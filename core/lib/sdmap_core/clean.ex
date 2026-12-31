# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Clean do
  @moduledoc """
  Removes what SDMap wrote for a project: the output directories, the map
  cache and the snapshot, so that the project folder is as before the first
  run.

  Only what SDMap itself creates is removed:

    * an output directory only if it has SDMap's marker file (see
      `SdmapCore.Writer`); a directory without it is reported and kept,
    * from the cache directory only the cache's own files (`map-*.bin`, `part-*.bin`,
      `map-*.json` of earlier versions, the output entries `output-*.json`,
      the view names `views.txt`, the query index `index-*/`, its `.gitignore` and temporary files); the directory goes if it is
      empty then,
    * from the snapshot directory only `manifest.json` and `blobs/`; the
      directory goes if it is empty then.

  Directories that become empty on the way up to the project folder, or to
  the folder that holds the project's folder elsewhere (such as
  `~/.cache/sdmap` for `~/.cache/sdmap/shop`), are removed too. The sources themselves (such as the JAR
  a `jar` source reads) are never touched.

  Removing the snapshot also removes the entries of `frozen` sources, which
  then cannot be rebuilt as they were: the next acquire reads them anew.
  """

  alias SdmapCore.{Config, KeptParts, OutputCache, QueryStore, ViewNames}
  alias SdmapSdk.Diagnostic

  @marker ".sdmap-output"
  @cache_file ~r/\A(map-[0-9a-f]{64}\.(json|bin)|\.map-[0-9a-f]{64}\.(json|bin)\.\d+\.tmp)\z/

  @typedoc """
  What was removed (paths relative to the project folder, absolute outside
  it) and what was kept.
  """
  @type report :: %{removed: [Path.t()], diagnostics: [Diagnostic.t()]}

  @doc "Removes the outputs, the cache and the snapshot."
  @spec run(Config.t()) :: {:ok, report()}
  def run(config) do
    results =
      for {dir, clean, loc} <- targets(config) do
        case clean.(dir) do
          :ok -> {:removed, dir}
          :absent -> :absent
          {:error, message} -> {:kept, Diagnostic.error(:not_removed, message, loc)}
        end
      end

    removed = for {:removed, dir} <- results, do: dir
    Enum.each(removed, &remove_empty_parents(&1, config.clean_bounds))

    {:ok,
     %{
       removed: removed |> Enum.map(&Path.relative_to(&1, config.base_dir)) |> Enum.sort(),
       diagnostics: for({:kept, d} <- results, do: d)
     }}
  end

  defp targets(config) do
    outputs =
      for o <- config.outputs,
          do: {o.dir, &output/1, %{"output" => o.type, "pointer" => o.pointer}}

    cache = if config.cache_dir, do: [{config.cache_dir, &cache/1, %{"dir" => "cache"}}], else: []

    outputs ++ cache ++ [{config.snapshot_dir, &snapshot/1, %{"dir" => "snapshot"}}]
  end

  defp output(dir) do
    case File.ls(dir) do
      {:error, :enoent} ->
        :absent

      {:ok, names} ->
        if @marker in names or names == [],
          do: rm_rf(dir),
          else: {:error, "the output directory was not created by SDMap; kept it"}

      {:error, reason} ->
        {:error, "cannot read the output directory: #{:file.format_error(reason)}"}
    end
  end

  defp cache(dir) do
    remove_own(dir, fn name ->
      Regex.match?(@cache_file, name) or OutputCache.entry_file?(name) or
        ViewNames.own_file?(name) or QueryStore.own_file?(name) or KeptParts.own_file?(name) or
        (name == ".gitignore" and File.read(Path.join(dir, name)) == {:ok, "*\n"})
    end)
  end

  defp snapshot(dir),
    do: remove_own(dir, &(&1 in ["manifest.json", "manifest.json.tmp", "blobs"]))

  # Removes the entries of `dir` that SDMap owns, then `dir` if it is empty.
  defp remove_own(dir, own?) do
    case File.ls(dir) do
      {:error, :enoent} ->
        :absent

      {:ok, names} ->
        Enum.each(names, &if(own?.(&1), do: File.rm_rf(Path.join(dir, &1))))

        case File.ls(dir) do
          {:ok, []} -> rm_rf(dir)
          _ -> :ok
        end

      {:error, reason} ->
        {:error, "cannot read the directory: #{:file.format_error(reason)}"}
    end
  end

  defp rm_rf(dir) do
    case File.rm_rf(dir) do
      {:ok, _} -> :ok
      {:error, reason, _} -> {:error, "cannot remove it: #{:file.format_error(reason)}"}
    end
  end

  defp remove_empty_parents(dir, bounds) do
    parent = Path.dirname(dir)

    if parent != dir and Enum.any?(bounds, &String.starts_with?(parent, &1 <> "/")) and
         File.rmdir(parent) == :ok,
       do: remove_empty_parents(parent, bounds)
  end
end
