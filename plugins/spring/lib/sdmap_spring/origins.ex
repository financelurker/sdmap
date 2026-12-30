# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Origins do
  @moduledoc """
  The JAR that each new element of an application comes from. An application is
  analyzed with the JARs that only it bundles as one, so its result has all new
  elements in the application. One that only code of one of these JARs declares, or
  else uses, moves there: an endpoint to the JAR of its controller.

  What stands for the application as a whole stays there: its setup
  (`SdmapSdk.Setup`), what a framework runs around its code (`SdmapSdk.Aspect`), and
  the tables, graph, events and start (`SdmapSql.homes/2`).
  """

  alias SdmapSdk.Aspect
  alias SdmapSpring.Java

  @application_wide ["sql", "neo4j", "startup", "spring_event"]
  @declaring ["exposes", "represents"]
  @around ["intercepts", "calls"]

  @doc """
  The `result` of an analysis (`elements`, `links`, `enrichments`, `diagnostics` and
  the links that are `stored`) with its elements where they come from, without those
  that this makes elements of the map. Takes time by the size of the result.
  """
  @spec settle(result, Java.t()) :: result when result: map()
  def settle(result, java) when map_size(java.artifacts) == 1, do: result

  def settle(result, java) do
    moved = moved(result, java)

    elements =
      for e <- result.elements,
          e = settled(e, moved),
          not is_map_key(java.by_id, e.id),
          do: e

    %{
      result
      | elements: elements,
        links: Enum.map(result.links, &link(&1, moved)),
        stored: Map.update!(result.stored, :links, fn all -> Enum.map(all, &link(&1, moved)) end),
        enrichments: Enum.map(result.enrichments, &%{&1 | element: id(moved, &1.element)}),
        diagnostics: Enum.map(result.diagnostics, &diagnostic(&1, moved, java))
    }
  end

  # The new elements that come from a bundled JAR: their artifact and new id, by id.
  # One may stand for a new one, such as a gRPC service for the bean.
  defp moved(result, java) do
    new = for e <- result.elements, not application_wide?(e), into: %{}, do: {e.id, e}
    links = Enum.reject(result.links, &(&1.type in @around))
    direct = sources(links, new, &(java.by_id[&1] && java.by_id[&1].source))
    behind = sources(links, Map.drop(new, Map.keys(direct)), &direct[&1])

    for {id, source} <- Map.merge(direct, behind),
        e = new[id],
        e.source == java.artifact.source and source != e.source,
        into: %{},
        do: {id, {java.artifacts[source], SdmapSpec.Id.element_id(e.type, source, e.key)}}
  end

  # The source that each of the elements comes from, the application's for several.
  defp sources(links, elements, source_of) do
    for(
      l <- links,
      {id, other} <- [{l.from, l.to}, {l.to, l.from}],
      is_map_key(elements, id),
      source = source_of.(other),
      do: {id, {l.type in @declaring, source}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, ends} -> {id, source(ends, elements[id].source)} end)
  end

  defp source(ends, application) do
    declaring = for {true, _source} = one <- ends, do: one

    case Enum.uniq(if(declaring == [], do: ends, else: declaring)) do
      [{_declaring, source}] -> source
      _several -> application
    end
  end

  defp application_wide?(%{attributes: %{"contract" => %{"technology" => technology}}}),
    do: technology in @application_wide

  defp application_wide?(%{type: "component", attributes: %{"setup" => _}}), do: true
  defp application_wide?(element), do: Aspect.provided?(element)

  defp settled(element, moved) do
    case moved[element.id] do
      {artifact, id} -> %{element | id: id, source: artifact.source, parent: artifact.id}
      nil -> %{element | parent: id(moved, element.parent)}
    end
  end

  defp link(link, moved), do: %{link | from: id(moved, link.from), to: id(moved, link.to)}

  defp id(moved, id) do
    case moved do
      %{^id => {_artifact, new}} -> new
      _ -> id
    end
  end

  # A diagnostic about an element names the source of that.
  defp diagnostic(%{location: %{"element" => element} = location} = d, moved, java) do
    source =
      case {moved[element], java.by_id[element]} do
        {{artifact, _id}, _} -> artifact.source
        {_, %{source: source}} -> source
        _ -> location["source"]
      end

    %{d | location: %{location | "element" => id(moved, element), "source" => source}}
  end

  defp diagnostic(d, _moved, _java), do: d
end
