# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Analyzer do
  @moduledoc """
  Analyzer `jpa`: links the JPA entities of each artifact the `jar`
  analyzer found to the tables they map. An application and the JARs that only it
  bundles are looked at as one artifact.

  It reads the annotations of the artifact's own classes (Jakarta and
  `javax` Persistence): `@Entity`, `@Table(name, schema)`,
  `@MappedSuperclass`, `@Inheritance`, `@DiscriminatorColumn`,
  `@DiscriminatorValue`, `@Embeddable`, `@AttributeOverride(s)`, and on
  fields `@Id`, `@EmbeddedId`, `@Embedded`, `@Column(name)`,
  `@JoinColumn(name)` with `@ManyToOne` or `@OneToOne`, and `@Transient`. Static and transient fields are not
  mapped. Nothing is executed. With property access the getters stand
  for the fields (`SdmapJpa.Access`). `@SecondaryTable(s)` adds a table for
  the fields whose `@Column(table)` names it, `@OrderColumn` and
  `@MapKeyColumn` add a column to the table of a collection, and a field
  with Hibernate's `@Formula` or on the inverse side of a `@OneToOne`
  (`mappedBy`) has no column.

  JPA's XML mapping files (`META-INF/orm.xml` and the `<mapping-file>`s of
  `persistence.xml`) map classes as the annotations do and win over them
  (`SdmapJpa.OrmMapping`), and so do Hibernate's `*.hbm.xml`
  (`SdmapJpa.HbmMapping`); a class the XML maps needs no annotation, and the
  analyzer applies to a map with a bundled JPA API or provider too. A file
  that maps a class the artifact does not have gives the warning
  `mapping_class_unknown`.

  The table of an entity is the name of `@Table`, else the entity's name
  (`@Entity(name)`, else the simple class name), both through the physical
  naming strategy (`SdmapJpa.Naming`). The strategy is, in this order: the
  application's configuration (`spring.jpa.hibernate.naming.physical-strategy`
  in its default profile, read with `SdmapSpringConfig.Values`); for a
  module, the configuration of the applications that bundle it if they
  agree; the option `naming`; Spring Boot's `snake` if the artifact, or
  every application that bundles it, was packaged by Spring Boot (a Spring
  Boot version or layout); else Hibernate's `standard`. A
  strategy class that SDMap does not know is reported
  (`unknown_naming_strategy`) and the next source is used. Columns are named the same way; a join column
  without a name is the field's name, `_`, and the referenced entity's id
  column. A relation's `targetEntity` names the entity it joins, else
  the field's type does.

  Inheritance follows the super classes of the artifact that are entities
  or `@MappedSuperclass`: their fields are inherited, and
  `@AttributeOverride(s)` on a class renames inherited columns. The root
  entity's `@Inheritance(strategy)` decides the tables: `SINGLE_TABLE`
  (the default) stores every class in the root's table, with the
  discriminator column of `@DiscriminatorColumn` (else `DTYPE`) and the
  value of `@DiscriminatorValue` (else the entity name); `JOINED` stores
  each entity's own fields in its own table, joined by the id;
  `TABLE_PER_CLASS` stores all fields in the table of each concrete
  class. An `@Embedded` or `@EmbeddedId` field, or a field whose type is
  an `@Embeddable`, stands for the embeddable's fields (`price.amount`),
  renamed by the field's `@AttributeOverride(s)`.

  A to-many field that owns its relation (no `mappedBy`) maps its class to
  more tables: `@ManyToMany` and `@OneToMany` to their join table
  (`@JoinTable`, else an implicit name: Spring Boot's owner table and
  field with `snake`, Hibernate's owner and target table with `standard`),
  `@OneToMany` with `@JoinColumn` to the foreign key in the target's
  table, and `@ElementCollection` to its collection table
  (`@CollectionTable`, else an implicit name).

  For each entity:

    * a `maps` link from the class to each table its objects are stored
      in (`dataset`, technology `sql`, in the namespace of the
      application, `SdmapSql.namespace/1`; for a module that applications
      of the map bundle, below each of them in its namespace,
      `SdmapSql.homes/2`), with the attribute `fields`:
      each mapped field (by path for embedded ones) and its column (for a
      to-one relation, its join column), sorted by field, with
      `declared_in` for inherited fields; in a hierarchy with a
      discriminator, the attribute `discriminator` (`column`, `value`)
    * if no earlier analyzer (such as `flyway`) found the table, a new
      `dataset` with the columns, primary key and referenced tables the
      entities declare, and the attribute `jpa` with its `entities`
    * an enrichment of the class: layer `jpa` and attribute `jpa` with
      `entity` (its name), `table`, and `named_queries` (`@NamedQuery`,
      `@NamedNativeQuery`, `@NamedStoredProcedureQuery`)
    * an enrichment of the artifact: attribute `jpa` with the
      `named_queries` of the XML mapping files outside the entities

  Lifecycle callbacks, entity listeners, Spring Data auditing and Envers
  `@Audited` are linked as cross-cutting behaviour (`SdmapJpa.Callbacks`),
  with what the XML mapping files say about them (`SdmapJpa.OrmXml`).

  ## Options

    * `naming`: `snake` or `standard`, the physical naming strategy
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Applications, Unreadable, Zip}
  alias SdmapJpa.{Access, Callbacks, Envers, HbmMapping, Naming, OrmMapping, OrmXml}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link, Options}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.Values

  @strategy_key "spring.jpa.hibernate.naming.physical-strategy"
  @default_schema_key "spring.jpa.properties.hibernate.default_schema"

  # Hibernate ignores what the code changes in the objects of such an entity.
  @immutable "org.hibernate.annotations.Immutable"
  @own_delete ~w(org.hibernate.annotations.SQLDelete org.hibernate.annotations.SoftDelete)
  @packages ["jakarta.persistence.", "javax.persistence."]
  @to_one ["ManyToOne", "OneToOne"]
  @to_many ["OneToMany", "ManyToMany"]
  # The cascades that change data, by the names of JPA and Hibernate.
  @cascades %{
    "ALL" => ["ALL"],
    "PERSIST" => ["PERSIST"],
    "MERGE" => ["MERGE"],
    "REMOVE" => ["REMOVE"],
    "DELETE" => ["REMOVE"],
    "SAVE_UPDATE" => ["MERGE", "PERSIST"]
  }
  @jpa_groups [
    "jakarta.persistence",
    "javax.persistence",
    "org.hibernate",
    "org.hibernate.orm",
    "org.eclipse.persistence",
    "org.apache.openjpa"
  ]
  @max_embedding 4
  @max_values 32

  @impl true
  def type, do: "jpa"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "artifact.jpa",
      "unit.jpa",
      "unit.stored_as",
      "component",
      "dataset:sql",
      "intercepts",
      "maps:sql",
      "writes:sql"
    ]

  @doc "Reads the tables (`dataset`) found so far: entities map those of a schema."
  @impl true
  def reads, do: ["artifact", "unit", "dataset:sql", "library", "function"]

  @doc "Applies if a class is annotated with `@Entity` or `@Embeddable` (Jakarta or `javax`)."
  @impl true
  def applies?(input),
    do: Enum.any?(input.elements, &(entity?(&1) or embeddable?(&1) or jpa_library?(&1)))

  # A bundled JPA API or provider: its XML mapping files may map classes
  # without annotations.
  defp jpa_library?(%{type: "library", attributes: %{"group" => group}}),
    do: group in @jpa_groups

  defp jpa_library?(_), do: false

  defp entity?(%{type: "unit", attributes: %{"annotations" => annotations}}),
    do: annotation(annotations, "Entity") != nil

  defp entity?(_), do: false

  @impl true
  def validate_options(options), do: Options.check(options, &option_error/2)

  defp option_error("naming", value) when value in ["snake", "standard"], do: []
  defp option_error("naming", _), do: [{"/naming", "must be \"snake\" or \"standard\""}]
  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the jpa analyzer"}]

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    jars = for source <- input.sources, source.type == "jar", do: source.id

    artifacts = for %{type: "artifact"} = e <- input.elements, e.source in jars, do: e
    applications = Values.applications(artifacts, input.elements, input.read)
    homes = SdmapSql.homes_by_source(artifacts, input.elements)

    results =
      SdmapSdk.Analyzer.map_nested(
        input,
        Applications.groups(artifacts, applications),
        "artifacts",
        &hd(&1).source,
        fn input -> Enum.group_by(input.elements, & &1.source) end,
        &analyze_application(&1, &2, &3, homes)
      )

    # Tables of modules that several artifacts map end up in one dataset.
    new_tables =
      results
      |> Enum.flat_map(& &1.tables)
      |> Enum.group_by(fn {home, ns, address, _m} -> dataset_id(home, ns, address) end)
      |> Enum.reject(fn {id, _} -> Map.has_key?(by_id, id) end)
      |> Enum.sort()
      |> Enum.map(fn {_id, [{home, ns, address, _} | _] = list} ->
        dataset(home, ns, address, list |> Enum.map(&elem(&1, 3)) |> Enum.sort_by(& &1.class.key))
      end)

    # Audit tables that no other analyzer or entity brought.
    taken = MapSet.new(Enum.map(new_tables, & &1.id))

    audit_tables =
      results
      |> Enum.flat_map(& &1.audit_tables)
      |> Enum.map(fn {home, ns, t} -> audit_dataset(home, ns, t) end)
      |> Enum.reject(&(Map.has_key?(by_id, &1.id) or MapSet.member?(taken, &1.id)))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    {:ok,
     %Contribution{
       elements:
         new_tables ++
           audit_tables ++
           (results
            |> Enum.flat_map(& &1.elements)
            |> Enum.uniq_by(& &1.id)
            |> Enum.sort_by(& &1.id)),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       enrichments: Enum.flat_map(results, & &1.enrichments),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  # An application and the JARs that only it bundles as one. The tables of its entities
  # belong to the applications that bundle it (`SdmapSql.homes/2`), else to itself.
  defp analyze_application([artifact | _] = group, input, by_source, homes) do
    elements = Enum.flat_map(group, &Map.get(by_source, &1.source, []))

    # Of several classes with one name the first on the classpath counts.
    classes =
      for %{type: "unit"} = e <- Enum.reverse(elements),
          not Map.has_key?(e.attributes, "origin"),
          into: %{},
          do: {e.key, e}

    archives =
      if classes == %{}, do: [], else: for(a <- group, z = archive(a, input.read), do: z)

    files = mapping_files(archives)
    {hbm, hbm_diagnostics} = archives |> Enum.flat_map(&hbm_files/1) |> HbmMapping.read()
    mapping = OrmMapping.combine(OrmMapping.read(files), hbm)

    {classes, methods} =
      OrmMapping.classes(classes, methods_of(elements, classes), mapping)

    classes = classes |> Access.apply(methods) |> OrmMapping.attributes(mapping)
    unknown = hbm_diagnostics ++ OrmMapping.unknown(mapping, classes)

    embedded = embedded(classes)

    case for({key, e} <- classes, entity?(e), into: %{}, do: {key, e}) do
      entities when entities == %{} ->
        %{
          tables: [],
          audit_tables: [],
          elements: [],
          links: [],
          enrichments: embedded,
          diagnostics: unknown
        }

      entities ->
        found = {elements, files, mapping, methods}
        homes = homes[artifact.source]
        found = analyze_entities(group, input, classes, entities, found, homes)

        %{
          found
          | enrichments: embedded ++ found.enrichments,
            diagnostics: found.diagnostics ++ unknown
        }
    end
  end

  # The classes that are stored within others: embeddables, and classes
  # that a field embeds.
  defp embedded(classes) do
    held =
      for {_key, e} <- classes,
          f <- List.wrap(e.attributes["fields"]),
          embedded?(f),
          into: MapSet.new(),
          do: f["type"]

    for {key, e} <- Enum.sort(classes),
        not entity?(e) and (embeddable?(e) or key in held),
        do: Enrichment.new(e.id, attributes: %{"stored_as" => "embedded"})
  end

  # The methods of the application's classes, by the class's id.
  defp methods_of(elements, classes) do
    ids = MapSet.new(Map.values(classes), & &1.id)

    elements
    |> Enum.filter(&(&1.type == "function" and MapSet.member?(ids, &1.parent)))
    |> Enum.group_by(& &1.parent)
  end

  defp analyze_entities([artifact | _] = group, input, classes, entities, found, homes) do
    {elements, files, mapping, methods} = found
    config = config(group, input.read)
    {orm, orm_diagnostics} = OrmXml.read(files)
    bundling = bundling(artifact, homes, input.read)

    {strategy, diagnostics} = strategy(artifact, input, config, bundling)

    ctx = %{
      classes: classes,
      entities: entities,
      strategy: strategy,
      default_schema: default_schema(config, bundling, mapping)
    }

    ctx = Map.put(ctx, :inherited, inherited(entities, ctx))
    total = map_size(entities)

    by_class =
      entities
      |> Enum.sort()
      |> Enum.with_index(1)
      |> Enum.map(fn {{_key, class}, done} ->
        mappings = entity(class, ctx)
        input.progress.(done, total, "entities")
        {class, mappings}
      end)

    primary = for {class, [first | _]} <- by_class, into: %{}, do: {class.key, first}
    addresses = Map.new(primary, fn {key, m} -> {key, m.address} end)

    collections =
      for {class, [_ | _]} <- by_class,
          m <- collection_mappings(class, primary, ctx),
          do: m

    mapped =
      (Enum.flat_map(by_class, &elem(&1, 1)) ++ collections)
      |> Enum.map(&%{&1 | references: for(t <- &1.references, a = addresses[t.key], do: a)})
      |> merge_mappings()

    lineages = for {_key, e} <- Enum.sort(entities), not abstract?(e), do: {e, lineage(e, ctx)}
    own_deletes = own_deletes(entities, ctx)
    elements = with_methods(elements, methods)
    callbacks = Callbacks.analyze(artifact, lineages, classes, elements, orm)
    audit = audit_tables(artifact, by_class, callbacks.links, config)

    %{
      tables: for(m <- mapped, {home, ns} <- homes, do: {home, ns, m.address, m}),
      audit_tables: for(t <- audit, {home, ns} <- homes, do: {home, ns, t}),
      elements: callbacks.elements,
      links:
        callbacks.links ++
          for(
            {home, ns} <- homes,
            l <- Envers.links(artifact, audit, &dataset_id(home, ns, &1)),
            do: l
          ) ++
          maps_links(mapped, homes),
      enrichments:
        for {class, mappings} <- by_class do
          Enrichment.new(class.id,
            layers: ["jpa"],
            attributes: %{
              "stored_as" => "entity",
              "jpa" => entity(class, mappings, own_deletes, ctx)
            }
          )
        end ++ unit_queries(artifact, mapping),
      diagnostics: diagnostics ++ orm_diagnostics ++ callbacks.diagnostics ++ deep(lineages, ctx)
    }
  end

  defp entity(class, mappings, own_deletes, ctx) do
    compact(%{
      "entity" => entity_name(class),
      "table" => table_of(mappings),
      "associations" => associations(class, ctx),
      "named_queries" => named_queries(class),
      "own_delete" => if(class.key in own_deletes, do: true)
    })
  end

  defp maps_links(mapped, homes) do
    for m <- mapped, {home, ns} <- homes do
      Link.new(
        "maps",
        m.class.id,
        dataset_id(home, ns, m.address),
        compact(%{
          "fields" => m.field_columns,
          "discriminator" => m.discriminator,
          "collection" => if(m.collection, do: true)
        })
      )
    end
  end

  # The tables Envers writes for the entities it audits: those with a
  # callback link from its component.
  defp audit_tables(artifact, by_class, links, config) do
    envers = SdmapSdk.Aspect.id(artifact, "hibernate_envers", "audit")

    audited =
      for %Link{type: "intercepts", from: ^envers, to: to} <- links, into: MapSet.new(), do: to

    Envers.tables(by_class, audited, affix(config))
  end

  defp affix(config) do
    {prefix_key, suffix_key} = Envers.keys()
    {setting(config, prefix_key) || "", setting(config, suffix_key) || "_AUD"}
  end

  # The default schema of the artifact's configuration; for a module, the
  # one that all applications bundling it configure.
  # The default schema of the configuration, else of the persistence
  # unit's defaults in the XML mapping files.
  defp default_schema(config, bundling, mapping),
    do:
      setting(config, @default_schema_key) || agreed(bundling, &setting(&1, @default_schema_key)) ||
        mapping.schema

  # The applications that bundle a module, with their configuration.
  defp bundling(artifact, homes, read) do
    for {home, _ns} <- homes,
        home.id != artifact.id,
        uniq: true,
        do: {home, config([home], read)}
  end

  # The value that all applications bundling a module have, or nil.
  defp agreed(bundling, value) do
    case bundling |> Enum.map(fn {_home, config} -> value.(config) end) |> Enum.uniq() do
      [v] -> v
      _ -> nil
    end
  end

  defp setting(nil, _key), do: nil

  defp setting(config, key) do
    case for(c <- Values.value(config, key), c.profile == "default", do: c) do
      [c | _] when is_binary(c.value) -> c.value
      _ -> nil
    end
  end

  defp dataset_id(home, ns, address),
    do: Element.new("dataset", home.source, Contract.key("sql", ns, address)).id

  defp table_of([m | _]), do: m.address
  defp table_of([]), do: nil

  # Mappings of one class to one table, such as a class whose to-many
  # field has its foreign key in the table of its own entity, are one.
  defp merge_mappings(mapped) do
    mapped
    |> Enum.group_by(&{&1.class.id, &1.address})
    |> Enum.sort()
    |> Enum.map(fn {_, [first | rest]} ->
      Enum.reduce(rest, first, fn m, acc ->
        %{
          acc
          | columns: acc.columns ++ m.columns,
            field_columns:
              Enum.sort_by(
                Enum.uniq(acc.field_columns ++ m.field_columns),
                &{&1["field"], &1["column"]}
              ),
            references: Enum.uniq(acc.references ++ m.references),
            primary_key: if(acc.primary_key == [], do: m.primary_key, else: acc.primary_key),
            collection: acc.collection and m.collection
        }
      end)
    end)
  end

  ## Naming strategy

  defp strategy(artifact, input, config, bundling) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    case configured_strategy(config, bundling) do
      {:ok, strategy} ->
        {strategy, []}

      {:unknown, class, file} ->
        warning =
          Diagnostic.warning(
            :unknown_naming_strategy,
            "the naming strategy #{class} is not known; table names follow the next source",
            Map.put(loc, "entry", file)
          )

        {fallback(artifact, input.options, bundling), [warning]}

      :none ->
        {fallback(artifact, input.options, bundling), []}
    end
  end

  defp fallback(artifact, options, bundling) do
    boot? =
      spring_boot?(artifact) or
        (bundling != [] and Enum.all?(bundling, fn {home, _} -> spring_boot?(home) end))

    case options do
      %{"naming" => "snake"} -> :snake
      %{"naming" => "standard"} -> :standard
      _ -> if boot?, do: :snake, else: :standard
    end
  end

  # Packaged by Spring Boot: a Spring Boot version in the manifest, or the
  # Spring Boot layout.
  defp spring_boot?(artifact),
    do:
      is_binary(artifact.attributes["spring_boot_version"]) or
        artifact.attributes["layout"] == "spring-boot"

  # The artifact's bytes, entries and classpath root, or nil.
  defp archive(artifact, read) do
    with prefix when is_binary(prefix) <- Zip.classpath_root(artifact.attributes["layout"]),
         {:ok, bytes} <- read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes) do
      by_name = Map.new(entries, &{&1.name, &1})
      source = artifact.source
      %{source: source, bytes: bytes, entries: entries, by_name: by_name, prefix: prefix}
    else
      _ -> nil
    end
  end

  # The configuration that the artifacts have as one application, or nil.
  defp config(artifacts, read) do
    case Values.read_artifacts(artifacts, &read.(&1, "artifact"), Zip.default_limits()) do
      {:ok, config} -> config
      _ -> nil
    end
  end

  # The XML mapping files of the persistence units of the archives, each in the order of
  # `OrmXml.paths/1`. A file is that of its archive, else the first on the classpath.
  defp mapping_files(archives) do
    for a <- archives,
        persistence <- [file(a, "META-INF/persistence.xml")],
        path <- OrmXml.paths(persistence && persistence.content),
        found = Enum.find_value([a | archives], &file(&1, path)),
        found != nil,
        uniq: true,
        do: found
  end

  # Spring Boot's plugins put the classpath's `META-INF` at the root of the JAR, not
  # below the classes.
  defp file(a, path) do
    entry = a.by_name[a.prefix <> path] || a.by_name[path]

    case entry && Zip.read(a.bytes, entry) do
      {:ok, content} -> %{source: a.source, entry: entry.name, content: content}
      _ -> nil
    end
  end

  # Hibernate's mapping files of an archive, in the order of their names.
  defp hbm_files(a) do
    for e <- Enum.sort_by(a.entries, & &1.name),
        String.starts_with?(e.name, a.prefix),
        HbmMapping.file?(e.name),
        {:ok, c} <- [Zip.read(a.bytes, e)],
        do: %{source: a.source, entry: e.name, content: c}
  end

  # The strategy of the artifact's configuration, else the one that all
  # applications bundling it configure.
  defp configured_strategy(config, bundling) do
    with :none <- configured_strategy(config) do
      case agreed(bundling, &configured_strategy/1) do
        {:ok, _} = ok -> ok
        _ -> :none
      end
    end
  end

  defp configured_strategy(nil), do: :none

  defp configured_strategy(config) do
    case for(c <- Values.value(config, @strategy_key), c.profile == "default", do: c) do
      [candidate | _] ->
        case Naming.from_class(candidate.value) do
          {:ok, strategy} -> {:ok, strategy}
          :error -> {:unknown, candidate.value, hd(candidate.sources).file}
        end

      _ ->
        :none
    end
  end

  ## Entities

  # The tables an entity's objects are stored in, each with the fields
  # stored there: one table, except for `JOINED`, where each entity of the
  # hierarchy has a table of its own for the fields it declares.
  defp entity(class, ctx) do
    lineage = lineage(class, ctx)
    root = lineage |> Enum.filter(&entity?/1) |> List.last()
    strategy = inheritance(root)
    overrides = class_overrides(lineage)
    ctx = Map.put(ctx, :immutable?, has?(root, [@immutable]))

    case strategy do
      "JOINED" ->
        joined(class, lineage, root, overrides, ctx)

      "TABLE_PER_CLASS" ->
        fields = fields_of(lineage, overrides, ctx)

        if abstract?(class),
          do: [],
          else: [mapping(class, class, fields, ctx) | secondary(class, lineage, fields, ctx)]

      _single_table ->
        fields = fields_of(lineage, overrides, ctx)

        [
          mapping(class, root, fields, ctx,
            discriminator: discriminator(class, root, strategy, ctx)
          )
          | secondary(class, lineage, fields, ctx)
        ]
    end
  end

  # The table of `@Table(name, schema)`, else of the entity's name.
  defp primary_table(owner, ctx) do
    table = annotation(owner.attributes["annotations"], "Table")
    name = Naming.apply(ctx.strategy, value(table, "name") || entity_name(owner))
    {name, schema_of(table, ctx)}
  end

  # `@SecondaryTable(s)` of the classes of the lineage: a table for each,
  # with the id (by `pkJoinColumns`, else the id's column) and the fields
  # whose `@Column(table)` names it, referring to the entity's table.
  defp secondary(class, lineage, fields, ctx) do
    ids = Enum.filter(fields, & &1.id)

    for c <- lineage,
        t <- secondary_tables(c.attributes["annotations"]),
        name = value(t, "name"),
        is_binary(name),
        uniq: true,
        do: secondary_mapping(class, c, t, Naming.apply(ctx.strategy, name), {ids, fields}, ctx)
  end

  defp secondary_mapping(class, declarer, table, name, {ids, fields}, ctx) do
    own = Enum.filter(fields, &(&1.table == name))

    id_fields =
      case first_column(table, "pkJoinColumns") do
        nil -> ids
        pk -> for f <- ids, do: %{f | column: Naming.apply(ctx.strategy, pk)}
      end

    mapping(class, declarer, id_fields ++ own, ctx,
      table: {name, schema_of(table, ctx)},
      references: [class]
    )
  end

  defp secondary_tables(annotations) do
    many =
      case raw(annotation(annotations, "SecondaryTables"), "value") do
        list when is_list(list) -> list
        _ -> []
      end

    List.wrap(annotation(annotations, "SecondaryTable")) ++ many
  end

  # A table for each entity of the lineage, with the fields declared there;
  # the tables below the root repeat its id and refer to its table.
  defp joined(class, lineage, root, overrides, ctx) do
    id_fields = root_ids(lineage, root, overrides, ctx)
    discriminator = discriminator(class, root, "JOINED", ctx)

    for {owner, members} <- segments(lineage) do
      own = fields_of(members, overrides, ctx)

      if owner == root,
        do: mapping(class, owner, own, ctx, discriminator: discriminator),
        else:
          mapping(class, owner, id_fields ++ own, ctx,
            references: [root],
            discriminator: discriminator
          )
    end
  end

  # The entities whose rows a delete may leave where they are: those with SQL
  # of their own for it, those below them, and those above, as an object of
  # such a class is also deleted as one of theirs.
  defp own_deletes(entities, ctx) do
    for {_key, entity} <- entities,
        lineage = lineage(entity, ctx),
        own = Enum.find_index(lineage, &own_delete?/1),
        class <- if(own == 0, do: lineage, else: [entity]),
        into: MapSet.new(),
        do: class.key
  end

  defp own_delete?(class), do: has?(class, @own_delete)

  defp has?(class, types),
    do: Enum.any?(List.wrap(class.attributes["annotations"]), &(&1["type"] in types))

  # The entities with fields in more embeddables inside each other than followed.
  defp deep(lineages, ctx) do
    for {class, lineage} <- lineages,
        fields = for(%{deep: true, field: f} <- fields_of(lineage, %{}, ctx), do: f),
        fields != [] do
      Diagnostic.warning(
        :limit_exceeded,
        "the columns of #{Enum.join(Enum.sort(fields), ", ")} are not known: " <>
          "more than #{@max_embedding} embeddables inside each other are not followed",
        %{"element" => class.id}
      )
    end
  end

  # The class, then its super classes that are entities or mapped super
  # classes of the artifact, nearest first.
  defp lineage(class, ctx), do: lineage(class, ctx, [])

  defp lineage(class, ctx, acc) do
    acc = [class | acc]
    parent = ctx.classes[class.attributes["super"]]

    if parent != nil and parent not in acc and
         (entity?(parent) or mapped_superclass?(parent)),
       do: lineage(parent, ctx, acc),
       else: Enum.reverse(acc)
  end

  # The lineage cut into one part per entity: the entity and the mapped
  # super classes between it and the next entity above.
  defp segments(lineage) do
    lineage
    |> Enum.chunk_while(
      nil,
      fn c, acc ->
        cond do
          acc == nil -> {:cont, {c, [c]}}
          entity?(c) -> {:cont, {elem(acc, 0), Enum.reverse(elem(acc, 1))}, {c, [c]}}
          true -> {:cont, {elem(acc, 0), [c | elem(acc, 1)]}}
        end
      end,
      fn
        nil -> {:cont, nil}
        {owner, members} -> {:cont, {owner, Enum.reverse(members)}, nil}
      end
    )
    |> Enum.map(fn {owner, members} -> {owner, Enum.reverse(members)} end)
  end

  defp inheritance(root) do
    case raw(annotation(root.attributes["annotations"], "Inheritance"), "strategy") do
      %{"constant" => c} when c in ["JOINED", "TABLE_PER_CLASS"] -> c
      _ -> "SINGLE_TABLE"
    end
  end

  # The id fields of the root, which every table of a `JOINED` hierarchy
  # repeats as its primary key.
  defp root_ids(lineage, root, overrides, ctx) do
    {_owner, members} = Enum.find(segments(lineage), fn {owner, _} -> owner == root end)
    members |> fields_of(overrides, ctx) |> Enum.filter(& &1.id)
  end

  defp mapping(class, owner, fields, ctx, opts \\ []) do
    {name, schema} = opts[:table] || primary_table(owner, ctx)

    # A field whose column is in a secondary table is not in this one.
    fields = Enum.filter(fields, &(&1.table in [nil, name] or opts[:table] != nil))

    discriminator = opts[:discriminator]

    extra =
      if discriminator,
        do: [%{"name" => discriminator["column"], "type" => "java.lang.String"}],
        else: []

    %{
      class: class,
      name: name,
      schema: schema,
      address: SdmapSql.Schema.key(List.wrap(schema) ++ [name]),
      columns: Enum.map(fields, &%{"name" => &1.column, "type" => &1.type}) ++ extra,
      field_columns:
        fields
        |> Enum.map(fn f ->
          compact(%{
            "field" => f.field,
            "column" => f.column,
            "declared_in" => if(f.declared_in != class.key, do: f.declared_in),
            "key" => mark(f.id),
            "generated" => mark(f.generated),
            "version" => mark(f.version),
            "values" => f.values
          })
          |> Map.merge(if(f.written_on, do: %{"written_on" => f.written_on}, else: %{}))
        end)
        |> Enum.sort_by(&{&1["field"], &1["column"]}),
      primary_key: for(f <- fields, f.id, do: f.column),
      references:
        Enum.uniq(for(f <- fields, f.target != nil, do: f.target) ++ (opts[:references] || [])),
      discriminator: discriminator,
      collection: false
    }
  end

  # The operations that write a column, if not both.
  defp written_on(insertable, updatable) when false in [insertable, updatable] do
    if(insertable == false, do: [], else: ["create"]) ++
      if updatable == false, do: [], else: ["update"]
  end

  defp written_on(_insertable, _updatable), do: nil

  defp mark(true), do: true
  defp mark(_), do: nil

  # The discriminator of a class in a hierarchy: its column (from the
  # root's `@DiscriminatorColumn`, else `DTYPE`) and its value (from
  # `@DiscriminatorValue`, else the entity name). `SINGLE_TABLE` always
  # has one if the hierarchy has more than one entity; `JOINED` only with
  # `@DiscriminatorColumn`.
  defp discriminator(class, root, strategy, ctx) do
    column_annotation = annotation(root.attributes["annotations"], "DiscriminatorColumn")

    if (strategy == "SINGLE_TABLE" and hierarchy?(root, ctx)) or
         (strategy == "JOINED" and column_annotation != nil) do
      %{
        "column" => Naming.apply(ctx.strategy, value(column_annotation, "name") || "DTYPE"),
        "value" =>
          value(annotation(class.attributes["annotations"], "DiscriminatorValue"), "value") ||
            entity_name(class)
      }
    end
  end

  defp hierarchy?(root, ctx), do: MapSet.member?(ctx.inherited, root.key)

  # The keys of the classes that an entity of the artifact inherits from.
  defp inherited(entities, ctx) do
    for {_, e} <- entities, c <- tl(lineage(e, ctx)), into: MapSet.new(), do: c.key
  end

  ## Collections

  # The tables of an entity's to-many fields: a join table for
  # `@ManyToMany` and for `@OneToMany` without `mappedBy` (unless a
  # `@JoinColumn` puts the foreign key into the target's table), and a
  # collection table for `@ElementCollection`. The inverse side
  # (`mappedBy`) maps nothing.
  defp collection_mappings(class, primary, ctx) do
    owner = primary[class.key]

    for c <- lineage(class, ctx),
        f <- List.wrap(c.attributes["fields"]),
        not Enum.any?(f["access"] || [], &(&1 in ["static", "transient"])),
        m <- collection_mapping(f, {class, c}, owner, primary, ctx),
        do: m
  end

  # `declarer` is the class of the lineage that declares the field; join
  # columns, and join and collection tables, are named after it if it is
  # an entity.
  defp collection_mapping(f, {class, declarer}, owner, primary, ctx) do
    named = if entity?(declarer), do: declarer, else: class
    class = %{class: class, declarer: declarer, named: named}
    owner = primary[named.key] || owner
    annotations = f["annotations"]
    element = element_type(f)

    if annotation(annotations, "ElementCollection"),
      do: [element_collection(f, class, owner, element, ctx)],
      else: to_many_mapping(f, class, owner, primary[target_type(f, element)], ctx)
  end

  defp to_many_mapping(_f, _class, _owner, nil = _target, _ctx), do: []

  defp to_many_mapping(f, class, owner, target, ctx) do
    annotations = f["annotations"]
    one_to_many = annotation(annotations, "OneToMany")
    to_many = annotation(annotations, "ManyToMany") || one_to_many
    join_column = join_column_name(annotations)

    cond do
      to_many == nil or value(to_many, "mappedBy") != nil ->
        []

      one_to_many && annotation(annotations, "JoinTable") == nil && join_column != nil ->
        [
          table_mapping(class, target.name, target.schema,
            fields:
              [
                %{
                  field: f["name"],
                  column: Naming.apply(ctx.strategy, join_column),
                  type: class.named.key
                }
              ] ++ list_columns(f, ctx),
            references: [class.class]
          )
        ]

      true ->
        [join_table(f, class, owner, target, ctx)]
    end
  end

  defp join_table(f, class, owner, target, ctx) do
    join_table = annotation(f["annotations"], "JoinTable")

    name =
      value(join_table, "name") ||
        implicit_table(ctx, owner, f["name"], target.name)

    join = first_column(join_table, "joinColumns") || entity_name(class.named) <> "_" <> pk(owner)
    inverse = first_column(join_table, "inverseJoinColumns") || f["name"] <> "_" <> pk(target)
    join = Naming.apply(ctx.strategy, join)
    inverse = Naming.apply(ctx.strategy, inverse)

    table_mapping(class, Naming.apply(ctx.strategy, name), schema_of(join_table, ctx),
      fields:
        [
          %{field: f["name"], column: join, type: class.named.key},
          %{field: f["name"], column: inverse, type: target.class.key}
        ] ++ list_columns(f, ctx),
      primary_key: [join, inverse],
      references: [class.class, target.class]
    )
  end

  defp element_collection(f, class, owner, element, ctx) do
    table = annotation(f["annotations"], "CollectionTable")
    name = value(table, "name") || implicit_collection_table(ctx, owner, f["name"])

    join =
      Naming.apply(
        ctx.strategy,
        first_column(table, "joinColumns") || entity_name(class.named) <> "_" <> pk(owner)
      )

    values =
      case ctx.classes[element] do
        nil ->
          [%{field: f["name"], column: column_name(f, ctx.strategy), type: element || f["type"]}]

        embeddable ->
          for g <- mapped_fields(embeddable),
              field <- expand(g, f["name"] <> "." <> g["name"], class.declarer.key, %{}, ctx, 1),
              do: %{field: field.field, column: field.column, type: field.type}
      end

    table_mapping(class, Naming.apply(ctx.strategy, name), schema_of(table, ctx),
      fields:
        [%{field: f["name"], column: join, type: class.named.key} | values] ++
          list_columns(f, ctx),
      references: [class.class]
    )
  end

  # The columns that keep the order of a list (`@OrderColumn`) and the
  # keys of a map (`@MapKeyColumn`), in the table of the collection; JPA
  # names them after the field, with `_ORDER` and `_KEY`.
  defp list_columns(f, ctx) do
    annotations = f["annotations"]

    for {simple, suffix, type} <- [
          {"OrderColumn", "_ORDER", "int"},
          {"MapKeyColumn", "_KEY", map_key(f)}
        ],
        a = annotation(annotations, simple),
        a != nil,
        do: %{
          field: f["name"],
          column: Naming.apply(ctx.strategy, value(a, "name") || f["name"] <> suffix),
          type: type
        }
  end

  # The key type of a map field, from its generic type.
  defp map_key(f) do
    case Regex.run(~r/<([\w.$]+),/, f["generic_type"] || "") do
      [_, key] -> key
      _ -> "java.lang.Object"
    end
  end

  # The names JPA derives for a join table and a collection table. Spring
  # Boot's implicit naming (with `snake`) takes the owner's table and the
  # field for both; Hibernate's (with `standard`) takes the owner's table
  # and the target's table for a join table, the entity and the field for
  # a collection table.
  defp implicit_table(%{strategy: :snake}, owner, field, _target), do: owner.name <> "_" <> field
  defp implicit_table(_ctx, owner, _field, target), do: owner.name <> "_" <> target

  defp implicit_collection_table(%{strategy: :snake}, owner, field),
    do: owner.name <> "_" <> field

  defp implicit_collection_table(_ctx, owner, field),
    do: entity_name(owner.class) <> "_" <> field

  # `class` names the mapped class and the class that declares the field.
  defp table_mapping(class, name, schema, opts) do
    fields = opts[:fields]
    declared_in = if class.declarer.key != class.class.key, do: class.declarer.key

    %{
      class: class.class,
      name: name,
      schema: schema,
      address: SdmapSql.Schema.key(List.wrap(schema) ++ [name]),
      columns: Enum.map(fields, &%{"name" => &1.column, "type" => &1.type}),
      field_columns:
        fields
        |> Enum.map(
          &compact(%{"field" => &1.field, "column" => &1.column, "declared_in" => declared_in})
        )
        |> Enum.sort_by(&{&1["field"], &1["column"]}),
      primary_key: opts[:primary_key] || [],
      references: opts[:references] || [],
      discriminator: nil,
      collection: true
    }
  end

  # The schema of `@Table`, `@JoinTable`, `@CollectionTable` or
  # `@SecondaryTable`, else the default schema of the configuration.
  defp schema_of(annotation, ctx) do
    case value(annotation, "schema") || ctx[:default_schema] do
      s when is_binary(s) and s != "" -> Naming.apply(ctx.strategy, s)
      _ -> nil
    end
  end

  defp pk(%{primary_key: [first | _]}), do: first
  defp pk(_), do: "id"

  # The class of a collection's elements (a map's values), from its
  # generic type.
  defp element_type(f) do
    case Regex.run(~r/<(?:[\w.$]+,\s*)?([\w.$]+)>\z/, f["generic_type"] || "") do
      [_, type] -> type
      _ -> nil
    end
  end

  defp join_column_name(annotations) do
    value(annotation(annotations, "JoinColumn"), "name") ||
      case raw(annotation(annotations, "JoinColumns"), "value") do
        [first | _] -> value(first, "name")
        _ -> nil
      end
  end

  defp first_column(annotation, key) do
    case raw(annotation, key) do
      [first | _] -> value(first, "name")
      _ -> nil
    end
  end

  ## Associations

  # The associations of an entity and its element collections: how they pass
  # its changes on to the entity at the other end (by their `cascade`, by
  # Hibernate's `@Cascade` or by `orphanRemoval`) and whether they load with
  # the entity (`fetch`); also inherited ones and, by path, those of
  # embedded objects; sorted by field.
  defp associations(class, ctx) do
    for(c <- lineage(class, ctx), a <- associations(c, "", ctx, 0), do: a)
    |> Enum.uniq_by(& &1["field"])
    |> Enum.sort_by(& &1["field"])
  end

  defp associations(class, path, ctx, depth) do
    for f <- persistent_fields(class),
        a <- association(f, path <> f["name"], ctx, depth),
        do: a
  end

  defp association(f, path, ctx, depth) do
    relation = Enum.find_value(@to_one ++ @to_many, &annotation(f["annotations"], &1))
    embeddable = ctx.classes[f["type"]]

    cond do
      relation != nil ->
        [related(f, path, relation)]

      collection = annotation(f["annotations"], "ElementCollection") ->
        [compact(%{"field" => path, "fetch" => if(eager?(collection, "LAZY"), do: "EAGER")})]

      embeddable != nil and depth < @max_embedding and
          (embedded?(f) or embeddable?(embeddable)) ->
        associations(embeddable, path <> ".", ctx, depth + 1)

      true ->
        []
    end
  end

  # `fetch`, or JPA's default: to-one relations load with the entity.
  defp eager?(annotation, default) do
    case raw(annotation, "fetch") do
      %{"constant" => fetch} -> fetch == "EAGER"
      _ -> default == "EAGER"
    end
  end

  defp related(f, path, relation) do
    eager = if to_one?(f), do: "EAGER", else: "LAZY"
    {cascade, orphans?} = cascade(relation, f["annotations"])

    compact(%{
      "field" => path,
      "target" => target_type(f, element_type(f)),
      "cascade" => cascade,
      "orphan_removal" => if(orphans?, do: true),
      "fetch" => if(eager?(relation, eager), do: "EAGER"),
      "inverse" => if(value(relation, "mappedBy") != nil, do: true)
    })
  end

  # What an association cascades, in JPA's names, and whether it removes
  # orphans. Hibernate's own names stand for those of JPA.
  defp cascade(relation, annotations) do
    hibernate =
      annotations
      |> List.wrap()
      |> Enum.find(&(&1["type"] == "org.hibernate.annotations.Cascade"))

    names =
      for %{"constant" => c} <-
            List.wrap(raw(relation, "cascade")) ++ List.wrap(raw(hibernate, "value")),
          do: c

    cascade =
      names |> Enum.flat_map(&Map.get(@cascades, &1, [])) |> Enum.uniq() |> Enum.sort()

    {cascade, raw(relation, "orphanRemoval") == true or "DELETE_ORPHAN" in names}
  end

  ## Named queries

  # The named queries of an entity: `@NamedQuery` (JPQL),
  # `@NamedNativeQuery` (SQL, `native: true`) and
  # `@NamedStoredProcedureQuery` (`procedure`), also in their plural
  # containers, sorted by name.
  defp named_queries(class) do
    annotations = class.attributes["annotations"]

    for {single, plural, kind} <- [
          {"NamedQuery", "NamedQueries", :jpql},
          {"NamedNativeQuery", "NamedNativeQueries", :native},
          {"NamedStoredProcedureQuery", "NamedStoredProcedureQueries", :procedure}
        ],
        a <-
          List.wrap(annotation(annotations, single)) ++
            list_value(annotation(annotations, plural)),
        name = value(a, "name"),
        name != nil,
        query = named_query(a, kind),
        query != nil do
      Map.put(query, "name", name)
    end
    |> Enum.sort_by(&{&1["name"], &1["query"] || "", &1["procedure"] || ""})
  end

  # The elements with the methods as the XML leaves them: without their
  # annotations where it says they do not count.
  defp with_methods(elements, methods) do
    by_id = for {_id, ms} <- methods, m <- ms, into: %{}, do: {m.id, m}
    Enum.map(elements, &Map.get(by_id, &1.id, &1))
  end

  # The named queries of the XML mapping files outside the classes, on
  # the artifact.
  defp unit_queries(artifact, mapping) do
    case named_queries(%{attributes: %{"annotations" => mapping.queries}}) do
      [] -> []
      list -> [Enrichment.new(artifact.id, attributes: %{"jpa" => %{"named_queries" => list}})]
    end
  end

  defp named_query(a, :jpql),
    do: with(q when is_binary(q) <- value(a, "query"), do: %{"query" => q})

  defp named_query(a, :native),
    do: with(q when is_binary(q) <- value(a, "query"), do: %{"query" => q, "native" => true})

  defp named_query(a, :procedure),
    do: with(p when is_binary(p) <- value(a, "procedureName"), do: %{"procedure" => p})

  defp list_value(annotation) do
    case raw(annotation, "value") do
      list when is_list(list) -> list
      _ -> []
    end
  end

  ## Fields

  # The mapped fields of the classes, each with its path, column, Java
  # type, the class that declares it, whether it is part of the id, and
  # the entity a to-one relation refers to. An embedded field stands for
  # the fields of its embeddable (`price.amount`).
  defp fields_of(classes, overrides, ctx) do
    for c <- classes,
        f <- mapped_fields(c),
        field <- expand(f, f["name"], c.key, overrides, ctx, 0),
        do: field
  end

  defp expand(f, path, owner, overrides, ctx, depth) do
    embeddable = ctx.classes[f["type"]]

    if embeddable != nil and depth < @max_embedding and
         (embedded?(f) or embeddable?(embeddable)),
       do: embedded_fields(f, embeddable, path, owner, overrides, ctx, depth),
       else: [column_field(f, path, owner, overrides, ctx)]
  end

  # The fields of an embeddable, by path; all part of the id for an
  # `@EmbeddedId`. Overrides from outside win over the field's own.
  defp embedded_fields(f, embeddable, path, owner, overrides, ctx, depth) do
    nested = Map.merge(field_overrides(f, path), overrides)
    id? = annotation(f["annotations"], "EmbeddedId") != nil

    for g <- mapped_fields(embeddable),
        field <- expand(g, path <> "." <> g["name"], owner, nested, ctx, depth + 1),
        do: %{field | id: field.id or id?}
  end

  defp column_field(f, path, owner, overrides, ctx) do
    to_one? = to_one?(f)

    column =
      if to_one?, do: join_column(f, ctx), else: column_name(f, ctx.strategy)

    table =
      with t when is_binary(t) <- value(annotation(f["annotations"], "Column"), "table"),
           do: Naming.apply(ctx.strategy, t)

    {column, by} =
      overrides[path] ||
        {column,
         annotation(f["annotations"], "Column") || annotation(f["annotations"], "JoinColumn")}

    updatable = if ctx[:immutable?], do: false, else: raw(by, "updatable")

    %{
      field: path,
      column: column,
      written_on: written_on(raw(by, "insertable"), updatable),
      table: table,
      type: f["type"],
      declared_in: owner,
      id: annotation(f["annotations"], "Id") != nil,
      generated: annotation(f["annotations"], "GeneratedValue") != nil,
      version: annotation(f["annotations"], "Version") != nil,
      values: stored_values(f, ctx),
      target: if(to_one?, do: ctx.entities[target_type(f)]),
      deep:
        ctx.classes[f["type"]] != nil and (embedded?(f) or embeddable?(ctx.classes[f["type"]]))
    }
  end

  # The constants of an enum that the column stores by their names
  # (`@Enumerated(STRING)`), up to 32. The enum may name another text for
  # them (`@EnumeratedValue`).
  defp stored_values(f, ctx) do
    with %{"constant" => "STRING"} <- raw(annotation(f["annotations"], "Enumerated"), "value"),
         %{attributes: %{"kind" => "enum", "fields" => fields}} <- ctx.classes[f["type"]],
         false <- Enum.any?(fields, &annotation(&1["annotations"], "EnumeratedValue")),
         constants = for(%{"name" => n} = c <- fields, "enum" in (c["access"] || []), do: n),
         true <- length(constants) <= @max_values do
      for n <- Enum.sort(constants),
          do: %{"value" => %{"static" => f["type"] <> "#" <> n}, "stored" => n}
    else
      _ -> nil
    end
  end

  defp embedded?(f),
    do:
      annotation(f["annotations"], "Embedded") != nil or
        annotation(f["annotations"], "EmbeddedId") != nil

  # `@AttributeOverride(s)` on the classes of the lineage, nearest first:
  # inherited fields by name, each with the name of its column, already
  # physical, and its `@Column`.
  defp class_overrides(lineage) do
    lineage
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn c, acc ->
      Map.merge(acc, overrides_in(c.attributes["annotations"], ""))
    end)
  end

  # `@AttributeOverride(s)` on an embedded field: its fields by path.
  defp field_overrides(f, path), do: overrides_in(f["annotations"], path <> ".")

  defp overrides_in(annotations, prefix) do
    single = List.wrap(annotation(annotations, "AttributeOverride"))

    many =
      case raw(annotation(annotations, "AttributeOverrides"), "value") do
        list when is_list(list) -> list
        _ -> []
      end

    for %{"values" => %{"name" => name, "column" => column}} <- single ++ many,
        is_binary(name),
        column_name = value(column, "name"),
        is_binary(column_name),
        into: %{},
        do: {prefix <> name, {column_name, column}}
  end

  defp persistent_fields(class) do
    for f <- List.wrap(class.attributes["fields"]),
        not Enum.any?(f["access"] || [], &(&1 in ["static", "transient"])),
        annotation(f["annotations"], "Transient") == nil,
        do: f
  end

  defp mapped_fields(class) do
    for f <- persistent_fields(class),
        not formula?(f),
        not collection?(f),
        not inverse_one_to_one?(f),
        do: f
  end

  # The inverse side of a one-to-one relation (`mappedBy`): its foreign key
  # is in the other entity's table.
  defp inverse_one_to_one?(f),
    do: value(annotation(f["annotations"], "OneToOne"), "mappedBy") != nil

  # A Hibernate `@Formula` is computed by SQL when the entity loads: no
  # column of its own.
  defp formula?(f),
    do:
      Enum.any?(List.wrap(f["annotations"]), &(&1["type"] == "org.hibernate.annotations.Formula"))

  defp collection?(f),
    do:
      Enum.any?(
        ["OneToMany", "ManyToMany", "ElementCollection"],
        &annotation(f["annotations"], &1)
      )

  # The entity a relation names (`targetEntity`), else the field's type
  # (`default`).
  defp target_type(f, default \\ nil) do
    Enum.find_value(@to_one ++ @to_many, default || f["type"], fn r ->
      case raw(annotation(f["annotations"], r), "targetEntity") do
        %{"class" => key} when is_binary(key) -> key
        _ -> nil
      end
    end)
  end

  defp to_one?(f), do: Enum.any?(@to_one, &annotation(f["annotations"], &1))

  defp column_name(f, strategy),
    do: Naming.apply(strategy, value(annotation(f["annotations"], "Column"), "name") || f["name"])

  # A join column without a name: the field, `_`, and the referenced
  # entity's id column.
  defp join_column(f, ctx) do
    case value(annotation(f["annotations"], "JoinColumn"), "name") do
      name when is_binary(name) ->
        Naming.apply(ctx.strategy, name)

      nil ->
        id =
          case ctx.entities[target_type(f)] do
            nil -> "id"
            target -> id_column(target, ctx)
          end

        Naming.apply(ctx.strategy, f["name"] <> "_" <> id)
    end
  end

  # The id column of an entity, from it or its super classes.
  defp id_column(target, ctx) do
    target
    |> lineage(ctx)
    |> Enum.flat_map(&mapped_fields/1)
    |> Enum.find(&annotation(&1["annotations"], "Id"))
    |> case do
      nil -> "id"
      f -> column_name(f, ctx.strategy)
    end
  end

  defp dataset(home, ns, address, [first | _] = list) do
    references =
      for(m <- list, a <- m.references, a != address, uniq: true, do: a)
      |> Enum.sort()

    primary_key = Enum.find_value(list, [], &if(&1.primary_key != [], do: &1.primary_key))

    Element.new("dataset", home.source, Contract.key("sql", ns, address),
      name: first.name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, address),
        "shape" => "table",
        "sql" =>
          compact(%{
            "schema" => first.schema,
            "columns" =>
              list |> Enum.flat_map(& &1.columns) |> Enum.uniq_by(&String.downcase(&1["name"])),
            "primary_key" => primary_key,
            "references" => references
          }),
        "jpa" => %{"entities" => list |> Enum.map(& &1.class.key) |> Enum.uniq()}
      }
    )
  end

  defp audit_dataset(home, ns, t) do
    Element.new("dataset", home.source, Contract.key("sql", ns, t.address),
      name: t.name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, t.address),
        "shape" => "table",
        "sql" =>
          compact(%{
            "schema" => t.schema,
            "columns" => t.columns,
            "primary_key" => t.primary_key,
            "references" => t.references
          }),
        "jpa" => %{"audits" => t.audits}
      }
    )
  end

  defp entity_name(class),
    do:
      value(annotation(class.attributes["annotations"], "Entity"), "name") ||
        simple_name(class.key)

  defp abstract?(class), do: "abstract" in List.wrap(class.attributes["access"])

  defp mapped_superclass?(%{attributes: %{"annotations" => annotations}}),
    do: annotation(annotations, "MappedSuperclass") != nil

  defp mapped_superclass?(_), do: false

  defp embeddable?(%{attributes: %{"annotations" => annotations}}),
    do: annotation(annotations, "Embeddable") != nil

  defp embeddable?(_), do: false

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

  # A value of any kind: an enum constant, a nested annotation, an array.
  defp raw(%{"values" => values}, key) when is_map(values), do: values[key]
  defp raw(_, _key), do: nil

  defp simple_name(class_name), do: class_name |> String.split([".", "$"]) |> List.last()

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
end
