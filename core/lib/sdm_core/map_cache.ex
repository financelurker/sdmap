# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.MapCache do
  @moduledoc """
  Keeps the result of the analyzers between runs, so that a build of an
  unchanged snapshot does not analyze it again.

  The cache holds what the analyzers found: the elements (with their
  visibility), the links, the analyzers' status and their diagnostics. It is
  keyed by a digest of everything that result depends on (see `key/3`), so
  a hit gives exactly what an analysis would give. Everything after the
  analysis (the map document, the views, the outputs) is computed on every
  run.

      cache/
        .gitignore        ignores everything, so that the cache is not committed
        map-<key>.json    only the latest one is kept

  A cache file has two lines of canonical JSON: a header with the cache
  format, the key and the SHA-256 of the second line, and the entry. An
  entry is written only after its map was checked against the
  specification, so reading it checks the digest instead of every element
  (see `fetch/2`); on large maps that is the difference between seconds and
  minutes.

  The cache is not an output and is not filtered by visibility: it is as
  confidential as the snapshot. A cache file is only parsed as JSON, never
  loaded as code, and creates no atoms; a file that is unreadable, from
  another version or does not match its digest counts as a miss.
  """

  alias SdmCore.{Config, Plugins, Snapshot}
  alias SdmSdk.{Diagnostic, Element, Link}
  alias SdmSpec.{CanonicalJson, Id}

  @format 2
  @file_name ~r/\Amap-[0-9a-f]{64}\.json\z/

  @typedoc "What the analyzers found, as `SdmCore.Build` records it."
  @type entry :: %{
          elements: [Element.t()],
          links: [Link.t()],
          analyzers: [%{type: String.t(), version: String.t(), status: atom()}],
          diagnostics: [Diagnostic.t()]
        }

  @doc """
  The cache key: the digest of the canonical JSON of

    * the cache format,
    * the code of SDM that analyzes: the MD5 of every module of the
      applications of the core and the analyzer plugins, and of the `sdm_`
      applications they depend on (versions alone do not change while SDM
      is developed),
    * the configuration that the analysis depends on: the visibility levels,
      the sources with their visibility, and the configured analyzers with
      their options,
    * the snapshot manifest without retrieval times, which do not change
      what the analyzers find.

  The name, the outputs and the views of the configuration are not part of
  it, nor are paths outside the snapshot.
  """
  @spec key(Config.t(), Snapshot.manifest(), Plugins.t()) :: Id.t()
  def key(config, manifest, plugins) do
    Id.value_id(%{
      "format" => @format,
      "code" => code(plugins),
      "analyzers" =>
        for({type, module} <- Enum.sort(plugins.analyzers), do: [type, inspect(module)]),
      "config" => %{
        "levels" => config.levels,
        "sources" =>
          for(
            %{source: s, visibility: v, pointer: p} <- config.sources,
            do: %{"id" => s.id, "type" => s.type, "visibility" => v, "pointer" => p}
          ),
        "analyzers" =>
          for(
            a <- config.analyzers,
            do: %{
              "type" => a.type,
              "enabled" => a.enabled,
              "options" => a.options,
              "pointer" => a.pointer
            }
          )
      },
      "snapshot" => without_retrieval_times(manifest)
    })
  end

  defp without_retrieval_times(manifest) do
    Map.update!(manifest, "sources", fn sources -> Enum.map(sources, &without_times/1) end)
  end

  defp without_times(source),
    do: Map.update!(source, "items", fn items -> Enum.map(items, &without_time/1) end)

  defp without_time(item), do: Map.delete(item, "retrieved_at")

  defp code(plugins) do
    plugin_modules = Map.values(plugins.analyzers)

    apps =
      plugin_modules
      |> Enum.map(&:application.get_application/1)
      |> Enum.flat_map(fn
        {:ok, app} -> [app]
        :undefined -> []
      end)
      |> then(&closure([:sdm_core | &1], %{}))

    app_modules = Enum.flat_map(apps, &(Application.spec(&1, :modules) || []))

    (app_modules ++ plugin_modules)
    |> Enum.uniq()
    |> Enum.map(fn module ->
      Code.ensure_loaded(module)
      [inspect(module), md5(module)]
    end)
    |> Enum.sort()
  end

  # The application and the `sdm_` applications it depends on, transitively.
  defp closure([], seen), do: seen |> Map.keys() |> Enum.sort()

  defp closure([app | rest], seen) do
    if Map.has_key?(seen, app) do
      closure(rest, seen)
    else
      _ = Application.load(app)
      deps = (Application.spec(app, :applications) || []) |> Enum.filter(&sdm_app?/1)
      closure(deps ++ rest, Map.put(seen, app, true))
    end
  end

  defp sdm_app?(app), do: app |> Atom.to_string() |> String.starts_with?("sdm_")

  defp md5(module) do
    if function_exported?(module, :module_info, 1),
      do: module.module_info(:md5) |> Base.encode16(case: :lower),
      else: "missing"
  end

  @doc """
  Reads the entry for `key` from the cache in `dir`. `:miss` if there is
  none; `{:error, diagnostic}` (a warning) if there is one that cannot be
  used, which the caller treats as a miss.

  The entry was checked against the specification before it was written
  (see `put/3`), so reading it checks only that it is the file `put/3`
  wrote: its header names this format and key, and the SHA-256 of the rest
  matches the header. That guards against truncated or damaged files at a
  small fraction of the cost of validating every element again.
  """
  @spec fetch(Path.t(), Id.t()) :: {:ok, entry()} | :miss | {:error, Diagnostic.t()}
  def fetch(dir, key) do
    path = Path.join(dir, "map-#{key}.json")

    case File.read(path) do
      {:ok, data} ->
        with {:ok, body} <- verified_body(data, key),
             {:ok, doc} <- decode(body),
             {:ok, entry} <- from_doc(doc) do
          {:ok, entry}
        else
          {:error, why} ->
            {:error,
             Diagnostic.warning(
               :invalid_cache,
               "the cached map cannot be used (#{why}); analyzing again",
               %{"file" => path}
             )}
        end

      {:error, :enoent} ->
        :miss

      {:error, reason} ->
        {:error,
         Diagnostic.warning(
           :invalid_cache,
           "cannot read the cached map: #{:file.format_error(reason)}; analyzing again",
           %{"file" => path}
         )}
    end
  end

  # The header is the first line; the body, everything after it, must have
  # the digest the header names.
  defp verified_body(data, key) do
    with [header, body] <- :binary.split(data, "\n"),
         {:ok, %{"format" => @format, "key" => ^key, "sha256" => digest}} <- decode(header) do
      if digest == sha256(body), do: {:ok, body}, else: {:error, "the digest does not match"}
    else
      {:ok, _} -> {:error, "another format or key"}
      {:error, why} -> {:error, why}
      _ -> {:error, "no header"}
    end
  end

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp decode(data) do
    case JSON.decode(data) do
      {:ok, doc} -> {:ok, doc}
      {:error, _} -> {:error, "not valid JSON"}
    end
  end

  defp from_doc(%{"elements" => elements, "links" => links} = doc)
       when is_list(elements) and is_list(links) do
    with {:ok, analyzers} <- analyzers(doc["analyzers"]),
         {:ok, diagnostics} <- diagnostics(doc["diagnostics"]),
         true <- Enum.all?(elements, &is_map/1) and Enum.all?(links, &is_map/1) do
      {:ok,
       %{
         elements: Enum.map(elements, &element/1),
         links: Enum.map(links, &link/1),
         analyzers: analyzers,
         diagnostics: diagnostics
       }}
    else
      false -> {:error, "invalid elements or links"}
      error -> error
    end
  end

  defp from_doc(_doc), do: {:error, "invalid entry"}

  @statuses ~w(ran failed skipped excluded not_applicable)

  defp analyzers(list) when is_list(list) do
    if Enum.all?(
         list,
         &match?(%{"type" => _, "version" => _, "status" => s} when s in @statuses, &1)
       ),
       do:
         {:ok,
          for(
            a <- list,
            do: %{
              type: a["type"],
              version: a["version"],
              status: String.to_existing_atom(a["status"])
            }
          )},
       else: {:error, "invalid analyzers"}
  end

  defp analyzers(_), do: {:error, "invalid analyzers"}

  defp element(e) do
    %Element{
      id: e["id"],
      type: e["type"],
      key: e["key"],
      name: e["name"],
      source: e["source"],
      parent: e["parent"],
      layers: e["layers"],
      visibility: e["visibility"],
      attributes: e["attributes"]
    }
  end

  defp link(l),
    do: %Link{type: l["type"], from: l["from"], to: l["to"], attributes: l["attributes"]}

  # Codes are atoms in SDM's own code; a code that is no existing atom
  # cannot come from SDM, and is never created from the file.
  defp diagnostics(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn d, {:ok, acc} ->
      case diagnostic(d) do
        {:ok, diagnostic} -> {:cont, {:ok, [diagnostic | acc]}}
        :error -> {:halt, {:error, "invalid diagnostics"}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp diagnostics(_), do: {:error, "invalid diagnostics"}

  defp diagnostic(%{"severity" => s, "code" => c, "message" => m, "location" => l})
       when s in ["error", "warning"] and is_binary(c) and is_binary(m) and is_map(l) do
    if Enum.all?(l, fn {k, v} -> is_binary(k) and (is_binary(v) or is_integer(v)) end) do
      {:ok,
       %Diagnostic{
         severity: String.to_existing_atom(s),
         code: String.to_existing_atom(c),
         message: m,
         location: l
       }}
    else
      :error
    end
  rescue
    ArgumentError -> :error
  end

  defp diagnostic(_), do: :error

  @doc """
  Writes the entry for `key` into the cache in `dir`, replacing older
  entries. The caller has checked that its elements and links form a
  valid map; `fetch/2` relies on it. The file is written under a temporary name and then renamed, so
  that a concurrent reader never sees a partial file. Returns a warning if
  it cannot be written; the build goes on without it.
  """
  @spec put(Path.t(), Id.t(), entry()) :: :ok | {:error, Diagnostic.t()}
  def put(dir, key, entry) do
    name = "map-#{key}.json"
    tmp = Path.join(dir, ".#{name}.#{System.unique_integer([:positive])}.tmp")

    with :ok <- File.mkdir_p(dir),
         :ok <- ignore_file(dir),
         :ok <- File.write(tmp, encode(key, entry)),
         :ok <- File.rename(tmp, Path.join(dir, name)) do
      prune(dir, name)
    else
      {:error, reason} ->
        _ = File.rm(tmp)

        {:error,
         Diagnostic.warning(
           :cache_not_written,
           "cannot write the map cache: #{:file.format_error(reason)}",
           %{"dir" => dir}
         )}
    end
  end

  defp ignore_file(dir) do
    path = Path.join(dir, ".gitignore")
    if File.exists?(path), do: :ok, else: File.write(path, "*\n")
  end

  defp prune(dir, keep) do
    for name <- ls(dir), name != keep, Regex.match?(@file_name, name) do
      _ = File.rm(Path.join(dir, name))
    end

    :ok
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, _} -> []
    end
  end

  # A header line with the format, the key and the SHA-256 of the body, then
  # the body: the canonical JSON of the entry.
  defp encode(key, entry) do
    body = [CanonicalJson.encode!(to_doc(entry)), "\n"] |> IO.iodata_to_binary()
    header = %{"format" => @format, "key" => key, "sha256" => sha256(body)}
    [CanonicalJson.encode!(header), "\n", body]
  end

  defp to_doc(entry) do
    %{
      "analyzers" =>
        for(
          a <- entry.analyzers,
          do: %{"type" => a.type, "version" => a.version, "status" => Atom.to_string(a.status)}
        ),
      "elements" => Enum.map(entry.elements, &Element.to_json/1),
      "links" => Enum.map(entry.links, &Link.to_json/1),
      "diagnostics" =>
        for(
          d <- entry.diagnostics,
          do: %{
            "severity" => Atom.to_string(d.severity),
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }
        )
    }
  end
end
