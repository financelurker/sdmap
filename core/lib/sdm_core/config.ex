# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Config do
  @moduledoc """
  Loads and validates a project configuration (see the specification's
  `configuration.md`).

  Paths in the configuration are relative to the directory of the
  configuration file; the loaded configuration holds them resolved. The map
  cache is in `cache`, by default `sdm/cache`; a configuration built
  without a `cache_dir` uses no cache.
  """

  alias SdmSdk.{Diagnostic, Source}

  @default_cache "sdm/cache"

  @enforce_keys [
    :path,
    :base_dir,
    :name,
    :snapshot_dir,
    :levels,
    :default_visibility,
    :sources,
    :analyzers,
    :outputs,
    :views
  ]
  defstruct @enforce_keys ++ [cache_dir: nil]

  @typedoc "A configured source, with the visibility level of its elements."
  @type source :: %{source: Source.t(), visibility: String.t(), pointer: String.t()}

  @typedoc "A configured analyzer."
  @type analyzer :: %{type: String.t(), enabled: boolean(), options: map(), pointer: String.t()}

  @typedoc "A configured output; `dir` is the resolved `path`."
  @type output :: %{
          type: String.t(),
          path: String.t(),
          dir: Path.t(),
          max_visibility: String.t(),
          options: map(),
          pointer: String.t()
        }

  @typedoc """
  A configured view; `layers` is `nil` if the view selects all layers,
  `abstractions` is `:all` if it selects all abstractions of the map.
  """
  @type view :: %{
          name: String.t(),
          layers: [String.t()] | nil,
          abstractions: :all | [String.t()],
          pointer: String.t()
        }

  @type t :: %__MODULE__{
          path: Path.t(),
          base_dir: Path.t(),
          name: String.t(),
          snapshot_dir: Path.t(),
          cache_dir: Path.t() | nil,
          levels: [String.t()],
          default_visibility: String.t(),
          sources: [source()],
          analyzers: [analyzer()],
          outputs: [output()],
          views: [view()] | nil
        }

  @doc """
  Reads, decodes and validates the configuration file at `path`. Errors name
  the offending value by JSON Pointer.
  """
  @spec load(Path.t()) :: {:ok, t()} | {:error, [Diagnostic.t()]}
  def load(path) do
    path = Path.expand(path)
    loc = %{"file" => path}

    with {:ok, source} <- read(path, loc),
         {:ok, doc} <- decode(source, loc),
         :ok <- validate(doc, loc) do
      {:ok, from_doc(doc, path)}
    end
  end

  @doc "Builds a configuration from a decoded, valid document."
  @spec from_doc(map(), Path.t()) :: t()
  def from_doc(doc, path) do
    base_dir = Path.dirname(path)
    vis = doc["visibility"]

    sources =
      for {s, i} <- doc["sources"] |> Enum.with_index() |> Enum.sort_by(fn {s, _} -> s["id"] end) do
        %{
          pointer: "/sources/#{i}",
          source: %Source{
            id: s["id"],
            type: s["type"],
            mode: mode(s["mode"]),
            base_dir: base_dir,
            revision: s["revision"],
            options: Map.get(s, "options", %{})
          },
          visibility: Map.get(s, "visibility", vis["default"])
        }
      end

    analyzers =
      for {a, i} <- Enum.with_index(Map.get(doc, "analyzers", [])),
          do: %{
            type: a["type"],
            enabled: Map.get(a, "enabled", true),
            options: Map.get(a, "options", %{}),
            pointer: "/analyzers/#{i}"
          }

    outputs =
      for {o, i} <- Enum.with_index(doc["outputs"]) do
        %{
          type: o["type"],
          path: o["path"],
          dir: Path.expand(o["path"], base_dir),
          max_visibility: o["max_visibility"],
          options: Map.get(o, "options", %{}),
          pointer: "/outputs/#{i}"
        }
      end

    views =
      if doc["views"] do
        for {v, i} <- Enum.with_index(doc["views"]) do
          %{
            name: v["name"],
            layers: if(v["layers"], do: Enum.sort(v["layers"])),
            abstractions: abstractions(Map.get(v, "abstractions", "all")),
            pointer: "/views/#{i}"
          }
        end
      end

    %__MODULE__{
      path: path,
      base_dir: base_dir,
      name: doc["name"],
      snapshot_dir: Path.expand(doc["snapshot"], base_dir),
      cache_dir: Path.expand(Map.get(doc, "cache", @default_cache), base_dir),
      levels: vis["levels"],
      default_visibility: vis["default"],
      sources: sources,
      analyzers: analyzers,
      outputs: outputs,
      views: views
    }
  end

  @doc "The acquisition mode named in a document, as an atom."
  @spec mode(String.t()) :: :frozen | :pinned | :refreshed
  def mode("frozen"), do: :frozen
  def mode("pinned"), do: :pinned
  def mode("refreshed"), do: :refreshed

  defp read(path, loc) do
    case File.read(path) do
      {:ok, source} ->
        {:ok, source}

      {:error, reason} ->
        {:error,
         [
           Diagnostic.error(
             :unreadable_config,
             "cannot read the configuration: #{:file.format_error(reason)}",
             loc
           )
         ]}
    end
  end

  defp decode(source, loc) do
    case JSON.decode(source) do
      {:ok, doc} ->
        {:ok, doc}

      {:error, _} ->
        {:error, [Diagnostic.error(:invalid_config, "the configuration is not valid JSON", loc)]}
    end
  end

  defp validate(doc, loc) do
    case SdmSpec.validate(:config, doc) do
      :ok ->
        :ok

      {:error, errors} ->
        {:error,
         for {pointer, message} <- errors do
           Diagnostic.error(
             :invalid_config,
             "#{pointer_text(pointer)}: #{message}",
             Map.put(loc, "pointer", pointer)
           )
         end}
    end
  end

  defp abstractions("all"), do: :all
  defp abstractions("none"), do: []
  defp abstractions(layers) when is_list(layers), do: Enum.sort(layers)

  defp pointer_text(""), do: "(top level)"
  defp pointer_text(pointer), do: pointer
end
