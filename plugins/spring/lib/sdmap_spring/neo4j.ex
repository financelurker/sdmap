# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Neo4j do
  @moduledoc """
  Spring Data Neo4j: the nodes, relationships and procedures of a graph
  database that an application uses (technology `neo4j`,
  `SdmapCypher.Contracts`), and the methods that read and write them:

    * `maps` links from the `@Node` and `@RelationshipProperties` classes
      (`SdmapSpring.Neo4jModel`). The `@Node` classes are entities
      (`stored_as`).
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

  alias SdmapCypher.{Contracts, Model}
  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapJavaFlow.Texts
  alias SdmapSdk.{Diagnostic, Element, Enrichment}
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
    model = Neo4jModel.read(types)
    ctx = %{java: java, types: types, model: model, values: values}
    repos = Data.store_repositories(java, classes, "Neo4j")
    own = for c <- classes, Model.node?(model, c.key), do: c.key

    found =
      Enum.flat_map(repos, &repository_access(ctx, &1)) ++
        Enum.flat_map(classes, &code_access(ctx, &1))

    calls = for {:query, call} <- found, do: {:query, call}

    found =
      found ++
        for {_kind, place, at, found} <-
              CodeValues.placed(ctx.values, calls, fn _kind, value -> assembled(value) end),
            do: found(found, place, at)

    links = mappings(ctx, own) ++ for {:access, access} <- found, do: access
    {elements, links} = Contracts.contribution(homes, facts(ctx, own, repos, found), links)

    %{
      elements: elements,
      links: links,
      enrichments:
        for(
          c <- classes,
          c.key in own,
          do: Enrichment.new(c.id, attributes: %{"stored_as" => "entity"})
        ),
      diagnostics: warnings(ctx, repos, found)
    }
  end

  # What the queries say, and the classes that the artifact has or uses.
  defp facts(ctx, own, repos, found) do
    used = for {:entity, entity} <- found, do: entity
    entities = Model.closure(ctx.model, own ++ used ++ Enum.map(repos, & &1.entity))

    for({:fact, fact} <- found, do: fact) ++
      Enum.flat_map(entities, &Model.facts(ctx.model, &1))
  end

  defp mappings(ctx, own) do
    for entity <- own,
        {name, ref, fields, collection?} <- Model.mappings(ctx.model, entity),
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
    labels = ctx.model |> Model.labels(repo.entity) |> Enum.map_join(&":`#{&1}`")

    ~r/:*\#\{\s*\#staticLabels\s*\}/
    |> Regex.replace(text, fn _ -> labels end)
    |> String.replace(~r/:?`?[:?$]?\#\{[^}]*\}`?/, "")
  end

  defp named_access(ctx, repo, method) do
    name = Java.method_name(method)
    loads? = Lifecycle.method_events(method, ctx.model, ctx.java.classes) == ["load"]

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
              {ref, path} <- Model.along(ctx.model, repo.entity, fields),
              do: {:access, {"reads", method, ref, Model.via(repo.entity, path)}}
    end
  end

  # An access to an entity and what its relationships reach.
  defp entity(ctx, method, entity, how, attrs) do
    [{:entity, entity}] ++
      for {type, ref, own} <- Model.access(ctx.model, entity, how),
          do: {:access, {type, method, ref, Map.merge(attrs, own)}}
  end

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
         {:ok, parsed} <-
           ClassFile.parse(bytes, arguments: object_calls(), addresses: queries() ++ by_class()) do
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

  defp by_class, do: for(t <- @templates, n <- ["save" | @by_class], do: {t, n})

  defp queries,
    do: for(c <- @clients, do: {c, "query"}) ++ for(t <- @templates, n <- @by_query, do: {t, n})

  defp calls(ctx, m, element) do
    for(
      site <- ClassFile.call_sites(m, queries() ++ by_class()),
      found <- site(ctx, m, element, site),
      do: at(found, element, site)
    ) ++
      for %{call: {_, _, "(Ljava/lang/Object;" <> _}} = argument <- m.arguments,
          {objects, _all?} =
            CodeValues.objects(ctx.values, element, argument, &Model.node?(ctx.model, &1)),
          o <- objects,
          found <- entity(ctx, o.method, o.class, :save, heuristic(not o.sure)),
          do: found(found, o.method, {o.line, o.node})
  end

  # An access with the place of the call that makes it, if the control
  # flow of the method has it. One that a caller decides has its place.
  defp at({:access, {_, %{id: caller}, _, _}} = found, %{id: id}, _site) when caller != id,
    do: found

  defp at({:access, {type, method, ref, attrs}}, element, site),
    do:
      {:access,
       {type, method, ref, Texts.put_places(attrs, [Java.call_place(element, site)], element)}}

  defp at(found, _element, _site), do: found

  defp site(ctx, m, element, %{call: {owner, name, descriptor}} = site) do
    if owner in @clients or String.starts_with?(descriptor, "(Ljava/lang/String;") do
      texts(ctx, m, element, site)
    else
      m = CodeValues.followed(ctx.values, element, m)

      for {place, at, class} <- CodeValues.entity_classes(ctx.values, element, m, site),
          Model.node?(ctx.model, class),
          found <- entity(ctx, place, class, how(name), %{}),
          do: found(found, place, at)
    end
  end

  defp how("save"), do: :save
  defp how("delete" <> _), do: :delete
  defp how("find" <> _), do: :load
  defp how(_count_or_exists), do: :count

  # The Cypher that the code assembles, else a constant of the statement.
  defp texts(ctx, m, element, site) do
    {line, _node} = at = Java.call_place(element, site)

    case {assembled_argument(ctx, m, element, site), site.strings} do
      {[{:text, text}], _} ->
        cypher(element, line, text, %{})

      {[_ | _] = value, _} ->
        [{:query, {element, at, value}}]

      {_, [text | _]} ->
        cypher(element, line, text, %{})

      _ ->
        [{:unresolved, element, line}]
    end
  end

  defp assembled_argument(ctx, m, element, site),
    do: ctx.values |> CodeValues.followed(element, m) |> EntityManager.assembled(site)

  defp assembled(value) do
    if Addresses.anchored?(value),
      do: cypher(nil, nil, Addresses.render(value, fn _ -> nil end), heuristic(true)),
      else: [{:unresolved, nil, nil}]
  end

  # What an assembled query says, at the method that decides it.
  defp found({:access, {type, _, ref, attrs}}, method, at),
    do: {:access, {type, method, ref, Texts.put_places(attrs, [at], method)}}

  defp found({:unresolved, _, _}, method, at), do: {:unresolved, method, elem(at, 0)}
  defp found(fact, _method, _at), do: fact

  defp heuristic(true), do: %{"heuristic" => true}
  defp heuristic(false), do: %{}

  defp warnings(ctx, repos, found) do
    unmapped =
      for r <- repos, not Model.node?(ctx.model, r.entity) do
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
