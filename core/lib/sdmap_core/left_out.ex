# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.LeftOut do
  @moduledoc """
  Leaves out what an analyzer found and the specification does not allow, and
  only that: an element, an attribute of one, an enrichment or a link. The rest
  of what the analyzer found stays.

  An element that is left out takes along the elements inside it and the links
  of all of them, as nothing else in the map could name them. Each thing left
  out is an error, `invalid_contribution`, that says what it is, which rule it
  breaks and what went with it. It names the element that is closest to it and
  stays, so that every output shows the gap there (`SdmapCore.Gaps`).

  `contribution/3` looks at what one analyzer adds, before it is merged.
  `invalid/4` looks at the errors that the check of the whole map found. The
  work of each grows with the elements and links, and the second only happens
  if there are errors.
  """

  alias SdmapCore.Found
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Element, Link, Parallel}

  @layer_name ~r/\A[a-z][a-z0-9_-]{0,63}\z/
  # Attributes that mean nothing without another one.
  @needing %{"control_flow" => ["steps"]}
  @lists ~w(diagnostics steps)
  # The attributes that an enrichment may add to (see `SdmapSdk.Enrichment`).
  @added @lists ++ ~w(graph containers stored_as)

  @doc """
  A contribution without the elements, links and enrichments that do not fit the elements
  `existing` before it and the ids of the `sources`, and what is left out.
  """
  @spec contribution(Contribution.t(), %{String.t() => Element.t()}, MapSet.t(String.t())) ::
          {Contribution.t(), [Diagnostic.t()]}
  def contribution(%Contribution{} = c, existing, sources) do
    {new, wrong} = named(c.elements, existing, sources)
    all = Map.merge(existing, new)
    elements = minus(c.elements, wrong)
    gone = for {e, _} <- wrong, not is_map_key(all, e.id), do: e.id
    orphans = orphans(elements, Map.merge(all, Map.new(gone, &{&1, true})))
    roots = gone ++ for({e, _} <- orphans, do: e.id)
    {elements, links, went} = without(elements, c.links, roots)
    lost = lost(links, all)
    {enrichments, refused} = enrichments(c.enrichments, existing)
    all = if roots == [], do: all, else: Map.merge(existing, Map.new(elements, &{&1.id, &1}))

    left_out =
      for {kind, items} <- [element: wrong ++ orphans, link: lost, enrichment: refused],
          {item, reason} <- items,
          do: error({kind, item}, reason, all, went)

    {%{c | elements: elements, links: minus(links, lost), enrichments: enrichments}, left_out}
  end

  # The elements that can be told apart, by id, and the others. The first of several with
  # the same id stays.
  defp named(elements, existing, sources) do
    ids = Parallel.map(elements, nil, &named_by_content?/2)

    {new, wrong} =
      for {e, named?} <- Enum.zip(elements, ids), reduce: {%{}, []} do
        {new, wrong} ->
          case wrong(e, named?, is_map_key(existing, e.id) or is_map_key(new, e.id), sources) do
            nil -> {Map.put(new, e.id, e), wrong}
            reason -> {new, [{e, reason} | wrong]}
          end
      end

    {new, Enum.reverse(wrong)}
  end

  defp orphans(elements, all) do
    for %{parent: parent} = e when parent != nil <- elements,
        not is_map_key(all, parent),
        do: {e, "its parent does not exist"}
  end

  defp lost(links, all) do
    for l <- links,
        not (is_map_key(all, l.from) and is_map_key(all, l.to)),
        do: {l, "an element that it joins does not exist"}
  end

  defp minus(items, []), do: items
  defp minus(items, left_out), do: items -- Enum.map(left_out, &elem(&1, 0))

  defp named_by_content?(%{type: type, source: source, key: key, id: id}, _),
    do: id == SdmapSpec.Id.element_id(type, source, key)

  defp wrong(e, named?, there?, sources) do
    cond do
      not named? -> "its id does not match its type, source and key"
      there? -> "it exists already"
      e.name in [nil, ""] -> "it has no name"
      not MapSet.member?(sources, e.source) -> "its source is not configured"
      true -> nil
    end
  end

  # Only the first enrichment that sets an attribute counts.
  defp enrichments(enrichments, existing) do
    {refused, _set} =
      for e <- enrichments, reduce: {[], %{}} do
        {refused, set} ->
          keys = for {key, _} <- e.attributes, key not in @added, do: {e.element, key}

          case refusal(e, existing[e.element], Enum.any?(keys, &is_map_key(set, &1))) do
            nil -> {refused, Enum.into(keys, set, &{&1, true})}
            reason -> {[{e, reason} | refused], set}
          end
      end

    {minus(enrichments, refused), Enum.reverse(refused)}
  end

  defp refusal(_e, nil, _set?), do: "earlier analyzers did not find the element"
  defp refusal(_e, _element, true), do: "another one sets the same attribute"

  defp refusal(%{attributes: attributes} = e, element, false) do
    cond do
      not Enum.all?(e.layers, &(is_binary(&1) and &1 =~ @layer_name)) ->
        "a layer name is invalid"

      not Enum.all?(@lists, &is_list(Map.get(attributes, &1, []))) ->
        "its #{Enum.join(@lists, " or ")} are not a list"

      not is_map(Map.get(attributes, "containers", %{})) ->
        "its containers are not a map"

      not joinable?(attributes, element) ->
        "its graph is not of the kind that the element has"

      Enum.any?(attributes, fn {key, _} ->
        key not in @added and is_map_key(element.attributes, key)
      end) ->
        "the element has the attribute already"

      true ->
        nil
    end
  end

  defp joinable?(%{"graph" => %{"kind" => kind}}, element),
    do: match?(%{"kind" => ^kind}, Map.get(element.attributes, "graph", %{"kind" => kind}))

  defp joinable?(attributes, _element), do: not is_map_key(attributes, "graph")

  @doc """
  What was found without what the `errors` of a check of the `map` made of it are about,
  and what is left out. `given` has what each analyzer added. `:none` if the errors are
  about nothing that an analyzer gave.
  """
  @spec invalid(Found.t(), map(), [SdmapSpec.error()], [{String.t(), Contribution.t()}]) ::
          {Found.t(), [Diagnostic.t()]} | :none
  def invalid(%Found{} = found, map, errors, given) do
    items = Map.new(~w(elements links), &{&1, List.to_tuple(map[&1])})
    links = Map.new(found.links, &{Link.sort_key(&1), &1})

    broken =
      for {"/" <> path, message} <- errors,
          [list, n | rest] when is_map_key(items, list) <- [String.split(path, "/")],
          what = broken(elem(items[list], String.to_integer(n)), rest, found.by_id, links),
          do: {what, Enum.join(rest, "/") <> " " <> message}

    # One broken rule is enough for each.
    case Enum.uniq_by(broken, &elem(&1, 0)) do
      [] -> :none
      broken -> left_out(found, broken, given)
    end
  end

  # An attribute goes alone, except what makes an element a contract.
  defp broken(%{"id" => id}, ["attributes", name | _], by_id, _links) when name != "contract" do
    name = name |> String.replace("~1", "/") |> String.replace("~0", "~")

    case by_id do
      %{^id => %{attributes: %{^name => _}} = e} -> {:attribute, e, name}
      _ -> nil
    end
  end

  defp broken(%{"id" => id}, _path, by_id, _links), do: by_id[id] && {:element, by_id[id]}

  defp broken(%{"from" => from, "type" => type, "to" => to}, _path, _by_id, links) do
    link = links[Link.sort_key(%Link{type: type, from: from, to: to})]
    link && {:link, link}
  end

  defp left_out(found, broken, given) do
    names =
      for {{:attribute, e, name}, _} <- broken,
          name <- [name | Map.get(@needing, name, [])],
          do: {e.id, name}

    names = Enum.group_by(names, &elem(&1, 0), &elem(&1, 1))
    lost = for {{:link, l}, _} <- broken, into: MapSet.new(), do: Link.sort_key(l)

    {elements, links, went} =
      without(
        found.elements,
        Enum.reject(found.links, &(Link.sort_key(&1) in lost)),
        for({{:element, e}, _} <- broken, do: e.id)
      )

    elements =
      for e <- elements, do: %{e | attributes: Map.drop(e.attributes, Map.get(names, e.id, []))}

    by_id = Map.new(elements, &{&1.id, &1})
    givers = givers(given)

    left_out =
      for {what, reason} <- broken do
        error = error(what, reason, by_id, went)
        put_in(error.location["analyzer"], givers[giver(what)])
      end

    {%Found{by_id: by_id, elements: elements, links: links}, left_out}
  end

  # Who gave what: of an element or a link the first one counts, of an attribute the last.
  defp givers(given) do
    for {type, c} <- given, reduce: %{} do
      givers ->
        firsts = Enum.map(c.elements, & &1.id) ++ Enum.map(c.links, &Link.sort_key/1)

        attributes =
          for {id, attributes} <-
                Enum.map(c.elements, &{&1.id, &1.attributes}) ++
                  Enum.map(c.enrichments, &{&1.element, &1.attributes}),
              {name, _} <- attributes,
              do: {id, name}

        givers = Enum.reduce(firsts, givers, &Map.put_new(&2, &1, type))
        Enum.into(attributes, givers, &{&1, type})
    end
  end

  defp giver({:attribute, e, name}), do: {e.id, name}
  defp giver({:element, e}), do: e.id
  defp giver({:link, l}), do: Link.sort_key(l)

  # Without the elements with the ids `roots`, those inside them and their links, and how
  # many of both went with each root.
  defp without(elements, links, []), do: {elements, links, %{}}

  defp without(elements, links, roots) do
    inside = Enum.group_by(elements, & &1.parent, & &1.id)
    root_of = Map.new(roots, &{&1, &1})
    root_of = Enum.reduce(roots, root_of, &below(inside[&1], &1, inside, &2))
    {gone, elements} = Enum.split_with(elements, &is_map_key(root_of, &1.id))
    {cut, links} = Enum.split_with(links, &(root_of[&1.from] || root_of[&1.to]))

    counts = &Enum.frequencies_by(&1, &2)
    others = for %{id: id} <- gone, root_of[id] != id, do: root_of[id]

    {elements, links,
     %{
       elements: counts.(others, & &1),
       links: counts.(cut, &(root_of[&1.from] || root_of[&1.to]))
     }}
  end

  defp below(ids, root, inside, root_of) do
    for id <- ids || [], not is_map_key(root_of, id), reduce: root_of do
      root_of -> below(inside[id], root, inside, Map.put(root_of, id, root))
    end
  end

  # The message names the element that shows the gap first (see `SdmapCore.Gaps`).
  defp error(what, reason, all, went) do
    {e, subject, source} = described(what, all, went)

    {at, location} =
      if e, do: {e.key <> ": ", %{"source" => e.source, "element" => e.id}}, else: {"", source}

    Diagnostic.error(
      :invalid_contribution,
      "#{at}left out (#{reason}): #{subject}",
      location
    )
  end

  defp described({:element, e}, all, went) do
    counts =
      for {kind, word} <- [elements: "element", links: "link"],
          n = went[kind][e.id],
          do: "#{n} #{word}#{if n > 1, do: "s"}"

    along = if counts == [], do: "", else: " with " <> Enum.join(counts, " and ")
    {all[e.parent], shown(e) <> along, %{"source" => e.source}}
  end

  defp described({:attribute, e, name}, _all, _went) do
    needing = for other <- Map.get(@needing, name, []), is_map_key(e.attributes, other), do: other
    {e, Enum.join(["its attribute #{name}" | needing], " and "), %{}}
  end

  defp described({:enrichment, e}, all, _went) do
    names = Enum.sort(e.layers ++ Map.keys(e.attributes))
    {all[e.element], "what an analyzer added (#{Enum.join(names, ", ")})", %{}}
  end

  defp described({:link, %{from: from, to: to} = l}, all, _went) do
    if all[from],
      do: {all[from], "its link #{l.type} to #{shown(all[to] || to)}", %{}},
      else: {all[to], "the link #{l.type} to it from #{shown(from)}", %{}}
  end

  defp shown(%Element{type: type, key: key}), do: "the #{type} #{key}"
  defp shown(id), do: "the unknown element #{String.slice(id, 0, 12)}"
end
