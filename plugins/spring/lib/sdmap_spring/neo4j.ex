# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Neo4j do
  @moduledoc """
  Spring Data Neo4j: the nodes, relationships and procedures of a graph
  database that an application uses (technology `neo4j`,
  `SdmapCypher.Contracts`), and the methods that read and write them:

    * `maps` links from the `@Node` and `@RelationshipProperties` classes
      (`SdmapSpring.Neo4jModel`).
    * A repository's `@Query` uses what its Cypher names
      (`SdmapCypher.uses/1`); `\#{#staticLabels}` in it stands for the
      labels of the entity, other expressions are not known.
    * Its other methods, inherited ones included, go by their names, as
      for JPA (`SdmapSpring.Data`). Spring Data loads and saves an entity
      with all that its relationships reach, so finding and saving read
      and write those too, with the path in `via`. Deleting an entity
      deletes its own relationships as well. Counting, and finding
      something other than entities (a projection), read the entity's
      nodes and what the method's name reaches (`countByActorsName`).
    * `Neo4jTemplate` goes by the class or the object it is given,
      or by its Cypher, `Neo4jClient` by its Cypher, both also reactive.
      The Cypher may be assembled as for JPA (`heuristic`).

  Cypher that cannot be read, or that the code does not hold, gives the
  warning `unresolved_cypher`, without its text.
  """

  alias SdmapCypher.Contracts
  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapSdk.{Diagnostic, Element}
  alias SdmapSpring.{CodeValues, Data, DerivedQueries, EntityManager, Java, Lifecycle, Neo4jModel}

  @query "org.springframework.data.neo4j.repository.query.Query"
  @core "org.springframework.data.neo4j.core."
  @marker "org/springframework/data/neo4j/core/"
  @clients for c <- ~w(Neo4jClient ReactiveNeo4jClient), do: @core <> c
  @templates for c <- ~w(Neo4jTemplate Neo4jOperations ReactiveNeo4jTemplate
                         ReactiveNeo4jOperations),
                 do: @core <> c
  @by_object ~w(save saveAs)
  @by_query ~w(count findAll findOne)
  @by_class ~w(find findById findAllById existsById deleteById deleteByIdWithVersion
               deleteAllById deleteAll)

  @doc """
  The elements, links and warnings of Spring Data Neo4j in an artifact.
  `types` is `java` with the classes of the whole map as types, `homes`
  the applications that the artifact belongs to (`SdmapSql.homes/2`).
  The elements of several artifacts of one application may be the same
  (`SdmapCypher.Contracts.merge/1`).
  """
  @spec analyze(
          Java.t(),
          Java.t(),
          [Element.t()],
          [{Element.t(), String.t()}],
          CodeValues.context()
        ) :: Data.result()
  def analyze(java, types, classes, homes, values) do
    ctx = %{java: java, types: types, values: values}
    repos = Data.store_repositories(java, classes, "Neo4j")
    own = for c <- classes, Neo4jModel.node?(types, c.key), do: c.key

    found =
      Enum.flat_map(repos, &repository_access(ctx, &1)) ++
        Enum.flat_map(classes, &code_access(ctx, &1))

    links = mappings(ctx, own) ++ for {:access, access} <- found, do: access
    {elements, links} = Contracts.contribution(homes, facts(ctx, own, repos, found), links)
    %{elements: elements, links: links, diagnostics: warnings(ctx, repos, found)}
  end

  # What the queries say, and the classes that the artifact has or uses.
  defp facts(ctx, own, repos, found) do
    used = for {:entity, entity} <- found, do: entity
    entities = Neo4jModel.closure(ctx.types, own ++ used ++ Enum.map(repos, & &1.entity))

    for({:fact, fact} <- found, do: fact) ++
      Enum.flat_map(entities, &Neo4jModel.facts(ctx.types, &1))
  end

  defp mappings(ctx, own) do
    for entity <- own,
        {name, ref, fields, collection?} <- Neo4jModel.mappings(ctx.types, entity),
        class = ctx.java.classes[name],
        class != nil,
        do: Contracts.mapping(class, ref, fields, collection?)
  end

  ## Repositories

  defp repository_access(ctx, repo) do
    Enum.flat_map(repo.methods, fn method ->
      case Enum.find(Java.annotations(method), &(&1["type"] == @query)) do
        nil ->
          named_access(ctx, repo, method)

        annotation ->
          text = Java.string(annotation, "value") || ""
          cypher(method, nil, static_labels(ctx, repo, text), %{})
      end
    end)
  end

  defp static_labels(ctx, repo, text) do
    labels = ctx.types |> Neo4jModel.labels(repo.entity) |> Enum.map_join(&":`#{&1}`")

    ~r/:*\#\{\s*\#staticLabels\s*\}/
    |> Regex.replace(text, fn _ -> labels end)
    |> String.replace(~r/:?`?[:?$]?\#\{[^}]*\}`?/, "")
  end

  defp named_access(ctx, repo, method) do
    name = Java.method_name(method)
    entity? = &Neo4jModel.node?(ctx.types, &1)
    entities = for {key, _} <- ctx.types.types, entity?.(key), into: %{}, do: {key, true}
    loads? = Lifecycle.method_events(method, entities, ctx.java.classes) == ["load"]

    case Data.kind(name) do
      nil ->
        []

      "writes" ->
        entity(ctx, method, repo.entity, if(name =~ ~r/\Asave/, do: :save, else: :delete), %{})

      "reads" when loads? ->
        entity(ctx, method, repo.entity, :load, %{})

      "reads" ->
        entity(ctx, method, repo.entity, :count, %{}) ++
          for property <- DerivedQueries.properties(name),
              fields = DerivedQueries.path(ctx.types, repo.entity, property),
              fields != nil,
              {ref, path} <- Neo4jModel.along(ctx.types, repo.entity, fields),
              do: {:access, {"reads", method, ref, via(%{}, repo.entity, path)}}
    end
  end

  # An access to the nodes of an entity and what its relationships reach.
  defp entity(ctx, method, entity, how, attrs) do
    type = if how in [:save, :delete], do: "writes", else: "reads"
    labels = for l <- Neo4jModel.labels(ctx.types, entity), do: {:node, l}

    reached =
      case how do
        :count ->
          []

        :delete ->
          for {{:relationship, _}, _} = r <- Neo4jModel.reach(ctx.types, entity, 1), do: r

        _ ->
          Neo4jModel.reach(ctx.types, entity)
      end

    [{:entity, entity}] ++
      for(ref <- labels, do: {:access, {type, method, ref, attrs}}) ++
      for {ref, path} <- reached,
          ref not in labels,
          do: {:access, {type, method, ref, via(attrs, entity, path)}}
  end

  defp via(attrs, entity, path),
    do: Map.put(attrs, "via", [%{"entity" => entity, "path" => Enum.join(path, ".")}])

  defp cypher(method, line, text, attrs) do
    case Contracts.query(text) do
      {:ok, uses} ->
        for {{ref, _} = fact, types} <- uses,
            found <- [{:fact, fact} | for(t <- types, do: {:access, {t, method, ref, attrs}})],
            do: found

      {:error, _reason} ->
        [{:unresolved, method, line}]
    end
  end

  ## Calls in the code

  defp code_access(ctx, class) do
    with true <- class.attributes["kind"] != "interface",
         {:ok, bytes} <- ctx.values.read.(class),
         true <- :binary.match(bytes, @marker) != :nomatch,
         {:ok, parsed} <- ClassFile.parse(bytes, arguments: object_calls(), addresses: queries()) do
      methods = Map.new(Java.methods(ctx.java, class), &{&1.key, &1})

      for m <- parsed.methods,
          element = methods["#{class.key}##{m.name}#{m.descriptor}"],
          element != nil,
          found <- calls(ctx, m, element),
          do: found
    else
      _ -> []
    end
  end

  defp object_calls, do: for(t <- @templates, n <- @by_object, do: {t, n})

  defp queries,
    do: for(c <- @clients, do: {c, "query"}) ++ for(t <- @templates, n <- @by_query, do: {t, n})

  defp calls(ctx, m, element) do
    by_class = for t <- @templates, n <- ["save" | @by_class], do: {t, n}

    Enum.flat_map(ClassFile.call_sites(m, queries() ++ by_class), &site(ctx, m, element, &1)) ++
      for %{call: {_, _, "(Ljava/lang/Object;" <> _}, type: {kind, class}} <- m.arguments,
          Neo4jModel.node?(ctx.types, class),
          found <- entity(ctx, element, class, :save, heuristic(kind != :exact)),
          do: found
  end

  defp site(ctx, m, element, %{call: {owner, name, descriptor}} = site) do
    if owner in @clients or String.starts_with?(descriptor, "(Ljava/lang/String;") do
      texts(ctx, m, element, site)
    else
      for class <- Enum.take(Enum.reverse(site.classes), 1),
          Neo4jModel.node?(ctx.types, class),
          found <- entity(ctx, element, class, how(name), %{}),
          do: found
    end
  end

  defp how("save"), do: :save
  defp how("delete" <> _), do: :delete
  defp how("find" <> _), do: :load
  defp how(_count_or_exists), do: :count

  # The Cypher that the code assembles, else a constant of the statement.
  defp texts(ctx, m, element, site) do
    line = Java.call_line(element, site)

    case {EntityManager.assembled(m, site), site.strings} do
      {[{:text, text}], _} ->
        cypher(element, line, text, %{})

      {[_ | _] = value, _} ->
        element
        |> Addresses.trace(value, CodeValues.callers(ctx.values))
        |> Enum.flat_map(&assembled(element, line, &1))

      {_, [text | _]} ->
        cypher(element, line, text, %{})

      _ ->
        [{:unresolved, element, line}]
    end
  end

  defp assembled(element, line, value) do
    if Addresses.anchored?(value),
      do: cypher(element, line, Addresses.render(value, fn _ -> nil end), heuristic(true)),
      else: [{:unresolved, element, line}]
  end

  defp heuristic(true), do: %{"heuristic" => true}
  defp heuristic(false), do: %{}

  defp warnings(ctx, repos, found) do
    unmapped =
      for r <- repos, not Neo4jModel.node?(ctx.types, r.entity) do
        warning(ctx, r.class, :unresolved_entity, "its entity #{r.entity} is no @Node of the map")
      end

    unmapped ++
      for {:unresolved, method, line} <- found, uniq: true do
        at = if line, do: " (line #{line})", else: ""
        warning(ctx, method, :unresolved_cypher, "a Cypher query cannot be read#{at}")
      end
  end

  defp warning(ctx, element, code, text) do
    Diagnostic.warning(code, "#{element.key}: #{text}", %{
      "source" => ctx.java.artifact.source,
      "item" => "artifact",
      "element" => element.id
    })
  end
end
