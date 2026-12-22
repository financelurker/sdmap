# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j.Analyzer do
  @moduledoc """
  Analyzer `neo4j`: the nodes, relationships and procedures of a Neo4j
  database (technology `neo4j`, `SdmapCypher.Contracts`) that the code of
  each artifact the `jar` analyzer found uses through the Neo4j Java
  driver (`SdmapNeo4j.Driver`).

  The Cypher of a call is what the code assembles
  (`SdmapJavaArchive.Addresses`), with parameters followed into the callers
  (the `jar` analyzer's `calls` links); assembled Cypher gives links with
  `heuristic: true`. The method that holds the call reads, writes and calls
  what the Cypher names (`SdmapCypher.uses/1`). Cypher that the code does
  not hold, or that cannot be read, gives the warning `unresolved_cypher`,
  without its text. Nothing is executed.

  The contracts belong to the applications that bundle the artifact
  (`SdmapSql.homes/2`). What another analyzer, such as `spring`, found too
  is linked to, and its attribute `graph` gets what is new.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapCypher.Contracts
  alias SdmapJavaArchive.{Addresses, ClassFile, Zip}
  alias SdmapNeo4j.Driver
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}

  @prefixes for {class, name} <- Driver.targets(), do: "#{class}##{name}("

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
      "operation:neo4j",
      "reads:neo4j",
      "requests:neo4j",
      "writes:neo4j"
    ]

  @impl true
  def reads,
    do: ["artifact", "calls", "dataset:neo4j", "function", "library", "operation:neo4j", "unit"]

  @doc "Applies if a method of the artifact passes Cypher to the driver."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &(call_nodes(&1) != []))

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the neo4j analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    calls = Enum.filter(input.links, &(&1.type == "calls"))
    index = %{by_id: by_id, callers: Enum.group_by(calls, & &1.to, & &1.from)}

    results =
      for %{type: "artifact"} = artifact <- Enum.sort_by(input.elements, & &1.id),
          do: analyze_artifact(artifact, input, index)

    {elements, enrichments} =
      results |> Enum.flat_map(& &1.elements) |> Contracts.split(by_id)

    {:ok,
     %Contribution{
       elements: elements,
       enrichments: enrichments,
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

    with [_ | _] <- methods,
         prefix when is_binary(prefix) <- classpath_root(artifact),
         {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes) do
      code =
        Map.merge(index, %{
          bytes: bytes,
          prefix: prefix,
          entries: Map.new(entries, &{&1.name, &1})
        })

      found =
        methods |> Enum.group_by(& &1.parent) |> Enum.sort() |> Enum.flat_map(&uses(code, &1))

      facts = for {:fact, fact} <- found, do: fact
      links = for {:link, link} <- found, do: link

      {elements, links} =
        artifact |> SdmapSql.homes(input.elements) |> Contracts.contribution(facts, links)

      %{elements: elements, links: links, diagnostics: warnings(artifact, found)}
    else
      {:error, reason} -> %{elements: [], links: [], diagnostics: [broken(artifact, reason)]}
      _nothing -> %{elements: [], links: [], diagnostics: []}
    end
  end

  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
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

  ## Cypher in the code

  defp uses(code, {class_id, methods}) do
    by_key = Map.new(methods, &{&1.key, &1})
    class = code.by_id[class_id]

    for m <- parsed_methods(code, class, Driver.targets()),
        method = by_key["#{class.key}##{m.name}#{m.descriptor}"],
        method != nil,
        %{call: {_, _, descriptor}} = site <- m.addresses,
        Driver.cypher?(descriptor),
        argument = hd(site.arguments),
        attrs = if(match?([{:text, _}], argument), do: %{}, else: %{"heuristic" => true}),
        value <- Addresses.trace(method, argument, &callers(code, &1, &2)),
        found <- cypher(method, line(method, site), value, attrs),
        do: found
  end

  defp parsed_methods(code, class, targets) do
    entry = code.entries[code.prefix <> String.replace(class.key, ".", "/") <> ".class"]

    with %{} <- entry,
         {:ok, bytes} <- Zip.read(code.bytes, entry),
         {:ok, parsed} <- ClassFile.parse(bytes, addresses: targets) do
      parsed.methods
    else
      _ -> []
    end
  end

  defp cypher(method, line, value, attrs) do
    text = Addresses.render(value, fn _ -> nil end)

    with true <- Addresses.anchored?(value),
         {:ok, uses} <- Contracts.query(text) do
      for {{ref, _} = fact, types} <- uses,
          found <- [{:fact, fact} | for(t <- types, do: {:link, {t, method, ref, attrs}})],
          do: found
    else
      _ -> [{:unresolved, method, line}]
    end
  end

  # For Addresses.trace/4: each method calling `method` with the value it
  # passes as the parameter at `index`.
  defp callers(code, method, index) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    [name, rest] = String.split(signature, "(", parts: 2)
    descriptor = "(" <> rest

    for caller_id <- code.callers |> Map.get(method.id, []) |> Enum.uniq() |> Enum.sort(),
        %{type: "function"} = caller <- [code.by_id[caller_id]],
        %{} = class <- [code.by_id[caller.parent]],
        m <- parsed_methods(code, class, [{class_key, name}]),
        "#{class.key}##{m.name}#{m.descriptor}" == caller.key,
        %{call: {_, ^name, ^descriptor}, arguments: args} <- m.addresses,
        value = Enum.at(args, index),
        value != nil,
        do: {caller, value}
  end

  defp line(method, %{call: {class, name, descriptor}, occurrence: occurrence}) do
    key = "#{class}##{name}#{descriptor}"

    case method |> call_nodes() |> Enum.filter(&(&1["method"] == key)) |> Enum.at(occurrence) do
      %{"line" => line} -> line
      _ -> nil
    end
  end

  ## Warnings

  defp warnings(artifact, found) do
    for {:unresolved, method, line} <- found, uniq: true do
      at = if line, do: " (line #{line})", else: ""

      Diagnostic.warning(
        :unresolved_cypher,
        "#{method.key}: a Cypher query cannot be read#{at}",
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
