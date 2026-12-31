# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Applications do
  @moduledoc """
  Analyzes an application and the JARs that only it bundles as one, so that nothing
  depends on which class is in which JAR.

  `groups/2` says which JARs these are. An analyzer looks at each group as at one
  artifact, the application, so its result has all new elements there. `origins/4` finds
  the JAR that each of them comes from, and `settle/3` moves it: one that only code of
  one of these JARs declares, or else uses, belongs there, such as an endpoint to the
  JAR of its controller.

  What stands for the application as a whole stays there: its setup
  (`SdmapSdk.Setup`), what a framework runs around its code (`SdmapSdk.Aspect`), and
  the contracts of the technologies that the analyzer names.
  """

  alias SdmapSdk.{Aspect, Element, Link, Setup}

  @declaring ["exposes", "represents"]
  @around ["intercepts", "calls"]
  @found ["component", "data_type", "operation"]
  # The components that each artifact has its setup and its aspects in.
  @groups [Setup.key(nil), Aspect.group_key()]

  @typedoc "Where elements move to: their artifact and their new id, by their id."
  @type origins :: %{SdmapSpec.Id.t() => {Element.t(), SdmapSpec.Id.t()}}

  @doc """
  The `artifacts` in groups to analyze as one: each with the JARs that only it bundles,
  sorted by source, or alone. `applications` are those that bundle an artifact, by its
  source, as `SdmapSpringConfig.Values.applications/4` finds them.

  A JAR of several applications is in a group of its own, as the work would grow with
  their number; so is what an EAR holds, and a JAR in a WAR of one.
  """
  @spec groups([Element.t()], %{String.t() => [{String.t(), term()}]}) :: [[Element.t(), ...]]
  def groups(artifacts, applications) do
    by_source = Map.new(artifacts, &{&1.source, &1})

    bundled =
      for(
        {source, [{host, _files}]} <- applications,
        not is_map_key(applications, host),
        %{attributes: attributes} <- [by_source[host]],
        attributes["layout"] != "ear",
        do: {host, by_source[source]}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    others = for {_host, all} <- bundled, a <- all, into: MapSet.new(), do: a.source

    for a <- artifacts,
        a.source not in others,
        do: [a | bundled |> Map.get(a.source, []) |> Enum.sort_by(& &1.source)]
  end

  @doc """
  What earlier analyzers found in the bundled JARs of a group and an analyzer may look
  for or make again: the contracts, messages and components among the `elements` of the
  group, by the id that each would have in the application. An analyzer that has them in
  its `by_id` links to them there, and `settle/3` leads the links to them.
  """
  @spec known([Element.t(), ...], [Element.t()]) :: %{SdmapSpec.Id.t() => Element.t()}
  def known([_alone], _elements), do: %{}

  def known([application | _], elements) do
    for %{type: type} = e when type in @found <- elements,
        e.source != application.source,
        e.key not in @groups and not application_wide?(e, []),
        reduce: %{},
        do: (known -> Map.put_new_lazy(known, id_in(application, e), fn -> e end))
  end

  defp id_in(artifact, e), do: SdmapSpec.Id.element_id(e.type, artifact.source, e.key)

  @doc """
  Where the new elements of the `result` of a group come from, if that is a bundled JAR:
  by the links of the result to the elements `by_id` that the group has. Those of the
  technologies `wide` stay in the application. With them the `known/2` elements that
  `by_id` has. Takes time by the size of the result and of `by_id`.
  """
  @spec origins(map(), [Element.t(), ...], %{SdmapSpec.Id.t() => Element.t()}, [String.t()]) ::
          origins()
  def origins(result, group, by_id, wide \\ [])
  def origins(_result, [_alone], _by_id, _wide), do: %{}

  def origins(result, [application | _] = group, by_id, wide) do
    artifacts = Map.new(group, &{&1.source, &1})
    new = for e <- result.elements, not application_wide?(e, wide), into: %{}, do: {e.id, e}
    links = Enum.reject(result.links, &(&1.type in @around))
    direct = sources(links, new, &(by_id[&1] && by_id[&1].source))
    # One may stand for a new one, such as a gRPC service for the bean.
    behind = sources(links, Map.drop(new, Map.keys(direct)), &direct[&1])

    made = MapSet.new(result.elements, & &1.id)

    known =
      for {id, e} <- by_id,
          e.id != id and id not in made,
          into: %{},
          do: {id, {artifacts[e.source], e.id}}

    for {id, source} <- Map.merge(direct, behind),
        e = new[id],
        e.source == application.source and source != e.source,
        into: known,
        do: {id, {artifacts[source], id_in(artifacts[source], e)}}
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

  defp application_wide?(%{attributes: %{"contract" => %{"technology" => technology}}}, wide),
    do: technology in wide

  defp application_wide?(%{type: "component", attributes: %{"setup" => _}}, _wide), do: true
  defp application_wide?(element, _wide), do: Aspect.provided?(element)

  @doc """
  The `result` (`elements`, `links`, `enrichments` and `diagnostics`) with its elements
  where they come from, without those that this makes elements that the map has (`by_id`).
  """
  @spec settle(result, origins(), %{SdmapSpec.Id.t() => Element.t()}) :: result
        when result: map()
  def settle(result, origins, _by_id) when origins == %{}, do: result

  def settle(result, origins, by_id) do
    elements =
      for e <- result.elements,
          not known?(origins[e.id], by_id),
          do: element(e, origins)

    %{
      result
      | elements: elements,
        links: Enum.map(result.links, &link(&1, origins)),
        enrichments: Enum.map(result.enrichments, &%{&1 | element: id(origins, &1.element)}),
        diagnostics: Enum.map(result.diagnostics, &diagnostic(&1, origins, by_id))
    }
  end

  defp known?({_artifact, id}, by_id), do: is_map_key(by_id, id)
  defp known?(nil, _by_id), do: false

  @doc "The element where it comes from."
  @spec element(Element.t(), origins()) :: Element.t()
  def element(element, origins) do
    case origins[element.id] do
      {artifact, id} -> %{element | id: id, source: artifact.source, parent: artifact.id}
      nil -> %{element | parent: id(origins, element.parent)}
    end
  end

  @doc "The link between the elements where they come from."
  @spec link(Link.t(), origins()) :: Link.t()
  def link(link, origins), do: %{link | from: id(origins, link.from), to: id(origins, link.to)}

  defp id(origins, id) do
    case origins do
      %{^id => {_artifact, new}} -> new
      _ -> id
    end
  end

  # A diagnostic about an element names the source of that.
  defp diagnostic(%{location: %{"element" => element} = location} = d, origins, by_id) do
    source =
      case {origins[element], by_id[element]} do
        {{artifact, _id}, _} -> artifact.source
        {_, %{source: source}} -> source
        _ -> location["source"]
      end

    %{d | location: %{location | "element" => id(origins, element), "source" => source}}
  end

  defp diagnostic(d, _origins, _by_id), do: d
end
