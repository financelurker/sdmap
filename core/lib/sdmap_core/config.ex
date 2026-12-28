# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Config do
  @moduledoc """
  Loads and validates a project configuration (see the specification's
  `configuration.md`).

  Paths in the configuration are relative to the project folder; the loaded
  configuration holds them resolved. The project folder is the directory of
  the configuration file, unless its locations name it (see `load/1`).

  Where SDMap keeps what it writes comes from the configuration first, then
  from the project's locations (`t:locations/0`), then from defaults in the project
  folder:

  | What | Member | Location | Default |
  |---|---|---|---|
  | Snapshot | `snapshot` | `snapshot` | none, the member is required |
  | Map cache | `cache` | `cache` | `sdmap/cache` |
  | An output | `outputs[].path` | `data`, then a folder per output type | none, the member is required |
  | Server log | | `state` | the cache |
  | Server state | | `runtime` | the cache |

  A configuration built without a `cache_dir` uses no cache.
  """

  alias SdmapSdk.{Diagnostic, Source}

  @default_cache "sdmap/cache"

  @enforce_keys [
    :path,
    :base_dir,
    :clean_bounds,
    :name,
    :snapshot_dir,
    :sources,
    :analyzers,
    :outputs,
    :views
  ]
  defstruct @enforce_keys ++
              [
                cache_dir: nil,
                state_dir: nil,
                runtime_dir: nil,
                inferencers: [],
                dialects: [],
                services: %{}
              ]

  @typedoc "A configured source."
  @type source :: %{source: Source.t(), pointer: String.t()}

  @typedoc "A configured analyzer."
  @type analyzer :: %{type: String.t(), enabled: boolean(), options: map(), pointer: String.t()}

  @typedoc "A configured inferencer."
  @type inferencer :: %{
          type: String.t(),
          enabled: boolean(),
          options: map(),
          pointer: String.t()
        }

  @typedoc "A configured dialect."
  @type dialect :: %{type: String.t(), enabled: boolean(), options: map(), pointer: String.t()}

  @typedoc "A configured output; `dir` is the resolved `path`."
  @type output :: %{
          type: String.t(),
          path: String.t(),
          dir: Path.t(),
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

  @typedoc """
  The names under which the application is reached, by technology, each
  list sorted: what the map carries as `services`.
  """
  @type services :: %{String.t() => [String.t()]}

  @typedoc """
  Where a project's files are, as absolute paths, for a configuration that is
  not in the project folder: `root` is the project folder; `snapshot`,
  `cache`, `data`, `state` and `runtime` are the folders SDMap writes to for
  this project (see the module documentation).
  """
  @type locations :: %{
          optional(:root) => Path.t(),
          optional(:snapshot) => Path.t(),
          optional(:cache) => Path.t(),
          optional(:data) => Path.t(),
          optional(:state) => Path.t(),
          optional(:runtime) => Path.t()
        }

  @typedoc """
  A loaded configuration. `state_dir` holds the server's log and
  `runtime_dir` its state file. `clean_bounds` are the folders below which
  `SdmapCore.Clean` may remove directories that became empty.
  """
  @type t :: %__MODULE__{
          path: Path.t(),
          base_dir: Path.t(),
          clean_bounds: [Path.t()],
          name: String.t(),
          snapshot_dir: Path.t(),
          cache_dir: Path.t() | nil,
          state_dir: Path.t() | nil,
          runtime_dir: Path.t() | nil,
          sources: [source()],
          analyzers: [analyzer()],
          inferencers: [inferencer()],
          dialects: [dialect()],
          outputs: [output()],
          views: [view()] | nil,
          services: services()
        }

  @doc """
  Reads, decodes and validates the configuration file at `path`. Errors name
  the offending value by JSON Pointer.

  The project's locations come from the function that the application
  environment names under `:sdmap_core, :locations`, as `{module, function}`:
  it takes the expanded path and returns `{:ok, locations}` or
  `{:error, diagnostics}`. The command line names one that knows the
  user's folders; the core itself never looks at the environment of the
  process. Without one, a configuration has no locations.
  """
  @spec load(Path.t()) :: {:ok, t()} | {:error, [Diagnostic.t()]}
  def load(path) do
    path = Path.expand(path)
    loc = %{"file" => path}

    with {:ok, locations} <- locations(path),
         {:ok, source} <- read(path, loc),
         {:ok, doc} <- decode(source, loc),
         :ok <- validate(doc, loc),
         :ok <- located(doc, locations, loc) do
      {:ok, from_doc(doc, path, locations)}
    end
  end

  @doc """
  Builds a configuration from a decoded, valid document whose paths the
  `locations` complete (see `load/1`).
  """
  @spec from_doc(map(), Path.t(), locations()) :: t()
  def from_doc(doc, path, locations \\ %{}) do
    base_dir = Map.get(locations, :root, Path.dirname(path))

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
          }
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

    inferencers =
      for {inferencer, i} <- Enum.with_index(Map.get(doc, "inferencers", [])),
          do: %{
            type: inferencer["type"],
            enabled: Map.get(inferencer, "enabled", true),
            options: Map.get(inferencer, "options", %{}),
            pointer: "/inferencers/#{i}"
          }

    dialects =
      for {d, i} <- Enum.with_index(Map.get(doc, "dialects", [])),
          do: %{
            type: d["type"],
            enabled: Map.get(d, "enabled", true),
            options: Map.get(d, "options", %{}),
            pointer: "/dialects/#{i}"
          }

    outputs =
      for {o, i} <- Enum.with_index(doc["outputs"]) do
        %{
          type: o["type"],
          path: o["path"],
          dir: output_dir(o, base_dir, locations),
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

    cache_dir = located_dir(doc["cache"], base_dir, Map.get(locations, :cache, @default_cache))

    %__MODULE__{
      path: path,
      base_dir: base_dir,
      clean_bounds: clean_bounds(base_dir, locations),
      name: doc["name"],
      snapshot_dir: located_dir(doc["snapshot"], base_dir, locations[:snapshot]),
      cache_dir: cache_dir,
      state_dir: Map.get(locations, :state, cache_dir),
      runtime_dir: Map.get(locations, :runtime, cache_dir),
      sources: sources,
      analyzers: analyzers,
      inferencers: inferencers,
      dialects: dialects,
      outputs: outputs,
      views: views,
      services: Map.new(Map.get(doc, "services", %{}), fn {t, names} -> {t, Enum.sort(names)} end)
    }
  end

  defp locations(path) do
    case Application.get_env(:sdmap_core, :locations) do
      {module, function} -> apply(module, function, [path])
      nil -> {:ok, %{}}
    end
  end

  # A path of the document, relative to the project folder, or else the
  # location (absolute, or relative to the project folder for defaults).
  defp located_dir(nil, base_dir, location), do: Path.expand(location, base_dir)
  defp located_dir(path, base_dir, _location), do: Path.expand(path, base_dir)

  defp output_dir(%{"path" => path}, base_dir, _locations), do: Path.expand(path, base_dir)
  defp output_dir(%{"type" => type}, _base_dir, %{data: data}), do: Path.join(data, type)

  # The project folder, and the parent of each folder SDMap keeps for the
  # project elsewhere, such as `~/.cache/sdmap` for `~/.cache/sdmap/shop`.
  defp clean_bounds(base_dir, locations) do
    dirs = for key <- [:snapshot, :cache, :data, :state, :runtime], dir = locations[key], do: dir
    Enum.uniq([base_dir | Enum.map(dirs, &Path.dirname/1)])
  end

  # What the schema leaves optional because a location can stand for it: a
  # member without one is an error, as is a second output of one type
  # without a path, whose folder would be the same.
  defp located(doc, locations, loc) do
    missing_snapshot =
      if doc["snapshot"] == nil and locations[:snapshot] == nil,
        do: [{"/snapshot", "is required"}],
        else: []

    unplaced =
      for {o, i} <- Enum.with_index(doc["outputs"]),
          not Map.has_key?(o, "path"),
          do: {o["type"], i}

    missing_paths =
      for {i, message} <- missing_paths(unplaced, Map.has_key?(locations, :data)),
          do: {"/outputs/#{i}/path", message}

    case missing_snapshot ++ missing_paths do
      [] -> :ok
      errors -> {:error, Enum.map(errors, &location_error(&1, loc))}
    end
  end

  # Without a place for outputs, each needs a path; with one, every output
  # of a type but the first.
  defp missing_paths(unplaced, false), do: for({_, i} <- unplaced, do: {i, "is required"})

  defp missing_paths(unplaced, true) do
    unplaced
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {type, [_ | more]} -> Enum.map(more, &{&1, type}) end)
    |> Enum.sort()
    |> Enum.map(fn {i, type} -> {i, "is required for a second output of type #{type}"} end)
  end

  defp location_error({pointer, message}, loc),
    do:
      Diagnostic.error(
        :invalid_config,
        "#{pointer}: #{message}",
        Map.put(loc, "pointer", pointer)
      )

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
    case SdmapSpec.validate(:config, doc) do
      :ok ->
        :ok

      {:error, errors} ->
        {:error,
         for {pointer, message} <- errors do
           Diagnostic.error(
             :invalid_config,
             "#{pointer_text(pointer)}: #{removed(pointer, message)}",
             Map.put(loc, "pointer", pointer)
           )
         end}
    end
  end

  defp abstractions("all"), do: :all
  defp abstractions("none"), do: []
  defp abstractions(layers) when is_list(layers), do: Enum.sort(layers)

  # Earlier drafts of the configuration had visibility levels; a
  # configuration written for them names what to delete.
  @removed ~r{\A/(visibility|sources/\d+/visibility|outputs/\d+/max_visibility)\z}

  defp removed(pointer, "is not an allowed member" = message) do
    if pointer =~ @removed,
      do: "SDMap has no visibility levels any more; delete this member",
      else: message
  end

  defp removed(_pointer, message), do: message

  defp pointer_text(""), do: "(top level)"
  defp pointer_text(pointer), do: pointer
end
