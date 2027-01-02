# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Data do
  @moduledoc """
  Database access through Spring Data and Spring JDBC: which methods read
  and write which tables (`dataset`, technology `sql`) and call which
  stored routines (`operation`, technology `sql`, concept `call`).

  A Spring Data repository is an interface of the artifact that extends a
  repository interface of `org.springframework.data` with type arguments
  (attribute `generic_interfaces`); the first is its entity. It may extend
  it through base interfaces of its own (`BaseRepository<T, ID>`), whose
  type parameters (`type_parameters`) it binds, up to five levels deep. An
  interface with `@NoRepositoryBean`, or whose entity is a type variable
  of its own, is such a base and no repository. The entity's table is the
  one its class `maps` to (links of the `jpa` analyzer).

  A repository of another store than JPA (MongoDB, Elasticsearch,
  Cassandra, Neo4j, Redis, R2DBC, Spring Data JDBC …) gets the warning
  `unsupported_data_store` and no links; a JPA repository whose entity
  maps to no table gets the warning `unresolved_entity`. An entity may be in
  another artifact of the map (`SdmapSpring.ForeignEntities`).

    * Methods of the repository: `@Procedure` (`procedureName`, `value`,
      else the method's name) `requests` the routine; `@Query` reads and
      writes the tables it names (native SQL: table names; JPQL: entity
      names; `\#{#entityName}` stands for the repository's entity), and
      with `@Modifying` it writes the entity's table if it names none; a
      method without `@Query` runs the named query `Entity.method`, if
      there is one (`@NamedQuery`, `@NamedNativeQuery` or
      `META-INF/jpa-named-queries.properties`), like `@Query`; else a
      derived query reads (`find…`, `read…`, `get…`, `query…`,
      `search…`, `stream…`, `exists…`, `count…`) or writes (`delete…`,
      `remove…`, `save…`) the entity's table, and reads the tables that
      the associations of its properties reach (`findByCustomerName`,
      also in `OrderBy`; `SdmapSpring.DerivedQueries`).
    * A table that joins or paths of associations reach, rather than the query
      naming it, has the attribute `via`: the root entity and the path
      of fields from it (`SdmapSpring.Joins`). A table that the query both
      names and joins has `via` and `named: true`.
    * Inherited methods (`save`, `findById`, `deleteById` …, which are not
      in the artifact's bytecode): those that the map holds, because the
      code calls them (see the `jar` analyzer, attribute `inherited`), read
      or write the entity's table by their name, like derived queries. A
      call of one that the map does not hold makes the calling method read
      or write it.
    * `SimpleJdbcCall` with `withFunctionName` or `withProcedureName`
      (schema from `withSchemaName`) `requests` the routine.
    * `JdbcTemplate`, `NamedParameterJdbcTemplate` and `JdbcClient` read
      and write the tables their SQL names.
    * JPA's `EntityManager`, Hibernate's `Session` and Spring's
      `HibernateTemplate` read and write the tables of what their calls
      use (`SdmapSpring.EntityManager`): the tables a query names,
      a named query's (by the `jpa.named_queries` of the
      entities and the artifact) or its procedure, and the entity's tables. A JPQL query's joins and
      paths of associations also read the tables of the entities and
      collections they reach (`SdmapSpring.Joins`), as do those that the code
      builds: Criteria, a `Specification`, a `Sort` with constant names
      (`SdmapSpring.CodePaths`) and `@EntityGraph(attributePaths = …)`.
    * The SQL or query of a call is what the code assembles
      (`SdmapJavaArchive.Addresses`: concatenation, `StringBuilder`,
      `String.format`), with unknown parts as `{}` and parameters
      followed through the code (`SdmapJavaFlow.Texts`), else the statement's
      string constant (as a guess, `heuristic: true`); a text without a constant part is not read.
    * A call of a method of a custom repository base class
      (`@EnableJpaRepositories(repositoryBaseClass = …)`, or what its
      `repositoryFactoryBeanClass` gives) on a repository reads or writes the tables of the repository's entity
      by what the method's code does (`SdmapSpring.RepositoryBase`,
      heuristic); other inherited methods by their names.
    * Callers of generic DAOs and services read and write the tables of
      the entity a subclass binds (`SdmapSpring.Daos`).
    * An access that persists, updates or removes entities (attribute
      `lifecycle`, `SdmapSpring.Lifecycle`) also writes the tables of the
      entities that JPA cascades it to (`SdmapSpring.Cascades`), with the
      events cascaded to them; one that loads entities also reads the
      tables of what JPA loads with them (`SdmapSpring.Fetches`).

  Repositories, classes and code of Spring Data Neo4j are read by
  `SdmapSpring.Neo4j`, those of Spring Data JDBC by `SdmapSpring.Jdbc`.

  Projections that repositories return, that JPQL constructor expressions
  build and that the code passes to dynamic projections get `derives`
  links to their entities (`SdmapSpring.Projections`).

  Tables and routines are matched by their address in the application's
  namespace (`SdmapSql.namespace/1`), the namespace of each application
  that bundles the artifact if it is a module (`SdmapSql.homes/2`); an
  unqualified name matches the only table of that name in any schema.
  An entity's tables are found through the `maps` links of its class,
  wherever the class is (also in another artifact, such as a module of
  entities). Links go only to tables that exist in
  the map; a routine that does not exist gets an `operation`.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile, Descriptor}
  alias SdmapJavaFlow.{Classes, Reaching, Texts}
  alias SdmapReach.EveryWay
  alias SdmapSdk.{Diagnostic, Element, Enrichment, Link}
  alias SdmapSpec.Contract

  alias SdmapSpring.{
    CodePaths,
    CodeValues,
    Daos,
    EntityManager,
    ForeignEntities,
    Java,
    Joins,
    Lifecycle,
    RepositoryBase
  }

  alias SdmapSql.Tables

  @query "org.springframework.data.jpa.repository.Query"
  @modifying "org.springframework.data.jpa.repository.Modifying"
  @entity_graph "org.springframework.data.jpa.repository.EntityGraph"
  @procedure "org.springframework.data.jpa.repository.query.Procedure"
  @jdbc_call "org.springframework.jdbc.core.simple.SimpleJdbcCall"
  @jdbc_templates [
    "org.springframework.jdbc.core.JdbcOperations",
    "org.springframework.jdbc.core.JdbcTemplate",
    "org.springframework.jdbc.core.namedparam.NamedParameterJdbcOperations",
    "org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate"
  ]
  @jdbc_methods ~w(query queryForObject queryForList queryForMap queryForRowSet queryForStream
                   queryForInt queryForLong update batchUpdate execute)
  @jdbc_client "org.springframework.jdbc.core.simple.JdbcClient"
  # Bytes of the package of the JDBC classes above, to skip other classes.
  @jdbc_marker "org/springframework/jdbc/core"

  @primitives ~w(byte short int long)
  @reads ~w(find read get query search stream exists count)
  @writes ~w(delete remove save)

  @no_repository_bean "org.springframework.data.repository.NoRepositoryBean"
  # Spring Data's modules other than JPA, by their package below
  # `org.springframework.data`, and the annotations of their entities.
  @stores %{
    "mongodb" => "MongoDB",
    "elasticsearch" => "Elasticsearch",
    "cassandra" => "Cassandra",
    "neo4j" => "Neo4j",
    "redis" => "Redis",
    "keyvalue" => "key-value",
    "r2dbc" => "R2DBC",
    "jdbc" => "Spring Data JDBC",
    "couchbase" => "Couchbase",
    "solr" => "Solr",
    "gemfire" => "GemFire"
  }
  @store_entities %{
    "org.springframework.data.mongodb.core.mapping.Document" => "MongoDB",
    "org.springframework.data.elasticsearch.annotations.Document" => "Elasticsearch",
    "org.springframework.data.cassandra.core.mapping.Table" => "Cassandra",
    "org.springframework.data.neo4j.core.schema.Node" => "Neo4j",
    "org.springframework.data.redis.core.RedisHash" => "Redis",
    "org.springframework.data.relational.core.mapping.Table" => "Spring Data JDBC"
  }

  @typedoc "What the analysis adds: new operations, links and warnings."
  @type result :: %{
          elements: [Element.t()],
          links: [Link.t()],
          enrichments: [Enrichment.t()],
          diagnostics: [Diagnostic.t()]
        }

  @typedoc """
  What an artifact has for `through_daos/7`: the accesses whose entity its code
  leaves `open`, the `calls` of its methods, those of them on interfaces of other
  artifacts (`foreign`), which may be repositories, the `homes` whose tables it uses, what
  is `stored` in the tables of each, and the `bases` of its repositories
  (`SdmapSpring.RepositoryBase`). It goes from process to process, so a method is
  only its ID.
  """
  @type found :: %{
          open: [tuple()],
          calls: [tuple()],
          foreign: [tuple()],
          homes: [String.t()],
          stored: [map()],
          bases: [RepositoryBase.t()]
        }

  @doc """
  Finds the database access of the artifact's `classes`. `tables` are the
  datasets the `spring` analyzer creates itself, `links` the links of the
  map so far (for `maps`), `values` what follows texts, `elements` are the elements of the map so
  far, and `named_file` is the content of the artifact's
  `META-INF/jpa-named-queries.properties`, if any.

  Tables and routines are those of the applications that bundle the
  artifact (`SdmapSql.homes/2`), else its own; with several, the access
  goes to the tables of each.
  """
  @spec analyze(
          Java.t(),
          [Element.t()],
          [Element.t()],
          [Link.t()],
          CodeValues.context(),
          [Element.t()],
          binary() | nil
        ) :: {result(), found()}
  def analyze(java, classes, tables, links, values, elements, named_file \\ nil) do
    class_by_id = for e <- elements, e.type == "unit", into: %{}, do: {e.id, e}

    named =
      file_queries(named_file)
      |> Map.merge(unit_queries(elements, java.artifacts))
      |> Map.merge(named_queries(class_by_id))

    entity_java = with_all_classes(java, class_by_id)
    projection_ctx = projection_context(entity_java, class_by_id, links)
    bases = RepositoryBase.bases(java, values.read)
    mapped = MapSet.new(entity_keys(class_by_id, links))
    objects = objects(class_by_id, links, entity_java)

    homes = SdmapSql.homes(java.artifact, elements)
    graph = SdmapSpring.Neo4j.analyze(java, entity_java, classes, homes, values)

    aggregates =
      SdmapSpring.Jdbc.analyze(
        java,
        entity_java,
        classes,
        homes,
        &Tables.contracts(elements ++ tables, "dataset", &1),
        values
      )

    known = elements ++ tables ++ aggregates.elements
    foreign = foreign_entities(class_by_id, links, known, homes)
    repos = repositories(java, classes, %{})
    sources = for %{entity: e} <- repos, source = foreign.sources[e], do: source
    elsewhere = Tables.of_used_entities(known, links, java.by_id, sources)

    results =
      Texts.shared(values.texts, fn texts ->
        for {home, ns} <- homes do
          datasets = known |> Tables.contracts("dataset", ns) |> Tables.by_name()
          stored = stored_in(class_by_id, links, foreign, datasets, entity_java)

          ctx = %{
            java: java,
            home: home,
            ns: ns,
            datasets: datasets,
            elsewhere: elsewhere,
            operations: Tables.contracts(known, "operation", ns),
            keys: projection_ctx.entities,
            values: %{values | texts: texts},
            bases: bases,
            named: named,
            mapped: mapped,
            joins_keys?: joins_keys?(java)
          }

          found =
            ctx |> Map.merge(objects) |> Map.merge(stored) |> analyze_home(classes, values.read)

          Map.put(found, :stored, stored)
        end
      end)

    sources =
      for(r <- repos, m <- r.methods, do: {:repository, r.entity, m}) ++
        Enum.flat_map(results, & &1.projections)

    projections =
      SdmapSpring.Projections.links(
        projection_ctx,
        Enum.uniq(sources)
      )

    diagnostics =
      results
      |> Enum.flat_map(& &1.diagnostics)
      |> Enum.concat(graph.diagnostics ++ aggregates.diagnostics)
      |> Enum.uniq()
      |> Enum.sort_by(&{&1.location["element"], &1.code})

    result = %{
      elements:
        (Enum.flat_map(results, & &1.elements) ++ graph.elements ++ aggregates.elements)
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(& &1.id),
      links:
        (Enum.flat_map(results, & &1.links) ++ graph.links ++ aggregates.links ++ projections)
        |> Enum.uniq_by(&Link.sort_key/1)
        |> Enum.sort_by(&Link.sort_key/1),
      enrichments: graph.enrichments,
      diagnostics: diagnostics
    }

    found = %{
      open: results |> Enum.flat_map(& &1.open) |> Enum.uniq() |> Enum.map(&by_id/1),
      calls: Enum.map(hd(results).calls, &by_id/1),
      foreign: Enum.map(hd(results).foreign, &by_id/1),
      homes: Enum.map(homes, fn {home, _} -> home.id end),
      stored: Enum.map(results, & &1.stored),
      bases: bases
    }

    {result, found}
  end

  @doc """
  The accesses that the methods of the artifacts make through generic DAOs and
  services (`SdmapSpring.Daos`), or with the methods of Spring Data on a repository of
  another artifact, for `join/2`, and the warnings of them, for each of `groups`
  (`SdmapSpring.Java.together/2`).
  The generic class, the one that binds the entity and the caller may each be in
  another artifact, so what is known of all is found once, and a group adds only its
  own classes. `found` has by source what `analyze/7` found in each artifact, and
  `elements` those of the map with the tables of the `spring` analyzer. `links` has the
  `maps` links of the entities, `accesses` the `reads` and `writes` found so far.
  """
  @spec through_daos(
          Java.base(),
          [[Element.t(), ...]],
          %{String.t() => found()},
          [Element.t()],
          [Link.t()],
          [Link.t()],
          SdmapJavaFlow.Classes.in_fields()
        ) :: [{[{String.t(), Element.t(), String.t(), map()}], [Diagnostic.t()]}]
  def through_daos(base, groups, found, elements, links, accesses, injected) do
    if Enum.all?(found, fn {_, one} -> one.open == [] and one.foreign == [] end) do
      Enum.map(groups, fn _ -> {[], []} end)
    else
      methods = for e <- elements, e.type == "function", into: %{}, do: {e.id, e}
      method = fn one -> put_elem(one, 0, methods[elem(one, 0)]) end

      found =
        for {source, one} <- found, into: %{} do
          open = Enum.map(one.open, method)
          foreign = Enum.map(one.foreign, method)
          {source, %{one | open: open, calls: Enum.map(one.calls, method), foreign: foreign}}
        end

      class_by_id = for e <- elements, e.type == "unit", into: %{}, do: {e.id, e}
      java = Java.view(base, Enum.concat(groups))
      entity_java = with_all_classes(java, class_by_id)
      all = Map.values(found)
      {open, calls} = {Enum.flat_map(all, & &1.open), Enum.flat_map(all, & &1.calls)}
      classes = Map.values(class_by_id)
      index = Daos.index(java, classes, open, calls, injected, Java.versions(base))
      objects = objects(class_by_id, links, entity_java)
      repos = for r <- repositories(java, classes, %{}), r.store == nil, do: {r.class.key, r}

      ctx =
        Map.merge(objects, %{
          bases: Enum.flat_map(all, & &1.bases),
          repositories: Map.new(repos),
          declared: by_method(accesses, repos)
        })

      for group <- groups do
        java = Java.view(base, group)
        types = Map.merge(entity_java.types, java.types)
        ctx = Map.merge(ctx, %{java: java, entity_java: %{java | types: types}})
        group_through_daos(ctx, index, group, found)
      end
    end
  end

  # The tables of the entities of other applications with the same artifact.
  defp tables_in(stored),
    do: for(s <- stored, {_, tables} <- s.entities, t <- tables, into: MapSet.new(), do: t)

  # The accesses of the methods of the repositories.
  defp by_method(accesses, repos) do
    ids = for {_, repo} <- repos, m <- repo.methods, into: MapSet.new(), do: m.id

    for(
      %Link{type: type, from: from} = l <- accesses,
      type in ["reads", "writes"],
      from in ids,
      do: {from, {type, l.to, l.attributes}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp by_id(one), do: put_elem(one, 0, elem(one, 0).id)

  defp group_through_daos(%{java: java} = ctx, index, group, found) do
    repos = for r <- repositories(java, Java.classes(java), %{}), r.store == nil, do: r
    by_entity = Enum.group_by(repos, & &1.entity)

    # An artifact that several applications bundle has the tables of each.
    by_homes =
      for(%{source: source} <- group, one = found[source], do: one)
      |> Enum.group_by(& &1.homes)

    {ambiguous, access} =
      for(
        {_homes, found} <- Enum.sort_by(by_homes, &elem(&1, 0)),
        stored <- hd(found).stored,
        others = List.delete(hd(found).stored, stored),
        ctx = ctx |> Map.merge(stored) |> Map.put(:others, tables_in(others)),
        {open, calls} = {Enum.flat_map(found, & &1.open), Enum.flat_map(found, & &1.calls)},
        foreign = Enum.flat_map(found, & &1.foreign),
        through =
          Daos.access(index, java, ctx.entities, &entity_argument(java, &1), open, calls),
        access <-
          Enum.flat_map(through, &through_dao(ctx, by_entity, &1)) ++
            Enum.flat_map(foreign, fn {method, call} -> inherited(ctx, method, call) end),
        access <- [access | cascades(ctx, access)],
        uniq: true,
        do: ctx |> with_operations(access) |> without_key()
      )
      |> Enum.split_with(&match?({_, _, {:several, _}, _}, &1))

    artifacts = Map.new(group, &{&1.source, &1})

    warnings =
      for {_, method, {:several, {:entity, name}}, _} <- ambiguous,
          uniq: true,
          do: ForeignEntities.ambiguous(artifacts[method.source], name)

    {access, warnings}
  end

  # What the map tells of the entities, wherever they are stored.
  defp objects(class_by_id, links, entity_java) do
    own_deletes =
      for {_, %{attributes: %{"jpa" => %{"own_delete" => true}}} = e} <- class_by_id,
          into: MapSet.new(),
          do: e.key

    %{
      entity_java: entity_java,
      lifecycles: class_by_id |> entity_keys(links) |> Lifecycle.entities(class_by_id),
      fields_of: fields_of(class_by_id, links),
      own_deletes: own_deletes
    }
  end

  # The tables of the entities and of their collections, for an application
  # with some `datasets`.
  defp stored_in(class_by_id, links, foreign, datasets, entity_java) do
    ids = MapSet.new(Map.values(datasets))
    collections = collection_tables(class_by_id, links, MapSet.union(ids, foreign.tables))
    entities = Map.merge(foreign.entities, entity_tables(class_by_id, links, ids))

    %{
      entities: entities,
      open_tables: open_tables(entities, entity_keys(class_by_id, links), entity_java),
      collections: collections,
      collections_of: tables_by_class(collections),
      with_join_column: with_join_column(links, entities)
    }
  end

  # Below this the copies of the context for the processes cost more than they save.
  @many 128

  defp in_code(ctx, classes, by_name, read) when length(classes) < @many,
    do: Enum.flat_map(classes, &code_access(ctx, &1, by_name, read))

  defp in_code(ctx, classes, by_name, read) do
    classes
    |> SdmapSdk.Parallel.map({ctx, by_name, read}, fn class, {ctx, by_name, read} ->
      code_access(ctx, class, by_name, read)
    end)
    |> Enum.concat()
  end

  defp analyze_home(ctx, classes, read) do
    all = repositories(ctx.java, classes, ctx.entities)
    ctx = Map.put(ctx, :dynamic, dynamic_methods(all))
    repos = Enum.filter(all, &(&1.store == nil))
    repo_access = Enum.flat_map(repos, &repository_access(ctx, &1))
    by_name = Map.new(repos, &{&1.class.key, &1})
    found = in_code(ctx, classes, by_name, read)
    {queries, found} = Enum.split_with(found, &match?({:query, _, _}, &1))
    {foreign, found} = Enum.split_with(found, &match?({:foreign, _, _}, &1))
    {code_access, open, calls, projections} = split_found(found)

    {access, unresolved_sql} =
      known_in_part(ctx, repo_access ++ code_access ++ assembled(ctx, queries))

    access =
      (access ++ Enum.flat_map(access, &cascades(ctx, &1)))
      |> Enum.map(&(ctx |> with_operations(&1) |> without_key()))
      |> merge_access()

    new_operations =
      for {:requests, _method, routine, kind, _places} <- access,
          not Map.has_key?(ctx.operations, routine),
          do: operation(ctx, routine, kind)

    new_operations = new_operations |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)

    op_ids =
      Map.merge(
        ctx.operations,
        Map.new(new_operations, &{&1.attributes["contract"]["address"], &1.id})
      )

    new_tables =
      for address <- Enum.sort(for {_, _, {:new, a}, _} <- access, uniq: true, do: a),
          into: %{},
          do: {address, Tables.unknown(ctx.home, ctx.ns, address)}

    links =
      Enum.flat_map(access, fn
        {:requests, method, routine, _kind, places} ->
          [
            Link.new(
              "requests",
              method.id,
              op_ids[routine],
              Texts.put_places(%{}, places, method)
            )
          ]

        {_type, _method, {:several, _address}, _attrs} ->
          []

        {type, method, {:new, address}, attrs} ->
          [Link.new(type, method.id, new_tables[address].id, attrs)]

        {type, method, table, attrs} ->
          [Link.new(type, method.id, table, attrs)]
      end)

    ambiguous =
      for {_, method, {:several, what}, _} <- access do
        case what do
          {:entity, name} -> ForeignEntities.ambiguous(ctx.java.artifact, name)
          address -> Tables.ambiguous(method, address)
        end
      end

    %{
      elements: new_operations ++ Map.values(new_tables),
      links: links,
      diagnostics:
        repository_warnings(ctx, all) ++ ambiguous ++ Tables.unresolved(unresolved_sql),
      projections: projections,
      open: open,
      calls: calls,
      foreign: for({:foreign, method, call} <- foreign, do: {method, call})
    }
  end

  # The accesses, those to a table whose name the SQL tells only in part
  # (`SdmapSql.Tables.matching/2`) as possible ones of each that it may be, and
  # what is not known.
  defp known_in_part(ctx, access) do
    names = for {_, _, {:partial, _, _} = name, _} <- access, uniq: true, do: name

    matching =
      for {native?, names} <- Enum.group_by(names, &elem(&1, 2), &elem(&1, 1)), into: %{} do
        known = if native?, do: [ctx.datasets, ctx.elsewhere], else: [ctx.entities]
        {native?, Tables.matching(known, names)}
      end

    {access, unresolved} =
      access
      |> Enum.flat_map(fn
        {type, method, {:partial, name, native?}, attrs} ->
          attrs = EveryWay.possible(attrs)
          line = List.first(attrs["lines"] || [])

          [{:unresolved_sql, method, {:partial, name}, line}] ++
            for table <- matching[native?][name], do: {type, method, table, attrs}

        access ->
          [access]
      end)
      |> Enum.split_with(&(elem(&1, 0) != :unresolved_sql))

    {access, for({_, method, why, line} <- unresolved, do: {method, line, why})}
  end

  defp repository_warnings(ctx, repos) do
    for repo <- repos,
        warning = repository_warning(ctx, repo),
        warning != nil,
        do: warning
  end

  # `SdmapSpring.Neo4j` and `SdmapSpring.Jdbc` analyze them.
  defp repository_warning(_ctx, %{store: store}) when store in ["Neo4j", "Spring Data JDBC"],
    do: nil

  defp repository_warning(ctx, %{store: store} = repo) when store != nil do
    Diagnostic.warning(
      :unsupported_data_store,
      "#{repo.class.key}: a #{store} repository; its data access is not analyzed",
      location(ctx, repo)
    )
  end

  defp repository_warning(ctx, repo) do
    if repo.entity not in ctx.mapped do
      Diagnostic.warning(
        :unresolved_entity,
        "#{repo.class.key}: its entity #{repo.entity} maps to no table",
        location(ctx, repo)
      )
    end
  end

  defp location(ctx, repo),
    do: %{"source" => ctx.java.artifact.source, "item" => "artifact", "element" => repo.class.id}

  ## The map so far

  defp foreign_entities(class_by_id, links, known, homes) do
    own =
      for {_, ns} <- homes,
          {_, id} <- Tables.contracts(known, "dataset", ns),
          into: MapSet.new(),
          do: id

    maps = for %Link{type: "maps"} = l <- links, class = class_by_id[l.from], do: {class, l}
    ForeignEntities.find(maps, own, &entity_name/1)
  end

  # Entity classes by class name and entity name, with the tables of the
  # namespace they map to (more than one for a `JOINED` subclass); join
  # and collection tables (`collection: true`) are left out. The
  # entities may be in other artifacts, such as a module of entities.
  defp entity_tables(class_by_id, links, tables) do
    for(
      l <- links,
      l.type == "maps",
      l.attributes["collection"] != true,
      MapSet.member?(tables, l.to),
      class = class_by_id[l.from],
      class != nil,
      name <- Enum.uniq([class.key, entity_name(class)]),
      do: {name, l.to}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {name, ids} -> {name, ids |> Enum.uniq() |> Enum.sort()} end)
  end

  # The tables of entities that objects of a class below may not be stored in
  # (`TABLE_PER_CLASS`), each with the name of the upper class.
  defp open_tables(entities, keys, java) do
    for key <- keys,
        class = java.types[key],
        class != nil,
        above <- tl(Java.super_classes(java, class)),
        table <- (entities[above.key] || []) -- (entities[key] || []),
        into: MapSet.new(),
        do: {above.key, table}
  end

  # The class names of the entities: the classes that map to a table.
  defp entity_keys(class_by_id, links) do
    for l <- links,
        l.type == "maps",
        l.attributes["collection"] != true,
        class = class_by_id[l.from],
        class != nil,
        uniq: true,
        do: class.key
  end

  # The join and collection tables of the entities' collection fields, by
  # class name and field (the `maps` links with `collection`).
  defp collection_tables(class_by_id, links, tables) do
    for(
      l <- links,
      l.type == "maps",
      l.attributes["collection"] == true,
      MapSet.member?(tables, l.to),
      class = class_by_id[l.from],
      class != nil,
      field <- Enum.uniq(for f <- l.attributes["fields"] || [], do: f["field"]),
      do: {{class.key, field}, l.to}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, ids} -> {key, ids |> Enum.uniq() |> Enum.sort()} end)
  end

  defp tables_by_class(collections) do
    collections
    |> Enum.group_by(fn {{class, _field}, _} -> class end, &elem(&1, 1))
    |> Map.new(fn {class, ids} -> {class, ids |> Enum.concat() |> Enum.uniq() |> Enum.sort()} end)
  end

  defp entity_name_of(java, key) do
    case java.types[key] do
      nil -> key |> String.split([".", "$"]) |> List.last()
      class -> entity_name(class)
    end
  end

  defp entity_name(class) do
    explicit =
      for %{"type" => t, "values" => %{"name" => n}} <- Java.annotations(class),
          t in ["jakarta.persistence.Entity", "javax.persistence.Entity"],
          is_binary(n) and n != "",
          do: n

    case explicit do
      [name | _] -> name
      [] -> class.key |> String.split([".", "$"]) |> List.last()
    end
  end

  @doc """
  Whether the class is a Spring Data repository: an interface without
  `@NoRepositoryBean` that binds the entity of a Spring Data repository
  interface, directly or through base interfaces, or that extends one
  without type arguments. A base whose entity is a type variable is none.
  """
  @spec repository?(Java.t(), Element.t()) :: boolean()
  def repository?(java, class) do
    base? = class.attributes["kind"] != "interface" or no_repository_bean?(class)

    case repository_entity(java, class) do
      _ when base? -> false
      {_, entity} when entity != nil -> true
      {nil, nil} -> raw_repository?(class)
      _ -> false
    end
  end

  @doc """
  Whether `class` is a Spring Data repository of JPA: a repository whose
  entity is known and whose store is no other one (see `repository?/2`).
  """
  @spec jpa_repository?(Java.t(), Element.t()) :: boolean()
  def jpa_repository?(java, class) do
    repository?(java, class) and
      case repository_entity(java, class) do
        {data, entity} when is_binary(data) and is_binary(entity) ->
          store(java, data, entity) == nil

        _ ->
          false
      end
  end

  @doc """
  The Spring Data interface that a repository extends and its entity, as
  `{interface, entity}`; either is nil if unknown.
  """
  @spec repository_type(Java.t(), Element.t()) :: {String.t() | nil, String.t() | nil}
  def repository_type(java, class), do: repository_entity(java, class) || {nil, nil}

  defp no_repository_bean?(class), do: find(Java.annotations(class), @no_repository_bean) != nil

  defp raw_repository?(class) do
    (class.attributes["type_parameters"] || []) == [] and
      Enum.any?(class.attributes["interfaces"] || [], &data_interface?/1)
  end

  defp data_interface?(name),
    do: Regex.match?(~r/\Aorg\.springframework\.data\.[\w.$]*Repository\z/, name)

  @doc """
  The Spring Data repositories of a store other than JPA, such as
  `"Neo4j"`, or of JPA (nil), each with its class, entity (class name) and
  methods.
  """
  @spec store_repositories(Java.t(), [Element.t()], String.t() | nil) :: [
          %{
            required(:class) => Element.t(),
            required(:entity) => String.t(),
            required(:methods) => [Element.t()],
            optional(atom()) => term()
          }
        ]
  def store_repositories(java, classes, store),
    do: java |> repositories(classes, %{}) |> Enum.filter(&(&1.store == store))

  @doc "The JPA repositories among `classes`, with their entity (a class name)."
  @spec jpa_repositories(Java.t(), [Element.t()]) :: [
          %{
            required(:class) => Element.t(),
            required(:entity) => String.t(),
            optional(atom()) => term()
          }
        ]
  def jpa_repositories(java, classes), do: store_repositories(java, classes, nil)

  @doc "`links` with more accesses (`{type, method, table, attributes}`), one link for each kind, method and table."
  @spec join([Link.t()], [{String.t(), Element.t(), String.t(), map()}]) :: [Link.t()]
  def join(links, accesses) do
    more = Enum.group_by(accesses, &access_key/1)

    {links, more} =
      Enum.map_reduce(links, more, fn link, more ->
        case Map.pop(more, {link.type, link.from, link.to}) do
          {nil, more} ->
            {link, more}

          {[{_, method, _, _} | _] = found, more} ->
            {joined_link([{link.type, method, link.to, link.attributes} | found]), more}
        end
      end)

    links ++ for({_, found} <- Enum.sort(more), do: joined_link(found))
  end

  defp joined_link(found) do
    {type, method, table, attrs} = merged(found)
    Link.new(type, method.id, table, attrs)
  end

  # Repositories with their entity, its tables, and their store if it is
  # not JPA.
  defp repositories(java, classes, entity_tables) do
    implementers = java |> Java.classes() |> Daos.implementers()

    for class <- classes,
        class.attributes["kind"] == "interface",
        not no_repository_bean?(class),
        {data, entity} <- [repository_entity(java, class)],
        entity != nil,
        do: %{
          class: class,
          entity: entity,
          entity_name: entity_name_of(java, entity),
          store: store(java, data, entity),
          tables: Map.get(entity_tables, entity, []),
          methods: Java.methods(java, class),
          fragments: fragment_methods(java, class, implementers)
        }
  end

  # The names of the methods of a repository's fragments: interfaces of
  # the map it extends that a class of the artifact implements, such as
  # `OwnerRepositoryCustom` with `OwnerRepositoryImpl`. Their code reads
  # and writes, not the names of their methods. A `@NoRepositoryBean` is none: a class that
  # implements it may wrap a repository, but Spring Data does not run it for one.
  defp fragment_methods(java, class, implementers) do
    for name <- class.attributes["interfaces"] || [],
        Map.has_key?(implementers, name),
        fragment = java.types[name],
        fragment != nil and not no_repository_bean?(fragment),
        m <- Java.methods(java, fragment),
        into: MapSet.new(),
        do: Java.method_name(m)
  end

  # The Spring Data interface a repository extends and its entity, the
  # first type argument, followed through the base interfaces the map
  # knows; the entity is nil if it is a type variable left open.
  defp repository_entity(java, class) do
    open = Map.new(class.attributes["type_parameters"] || [], &{&1, nil})
    java |> data_entity(super_interfaces(class), open, []) |> elem(0)
  end

  # `seen` are the interfaces that led to none, so that each is looked at once.
  defp data_entity(java, generics, bound, seen) do
    Enum.reduce_while(generics, {{nil, nil}, seen}, fn generic, {none, seen} ->
      {raw, args} = Java.type_arguments(generic)
      args = Enum.map(args, &Map.get(bound, &1, &1))

      case super_entity(java, raw, args, seen) do
        {^none, seen} -> {:cont, {none, seen}}
        found -> {:halt, found}
      end
    end)
  end

  # A base interface's type parameters are bound to the arguments; those
  # it is not given stay open (nil).
  defp super_entity(java, raw, args, seen) do
    base = java.types[raw]

    cond do
      data_interface?(raw) ->
        {if(args == [], do: {nil, nil}, else: {raw, hd(args)}), seen}

      base == nil or raw in seen ->
        {{nil, nil}, seen}

      true ->
        params = base.attributes["type_parameters"] || []
        bound = Map.new(params, &{&1, nil}) |> Map.merge(Map.new(Enum.zip(params, args)))
        data_entity(java, super_interfaces(base), bound, [raw | seen])
    end
  end

  # The type argument of a Spring Data interface, or of a base interface of
  # the application below one, that is its entity.
  defp entity_argument(java, type), do: java |> data_entity([type], %{}, []) |> elem(0) |> elem(1)

  defp super_interfaces(class),
    do: class.attributes["generic_interfaces"] || class.attributes["interfaces"] || []

  # The store of a repository other than JPA: by the package of its Spring
  # Data interface, or else by the annotations of its entity. An entity
  # without any is one of Spring Data JDBC if the artifact brings that.
  defp store(java, data, entity) do
    module = data |> String.split(".") |> Enum.at(3)
    reactive? = data =~ ~r/\.(?:Reactive|RxJava|Coroutine)\w*\z/

    case @stores[module] || entity_store(java.types[entity]) do
      "Spring Data JDBC" when reactive? ->
        "R2DBC"

      nil when module == "repository" and not reactive? ->
        if plain?(java.types[entity]) and spring_data_jdbc?(java), do: "Spring Data JDBC"

      store ->
        store
    end
  end

  defp spring_data_jdbc?(java) do
    Enum.any?(java.by_id, fn {_id, e} ->
      e.type == "library" and e.source == java.artifact.source and
        e.attributes["artifact"] == "spring-data-jdbc"
    end)
  end

  # A class that no persistence framework's annotation claims.
  defp plain?(nil), do: false

  defp plain?(entity) do
    not Map.has_key?(entity.attributes, "jpa") and
      not Enum.any?(Java.annotations(entity), &String.contains?(&1["type"], "persistence"))
  end

  defp entity_store(nil), do: nil

  defp entity_store(entity),
    do: Enum.find_value(Java.annotations(entity), &@store_entities[&1["type"]])

  ## Repositories

  defp repository_access(ctx, repo) do
    Enum.flat_map(repo.methods, &(method_access(ctx, repo, &1) ++ graph_reads(ctx, repo, &1)))
  end

  # What a method loads with its entities by `@EntityGraph(attributePaths = …)`.
  defp graph_reads(ctx, repo, method) do
    for %{} = graph <- [find(Java.annotations(method), @entity_graph)],
        path <- Java.values(graph, "attributePaths"),
        access <- along(ctx, joins(ctx), method, repo.entity, String.split(path, "."), true),
        do: access
  end

  defp method_access(ctx, repo, method) do
    annotations = Java.annotations(method)

    cond do
      a = find(annotations, @procedure) ->
        name = Java.string(a, "procedureName") || Java.string(a, "value") || method_name(method)
        [{:requests, method, routine_address(name), "procedure", []}]

      a = find(annotations, @query) ->
        query_access(ctx, repo, method, a, find(annotations, @modifying) != nil)

      named = ctx.named["#{repo.entity_name}.#{method_name(method)}"] ->
        named_access(ctx, repo, method, named, find(annotations, @modifying) != nil)

      true ->
        derived_access(ctx, repo, method)
    end
  end

  defp query_access(ctx, repo, method, annotation, modifying?) do
    text = Java.string(annotation, "value") || ""
    native? = true in Java.values(annotation, "nativeQuery")
    text = String.replace(text, "\#{#entityName}", repo.entity_name)
    query_text_access(ctx, repo, method, text, native?, modifying?)
  end

  # A named query `Entity.method`, which Spring Data runs for the method
  # before it derives one from the name.
  defp named_access(ctx, repo, method, %{"query" => text} = named, modifying?)
       when is_binary(text),
       do: query_text_access(ctx, repo, method, text, named["native"] == true, modifying?)

  defp named_access(ctx, repo, method, _named, _modifying?), do: derived_access(ctx, repo, method)

  defp query_text_access(ctx, repo, method, text, native?, modifying?) do
    uses = SdmapSql.uses(text)
    reads = read_tables(ctx, uses, text, native?)
    writes = resolve(ctx, uses.writes, native?)

    # A JPQL query that names no known entity uses the repository's.
    {reads, writes} =
      case {reads, writes} do
        {[], []} when not native? ->
          if modifying?, do: {[], repo.tables}, else: {Enum.map(repo.tables, &{&1, []}), []}

        found ->
          found
      end

    # A query that selects loads the entities it returns.
    loads =
      if modifying?,
        do: %{},
        else:
          method
          |> Lifecycle.query_entities(ctx.entities, ctx.java.classes, repo.entity)
          |> Enum.reduce(%{}, &Lifecycle.put(&2, ctx.lifecycles, &1, ["load"]))

    for(t <- reads, do: {"reads", method, elem(t, 0), via(loads, elem(t, 1))}) ++
      for(t <- writes, do: {"writes", method, t, deleted(ctx, uses, text, native?)}) ++
      open(uses, method)
  end

  # A JPQL statement that deletes objects of an entity without loading them.
  defp deleted(_ctx, _uses, _text, true = _native?), do: %{}

  defp deleted(ctx, uses, text, false) do
    with true <- text =~ ~r/\A\s*delete\s/i,
         [entity | _] <- for(path <- uses.writes, key = ctx.keys[Enum.join(path, ".")], do: key),
         do: %{"bulk_delete" => entity},
         else: (_ -> %{})
  end

  # SQL or JPQL that leaves open what it does, or to which table.
  defp open(uses, method), do: for(true <- [uses.open], do: {:unresolved_sql, method, :open, nil})

  # Tables of names in native SQL, or of entity names in JPQL. One known in part
  # is `{:partial, name, native?}`.
  defp resolve(ctx, paths, true = _native?),
    do: paths |> Enum.map(&table(ctx, &1)) |> Enum.uniq()

  defp resolve(ctx, paths, false) do
    paths
    |> Enum.flat_map(fn path ->
      name = Enum.join(path, ".")
      missing = if name =~ "{}", do: [{:partial, name, false}], else: []
      Map.get(ctx.entities, String.replace_suffix(name, "{}", ""), missing)
    end)
    |> Enum.uniq()
  end

  defp table(ctx, path) do
    with {:partial, name} <- Tables.named([ctx.datasets, ctx.elsewhere], path),
         do: {:partial, name, true}
  end

  # Tables of the entities that the joins and paths of a JPQL query reach
  # through associations (`SdmapSpring.Joins`).
  defp joined(_ctx, _text, true = _native?), do: []
  defp joined(ctx, text, false), do: ctx |> joins() |> Joins.reached(text) |> reached_tables(ctx)

  defp joins(ctx),
    do: %{java: ctx.entity_java, keys: ctx.keys, key_of: &keys_of(ctx, &1).key}

  # The same for the names of properties that Spring Data makes joins of.
  defp property_joins(%{joins_keys?: true} = ctx), do: %{joins(ctx) | key_of: fn _ -> [] end}
  defp property_joins(ctx), do: joins(ctx)

  # The tables that a path of fields from an entity reaches, read by `method`.
  defp along(ctx, joins, method, root, fields, whole? \\ false) do
    for {table, via} <- joins |> Joins.along(root, fields, whole?) |> reached_tables(ctx),
        do: {"reads", method, table, via(%{}, [via])}
  end

  defp reached_tables(found, ctx) do
    Enum.flat_map(found, fn
      {:elements, key, field, type, via} ->
        tables = ctx.collections[{key, field}] || Map.get(ctx.entities, type, [])
        for t <- tables, do: {t, via}

      {:entity, key, via} ->
        for t <- Map.get(ctx.entities, key, []), do: {t, via}

      {:collection, key, field, via} ->
        for t <- Map.get(ctx.collections, {key, field}, []), do: {t, via}
    end)
  end

  # The tables a query reads, each with how it reaches them, sorted: `nil`
  # if it names the table itself, `{root class, path}` for each join.
  defp read_tables(ctx, uses, text, native?) do
    direct = for t <- resolve(ctx, uses.reads, native?), do: {t, nil}
    joined = joined(ctx, text, native?)

    # What an update or delete changes is found by a query of its own where it
    # takes a join.
    changed = if joined == [], do: [], else: resolve(ctx, uses.writes, native?)

    found =
      for {_, {root, _}} <- joined, t <- ctx.entities[root] || [], t in changed, do: {t, nil}

    (direct ++ found ++ joined)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {t, vias} -> {t, vias |> Enum.uniq() |> Enum.sort()} end)
    |> Enum.sort()
  end

  # The attributes `via` and `named` of a link: how joins reach the table,
  # and whether the query names it as well (`nil`, which sorts first).
  defp via(attrs, []), do: attrs
  defp via(attrs, [nil]), do: attrs
  defp via(attrs, [nil | vias]), do: attrs |> via(vias) |> Map.put("named", true)

  defp via(attrs, vias),
    do: Map.put(attrs, "via", for({root, path} <- vias, do: %{"entity" => root, "path" => path}))

  # The writes of the entities that an access with a lifecycle cascades to,
  # and of the join and collection tables; the reads of what is loaded with
  # the entities it loads.
  defp cascades(ctx, {_type, method, _table, %{"bulk_delete" => entity} = attrs}) do
    attrs =
      attrs |> Map.take(["choices", "heuristic", "lines", "nodes"]) |> EveryWay.possible()

    for concrete <- Map.get(ctx.lifecycles, entity, []),
        table <- Map.get(ctx.collections_of, concrete, []),
        table not in ctx.with_join_column,
        uniq: true,
        do: {"writes", method, table, attrs}
  end

  defp cascades(ctx, {_type, _method, _table, attrs} = access) when is_map(attrs),
    do:
      SdmapSpring.Cascades.accesses(
        access,
        ctx.entity_java,
        ctx.lifecycles,
        ctx.entities,
        ctx.collections_of
      )
      |> Enum.map(&join_column(ctx, &1))
      |> Kernel.++(
        SdmapSpring.Fetches.accesses(
          access,
          ctx.entity_java,
          ctx.lifecycles,
          ctx.entities,
          ctx.collections
        )
      )
      |> Kernel.++(found_to_remove(ctx, access))

  defp cascades(_ctx, _access), do: []

  # What finds the objects that it removes reads their table, whether there are
  # some or not.
  defp found_to_remove(ctx, {"writes", method, table, %{"lifecycle" => lifecycle} = attrs}) do
    entities = for %{"events" => ["load", "remove"], "entity" => entity} <- lifecycle, do: entity

    kept = if attrs["found_first"], do: [], else: ["runs"]
    attrs = Map.take(attrs, ["choices", "heuristic", "lines", "nodes" | kept])

    if entities == [],
      do: [],
      else: [
        {"reads", method, table,
         Enum.reduce(entities, attrs, &Lifecycle.put(&2, ctx.lifecycles, &1, ["load"]))}
      ]
  end

  defp found_to_remove(_ctx, _access), do: []

  # A to-many field with a join column sets that in the rows of its target.
  defp join_column(ctx, {type, method, table, attrs} = access) do
    if table in ctx.with_join_column and not is_map_key(attrs, "lifecycle"),
      do: {type, method, table, Map.put(attrs, "operations", Lifecycle.operations(["update"]))},
      else: access
  end

  # The tables of entities that to-many fields write in one column only.
  defp with_join_column(links, entity_tables) do
    entity_tables = entity_tables |> Map.values() |> Enum.concat() |> MapSet.new()

    for(%Link{type: "maps", attributes: %{"collection" => true} = a} = l <- links, do: {l.to, a})
    |> Enum.group_by(&elem(&1, 0), &length(elem(&1, 1)["fields"] || []))
    |> Enum.filter(fn {table, columns} ->
      table in entity_tables and Enum.uniq(columns) == [1]
    end)
    |> MapSet.new(&elem(&1, 0))
  end

  # One access per kind, method and table, in the order found: the ways
  # joins reach the table joined, named if any access names it or reaches
  # it without joins, heuristic only if each is, possible if one of its
  # places is.
  defp merge_access(access) do
    {order, groups} =
      Enum.reduce(access, {[], %{}}, fn a, {order, groups} ->
        key = access_key(a)

        case groups do
          %{^key => found} -> {order, %{groups | key => [a | found]}}
          _ -> {[key | order], Map.put(groups, key, [a])}
        end
      end)

    order |> Enum.reverse() |> Enum.map(&merged(Enum.reverse(groups[&1])))
  end

  defp merged([access]), do: access

  defp merged(found) do
    found = same_objects(found)

    case Enum.reduce(found, &merge_attrs(&2, &1)) do
      {type, method, table, attrs} when is_map(attrs) ->
        all = Enum.map(found, &elem(&1, 3))
        attrs = attrs |> Map.delete("choices") |> Link.join_places(all)
        attrs = attrs |> EveryWay.put_runs(all, method) |> Lifecycle.put_surely(all, method)
        attrs = EveryWay.put_operations(attrs, all, method)
        {type, method, table, attrs}

      other ->
        other
    end
  end

  # The operations of a link hold at each of its places: where these differ in
  # the object or the key, the link only tells the operations.
  defp same_objects(found) do
    of = for {_, _, _, attrs} <- found, is_map(attrs), do: {attrs["nodes"], attrs["operations"]}

    if of |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> same?(),
      do: found,
      else: Enum.map(found, &without_objects/1)
  end

  defp same?(by_place) do
    by_place |> Map.values() |> Enum.map(&Enum.sort/1) |> Enum.uniq() |> length() < 2
  end

  defp without_objects({type, method, table, %{"operations" => operations} = attrs}) do
    operations = operations |> Enum.map(&Map.take(&1, ["operation", "runs"])) |> Enum.uniq()
    {type, method, table, %{attrs | "operations" => operations}}
  end

  defp without_objects(access), do: access

  defp access_key({type, method, table, attrs}) when is_map(attrs), do: {type, method.id, table}
  defp access_key({:requests, method, routine, kind, _places}), do: {method.id, routine, kind}
  defp access_key(other), do: other

  defp merge_attrs({type, method, table, a}, {_, _, _, b}) when is_map(a) do
    vias =
      Enum.uniq((a["via"] || []) ++ (b["via"] || [])) |> Enum.sort_by(&{&1["entity"], &1["path"]})

    named? = vias != [] and (names?(a) or names?(b))
    attrs = Map.drop(a, ["via", "named"])
    attrs = if b["heuristic"] == true, do: attrs, else: Map.delete(attrs, "heuristic")
    attrs = if b["deferred"], do: attrs, else: Map.delete(attrs, "deferred")
    attrs = if vias == [], do: attrs, else: Map.put(attrs, "via", vias)
    attrs = if named?, do: Map.put(attrs, "named", true), else: attrs
    attrs = join_operations(attrs, type, a["operations"], b["operations"])
    {type, method, table, Lifecycle.merge(attrs, b["lifecycle"])}
  end

  defp merge_attrs({:requests, method, routine, kind, a}, {:requests, _, _, _, b}),
    do: {:requests, method, routine, kind, a ++ b}

  defp merge_attrs(first, _other), do: first

  # What a write does to objects, where its lifecycle tells it and the
  # access does not say more. An entity with SQL of its own for a delete
  # may keep the row.
  defp with_operations(ctx, {"writes", method, table, %{"lifecycle" => lifecycle} = attrs}) do
    if Enum.any?(lifecycle, &("remove" in &1["events"] and &1["entity"] in ctx.own_deletes)) do
      {"writes", method, table, Map.delete(attrs, "operations")}
    else
      operations = lifecycle |> Enum.flat_map(& &1["events"]) |> Lifecycle.operations()
      {"writes", method, table, Map.put_new(attrs, "operations", operations)}
    end
  end

  defp with_operations(_ctx, access), do: access

  # These only tell what else the access does (`cascades/2`): `by_key`, how what is
  # loaded with an entity is read, `found_first`, that it may find nothing to remove,
  # and `bulk_delete`, the entity whose objects it deletes without loading them.
  defp without_key({type, method, table, attrs}) when is_map(attrs),
    do: {type, method, table, Map.drop(attrs, ~w(by_key found_first bulk_delete))}

  defp without_key(access), do: access

  # All that the accesses do. A write that does not tell leaves it open for
  # the link; a read that says no more than that it reads does not.
  defp join_operations(attrs, "writes", a, b) when a == nil or b == nil,
    do: Map.delete(attrs, "operations")

  defp join_operations(attrs, _type, a, b) do
    case Enum.uniq((a || []) ++ (b || [])) do
      [] -> attrs
      operations -> Map.put(attrs, "operations", Enum.sort(operations))
    end
  end

  # An access with the place of the call that makes it (a call site or an
  # argument of `SdmapJavaArchive.ClassFile`), if the control flow of the
  # method has it.
  defp at(access, site) do
    method = elem(access, 1)
    if is_map(method), do: at_place(access, Java.call_place(method, site)), else: access
  end

  defp at_place({type, method, {:partial, _, _} = name, attrs}, place) do
    place = {elem(place, 0), elem(place, 1), :possible}
    {type, method, name, Texts.put_places(attrs, [place], method)}
  end

  defp at_place({:unresolved_sql, method, why, _}, place),
    do: {:unresolved_sql, method, why, elem(place, 0)}

  defp at_place({type, method, table, attrs}, place) when is_map(attrs),
    do: {type, method, table, Texts.put_places(attrs, [place], method)}

  defp at_place({:requests, method, routine, kind, places}, place),
    do: {:requests, method, routine, kind, [place | places]}

  defp at_place({:unresolved, method, type, _, call}, place),
    do: {:unresolved, method, type, elem(place, 1), call}

  defp at_place(access, _place), do: access

  defp names?(attrs), do: attrs["named"] == true or not Map.has_key?(attrs, "via")

  # A derived query reads or writes the entity's tables by its name, and
  # reads the tables that the associations of its properties reach
  # (`findByCustomerName` reads the customer's), as joins would.
  defp derived_access(ctx, repo, method) do
    name = method_name(method)

    case kind(name) do
      nil ->
        []

      type ->
        events = Lifecycle.method_events(method, ctx.entities, ctx.java.classes)

        attrs =
          %{}
          |> Lifecycle.put(ctx.lifecycles, repo.entity, events)
          |> with_objects(ctx, repo, method, name, events)
          |> put_key(name == "findById" and not overridden?(ctx, repo, own(method)))
          |> found_first(type, name, events)
          |> in_bulk(name, repo.entity)
          |> on_use(name, is_map_key(method.attributes, "inherited"))

        for(table <- repo.tables, do: {type, method, table, attrs}) ++
          property_reads(ctx, repo, method, name)
    end
  end

  defp put_key(attrs, true), do: Map.put(attrs, "by_key", true)
  defp put_key(attrs, false), do: attrs

  # `deleteByName` removes the objects that it finds, which may be none.
  defp found_first(attrs, "writes", name, ["load", "remove"])
       when name not in ~w(deleteById deleteAll deleteAllById),
       do: Map.merge(attrs, %{"runs" => "possible", "found_first" => true})

  defp found_first(attrs, _type, _name, _events), do: attrs

  defp in_bulk(attrs, "delete" <> _ = name, entity) do
    if String.ends_with?(name, "InBatch"),
      do: Map.put(attrs, "bulk_delete", entity),
      else: attrs
  end

  defp in_bulk(attrs, _name, _entity), do: attrs

  # These methods of Spring Data, JPA and Hibernate return a reference, which reads
  # the table only when the code uses more of it than its key.
  defp on_use(attrs, name, true)
       when name in ~w(getReferenceById getById getOne getReference load),
       do: EveryWay.possible(attrs)

  defp on_use(attrs, _name, _inherited?), do: attrs

  # What a method that Spring Data implements does to which object: its
  # argument for `save` and `delete`, the one with the given key for
  # `findById` and `deleteById`. `save` creates an object if none of the
  # fields in `if_unset` has a value, else where there is none with its key.
  defp with_objects(%{"lifecycle" => _} = attrs, ctx, repo, method, name, events) do
    if overridden?(ctx, repo, own(method)),
      do: attrs,
      else: with_details(attrs, ctx, repo.entity, name, method.attributes["parameters"], events)
  end

  defp with_objects(attrs, _ctx, _repo, _method, _name, _events), do: attrs

  defp with_details(attrs, ctx, entity, name, parameters, events) do
    keys = keys_of(ctx, entity)

    case details(name, parameters, keys.key, entity) do
      nil ->
        attrs

      details ->
        operations =
          for o <- Lifecycle.operations(events), do: o |> Map.merge(details) |> put_new(keys.new)

        Map.put(attrs, "operations", operations)
    end
  end

  # What a caller of a generic DAO or service does by the call that its
  # method `made`: the same as a repository of the entity, or as such a call
  # of the `EntityManager` in the caller.
  defp through_dao(ctx, repos, {type, method, table, attrs, made}) do
    case if(repository_call?(ctx, made), do: declared(ctx, repos, made), else: []) do
      [] ->
        [by_name(ctx, repos, {type, method, table, attrs, made})]

      found ->
        for {type, table, more} <- found, do: {type, method, table, as_declared(more, attrs)}
    end
  end

  # What the repositories of the entity do in the method, where they declare it
  # themselves (`@Query … List<Group> findAll()`).
  defp declared(ctx, repos, %{entity: entity, call: {_, name, descriptor}}) do
    {:ok, {parameters, _}} = Descriptor.method(descriptor)

    for repo <- repos[entity] || [],
        method <- repo.methods,
        method_name(method) == name,
        not is_map_key(method.attributes, "inherited"),
        length(method.attributes["parameters"] || []) == length(parameters),
        {_type, table, _attrs} = found <- Map.get(ctx.declared, method.id, []),
        table not in ctx.others,
        do: found
  end

  # The places and the certainty are those of the caller.
  defp as_declared(more, attrs) do
    runs = for %{"runs" => runs} <- [more, attrs], into: %{}, do: {"runs", runs}

    more
    |> Map.take(~w(via named lifecycle heuristic))
    |> Map.merge(Map.take(attrs, ~w(choices lines nodes heuristic)))
    |> Map.merge(runs)
  end

  defp repository_call?(ctx, %{call: {owner, _, _}}),
    do: data_interface?(owner) or is_map_key(ctx.java.types, owner)

  defp by_name(ctx, repos, {type, method, table, attrs, made}) do
    {owner, name, descriptor} = made.call
    called = RepositoryBase.method(name, descriptor)

    attrs =
      cond do
        not repository_call?(ctx, made) ->
          events = Lifecycle.call_events(owner, name)

          attrs
          |> Lifecycle.put(ctx.lifecycles, made.entity, events)
          |> put_key(by_key?(events, name))
          |> on_use(name, true)

        Enum.any?(repos[made.entity] || [], &overridden?(ctx, &1, called)) ->
          Enum.reduce(repos[made.entity], attrs, &based(&2, ctx, &1, type, called))

        true ->
          events = Lifecycle.repository_events(name)

          attrs
          |> Lifecycle.put(ctx.lifecycles, made.entity, events)
          |> given(ctx, made, name, descriptor, events)
          |> put_key(name == "findById")
          |> in_bulk(name, made.entity)
      end

    {type, method, table, attrs}
  end

  # What the method of a base class of the repositories does to the entity.
  defp based(attrs, ctx, repo, type, called) do
    events = (RepositoryBase.types(ctx.bases, repo.class.key, called) || %{})[type] || []
    Lifecycle.put(attrs, ctx.lifecycles, repo.entity, events)
  end

  # The object or key that the caller gives.
  defp given(%{"lifecycle" => _} = attrs, ctx, %{given: %{} = value} = made, name, types, events) do
    {:ok, {parameters, _}} = Descriptor.method(types)
    attrs = with_details(attrs, ctx, made.entity, name, parameters, events)

    case attrs do
      %{"operations" => operations} ->
        %{attrs | "operations" => for(o <- operations, do: hand(o, value, made.returned?))}

      _ ->
        attrs
    end
  end

  defp given(attrs, _ctx, _made, _name, _types, _events), do: attrs

  defp hand(%{"object" => _} = operation, value, _), do: %{operation | "object" => value}

  defp hand(%{"where" => [where]} = operation, value, returned?) do
    operation = %{operation | "where" => [%{where | "value" => value}]}
    if returned?, do: operation, else: Map.delete(operation, "result")
  end

  defp put_new(%{"operation" => "create"} = operation, [_ | _] = fields),
    do: Map.put(operation, "if_unset", fields)

  defp put_new(operation, _fields), do: operation

  defp details(name, [type], _key, entity)
       when name in ~w(save saveAndFlush delete) and type in ["java.lang.Object", entity],
       do: %{"object" => %{"parameter" => 0}}

  defp details("findById", [_], [key], _entity),
    do: Map.put(with_key(key), "result", "object")

  defp details("deleteById", [_], [key], _entity), do: with_key(key)
  defp details(_name, _parameters, _key, _entity), do: nil

  defp with_key(key), do: %{"where" => [%{"field" => key, "value" => %{"parameter" => 0}}]}

  # Whether the application has its own code for the method.
  defp overridden?(ctx, repo, {name, _} = method),
    do:
      RepositoryBase.types(ctx.bases, repo.class.key, method) != nil or
        MapSet.member?(repo.fragments, name)

  defp own(method), do: {method_name(method), length(method.attributes["parameters"] || [])}

  # The fields that are the key of each entity, and those that tell Spring
  # Data whether an object is new: its version, unless that is a number that
  # is never null, else its key. An entity that tells it by itself
  # (`Persistable`) has none, nor has one with a super class outside the
  # artifact, which may do so or have a version.
  defp keys_of(%{fields_of: fields_of, entity_java: java}, entity) do
    case fields_of do
      %{^entity => {class, fields}} ->
        key = named(fields, "key")
        types = Java.fields(java, class)
        version = for v <- named(fields, "version"), types[v]["type"] not in @primitives, do: v

        new =
          cond do
            Enum.any?(Java.hierarchy(java, class), &tells_itself?(java, &1)) -> []
            version != [] -> version
            true -> key
          end

        %{key: key, new: new}

      _ ->
        %{key: [], new: []}
    end
  end

  # Each entity class with the fields that its table has columns for.
  defp fields_of(class_by_id, links) do
    for %Link{type: "maps", from: from, attributes: %{"fields" => fields} = a} <- links,
        a["collection"] != true,
        class = class_by_id[from],
        class != nil,
        reduce: %{} do
      acc ->
        Map.update(acc, class.key, {class, fields}, fn {_, more} -> {class, more ++ fields} end)
    end
  end

  defp tells_itself?(java, %{attributes: attributes}) do
    super = attributes["super"]

    "org.springframework.data.domain.Persistable" in (attributes["interfaces"] || []) or
      (super not in [nil, "java.lang.Object"] and java.types[super] == nil)
  end

  # The fields of the class with this mark; that of an embedded key is one.
  defp named(fields, mark) do
    for(%{^mark => true, "field" => f} <- fields, do: f |> String.split(".") |> hd())
    |> Enum.uniq()
    |> Enum.sort()
  end

  # Until version 4, Spring Data JPA joins an association also for the key of its entity.
  defp joins_keys?(java) do
    case Java.library_version(java, "spring-data-jpa") do
      nil -> true
      version -> version < {4, 0}
    end
  end

  defp property_reads(ctx, repo, method, name) do
    for prop <- SdmapSpring.DerivedQueries.properties(name),
        fields = SdmapSpring.DerivedQueries.path(ctx.entity_java, repo.entity, prop),
        fields != nil,
        access <- along(ctx, property_joins(ctx), method, repo.entity, fields),
        do: access
  end

  @doc "Whether a repository method `reads` or `writes` its entity, by its name, or nil."
  @spec kind(String.t()) :: String.t() | nil
  def kind(name) do
    cond do
      Enum.any?(@writes, &String.starts_with?(name, &1)) -> "writes"
      Enum.any?(@reads, &String.starts_with?(name, &1)) -> "reads"
      true -> nil
    end
  end

  ## Calls in the code

  defp code_access(ctx, class, by_name, read) do
    with true <- class.attributes["kind"] != "interface",
         {:ok, bytes} <- read.(class),
         jpa? = EntityManager.candidate?(bytes),
         jdbc? = :binary.match(bytes, @jdbc_marker) != :nomatch,
         paths? = CodePaths.candidate?(bytes),
         {:ok, parsed} <- ClassFile.parse(bytes, parse_options(jpa?, jdbc?)) do
      methods = Map.new(Java.methods(ctx.java, class), &{&1.key, &1})
      element = &methods["#{class.key}##{&1.name}#{&1.descriptor}"]
      roots = if paths?, do: specifications(ctx, parsed.methods, element)

      for m <- parsed.methods,
          element = element.(m),
          element != nil,
          m = CodeValues.followed(ctx.values, element, m),
          access <-
            inherited_calls(ctx, m, element, by_name) ++
              foreign_calls(ctx, m, element) ++
              jdbc_calls(m, element) ++
              jdbc_queries(m, element) ++
              jpa_access(jpa?, ctx, m, element) ++
              path_reads(ctx, element, roots) ++
              dao_calls(ctx, m, element) ++ dynamic_projections(ctx, m),
          do: access
    else
      _ -> []
    end
  end

  # What the paths reach that the code of a method builds, by the call of each.
  defp path_reads(_ctx, _element, nil), do: []

  defp path_reads(ctx, element, roots) do
    calls = Texts.made_calls(ctx.values.texts, element)

    for {joins, paths} <- [
          {joins(ctx), CodePaths.criteria(calls, element, roots[element.key])},
          {property_joins(ctx), CodePaths.sorted(calls, &entity_at(ctx.java, &1))}
        ],
        {entity, fields, whole?, call} <- paths,
        access <- along(ctx, joins, element, entity, fields, whole?),
        do: at(access, call)
  end

  defp specifications(ctx, parsed, element),
    do: CodePaths.specifications(parsed, element, &entity_at(ctx.java, &1))

  # The entity of the repository that a call is made on, in any artifact.
  defp entity_at(java, owner) do
    with %Element{} = class <- java.types[owner], do: java |> repository_entity(class) |> elem(1)
  end

  # The EntityManager's calls need the types of their arguments, queries
  # the values the code assembles.
  defp parse_options(jpa?, jdbc?) do
    addresses =
      if(jpa?, do: EntityManager.query_targets() ++ EntityManager.class_targets(), else: []) ++
        if jdbc?, do: jdbc_targets(), else: []

    if(jpa?, do: [arguments: EntityManager.argument_targets()], else: []) ++
      if addresses == [], do: [], else: [addresses: addresses]
  end

  defp jdbc_targets,
    do: for(t <- @jdbc_templates, n <- @jdbc_methods, do: {t, n}) ++ [{@jdbc_client, "sql"}]

  # What the queries read and write that the code assembles for its calls, as
  # the access of the method that decides the query at the place there
  # (`SdmapSpring.CodeValues.placed/3`), possible if that may not get to one of
  # the calls. Unknown parts are `{}`. An assembled query is no source of
  # projections: its selection may be one of its unknown parts.
  defp assembled(ctx, queries) do
    {created, queries} = Enum.split_with(queries, &match?({:query, {:created, _}, _}, &1))
    calls = for {:query, language, call} <- queries, do: {language, call}
    created = for {:query, {:created, leaves?}, call} <- created, do: {call, leaves?}
    executed = for {:statement, call} <- calls, do: call
    trace = fn {method, _at, value} -> CodeValues.trace(ctx.values, method, value) end
    elsewhere = for call <- Texts.unexecuted(created, executed, trace), do: {:statement, call}
    read = &facts(ctx, &1, &2)

    for({_, place, at, fact} <- CodeValues.placed(ctx.values, calls, read), do: {place, at, fact})
    |> Enum.concat(
      for {_, place, at, fact} <- CodeValues.placed(ctx.values, elsewhere, read),
          do: {place, {elem(at, 0), elem(at, 1), :unsure}, fact}
    )
    |> Enum.map(fn {place, at, fact} -> fact |> put_elem(1, place) |> at_place(at) end)
  end

  defp facts(ctx, :jdbc, text),
    do: text |> rendered() |> jdbc_tables(ctx, %{})

  defp facts(ctx, :jdbc_guess, text),
    do: text |> rendered() |> jdbc_tables(ctx, %{"heuristic" => true})

  defp facts(ctx, :statement, value),
    do: for(use <- statement(ctx, value), not match?({:projection, _}, use), do: use)

  defp rendered(text), do: Addresses.render(text, fn _ -> nil end)

  # What a statement of JPA does. One that the code assembles is no source of
  # projections: its selection may be one of its unknown parts.
  defp statement(ctx, value) do
    case EntityManager.statement(value) do
      {:query, [{:text, text}], native?} ->
        written(ctx, text, native?)

      {:query, text, native?} ->
        query(ctx, rendered(text), native?)

      {:named, name} ->
        named_query(ctx, ctx.named[name])

      {:procedure, name} ->
        procedure(name)

      {:entity, class, call} when class != nil ->
        entity_use(ctx, nil, {:entity, "writes", [class], false}, call)

      _ ->
        []
    end
  end

  defp named_query(_ctx, %{"procedure" => procedure}), do: procedure(procedure)

  defp named_query(ctx, %{"query" => query} = named),
    do: written(ctx, query, named["native"] == true)

  defp named_query(_ctx, nil), do: []

  defp written(ctx, text, native?) do
    access = query(ctx, text, native?)
    if native?, do: access, else: [{:projection, {:query, text}} | access]
  end

  defp procedure(name), do: [{:requests, nil, routine_address(name), "procedure", []}]

  # Calls of a repository's methods that it does not declare itself: by
  # what the method of a custom base class does (`SdmapSpring.RepositoryBase`,
  # heuristic), else, unless a fragment has it, by the name.
  defp inherited_calls(ctx, m, element, repos) do
    for {kind, {owner, _, _} = call} <- m.sequence,
        kind in [:call, :lambda],
        repo = repos[owner],
        repo != nil,
        access <- inherited(ctx, element, call, repo, repo.tables),
        uniq: true,
        do: access
  end

  # The same on a repository of another artifact, with the tables of the caller's.
  defp inherited(ctx, element, {owner, _, _} = call) do
    case ctx.repositories do
      %{^owner => repo} -> inherited(ctx, element, call, repo, ctx.entities[repo.entity] || [])
      _ -> []
    end
  end

  defp inherited(ctx, element, {_, name, descriptor} = call, repo, tables) do
    own? = Enum.any?(repo.methods, &(method_name(&1) == name))

    for false <- [own?],
        {type, attrs} <- inherited_types(ctx, repo, RepositoryBase.method(name, descriptor)),
        table <- tables do
      placed = Texts.put_places(attrs, Java.call_places(element, call), element)
      {type, element, table, on_use(placed, name, not is_map_key(attrs, "heuristic"))}
    end
  end

  # The calls that may be on a repository of another artifact.
  defp foreign_calls(%{java: java}, m, element) do
    for {kind, {owner, _, _} = call} <- m.sequence,
        kind in [:call, :lambda],
        not is_map_key(java.classes, owner),
        match?(%{attributes: %{"kind" => "interface"}}, java.types[owner]),
        uniq: true,
        do: {:foreign, element, call}
  end

  # A base class's interface is implemented by a class of the artifact
  # too, but is no fragment: the base class does not know the entity.
  defp inherited_types(ctx, repo, {name, _} = method) do
    based = RepositoryBase.types(ctx.bases, repo.class.key, method)

    cond do
      based != nil ->
        for {type, events} <- Enum.sort(based),
            do: {type, Lifecycle.put(%{"heuristic" => true}, ctx.lifecycles, repo.entity, events)}

      MapSet.member?(repo.fragments, name) ->
        []

      true ->
        for type <- List.wrap(kind(name)), do: {type, lifecycle(ctx, repo, name)}
    end
  end

  defp lifecycle(ctx, repo, name),
    do:
      %{}
      |> Lifecycle.put(ctx.lifecycles, repo.entity, Lifecycle.repository_events(name))
      |> in_bulk(name, repo.entity)

  defp jdbc_calls(m, element) do
    targets = for n <- ~w(withSchemaName withFunctionName withProcedureName), do: {@jdbc_call, n}

    {calls, _schema} =
      m
      |> ClassFile.call_sites(targets)
      |> Enum.reduce({[], nil}, fn
        %{call: {_, "withSchemaName", _}, strings: [schema | _]}, {acc, _} ->
          {acc, schema}

        %{call: {_, call, _}, strings: [name | _]} = site, {acc, schema} ->
          path = if schema, do: schema <> "." <> name, else: name
          kind = if call == "withFunctionName", do: "function", else: "procedure"
          request = {:requests, element, routine_address(path), kind, []}
          {[at(request, site) | acc], nil}

        _, acc ->
          acc
      end)

    Enum.reverse(calls)
  end

  defp jdbc_queries(m, element) do
    targets = jdbc_targets()
    first = EntityManager.first_arguments(m)

    references =
      for %{lambda: true, call: {c, n, _}} = site <- m.addresses,
          {c, n} in targets,
          do: Map.put(site, :strings, [])

    # Others take a callback (`PreparedStatementCreator`), which has the SQL.
    for %{call: {_, _, "(" <> types}} = site <- ClassFile.call_sites(m, targets) ++ references,
        String.starts_with?(types, ["Ljava/lang/String;", "[Ljava/lang/String;"]),
        {language, value} = jdbc_text(first[EntityManager.site(site)], site.strings),
        do: {:query, language, {element, Java.call_place(element, site), value}}
  end

  # The SQL of a JDBC call: what the code assembles, else, as a guess, a
  # constant of the statement.
  defp jdbc_text([_ | _] = value, _strings), do: {:jdbc, value}
  defp jdbc_text(_value, [sql | _]), do: {:jdbc_guess, [{:text, sql}]}
  defp jdbc_text(_value, []), do: {:jdbc, [:unknown]}

  defp jdbc_tables(sql, ctx, attrs) do
    uses = SdmapSql.uses(sql)

    for(
      {type, paths} <- [{"reads", uses.reads}, {"writes", uses.writes}],
      path <- paths,
      do: {type, nil, table(ctx, path), attrs}
    ) ++ open(uses, nil)
  end

  # Access, access whose entity the class does not know, calls, and the
  # sources of projections.
  defp split_found(found) do
    {projections, rest} = Enum.split_with(found, &match?({:projection, _}, &1))
    {unresolved, rest} = Enum.split_with(rest, &match?({:unresolved, _, _, _, _}, &1))
    {calls, access} = Enum.split_with(rest, &match?({:calls, _, _}, &1))

    {access, for({:unresolved, m, type, at, call} <- unresolved, do: {m, type, at, call}),
     for({:calls, m, list} <- calls, do: {m, list}), for({:projection, p} <- projections, do: p)}
  end

  # The methods of repositories that take the class of a dynamic
  # projection (`<T> List<T> findByStatus(String s, Class<T> type)`), with
  # their entity, by owner and name.
  defp dynamic_methods(repos) do
    for r <- repos,
        r.store == nil,
        m <- r.methods,
        "java.lang.Class" in (m.attributes["parameters"] || []),
        into: %{},
        do: {{r.class.key, method_name(m)}, r.entity}
  end

  # The class constants passed to such methods.
  defp dynamic_projections(%{dynamic: dynamic}, _m) when map_size(dynamic) == 0, do: []

  defp dynamic_projections(ctx, m) do
    for %{call: {owner, name, _}, classes: classes} <-
          ClassFile.call_sites(m, Map.keys(ctx.dynamic)),
        class <- classes,
        Map.has_key?(ctx.java.classes, class),
        uniq: true,
        do: {:projection, {:dynamic, ctx.dynamic[{owner, name}], class}}
  end

  # The calls of a method of classes of the map, for `SdmapSpring.Daos`,
  # and its calls of Spring Data's own interfaces, whose entity a generic
  # class does not know.
  defp dao_calls(ctx, m, element) do
    calls =
      for {:call, {owner, _, _} = call} <- m.sequence,
          Map.has_key?(ctx.java.types, owner),
          uniq: true,
          do: call

    open =
      for {:call, call} <- m.sequence,
          type <- open_types(ctx, call),
          at <- nodes(element, call),
          uniq: true,
          do: {:unresolved, element, type, at, call}

    if calls == [], do: open, else: [{:calls, element, calls} | open]
  end

  # What such a call does: a method of Spring Data, also called on a base interface of the
  # application that leaves the entity open (`BaseRepo<E> extends JpaRepository<E, Long>`),
  # or one that this interface declares and the base class of the repositories has.
  defp open_types(ctx, {owner, name, descriptor}) do
    with false <- data_interface?(owner),
         %{attributes: %{"kind" => "interface"}} = class <- ctx.java.types[owner],
         {data, nil} when data != nil <- repository_entity(ctx.java, class),
         %{key: key} <- declaring(ctx.java, class, name <> descriptor) do
      RepositoryBase.implemented(ctx.bases, key, RepositoryBase.method(name, descriptor))
    else
      spring when spring in [true, :none] -> List.wrap(kind(name))
      _ -> []
    end
  end

  # The type of the application that declares a method, a class or one above it, or
  # `:none`.
  defp declaring(java, class, signature) do
    Enum.find(Classes.hierarchy(java, class), :none, fn type ->
      not data_interface?(type.key) and
        Enum.any?(
          Java.methods(java, type),
          &(Java.signature(&1) == signature and not is_map_key(&1.attributes, "inherited"))
        )
    end)
  end

  defp nodes(element, call) do
    case Java.call_places(element, call) do
      [] -> [nil]
      places -> Enum.map(places, &elem(&1, 1))
    end
  end

  # Access through the EntityManager, a Hibernate Session or a
  # HibernateTemplate (`SdmapSpring.EntityManager`).
  defp jpa_access(false, _ctx, _m, _element), do: []

  defp jpa_access(true, ctx, m, element) do
    {statements, used} =
      m
      |> EntityManager.uses(element.key)
      |> Enum.map(&classless(ctx, element, &1))
      |> Enum.split_with(&match?({{:statement, _}, _}, &1))

    leaving = if statements == [], do: [], else: Reaching.leaving(element, &EntityManager.on/1)

    executed =
      for %{receiver: [_ | _] = statement} = site <- m.addresses,
          EntityManager.executes?(site.call),
          do: {:query, :statement, {element, Java.call_place(element, site), statement}}

    created =
      for {{_, value}, site} <- statements,
          at = Java.call_place(element, site),
          kind =
            (EntityManager.gives(site.call) && {:created, elem(at, 1) in leaving}) || :statement,
          do: {:query, kind, {element, at, value}}

    projections =
      for {{_, value}, _site} <- statements, {:projection, _} = p <- statement(ctx, value), do: p

    used
    |> Enum.flat_map(fn {use, site} ->
      ctx |> jpa_use(m, element, use, site) |> Enum.map(&by_reference(&1, elem(site.call, 1)))
    end)
    |> sure_or_possible(element)
    |> Enum.concat(projections ++ created ++ executed)
    |> Enum.uniq()
  end

  defp by_reference({:through, access, at}, name), do: {:through, by_reference(access, name), at}

  defp by_reference({type, method, table, attrs}, name) when is_map(attrs),
    do: {type, method, table, on_use(attrs, name, true)}

  defp by_reference(access, _name), do: access

  # A statement of Criteria whose class the code does not say, as in a generic DAO, counts
  # where it is created, for the entity that the DAO is for.
  defp classless(ctx, element, {{:statement, value}, site} = use) do
    open? = &match?({:entity, nil, _}, EntityManager.statement(&1))

    if open?.(value) and Enum.all?(CodeValues.trace(ctx.values, element, value), open?),
      do: {{:entity, "writes", [], false}, site},
      else: use
  end

  defp classless(_ctx, _element, use), do: use

  defp jpa_use(ctx, _m, element, {:entity, type, _, _}, %{type: _} = argument),
    do: by_argument(ctx, element, type, argument)

  defp jpa_use(ctx, m, element, {:entity, type, [], _}, site),
    do: by_class(ctx, m, element, type, site)

  defp jpa_use(ctx, _m, element, use, site),
    do: ctx |> entity_use(element, use, site.call, site[:events]) |> Enum.map(&at(&1, site))

  # The entity of the object that a call or a method reference is given, at
  # the method that decides it.
  defp by_argument(ctx, element, type, %{call: call} = argument) do
    {objects, all?} = CodeValues.objects(ctx.values, element, argument, &ctx.entities[&1])

    for(
      o <- objects,
      access <- entity_use(ctx, o.method, {:entity, type, [o.class], not o.sure}, call),
      do: access |> at_place({o.line, o.node}) |> through(element, argument)
    ) ++ if all?, do: [], else: [at({:unresolved, element, type, nil, call}, argument)]
  end

  # The entity whose class the callers give, where they do.
  defp by_class(ctx, m, element, type, site) do
    found =
      for {place, at, class} <- CodeValues.classes(ctx.values, element, m, site),
          is_map_key(ctx.entities, class),
          # What `through/3` says of all calls counts, not of this one alone.
          at = with({line, node, :unsure} <- at, do: {line, node}),
          use = {:entity, type, [class], false},
          access <- entity_use(ctx, place, use, site.call, site[:events]),
          do: access |> at_place(at) |> through(element, site)

    if found == [], do: [at({:unresolved, element, type, nil, site.call}, site)], else: found
  end

  # An access at another method, which hands `element` what it accesses, with
  # the node of `element` that makes it.
  defp through({type, %{id: id} = method, table, attrs}, %{id: other} = element, site)
       when id != other and is_map(attrs),
       do: {:through, {type, method, table, attrs}, elem(Java.call_place(element, site), 1)}

  defp through(access, _element, _site), do: access

  # Such an access happens only if `element` gets to a call that makes it, be
  # it one of several, as in `if (isNew(e)) em.persist(e); else em.merge(e);`.
  defp sure_or_possible(found, element) do
    {through, found} = Enum.split_with(found, &match?({:through, _, _}, &1))
    key = fn {_, {type, method, table, attrs}, _} -> {type, method.id, table, attrs["nodes"]} end

    {sure, possible} =
      through
      |> Enum.group_by(key)
      |> Map.values()
      |> Enum.split_with(&passes?(element, for({_, _, at} <- &1, at != nil, do: at)))

    found ++
      for({_, access, _} <- Enum.concat(sure), do: access) ++
      for {_, {type, method, table, attrs}, _} <- Enum.concat(possible),
          do: {type, method, table, EveryWay.possible(attrs)}
  end

  defp passes?(element, nodes), do: EveryWay.passes?(element.attributes["control_flow"], nodes)

  defp query(ctx, text, native?) do
    uses = SdmapSql.uses(text)

    # The entities that it loads, by their tables.
    loads =
      for false <- [native? or uses.writes != []],
          entity <- Joins.selected(joins(ctx), text),
          table <- Map.get(ctx.entities, entity, []),
          reduce: %{} do
        loads ->
          attrs = Map.get(loads, table, %{})
          Map.put(loads, table, Lifecycle.put(attrs, ctx.lifecycles, entity, ["load"]))
      end

    for(
      {table, vias} <- read_tables(ctx, uses, text, native?),
      do: {"reads", nil, table, via(Map.get(loads, table, %{}), vias)}
    ) ++
      for(
        table <- resolve(ctx, uses.writes, native?),
        do: {"writes", nil, table, deleted(ctx, uses, text, native?)}
      ) ++ open(uses, nil)
  end

  # An entity of a call goes through the life of its objects, as
  # `SdmapSpring.Lifecycle` says. One of a class that is only declared may be of a
  # class below it.
  defp entity_use(ctx, element, use, {owner, name, _} = call, events \\ nil) do
    {:entity, type, classes, declared?} = use

    case Enum.find(classes, &ctx.entities[&1]) do
      nil ->
        [{:unresolved, element, type, nil, call}]

      class ->
        events = events || Lifecycle.call_events(owner, name)

        attrs =
          %{}
          |> Lifecycle.put(ctx.lifecycles, class, events)
          |> put_key(by_key?(events, name))

        attrs =
          if name == "createCriteriaDelete", do: Map.put(attrs, "bulk_delete", class), else: attrs

        for table <- ctx.entities[class],
            do:
              {type, element, table,
               guess(attrs, declared? and {class, table} in ctx.open_tables)}
    end
  end

  defp guess(attrs, false), do: attrs
  defp guess(attrs, true), do: Map.put(attrs, "heuristic", true)

  defp by_key?(events, name), do: events == ["load"] and name not in ~w(loadAll selectFrom from)

  # The artifact's code with the classes of the whole map as types, by
  # name (the artifact's own first, else the first by id): entities and
  # their super classes may be in other artifacts, such as a module of
  # entities that the artifact depends on but does not bundle.
  defp with_all_classes(java, class_by_id) do
    all =
      class_by_id
      |> Map.values()
      |> Enum.sort_by(& &1.id, :desc)
      |> Map.new(&{&1.key, &1})

    %{java | types: Map.merge(all, java.types)}
  end

  # What `SdmapSpring.Projections` needs: entity classes by entity and class
  # name, and their fields by column, from the `maps` links.
  defp projection_context(java, class_by_id, links) do
    maps =
      for l <- links,
          l.type == "maps",
          l.attributes["collection"] != true,
          class = class_by_id[l.from],
          class != nil,
          do: {class, l}

    entities =
      for {class, _} <- maps,
          name <- [class.key, entity_name(class)],
          into: %{},
          do: {name, class.key}

    columns =
      maps
      |> Enum.group_by(fn {class, _} -> class.key end, fn {_, l} ->
        l.attributes["fields"] || []
      end)
      |> Map.new(fn {key, lists} ->
        {key,
         for(
           %{"field" => f, "column" => c} <- Enum.concat(lists),
           into: %{},
           do: {String.downcase(c), f}
         )}
      end)

    %{java: java, entities: entities, columns: columns}
  end

  # The queries of `META-INF/jpa-named-queries.properties` by name (JPQL).
  defp file_queries(nil), do: %{}

  defp file_queries(content) do
    for {name, query} <- SdmapJavaArchive.Properties.parse_properties(content),
        into: %{},
        do: {name, %{"name" => name, "query" => query}}
  end

  # The named queries of the XML mapping files outside the entities, on
  # the artifact (`jpa.named_queries`), by name.
  defp unit_queries(elements, artifacts) do
    for %{type: "artifact"} = e <- elements,
        is_map_key(artifacts, e.source),
        q <- List.wrap(get_in(e.attributes, ["jpa", "named_queries"])),
        into: %{},
        do: {q["name"], q}
  end

  # The named queries of the entities (`jpa.named_queries`) by name; the
  # first by class name wins if two have the same.
  defp named_queries(class_by_id) do
    class_by_id
    |> Map.values()
    |> Enum.sort_by(& &1.key)
    |> Enum.flat_map(&List.wrap(get_in(&1.attributes, ["jpa", "named_queries"])))
    |> Enum.reverse()
    |> Map.new(&{&1["name"], &1})
  end

  ## Names

  defp routine_address(name),
    do: name |> String.split(".") |> Enum.map(&String.trim(&1, "\"")) |> SdmapSql.Schema.key()

  # A routine that is not in the map, in the application's namespace.
  defp operation(%{home: home, ns: ns}, address, kind) do
    {schema, name} = Tables.split(address)

    Element.new("operation", home.source, Contract.key("sql", ns, address),
      name: name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("call", "sql", ns, address),
        "sql" =>
          if(schema,
            do: %{"routine" => kind, "schema" => schema},
            else: %{"routine" => kind}
          )
      }
    )
  end

  defp method_name(method),
    do: method.key |> String.split("#") |> Enum.at(1, "") |> String.split("(") |> hd()

  defp find(annotations, type), do: Enum.find(annotations, &(&1["type"] == type))
end
