# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFlyway.Analyzer do
  @moduledoc """
  Analyzer `flyway`: adds the database schema that a Java application's
  Flyway migrations create to the map of each artifact the `jar` analyzer
  found.

  It reads the SQL migrations below the artifact's classpath root
  (`BOOT-INF/classes/`, `WEB-INF/classes/`, or the JAR's root) in each
  location (default `db/migration`, with its subfolders), applies them in
  Flyway's order (`SdmapFlyway.Migrations`) with `SdmapSql.Schema`, and records
  the final state. SQL is only parsed, never executed.

  New elements, each a child of the artifact:

    * `dataset` (technology `sql`) for each table that exists after the
      last migration, with its final columns
    * `db_routine` for each stored function or procedure, with `reads`
      and `writes` links to the tables its body uses, and
    * `operation` (technology `sql`, concept `call`) through which it is
      called, with an `exposes` link from the routine

  The namespace of these contracts is the application
  (`SdmapSql.namespace/1`), so that the databases of different applications
  never meet in one contract.

  Warnings: `invalid_migration_name` for a file named like a versioned
  migration whose version is not a number, `duplicate_migration_version`
  for two migrations of the same version (Flyway refuses them; both are
  applied, by path), `skipped_entry` for a file that cannot be read.

  ## Options

    * `locations`: the folders below the classpath root that hold
      migrations (default `["db/migration"]`); a `classpath:` prefix is
      allowed
    * `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
      override the limits of `SdmapJavaArchive.Zip`
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapFlyway.Migrations
  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSql.Schema

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  @default_locations ["db/migration"]

  @impl true
  def type, do: "flyway"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "dataset:sql",
      "db_routine",
      "exposes:sql",
      "operation:sql",
      "reads:sql",
      "writes:sql"
    ]

  @impl true
  def reads, do: ["artifact", "library"]

  @doc """
  Applies if an artifact bundles Flyway: a library of the Maven group
  `org.flywaydb`, or, without coordinates, a file name starting with
  `flyway-`.
  """
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &flyway_library?/1)

  defp flyway_library?(%{type: "library", attributes: %{"group" => "org.flywaydb"}}), do: true

  defp flyway_library?(%{type: "library", attributes: %{"group" => g}}) when is_binary(g),
    do: false

  defp flyway_library?(%{type: "library", attributes: attributes}),
    do:
      attributes
      |> Map.get("path", "")
      |> Path.basename()
      |> String.starts_with?("flyway-")

  defp flyway_library?(_), do: false

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error("locations", value) do
    if is_list(value) and value != [] and Enum.all?(value, &location?/1),
      do: [],
      else: [{"/locations", "must be a non-empty list of folders inside the artifact"}]
  end

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the flyway analyzer"}]

  defp location?(value) when is_binary(value) do
    path = location(value)
    path != "" and not String.contains?(path, ["..", "\\", ":"])
  end

  defp location?(_), do: false

  # A location as a folder prefix below the classpath root.
  defp location(value) do
    value
    |> String.replace_prefix("classpath:", "")
    |> String.trim("/")
  end

  @impl true
  def analyze(input) do
    {locations, limit_options} = Map.pop(input.options, "locations", @default_locations)

    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(limit_options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    folders = locations |> Enum.map(&(location(&1) <> "/")) |> Enum.uniq() |> Enum.sort()

    artifacts =
      for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    results =
      for source <- input.sources,
          source.type == "jar",
          artifact = artifacts[source.id],
          artifact != nil,
          root = classpath_root(artifact),
          root != nil do
        analyze_artifact(artifact, root, folders, input.read, limits)
      end

    {:ok,
     %Contribution{
       elements: Enum.flat_map(results, & &1.elements),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  # An EAR holds its files in its modules.
  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  defp analyze_artifact(artifact, root, folders, read, limits) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, limits) do
      {migrations, problems} = migrations(bytes, entries, root, folders, loc)
      schema = apply_migrations(migrations)

      %{
        elements: tables(artifact, schema) ++ routines(artifact, schema),
        links: routine_links(artifact, schema),
        diagnostics: problems ++ duplicate_versions(migrations, loc)
      }
    else
      {:error, reason} when is_atom(reason) ->
        empty([Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", loc)])

      {:error, %Diagnostic{} = d} ->
        empty([d])
    end
  end

  defp empty(diagnostics), do: %{elements: [], links: [], diagnostics: diagnostics}

  ## Migrations

  # The migrations in the locations, sorted, with their content.
  defp migrations(bytes, entries, root, folders, loc) do
    found =
      for e <- entries,
          not String.ends_with?(e.name, "/"),
          String.starts_with?(e.name, root),
          path = String.replace_prefix(e.name, root, ""),
          Enum.any?(folders, &String.starts_with?(path, &1)) do
        migration(bytes, e, loc)
      end

    migrations = for {:ok, m} <- found, do: m
    problems = for {:error, d} <- found, do: d

    {Migrations.sort(migrations), Enum.sort_by(problems, & &1.location["entry"])}
  end

  defp migration(bytes, entry, loc) do
    with {:ok, m} <- Migrations.parse(entry.name),
         {:ok, content} <- Zip.read(bytes, entry) do
      {:ok, Map.put(m, :content, content)}
    else
      :ignore ->
        :ignore

      {:error, :invalid_version} ->
        {:error,
         warning(
           :invalid_migration_name,
           "the version of this migration is not a number; it is skipped",
           loc,
           entry.name
         )}

      {:error, reason} ->
        {:error, warning(:skipped_entry, "skipped an entry: #{reason}", loc, entry.name)}
    end
  end

  defp warning(code, message, loc, entry),
    do: Diagnostic.warning(code, message, Map.put(loc, "entry", entry))

  defp apply_migrations(migrations) do
    Enum.reduce(migrations, Schema.new(), fn m, schema ->
      Schema.apply(schema, SdmapSql.statements(m.content), m.path)
    end)
  end

  defp duplicate_versions(migrations, loc) do
    migrations
    |> Enum.filter(&(&1.kind == :versioned))
    |> Enum.group_by(&Migrations.normalize(&1.version))
    |> Enum.sort()
    |> Enum.flat_map(fn
      {_, [_one]} ->
        []

      {_, [first | rest]} ->
        for m <- rest do
          warning(
            :duplicate_migration_version,
            "this migration has the same version as #{first.path}",
            loc,
            m.path
          )
        end
    end)
  end

  ## Elements

  defp tables(artifact, schema) do
    for {key, t} <- Schema.tables(schema) do
      Element.new(
        "dataset",
        artifact.source,
        Contract.key("sql", SdmapSql.namespace(artifact), key),
        name: qualified(t),
        parent: artifact.id,
        layers: ["database"],
        attributes: %{
          "contract" => Contract.attribute("data", "sql", SdmapSql.namespace(artifact), key),
          "shape" => "table",
          "sql" =>
            compact(%{
              "schema" => t.schema,
              "columns" => Enum.map(t.columns, &%{"name" => &1.name, "type" => &1.type}),
              "primary_key" => t.primary_key,
              "references" => t.references
            }),
          "flyway" => %{"migrations" => t.files}
        }
      )
    end
  end

  defp routines(artifact, schema) do
    for {key, r} <- Schema.routines(schema),
        element <- [routine(artifact, key, r), operation(artifact, key, r)],
        do: element
  end

  defp routine(artifact, key, r) do
    Element.new("db_routine", artifact.source, key,
      name: qualified(r),
      parent: artifact.id,
      layers: ["database"],
      attributes: %{
        "sql" => sql_routine(r),
        "flyway" => %{"migrations" => r.files}
      }
    )
  end

  defp operation(artifact, key, r) do
    Element.new(
      "operation",
      artifact.source,
      Contract.key("sql", SdmapSql.namespace(artifact), key),
      name: qualified(r),
      parent: artifact.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("call", "sql", SdmapSql.namespace(artifact), key),
        "sql" => sql_routine(r)
      }
    )
  end

  defp sql_routine(r), do: compact(%{"routine" => Atom.to_string(r.kind), "schema" => r.schema})

  defp routine_links(artifact, schema) do
    tables = Map.new(tables(artifact, schema), &{&1.attributes["contract"]["address"], &1.id})

    for {key, r} <- Schema.routines(schema),
        routine = routine(artifact, key, r),
        link <- [
          Link.new("exposes", routine.id, operation(artifact, key, r).id)
          | uses(routine, r.reads, "reads", tables) ++ uses(routine, r.writes, "writes", tables)
        ],
        do: link
  end

  defp uses(routine, keys, type, tables) do
    for key <- keys,
        id = tables[key],
        id != nil,
        do: Link.new(type, routine.id, id)
  end

  defp qualified(%{schema: nil, name: name}), do: name
  defp qualified(%{schema: schema, name: name}), do: schema <> "." <> name

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
end
