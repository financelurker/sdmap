# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJpa.Analyzer do
  @moduledoc """
  Analyzer `jpa`: links the JPA entities of each artifact the `jar`
  analyzer found to the tables they map.

  It reads the annotations of the artifact's own classes (Jakarta and
  `javax` Persistence): `@Entity`, `@Table(name, schema)`, and on fields
  `@Id`, `@Column(name)`, `@JoinColumn(name)` with `@ManyToOne` or
  `@OneToOne`, and `@Transient`. Static and transient fields are not
  mapped. Nothing is executed.

  The table of an entity is the name of `@Table`, else the entity's name
  (`@Entity(name)`, else the simple class name), both through the physical
  naming strategy (`SdmJpa.Naming`). The strategy is, in this order: the
  application's configuration (`spring.jpa.hibernate.naming.physical-strategy`
  in its default profile, read with `SdmSpringConfig.Values`), the option
  `naming`, Spring Boot's `snake` if the artifact was packaged by Spring
  Boot (a Spring Boot version or layout), else Hibernate's `standard`. A
  strategy class that SDM does not know is reported
  (`unknown_naming_strategy`) and the next source is used. Columns are named the same way; a join column
  without a name is the field's name, `_`, and the referenced entity's id
  column.

  For each entity:

    * a `maps` link from the class to the table (`dataset`, technology
      `sql`, in the namespace of the application, `SdmSql.namespace/1`),
      with the attribute `fields`: each mapped field and its column (for
      a to-one relation, its join column), sorted by field
    * if no earlier analyzer (such as `flyway`) found the table, a new
      `dataset` with the columns, primary key and referenced tables the
      entities declare, and the attribute `jpa` with its `entities`
    * an enrichment of the class: layer `jpa` and attribute `jpa` with
      `entity` (its name) and `table`

  ## Options

    * `naming`: `snake` or `standard`, the physical naming strategy
  """

  @behaviour SdmSdk.Analyzer

  alias SdmJavaArchive.Zip
  alias SdmJpa.Naming
  alias SdmSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link}
  alias SdmSpec.Contract
  alias SdmSpringConfig.Values

  @strategy_key "spring.jpa.hibernate.naming.physical-strategy"

  @packages ["jakarta.persistence.", "javax.persistence."]
  @to_one ["ManyToOne", "OneToOne"]

  @impl true
  def type, do: "jpa"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @doc "Runs after `flyway`, if it runs: entities then map the tables it found."
  @impl true
  def runs_after, do: ["flyway"]

  @doc "Applies if a class is annotated with `@Entity` (Jakarta or `javax`)."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &entity?/1)

  defp entity?(%{type: "class", attributes: %{"annotations" => annotations}}),
    do: annotation(annotations, "Entity") != nil

  defp entity?(_), do: false

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error("naming", value) when value in ["snake", "standard"], do: []
  defp option_error("naming", _), do: [{"/naming", "must be \"snake\" or \"standard\""}]
  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the jpa analyzer"}]

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    results =
      for artifact <- input.elements,
          artifact.type == "artifact",
          do: analyze_artifact(artifact, input, by_id)

    {:ok,
     %Contribution{
       elements: Enum.flat_map(results, & &1.elements),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       enrichments: Enum.flat_map(results, & &1.enrichments),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  defp analyze_artifact(artifact, input, by_id) do
    {strategy, diagnostics} = strategy(artifact, input)
    ns = SdmSql.namespace(artifact)

    entities =
      for e <- input.elements,
          e.source == artifact.source,
          not Map.has_key?(e.attributes, "origin"),
          entity?(e),
          into: %{},
          do: {e.key, e}

    mapped =
      entities
      |> Enum.sort()
      |> Enum.map(fn {_key, class} -> entity(class, entities, strategy) end)

    tables =
      mapped
      |> Enum.group_by(& &1.address)
      |> Enum.sort()
      |> Enum.map(fn {address, list} -> {address, Enum.sort_by(list, & &1.class.key)} end)

    addresses = Map.new(mapped, &{&1.class.key, &1.address})

    new_tables =
      for {address, [first | _] = list} <- tables,
          id = Element.new("dataset", artifact.source, Contract.key("sql", ns, address)).id,
          not Map.has_key?(by_id, id),
          do: dataset(artifact, ns, {address, addresses}, first, list)

    %{
      elements: new_tables,
      links:
        for(
          m <- mapped,
          do:
            Link.new(
              "maps",
              m.class.id,
              Element.new("dataset", artifact.source, Contract.key("sql", ns, m.address)).id,
              compact(%{"fields" => m.field_columns})
            )
        ),
      enrichments:
        for m <- mapped do
          Enrichment.new(m.class.id,
            layers: ["jpa"],
            attributes: %{"jpa" => %{"entity" => m.entity, "table" => m.address}}
          )
        end,
      diagnostics: diagnostics
    }
  end

  ## Naming strategy

  defp strategy(artifact, input) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    case configured_strategy(artifact, input.read) do
      {:ok, strategy} ->
        {strategy, []}

      {:unknown, class, file} ->
        warning =
          Diagnostic.warning(
            :unknown_naming_strategy,
            "the naming strategy #{class} is not known; table names follow the next source",
            Map.put(loc, "entry", file)
          )

        {fallback(artifact, input.options), [warning]}

      :none ->
        {fallback(artifact, input.options), []}
    end
  end

  defp fallback(artifact, options) do
    case options do
      %{"naming" => "snake"} -> :snake
      %{"naming" => "standard"} -> :standard
      _ -> if spring_boot?(artifact), do: :snake, else: :standard
    end
  end

  # Packaged by Spring Boot: a Spring Boot version in the manifest, or the
  # Spring Boot layout.
  defp spring_boot?(artifact),
    do:
      is_binary(artifact.attributes["spring_boot_version"]) or
        artifact.attributes["layout"] == "spring-boot"

  # The strategy in the application's configuration files, in the default
  # profile.
  defp configured_strategy(artifact, read) do
    with prefix when is_binary(prefix) <- classpath_root(artifact),
         {:ok, bytes} <- read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes),
         config = Values.read(config_files(bytes, entries, prefix)),
         [candidate | _] <-
           for(c <- Values.value(config, @strategy_key), c.profile == "default", do: c) do
      case Naming.from_class(candidate.value) do
        {:ok, strategy} -> {:ok, strategy}
        :error -> {:unknown, candidate.value, hd(candidate.sources).file}
      end
    else
      _ -> :none
    end
  end

  defp config_files(bytes, entries, prefix) do
    for e <- entries,
        String.starts_with?(e.name, prefix),
        path = String.replace_prefix(e.name, prefix, ""),
        SdmSpringConfig.config_file(path) != :error,
        {:ok, content} <- [Zip.read(bytes, e)],
        do: %{path: path, entry: e.name, content: content}
  end

  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  ## Entities

  defp entity(class, entities, strategy) do
    annotations = class.attributes["annotations"]
    entity_name = value(annotation(annotations, "Entity"), "name") || simple_name(class.key)
    table = annotation(annotations, "Table")
    name = Naming.apply(strategy, value(table, "name") || entity_name)
    schema = with s when is_binary(s) <- value(table, "schema"), do: Naming.apply(strategy, s)
    fields = mapped_fields(class)
    columns = Enum.map(fields, &column(&1, entities, strategy))

    %{
      class: class,
      entity: entity_name,
      name: name,
      schema: schema,
      address: SdmSql.Schema.key(List.wrap(schema) ++ [name]),
      columns: columns,
      field_columns:
        Enum.zip_with(fields, columns, &%{"field" => &1["name"], "column" => &2["name"]})
        |> Enum.sort_by(&{&1["field"], &1["column"]}),
      primary_key:
        for(f <- fields, annotation(f["annotations"], "Id"), do: column_name(f, strategy)),
      references:
        for(
          f <- fields,
          target = entities[f["type"]],
          target != nil,
          to_one?(f),
          uniq: true,
          do: target
        )
    }
  end

  defp mapped_fields(class) do
    for f <- List.wrap(class.attributes["fields"]),
        not Enum.any?(f["access"] || [], &(&1 in ["static", "transient"])),
        annotation(f["annotations"], "Transient") == nil,
        not collection?(f),
        do: f
  end

  defp collection?(f),
    do:
      Enum.any?(
        ["OneToMany", "ManyToMany", "ElementCollection"],
        &annotation(f["annotations"], &1)
      )

  defp to_one?(f), do: Enum.any?(@to_one, &annotation(f["annotations"], &1))

  defp column(f, entities, strategy) do
    if to_one?(f) do
      %{"name" => join_column(f, entities, strategy), "type" => f["type"]}
    else
      %{"name" => column_name(f, strategy), "type" => f["type"]}
    end
  end

  defp column_name(f, strategy),
    do: Naming.apply(strategy, value(annotation(f["annotations"], "Column"), "name") || f["name"])

  # A join column without a name: the field, `_`, and the referenced
  # entity's id column.
  defp join_column(f, entities, strategy) do
    case value(annotation(f["annotations"], "JoinColumn"), "name") do
      name when is_binary(name) ->
        Naming.apply(strategy, name)

      nil ->
        id =
          case entities[f["type"]] do
            nil -> "id"
            target -> target |> mapped_fields() |> id_column(strategy)
          end

        Naming.apply(strategy, f["name"] <> "_" <> id)
    end
  end

  defp id_column(fields, strategy) do
    case Enum.find(fields, &annotation(&1["annotations"], "Id")) do
      nil -> "id"
      f -> column_name(f, strategy)
    end
  end

  defp dataset(artifact, ns, {address, addresses}, first, list) do
    references =
      for(m <- list, target <- m.references, uniq: true, do: addresses[target.key])
      |> Enum.sort()

    Element.new("dataset", artifact.source, Contract.key("sql", ns, address),
      name: if(first.schema, do: first.schema <> "." <> first.name, else: first.name),
      parent: artifact.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, address),
        "sql" =>
          compact(%{
            "schema" => first.schema,
            "columns" =>
              list |> Enum.flat_map(& &1.columns) |> Enum.uniq_by(&String.downcase(&1["name"])),
            "primary_key" => first.primary_key,
            "references" => references
          }),
        "jpa" => %{"entities" => Enum.map(list, & &1.class.key)}
      }
    )
  end

  ## Annotations

  defp annotation(annotations, simple) when is_list(annotations) do
    Enum.find(annotations, fn
      %{"type" => type} when is_binary(type) -> type in Enum.map(@packages, &(&1 <> simple))
      _ -> false
    end)
  end

  defp annotation(_, _), do: nil

  defp value(nil, _key), do: nil

  defp value(%{"values" => values}, key) do
    case values do
      %{^key => v} when is_binary(v) and v != "" -> v
      _ -> nil
    end
  end

  defp value(_, _), do: nil

  defp simple_name(class_name), do: class_name |> String.split([".", "$"]) |> List.last()

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
end
