# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j.Analyzer do
  @moduledoc """
  Analyzer `neo4j`: the nodes, relationships and procedures of a Neo4j
  database (technology `neo4j`, `SdmapCypher.Contracts`) that the code of
  each artifact the `jar` analyzer found uses through the Neo4j Java
  driver (`SdmapNeo4j.Driver`) and Neo4j-OGM (`SdmapNeo4j.Ogm`).

  The Cypher of a call is what the code assembles
  (`SdmapJavaArchive.Addresses`), followed through branches, other methods,
  fields and collections (`SdmapJavaFlow.Texts`); assembled Cypher gives links with
  `heuristic: true`. The method that holds the call reads, writes and calls
  what the Cypher names (`SdmapCypher.uses/1`). Cypher that the code does
  not hold, or that cannot be read, gives the warning `unresolved_cypher`,
  without its text. Nothing is executed.

  The classes of Neo4j-OGM have `maps` links to what they are stored as, and
  those stored as nodes are entities (`stored_as`). A method that loads, saves or deletes their objects reads or writes that
  and what the relationships reach, with the path in `via`. A saved or
  deleted object whose class the code does not show gives the warning
  `unresolved_entity`.

  The contracts belong to the applications that bundle the artifact
  (`SdmapSql.homes/2`). What another analyzer, such as `spring`, found too
  is linked to, and its attribute `graph` gets what is new.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapCypher.{Contracts, Model}
  alias SdmapJavaArchive.{Addresses, ClassFile, Others, Zip}
  alias SdmapJavaFlow.{CallPlaces, Classes, Texts}
  alias SdmapNeo4j.{Driver, Ogm}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link}

  @targets Driver.targets() ++ Ogm.targets()
  @prefixes for {class, name} <- @targets, do: "#{class}##{name}("

  @warnings %{
    unresolved_cypher: "a Cypher query cannot be read",
    unresolved_entity: "Neo4j-OGM gets an object or class that is no entity of the map"
  }

  @impl true
  def type, do: "neo4j"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "dataset:neo4j",
      "dataset.graph",
      "maps:neo4j",
      "operation:neo4j",
      "reads:neo4j",
      "requests:neo4j",
      "unit.stored_as",
      "writes:neo4j"
    ]

  @impl true
  def reads,
    do: ["artifact", "calls", "dataset:neo4j", "function", "library", "operation:neo4j", "unit"]

  @doc "Applies if code calls the driver or Neo4j-OGM, or has classes of the latter."
  @impl true
  def applies?(input),
    do:
      Enum.any?(
        input.elements,
        &(call_nodes(&1) != [] or (&1.type == "unit" and Ogm.entity?(&1)))
      )

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the neo4j analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input),
    do: Others.with_reader(input.elements, input.read, &analyze(input, &1))

  defp analyze(input, others) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    calls = Enum.filter(input.links, &(&1.type == "calls"))
    units = input.elements |> Enum.filter(&(&1.type == "unit")) |> Enum.sort_by(& &1.id)

    index = %{
      others: others,
      by_id: by_id,
      units: units,
      callers: Enum.group_by(calls, & &1.to, & &1.from)
    }

    results =
      for %{type: "artifact"} = artifact <- Enum.sort_by(input.elements, & &1.id),
          do: analyze_artifact(artifact, input, index)

    {elements, enrichments} =
      results |> Enum.flat_map(& &1.elements) |> Contracts.split(by_id)

    {:ok,
     %Contribution{
       elements: elements,
       enrichments: Enum.flat_map(results, & &1.stored) ++ enrichments,
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  defp analyze_artifact(artifact, input, index) do
    methods =
      for %{type: "function", source: source} = m <- input.elements,
          source == artifact.source,
          not Map.has_key?(m.attributes, "origin"),
          call_nodes(m) != [],
          do: m

    own = for u <- index.units, u.source == artifact.source, into: %{}, do: {u.key, u}
    model = index.units |> Map.new(&{&1.key, &1}) |> Map.merge(own) |> Ogm.read()
    entities = for {name, _} <- Enum.sort(model), is_map_key(own, name), do: name

    stored =
      for name <- entities,
          Model.node?(model, name),
          do: Enrichment.new(own[name].id, attributes: %{"stored_as" => "entity"})

    with true <- methods != [] or entities != [],
         prefix when is_binary(prefix) <- Zip.classpath_root(artifact.attributes["layout"]),
         {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes) do
      code =
        Map.merge(index, %{
          bytes: bytes,
          prefix: prefix,
          model: model,
          entries: Map.new(entries, &{&1.name, &1})
        })

      code = Map.put(code, :texts, texts(code, input.elements, artifact, own))

      found =
        methods |> Enum.group_by(& &1.parent) |> Enum.sort() |> Enum.flat_map(&uses(code, &1))

      found = said(code, found) ++ found

      used = for {:entity, entity} <- found, do: entity

      facts =
        for({:fact, fact} <- found, do: fact) ++
          (model |> Model.closure(entities ++ used) |> Enum.flat_map(&Model.facts(model, &1)))

      links = for({:link, link} <- found, do: link) ++ mappings(model, entities, own)

      {elements, links} = contributed(artifact, input, facts, links)
      %{elements: elements, links: links, stored: stored, diagnostics: warnings(artifact, found)}
    else
      {:error, reason} ->
        %{elements: [], links: [], stored: stored, diagnostics: [broken(artifact, reason)]}

      _nothing ->
        %{elements: [], links: [], stored: stored, diagnostics: []}
    end
  end

  # Where a query is run only decides whether its link is possible.
  defp contributed(artifact, input, facts, links) do
    {elements, links} =
      artifact |> SdmapSql.homes(input.elements) |> Contracts.contribution(facts, links)

    {elements,
     for(l <- links, do: %{l | attributes: Map.drop(l.attributes, ["lines", "nodes", "choices"])})}
  end

  # What follows the queries through the methods of the artifact.
  defp texts(code, elements, artifact, own) do
    functions = for %{type: "function"} = m <- elements, do: m
    read = Others.beside(code.others, artifact.source, &class_bytes(code, &1))

    own
    |> Map.values()
    |> Classes.index(functions)
    |> Texts.context(code.by_id, code.callers, read)
  end

  defp mappings(model, entities, own) do
    for entity <- entities,
        {name, ref, fields, collection?} <- Model.mappings(model, entity),
        class = own[name],
        class != nil,
        do: Contracts.mapping(class, ref, fields, collection?)
  end

  defp call_nodes(%Element{
         type: "function",
         attributes: %{"control_flow" => %{"nodes" => nodes}}
       })
       when is_list(nodes) do
    for %{"method" => key} = node when is_binary(key) <- nodes,
        String.starts_with?(key, @prefixes),
        do: node
  end

  defp call_nodes(_element), do: []

  ## Calls in the code

  defp uses(code, {class_id, methods}) do
    by_key = Map.new(methods, &{&1.key, &1})
    class = code.by_id[class_id]

    for m <- parsed_methods(code, class, addresses: @targets, arguments: Ogm.targets()),
        method = by_key["#{class.key}##{m.name}#{m.descriptor}"],
        method != nil,
        types =
          for(a <- m.arguments, not a.lambda, into: %{}, do: {{a.call, a.occurrence}, a.type}),
        site <- Texts.sites(code.texts, method, m),
        found <- queried(method, site) ++ accessed(code, method, site, types),
        do: found
  end

  defp queried(method, %{call: {_, _, descriptor}} = site) do
    case cypher_argument(descriptor) do
      nil -> []
      index -> [{:query, {method, place(method, site), Enum.at(site.arguments, index)}}]
    end
  end

  # What the queries of the code say.
  defp said(code, found) do
    calls = for {:query, {_, _, value} = call} <- found, do: {match?([{:text, _}], value), call}
    read = &cypher(&2, if(&1, do: %{}, else: %{"heuristic" => true}))

    for {_exact?, place, at, found} <- Texts.placed(code.texts, calls, read),
        do: found(found, place, at)
  end

  # Neo4j-OGM also takes the class of the results before the query.
  defp cypher_argument("(Ljava/lang/String;" <> _), do: 0
  defp cypher_argument("(Ljava/lang/Class;Ljava/lang/String;" <> _), do: 1
  defp cypher_argument(_descriptor), do: nil

  defp accessed(code, method, site, types) do
    case Ogm.access(site, types[{site.call, site.occurrence}]) do
      nil ->
        []

      {class, how, depth, exact?} when is_map_key(code.model, class) ->
        heuristic = if exact?, do: %{}, else: %{"heuristic" => true}

        [{:entity, class}] ++
          for {type, ref, attrs} <- Model.access(code.model, class, how, depth),
              do: {:link, {type, method, ref, Map.merge(heuristic, attrs)}}

      _unknown ->
        [{:unresolved_entity, method, elem(place(method, site), 0)}]
    end
  end

  defp parsed_methods(code, class, options) do
    with {:ok, bytes} <- class_bytes(code, class),
         {:ok, parsed} <- ClassFile.parse(bytes, options) do
      parsed.methods
    else
      _ -> []
    end
  end

  defp class_bytes(code, class) do
    case code.entries[code.prefix <> String.replace(class.key, ".", "/") <> ".class"] do
      nil -> :error
      entry -> Zip.read(code.bytes, entry)
    end
  end

  # What a query says, at the method that decides it.
  defp found({:link, {type, ref, attrs}}, method, at),
    do: {:link, {type, method, ref, Texts.put_places(attrs, [at], method)}}

  defp found(:unresolved_cypher, method, at), do: {:unresolved_cypher, method, elem(at, 0)}
  defp found(fact, _method, _at), do: fact

  defp cypher(value, attrs) do
    text = Addresses.render(value, fn _ -> nil end)

    with true <- Addresses.anchored?(value),
         {:ok, uses} <- Contracts.query(text) do
      for {{ref, _} = fact, types} <- uses,
          found <- [{:fact, fact} | for(t <- types, do: {:link, {t, ref, attrs}})],
          do: found
    else
      _ -> [:unresolved_cypher]
    end
  end

  defp place(method, site), do: method |> CallPlaces.read() |> CallPlaces.place(site)

  ## Warnings

  defp warnings(artifact, found) do
    for {code, method, line} <- found, text = @warnings[code], uniq: true do
      at = if line, do: " (line #{line})", else: ""

      Diagnostic.warning(
        code,
        "#{method.key}: #{text}#{at}",
        artifact |> location() |> Map.put("element", method.id)
      )
    end
  end

  defp broken(artifact, reason),
    do:
      Diagnostic.error(
        :invalid_jar,
        "cannot read the JAR: #{inspect(reason)}",
        location(artifact)
      )

  defp location(artifact), do: %{"source" => artifact.source, "item" => "artifact"}
end
