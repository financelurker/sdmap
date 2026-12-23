# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.Contracts do
  @moduledoc """
  The elements of a Neo4j database in the map, as the specification's
  technology `neo4j` describes them: a `dataset` for the nodes with a label
  and for the relationships of a type, an `operation` for a procedure.

  Analyzers collect facts (`t:fact/0`) from classes and queries
  (`query/1`) and links (`t:link/0`), and `contribution/3` makes the
  elements and links of these.
  """

  alias SdmapSdk.{Element, Enrichment, Graph, Link}
  alias SdmapSpec.Contract

  @typedoc "What a fact is about: a label, a relationship type or a procedure."
  @type ref ::
          {:node, String.t()} | {:relationship, String.t()} | {:procedure, String.t()}

  @typedoc """
  What code says about a `t:ref/0`: `properties` as name and type (nil if
  not known), `identifier` as property names, and `ends` as the labels that
  a relationship leads from and to (nil if not known). Each may be left out.
  """
  @type fact ::
          {ref(),
           %{
             optional(:properties) => [{String.t(), String.t() | nil}],
             optional(:identifier) => [String.t()],
             optional(:ends) => [{String.t() | nil, String.t() | nil}]
           }}

  @typedoc "The link that an access gives: `reads`, `writes` or `requests`."
  @type access :: String.t()

  @typedoc """
  A link to a ref: its type, the method or class it leads from, and its
  attributes.
  """
  @type link :: {String.t(), Element.t(), ref(), map()}

  @doc """
  The facts of a Cypher query, each with how the query uses it.

      iex> SdmapCypher.Contracts.query("MERGE (p:Person {name: $name})")
      {:ok, [{{{:node, "Person"}, %{properties: [{"name", nil}]}}, ["writes"]}]}
  """
  @spec query(binary()) ::
          {:ok, [{fact(), [access()]}]} | {:error, :limit_exceeded | :invalid_encoding}
  def query(text) do
    with {:ok, uses} <- SdmapCypher.uses(text) do
      {:ok,
       for(
         n <- uses.nodes,
         do: {{{:node, n.label}, %{properties: untyped(n)}}, accesses(n)}
       ) ++
         for(
           r <- uses.relationships,
           do: {{{:relationship, r.type}, %{properties: untyped(r), ends: r.ends}}, accesses(r)}
         ) ++ for(p <- uses.procedures, do: {{{:procedure, p}, %{}}, ["requests"]})}
    end
  end

  defp untyped(use), do: Enum.map(use.properties, &{&1, nil})
  defp accesses(use), do: Enum.map(use.access, &%{read: "reads", write: "writes"}[&1])

  @doc """
  The link of a class to what its objects are stored as: `fields` with
  their names there, `collection?` if they hold relationships.
  """
  @spec mapping(Element.t(), ref(), [{String.t(), String.t()}], boolean()) :: link()
  def mapping(class, ref, fields, collection?) do
    fields = for {field, column} <- fields, do: %{"field" => field, "column" => column}
    attrs = if collection?, do: %{"collection" => true}, else: %{}
    {"maps", class, ref, if(fields == [], do: attrs, else: Map.put(attrs, "fields", fields))}
  end

  @doc """
  The elements and links in each of the applications `homes`, with their
  namespaces: one element for each ref of the facts, and one link for each
  type, method or class, and ref. Joined links have the `fields`, `via`
  and `lines` of all, and are `heuristic` only if each is. A read that is both direct
  and through relationships is `named`, such a write only direct. Each ref
  of a link needs a fact.
  """
  @spec contribution([{Element.t(), String.t()}], [fact()], [link()]) ::
          {[Element.t()], [Link.t()]}
  def contribution(homes, facts, links) do
    links = join_links(links)

    {elements, links} =
      homes
      |> Enum.map(fn {home, ns} ->
        elements = for {ref, _} = fact <- facts, do: {ref, element(home, ns, fact)}
        ids = Map.new(elements, fn {ref, element} -> {ref, element.id} end)

        {Enum.map(elements, &elem(&1, 1)),
         for({type, from, ref, attrs} <- links, do: Link.new(type, from.id, ids[ref], attrs))}
      end)
      |> Enum.unzip()

    {elements |> Enum.concat() |> merge(), Enum.concat(links)}
  end

  defp join_links(links) do
    links
    |> Enum.group_by(fn {type, from, ref, attrs} ->
      {type, from.id, ref, attrs["collection"] == true}
    end)
    |> Enum.sort()
    |> Enum.map(fn {{type, _, ref, _}, [{_, from, _, _} | _] = same} ->
      {type, from, ref, join_attributes(type, Enum.map(same, &elem(&1, 3)))}
    end)
  end

  defp join_attributes("maps", [first | _] = attrs) do
    case joined(attrs, "fields", &{&1["field"], &1["column"]}) do
      [] -> first
      fields -> Map.put(first, "fields", fields)
    end
  end

  defp join_attributes(type, attrs) do
    base = if Enum.all?(attrs, &(&1["heuristic"] == true)), do: %{"heuristic" => true}, else: %{}

    # The source lines of the calls that the accesses were found at.
    base =
      case joined(attrs, "lines", & &1) do
        [] -> base
        lines -> Map.put(base, "lines", lines)
      end

    direct? = Enum.any?(attrs, &(not Map.has_key?(&1, "via")))

    case joined(attrs, "via", &{&1["entity"], &1["path"]}) do
      via when via == [] or (direct? and type == "writes") -> base
      via when direct? -> Map.merge(base, %{"via" => via, "named" => true})
      via -> Map.put(base, "via", via)
    end
  end

  defp joined(attrs, key, sort_key),
    do: attrs |> Enum.flat_map(&(&1[key] || [])) |> Enum.uniq() |> Enum.sort_by(sort_key)

  @doc "The element of a fact, below the application `home` in the namespace `ns`."
  @spec element(Element.t(), String.t(), fact()) :: Element.t()
  def element(home, ns, {{kind, _name} = ref, details}) do
    address = address(ref)
    {type, concept} = if kind == :procedure, do: {"operation", "call"}, else: {"dataset", "data"}
    contract = %{"contract" => Contract.attribute(concept, "neo4j", ns, address)}

    Element.new(type, home.source, Contract.key("neo4j", ns, address),
      name: address,
      parent: home.id,
      layers: ["database"],
      attributes:
        if(kind == :procedure,
          do: contract,
          else: Map.put(contract, "graph", graph(kind, details))
        )
    )
  end

  defp address({:node, label}), do: Contract.node_address(label)
  defp address({:relationship, type}), do: Contract.relationship_address(type)
  defp address({:procedure, name}), do: name

  defp graph(kind, details) do
    named = fn keys, {a, b} ->
      for {k, v} <- Enum.zip(keys, [a, b]), v != nil, into: %{}, do: {k, v}
    end

    ends = details |> Map.get(:ends, []) |> Enum.map(&named.(["from", "to"], &1))

    Graph.join([
      %{
        "kind" => Atom.to_string(kind),
        "properties" =>
          details |> Map.get(:properties, []) |> Enum.map(&named.(["name", "type"], &1)),
        "identifier" => Map.get(details, :identifier, []),
        "ends" => Enum.reject(ends, &(&1 == %{}))
      }
    ])
  end

  @doc """
  One element for each id, sorted by id: the elements of `element/3` with
  the same id joined, whatever their order; other elements unchanged.
  """
  @spec merge([Element.t()]) :: [Element.t()]
  def merge(elements) do
    elements
    |> Enum.group_by(& &1.id)
    |> Enum.sort()
    |> Enum.map(fn {_id, same} -> join(same) end)
  end

  defp join([%{attributes: %{"graph" => _}} = first, _ | _] = same),
    do: put_in(first.attributes["graph"], Graph.join(Enum.map(same, & &1.attributes["graph"])))

  defp join([first | _]), do: first

  @doc """
  The elements of `contribution/3` that the map does not have yet
  (`known`, by id), and enrichments that add what is new to those it has.
  """
  @spec split([Element.t()], %{String.t() => Element.t()}) :: {[Element.t()], [Enrichment.t()]}
  def split(elements, known) do
    {old, new} = elements |> merge() |> Enum.split_with(&Map.has_key?(known, &1.id))

    enrichments =
      for %{id: id, attributes: %{"graph" => graph}} <- old,
          had = known[id].attributes["graph"],
          had == nil or Graph.join([had, graph]) != had,
          do: Enrichment.new(id, attributes: %{"graph" => graph})

    {new, enrichments}
  end
end
