# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Acquire do
  @moduledoc """
  The acquire step: reads each configured source with its connector and
  writes the snapshot.

    * `frozen` sources keep their entry in the existing snapshot; it must
      exist.
    * `pinned` and `refreshed` sources are read again. A connector checks a
      pinned revision itself.

  A failing source is reported and keeps its previous entry, if any; the
  other sources are still acquired. Sources no longer configured are removed
  from the snapshot, and so are blobs nothing references.

  Acquire is the only step that reads outside the snapshot and the only one
  that records the time: as `retrieved_at` of each item, in the snapshot,
  never in an output.
  """

  require Logger

  alias SdmapCore.{Config, Plugins, Snapshot}
  alias SdmapSdk.{Diagnostic, Item}

  @typedoc """
  What acquire reports through its option `progress`: `{:sources, total}`
  first, then for each source, in the order of their ids,
  `{:source, id, :started}` and `{:source, id, status}` with its status as
  in `t:report/0`.
  """
  @type event ::
          {:sources, non_neg_integer()}
          | {:source, String.t(), :started | :acquired | :kept | :failed}

  @typedoc "What happened: the diagnostics, and per source `:acquired`, `:kept` or `:failed`."
  @type report :: %{
          diagnostics: [Diagnostic.t()],
          sources: %{String.t() => :acquired | :kept | :failed}
        }

  @doc """
  Runs acquire. Options:

    * `:now`: a function returning the current UTC time, for tests
    * `:progress`: a function that gets each `t:event/0` as acquire goes,
      for a progress display; the snapshot does not depend on it
  """
  @spec run(Config.t(), Plugins.t(), keyword()) :: {:ok, report()} | {:error, [Diagnostic.t()]}
  def run(config, plugins, opts \\ []) do
    now = Keyword.get(opts, :now, fn -> DateTime.utc_now() end)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)

    with :ok <- Plugins.check(plugins, config, [:connectors]),
         {:ok, old} <- existing(config.snapshot_dir) do
      old_entries = Map.new(old["sources"], &{&1["id"], &1})

      progress.({:sources, length(config.sources)})

      results =
        for s <- config.sources do
          id = s.source.id
          progress.({:source, id, :started})

          {status, _entry, _diagnostics} =
            result = acquire_source(s, old_entries[id], plugins, config, now)

          progress.({:source, id, status})
          {id, result}
        end

      entries = for {_, {_, entry, _}} <- results, entry != nil, do: entry
      manifest = %{Snapshot.empty() | "sources" => Enum.sort_by(entries, & &1["id"])}
      Snapshot.write_manifest(config.snapshot_dir, manifest)
      Snapshot.prune(config.snapshot_dir, manifest)

      report = %{
        diagnostics: Enum.flat_map(results, fn {_, {_, _, diagnostics}} -> diagnostics end),
        sources: Map.new(results, fn {id, {status, _, _}} -> {id, status} end)
      }

      Logger.info("acquire finished: #{map_size(report.sources)} sources")
      {:ok, report}
    end
  end

  defp existing(dir) do
    case Snapshot.read_manifest(dir) do
      {:ok, manifest} -> {:ok, manifest}
      {:error, :missing} -> {:ok, Snapshot.empty()}
      {:error, diagnostics} -> {:error, diagnostics}
    end
  end

  # Returns {status, manifest entry or nil, diagnostics}.
  defp acquire_source(%{source: %{mode: :frozen} = source} = s, old, _plugins, config, _now) do
    cond do
      old == nil ->
        {:failed, nil,
         [
           error(
             :missing_frozen_source,
             "the source is frozen, but the snapshot has no entry for it",
             s,
             config
           )
         ]}

      old["type"] != source.type ->
        {:failed, nil,
         [error(:frozen_type_mismatch, "the frozen entry has type #{old["type"]}", s, config)]}

      true ->
        {:kept, %{old | "mode" => "frozen"}, []}
    end
  end

  defp acquire_source(%{source: source} = s, old, plugins, config, now) do
    connector = Map.fetch!(plugins.connectors, source.type)

    with {:ok, items} <- call(connector, source, s, config),
         {:ok, items} <- check_items(items, s, config),
         {:ok, stored} <- store(items, config.snapshot_dir, s, config) do
      retrieved_at = now.() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

      entry = %{
        "id" => source.id,
        "type" => source.type,
        "mode" => Atom.to_string(source.mode),
        "items" =>
          for {item, blob} <- stored do
            %{
              "key" => item.key,
              "sha256" => blob.sha256,
              "size" => blob.size,
              "origin" => item.origin,
              "revision" => item.revision,
              "retrieved_at" => retrieved_at
            }
          end
      }

      {:acquired, entry, []}
    else
      {:error, diagnostic} -> {:failed, old, [diagnostic]}
    end
  end

  defp call(connector, source, s, config) do
    case connector.acquire(source) do
      {:ok, items} when is_list(items) ->
        {:ok, items}

      {:error, %Diagnostic{} = d} ->
        {:error, %{d | location: Map.put(d.location, "source", source.id)}}

      other ->
        {:error,
         error(
           :invalid_connector_result,
           "the connector returned #{inspect(other, limit: 3)}",
           s,
           config
         )}
    end
  rescue
    e ->
      {:error,
       error(:connector_crashed, "the connector failed: #{Exception.message(e)}", s, config)}
  end

  defp check_items(items, s, config) do
    valid? = fn
      %Item{key: k, origin: o, revision: r, content: {kind, _}} ->
        Enum.all?([k, o, r], &(is_binary(&1) and &1 != "" and String.valid?(&1))) and
          kind in [:binary, :file]

      _ ->
        false
    end

    cond do
      not Enum.all?(items, valid?) ->
        {:error,
         error(:invalid_connector_result, "the connector returned an invalid item", s, config)}

      length(Enum.uniq_by(items, & &1.key)) != length(items) ->
        {:error,
         error(
           :invalid_connector_result,
           "the connector returned two items with the same key",
           s,
           config
         )}

      true ->
        {:ok, Enum.sort_by(items, & &1.key)}
    end
  end

  defp store(items, dir, s, config) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case Snapshot.store(dir, item.content) do
        {:ok, blob} ->
          {:cont, {:ok, [{item, blob} | acc]}}

        {:error, message} ->
          {:halt, {:error, error(:store_failed, "cannot store an item: #{message}", s, config)}}
      end
    end)
    |> case do
      {:ok, stored} -> {:ok, Enum.reverse(stored)}
      error -> error
    end
  end

  defp error(code, message, s, config),
    do:
      Diagnostic.error(code, message, %{
        "source" => s.source.id,
        "file" => config.path,
        "pointer" => s.pointer
      })
end
