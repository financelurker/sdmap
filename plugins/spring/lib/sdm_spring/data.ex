# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Data do
  @moduledoc """
  Database access through Spring Data and Spring JDBC: which methods read
  and write which tables (`dataset`, technology `sql`) and call which
  stored routines (`operation`, technology `sql`, concept `call`).

  A Spring Data repository is an interface of the artifact that extends a
  repository interface of `org.springframework.data` with type arguments
  (attribute `generic_interfaces`); the first is its entity. The entity's
  table is the one its class `maps` to (links of the `jpa` analyzer).

    * Methods of the repository: `@Procedure` (`procedureName`, `value`,
      else the method's name) `requests` the routine; `@Query` reads and
      writes the tables it names (native SQL: table names; JPQL: entity
      names), and with `@Modifying` it writes the entity's table if it names
      none; a derived query reads (`find…`, `read…`, `get…`, `query…`,
      `search…`, `stream…`, `exists…`, `count…`) or writes (`delete…`,
      `remove…`, `save…`) the entity's table.
    * Inherited methods (`save`, `findById`, `deleteById` …, which are not
      in the artifact's bytecode): those that the map holds, because the
      code calls them (see the `jar` analyzer, attribute `inherited`), read
      or write the entity's table by their name, like derived queries. A
      call of one that the map does not hold makes the calling method read
      or write it.
    * `SimpleJdbcCall` with `withFunctionName` or `withProcedureName`
      (schema from `withSchemaName`) `requests` the routine.
    * `JdbcTemplate`, `NamedParameterJdbcTemplate` and `JdbcClient` with a
      string constant as SQL read and write the tables it names, as a
      heuristic (`heuristic: true`).

  Tables and routines are matched by their address in the application's
  namespace (`SdmSql.namespace/1`); an unqualified name matches the only
  table of that name in any schema. Links go only to tables that exist in
  the map; a routine that does not exist gets an `operation`.
  """

  alias SdmJavaArchive.ClassFile
  alias SdmSdk.{Element, Link}
  alias SdmSpec.Contract
  alias SdmSpring.Java

  @query "org.springframework.data.jpa.repository.Query"
  @modifying "org.springframework.data.jpa.repository.Modifying"
  @procedure "org.springframework.data.jpa.repository.query.Procedure"
  @jdbc_call "org.springframework.jdbc.core.simple.SimpleJdbcCall"
  @jdbc_templates [
    "org.springframework.jdbc.core.JdbcTemplate",
    "org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate"
  ]
  @jdbc_methods ~w(query queryForObject queryForList queryForMap queryForRowSet queryForStream
                   queryForInt queryForLong update batchUpdate execute)
  @jdbc_client "org.springframework.jdbc.core.simple.JdbcClient"

  @reads ~w(find read get query search stream exists count)
  @writes ~w(delete remove save)

  @typedoc "What the analysis adds: new operations and links."
  @type result :: %{elements: [Element.t()], links: [Link.t()]}

  @doc """
  Finds the database access of the artifact's `classes`. `tables` are the
  datasets the `spring` analyzer creates itself, `links` the links of the
  map so far (for `maps`), and `read` returns a class's bytes.
  """
  @spec analyze(Java.t(), [Element.t()], [Element.t()], [Link.t()], (Element.t() ->
                                                                       {:ok, binary()}
                                                                       | {:error, term()})) ::
          result()
  def analyze(java, classes, tables, links, read) do
    ns = SdmSql.namespace(java.artifact)
    datasets = datasets(java, tables, ns)
    operations = operations(java, ns)
    entity_tables = entity_tables(java, links)
    repos = repositories(java, classes, entity_tables)

    ctx = %{
      java: java,
      ns: ns,
      datasets: datasets,
      operations: operations,
      entities: entity_tables
    }

    repo_access = Enum.flat_map(repos, &repository_access(ctx, &1))
    code_access = Enum.flat_map(classes, &code_access(ctx, &1, repos, read))
    access = repo_access ++ code_access

    new_operations =
      for {:requests, _method, routine, kind} <- access,
          not Map.has_key?(operations, routine),
          do: operation(java, ns, routine, kind)

    new_operations = new_operations |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)

    op_ids =
      Map.merge(
        operations,
        Map.new(new_operations, &{&1.attributes["contract"]["address"], &1.id})
      )

    links =
      for a <- access do
        case a do
          {:requests, method, routine, _kind} -> Link.new("requests", method.id, op_ids[routine])
          {type, method, table, attrs} -> Link.new(type, method.id, table, attrs)
        end
      end

    links = links ++ SdmSpring.Projections.links(java.classes, &Java.methods(java, &1), repos)

    %{
      elements: new_operations,
      links: links |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1)
    }
  end

  ## The map so far

  # Tables by address: those of the map and those the analyzer creates.
  defp datasets(java, tables, ns) do
    for e <- Map.values(java.by_id) ++ tables,
        e.type == "dataset",
        %{"technology" => "sql", "namespace" => ^ns, "address" => address} <- [
          e.attributes["contract"]
        ],
        into: %{},
        do: {address, e.id}
  end

  defp operations(java, ns) do
    for e <- Map.values(java.by_id),
        e.type == "operation",
        %{"technology" => "sql", "namespace" => ^ns, "address" => address} <- [
          e.attributes["contract"]
        ],
        into: %{},
        do: {address, e.id}
  end

  # Entity classes by class name and entity name, with their table.
  defp entity_tables(java, links) do
    maps = for l <- links, l.type == "maps", into: %{}, do: {l.from, l.to}

    for {key, class} <- java.classes,
        table = maps[class.id],
        table != nil,
        name <- Enum.uniq([key, entity_name(class)]),
        into: %{},
        do: {name, table}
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

  # Repositories with the table of their entity.
  defp repositories(java, classes, entity_tables) do
    for class <- classes,
        class.attributes["kind"] == "interface",
        entity <- [repository_entity(class)],
        entity != nil,
        do: %{
          class: class,
          entity: entity,
          table: entity_tables[entity],
          methods: Java.methods(java, class)
        }
  end

  defp repository_entity(class) do
    Enum.find_value(class.attributes["generic_interfaces"] || [], fn generic ->
      case Regex.run(~r/\A(org\.springframework\.data\.[\w.$]*Repository)<([^,<>]+)/, generic) do
        [_, _, entity] -> String.trim(entity)
        _ -> nil
      end
    end)
  end

  ## Repositories

  defp repository_access(ctx, repo) do
    Enum.flat_map(repo.methods, &method_access(ctx, repo, &1))
  end

  defp method_access(ctx, repo, method) do
    annotations = Java.annotations(method)

    cond do
      a = find(annotations, @procedure) ->
        name = Java.string(a, "procedureName") || Java.string(a, "value") || method_name(method)
        [{:requests, method, routine_address(name), "procedure"}]

      a = find(annotations, @query) ->
        query_access(ctx, repo, method, a, find(annotations, @modifying) != nil)

      true ->
        derived_access(repo, method)
    end
  end

  defp query_access(ctx, repo, method, annotation, modifying?) do
    text = Java.string(annotation, "value") || ""
    native? = true in Java.values(annotation, "nativeQuery")
    uses = SdmSql.uses(text)
    reads = resolve(ctx, uses.reads, native?)
    writes = resolve(ctx, uses.writes, native?)

    # A query that names no known table uses the entity's table.
    {reads, writes} =
      case {reads, writes, repo.table} do
        {[], [], nil} -> {[], []}
        {[], [], table} -> if modifying?, do: {[], [table]}, else: {[table], []}
        found -> Tuple.delete_at(found, 2)
      end

    for(t <- reads, do: {"reads", method, t, %{}}) ++
      for t <- writes, do: {"writes", method, t, %{}}
  end

  # Tables of names in native SQL, or of entity names in JPQL.
  defp resolve(ctx, paths, true = _native?),
    do: paths |> Enum.map(&table(ctx, &1)) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  defp resolve(ctx, paths, false),
    do:
      paths
      |> Enum.map(&ctx.entities[Enum.join(&1, ".")])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

  defp derived_access(%{table: nil}, _method), do: []

  defp derived_access(repo, method) do
    case kind(method_name(method)) do
      nil -> []
      type -> [{type, method, repo.table, %{}}]
    end
  end

  defp kind(name) do
    cond do
      Enum.any?(@writes, &String.starts_with?(name, &1)) -> "writes"
      Enum.any?(@reads, &String.starts_with?(name, &1)) -> "reads"
      true -> nil
    end
  end

  ## Calls in the code

  defp code_access(ctx, class, repos, read) do
    by_name = Map.new(repos, &{&1.class.key, &1})

    with true <- class.attributes["kind"] != "interface",
         {:ok, bytes} <- read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes) do
      methods = Map.new(Java.methods(ctx.java, class), &{&1.key, &1})

      for m <- parsed.methods,
          element = methods["#{class.key}##{m.name}#{m.descriptor}"],
          element != nil,
          access <-
            inherited_calls(m, element, by_name) ++
              jdbc_calls(m, element) ++ jdbc_queries(ctx, m, element),
          do: access
    else
      _ -> []
    end
  end

  # Calls of a repository's methods that it does not declare itself.
  defp inherited_calls(m, element, repos) do
    for {:call, {owner, name, _}} <- m.sequence,
        repo = repos[owner],
        repo != nil and repo.table != nil,
        not Enum.any?(repo.methods, &(method_name(&1) == name)),
        type = kind(name),
        type != nil,
        uniq: true,
        do: {type, element, repo.table, %{}}
  end

  defp jdbc_calls(m, element) do
    targets = for n <- ~w(withSchemaName withFunctionName withProcedureName), do: {@jdbc_call, n}

    {calls, _schema} =
      m
      |> ClassFile.call_sites(targets)
      |> Enum.reduce({[], nil}, fn
        %{call: {_, "withSchemaName", _}, strings: [schema | _]}, {acc, _} ->
          {acc, schema}

        %{call: {_, call, _}, strings: [name | _]}, {acc, schema} ->
          path = if schema, do: schema <> "." <> name, else: name
          kind = if call == "withFunctionName", do: "function", else: "procedure"
          {[{:requests, element, routine_address(path), kind} | acc], nil}

        _, acc ->
          acc
      end)

    Enum.reverse(calls)
  end

  defp jdbc_queries(ctx, m, element) do
    targets =
      for(t <- @jdbc_templates, n <- @jdbc_methods, do: {t, n}) ++ [{@jdbc_client, "sql"}]

    for %{strings: [sql | _]} <- ClassFile.call_sites(m, targets),
        uses = SdmSql.uses(sql),
        {type, paths} <- [{"reads", uses.reads}, {"writes", uses.writes}],
        path <- paths,
        table = table(ctx, path),
        table != nil,
        uniq: true,
        do: {type, element, table, %{"heuristic" => true}}
  end

  ## Names

  # The table of a name as written: its address, or the only table of
  # that name in any schema.
  defp table(ctx, path) do
    address = SdmSql.Schema.key(path)

    case ctx.datasets do
      %{^address => id} -> id
      datasets -> only_suffix(datasets, "." <> address)
    end
  end

  defp only_suffix(datasets, suffix) do
    case for({a, id} <- datasets, String.ends_with?(a, suffix), do: id) do
      [only] -> only
      _ -> nil
    end
  end

  defp routine_address(name),
    do: name |> String.split(".") |> Enum.map(&String.trim(&1, "\"")) |> SdmSql.Schema.key()

  defp operation(java, ns, address, kind) do
    schema = address |> String.split(".") |> Enum.drop(-1)

    Element.new("operation", java.artifact.source, Contract.key("sql", ns, address),
      name: address,
      parent: java.artifact.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("call", "sql", ns, address),
        "sql" =>
          if(schema == [],
            do: %{"routine" => kind},
            else: %{"routine" => kind, "schema" => Enum.join(schema, ".")}
          )
      }
    )
  end

  defp method_name(method),
    do: method.key |> String.split("#") |> Enum.at(1, "") |> String.split("(") |> hd()

  defp find(annotations, type), do: Enum.find(annotations, &(&1["type"] == type))
end
