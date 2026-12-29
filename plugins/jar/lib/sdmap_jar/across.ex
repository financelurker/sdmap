# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Across do
  @moduledoc """
  Joins the Java structure of the `jar` sources of one map, which each
  source finds among its own classes only: what leads to a class of
  another source is resolved over the classes of all sources, as the JVM
  resolves it (see `SdmapJavaArchive.Hierarchy`).

    * A call that names a class of another source gets its `calls` link
      to the method there (a virtual call also to an inherited method
      that the map has for it), with `dispatch: true` if the call is
      virtual and the method can be overridden, and the `call` nodes of
      the caller's control flow name that method.
    * An inherited method (one without code that stands for a method of a
      library type) that another source declares is left out: its links
      lead to the declared method, and the nodes that call it name it,
      with the class they called it on as `receiver`.
    * A method that overrides or implements a method of another source
      gets its `overrides` or `implements` link.

  A class that several sources hold counts for the first source by id.
  The result does not depend on the order of the sources.
  """

  alias SdmapJavaArchive.{Conditional, Hierarchy}
  alias SdmapSdk.{ControlFlow, Element, Link}

  @typedoc """
  What a source contributes: its id, its classes with what the hierarchy
  reads of them, and per method (by key) the calls it could not resolve:
  the reference, whether a call of it is virtual, and the number of calls
  resolved before it.
  """
  @type source :: %{
          id: String.t(),
          classes: [map()],
          open: %{String.t() => [{Hierarchy.ref(), boolean(), non_neg_integer()}]}
        }

  @doc "The elements and links of the sources, joined as the module says."
  @spec join([Element.t()], [Link.t()], [source()]) :: {[Element.t()], [Link.t()]}
  def join(elements, links, sources) do
    known = known(elements, Enum.sort_by(sources, & &1.id))
    moved = moved(elements, known)
    gained = gained(known)
    names = names(links, moved, gained)
    across = across(known)
    pairs = MapSet.new(across, &{&1.from, &1.to})

    {calls, others} =
      links
      |> Enum.map(&%{&1 | from: to(moved, &1.from), to: to(moved, &1.to)})
      |> Enum.reject(&(&1.from == &1.to or (overriding?(&1) and {&1.from, &1.to} in pairs)))
      |> Enum.split_with(&(&1.type == "calls" and is_map_key(names, &1.from)))

    # The methods that only lambdas lead to which may not run.
    possible =
      for %Element{id: id, attributes: a} <- elements,
          is_map_key(names, id),
          into: %{},
          do: {id, Conditional.methods(ControlFlow.nodes(a["control_flow"]), &own?(&1, known))}

    elements = for e <- elements, not is_map_key(moved, e.id), do: renamed(e, names[e.id])

    # A call that the map follows now hands nothing to code outside it
    # (see SdmapJar.Handed): the links stay that another call still gives.
    handed =
      for %Element{id: id, source: source, attributes: %{"control_flow" => %{"nodes" => nodes}}} <-
            elements,
          is_map_key(names, id),
          %{"handed" => keys} <- nodes,
          key <- keys,
          into: MapSet.new(),
          do: {id, known.ids[{source, key}]}

    calls =
      Enum.reject(calls, &(&1.attributes["handed"] == true and {&1.from, &1.to} not in handed))

    {elements,
     Enum.uniq(others ++ across) ++
       ranked(calls, Enum.group_by(gained, &elem(&1, 0), &elem(&1, 1)), possible)}
  end

  # What the sources know together: the source that each class counts
  # for, the hierarchy of these classes with the inherited methods that
  # stay inherited, and the ids of the methods by source and key.
  defp known(elements, sources) do
    owner =
      for %{id: id, classes: classes} <- Enum.reverse(sources),
          class <- classes,
          into: %{},
          do: {class.name, id}

    classes = for %{id: id, classes: classes} <- sources, c <- classes, owner[c.name] == id, do: c
    methods = for %Element{type: "function"} = e <- elements, do: e
    inherited = for %Element{attributes: %{"inherited" => _}} = e <- methods, do: ref(e.key)

    %{
      sources: sources,
      owner: owner,
      hierarchy: classes |> Hierarchy.new() |> Hierarchy.inherit(inherited),
      ids: Map.new(methods, &{{&1.source, &1.key}, &1.id})
    }
  end

  defp own?(%{"method" => key}, known), do: is_map_key(known.owner, key |> ref() |> elem(0))

  defp id(known, {class, _, _} = ref), do: known.ids[{known.owner[class], key(ref)}]

  # The inherited methods that a source declares, by id: the id of the
  # declared method and the keys of both.
  defp moved(elements, known) do
    for %Element{type: "function", attributes: %{"inherited" => _}} = e <- elements,
        {:ok, target} <- [Hierarchy.resolve(known.hierarchy, ref(e.key))],
        Hierarchy.inherited(known.hierarchy, target) == nil,
        to = id(known, target),
        to not in [nil, e.id],
        into: %{},
        do: {e.id, {to, e.key, key(target)}}
  end

  defp to(moved, id) do
    case moved do
      %{^id => {to, _old, _new}} -> to
      _ -> id
    end
  end

  # The calls that the callers gain: the caller, the method it reaches in
  # another source, the keys the call named and names now, whether it is
  # dispatched, and its place among the caller's calls.
  defp gained(known) do
    found =
      for %{open: open} <- known.sources,
          {_caller, refs} <- open,
          {{class, _, _} = ref, virtual?, _before} <- refs,
          is_map_key(known.owner, class),
          uniq: true,
          into: %{},
          do: {{ref, virtual?}, found(known, ref, virtual?)}

    for %{id: source, open: open} <- known.sources,
        {caller, refs} <- open,
        from = known.ids[{source, caller}],
        {{ref, virtual?, before}, i} <- Enum.with_index(refs),
        {to, target, dispatch?} <- Map.get(found, {ref, virtual?}, []),
        to != from,
        do: {from, {to, key(ref), key(target), dispatch?, {before, 0, i}}}
  end

  # Per caller, the keys that the `call` nodes of its control flow name
  # and will name, and whether the call is dispatched.
  defp names(links, moved, gained) do
    renamed =
      for %Link{type: "calls", from: from, to: to} = l <- links,
          {_to, old, new} <- [moved[to]],
          do: {from, {old, {new, l.attributes["dispatch"] == true}}}

    gained =
      for {from, {_to, old, new, dispatch?, _at}} <- gained, do: {from, {old, {new, dispatch?}}}

    Enum.group_by(gained ++ renamed, &elem(&1, 0), &elem(&1, 1))
  end

  # The `overrides` and `implements` links between methods of two sources.
  defp across(known) do
    for {{from_class, _, _} = from, {to_class, _, _} = to, via, kind} <-
          Hierarchy.overrides(known.hierarchy),
        known.owner[from_class] != known.owner[to_class],
        from_id = id(known, from),
        to_id = id(known, to),
        from_id != nil and to_id != nil,
        attributes = if(via == [], do: %{}, else: %{"via" => via}),
        do: Link.new(Atom.to_string(kind), from_id, to_id, attributes)
  end

  defp overriding?(%Link{type: type}), do: type in ["overrides", "implements"]

  # What a call that a source could not resolve reaches: the method that
  # declares it, or for a virtual call the inherited method that the map
  # has for it.
  defp found(known, ref, virtual?) do
    with {:ok, target} <- Hierarchy.resolve(known.hierarchy, ref),
         true <- virtual? or Hierarchy.inherited(known.hierarchy, target) == nil,
         to when to != nil <- id(known, target) do
      [{to, target, virtual? and Hierarchy.overridable?(known.hierarchy, target)}]
    else
      _ -> []
    end
  end

  # The calls links of the callers that changed, with those they gain, in
  # the order of the code again: `order` counts from 0 for each caller. A
  # link stays `handed` (see SdmapJar.Handed) or `runs: possible` (see
  # SdmapJar.Lambdas) unless a call is gained to its method that surely runs.
  defp ranked(calls, gained, possible) do
    old =
      Enum.group_by(calls, & &1.from, &{{&1.attributes["order"], 1, 0}, &1.to, &1.attributes})

    for from <- Enum.sort(Enum.uniq(Map.keys(old) ++ Map.keys(gained))),
        new =
          for(
            {to, old, _new, dispatch?, at} <- Map.get(gained, from, []),
            do:
              {at, to, %{"dispatch" => dispatch?, "runs" => old in possible[from] && "possible"}}
          ),
        all = Enum.sort(Map.get(old, from, []) ++ new),
        {{_at, to, _}, order} <- all |> Enum.uniq_by(&elem(&1, 1)) |> Enum.with_index() do
      same = for {_, ^to, attributes} <- all, do: attributes
      Link.new("calls", from, to, Map.put(flags(same), "order", order))
    end
  end

  # What the links of several calls of a method say together.
  defp flags(same) do
    dispatch = if Enum.any?(same, & &1["dispatch"]), do: %{"dispatch" => true}, else: %{}

    cond do
      Enum.all?(same, & &1["handed"]) -> Map.put(dispatch, "handed", true)
      Enum.all?(same, &(&1["handed"] || &1["runs"])) -> Map.put(dispatch, "runs", "possible")
      true -> dispatch
    end
  end

  # The element with the `call` nodes of its control flow naming the
  # methods that `names` gives for the ones they named.
  defp renamed(element, nil), do: element

  defp renamed(%Element{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}} = e, names) do
    names = Map.new(names)

    nodes =
      Enum.map(nodes, fn
        %{"kind" => "call", "method" => old} = node when is_map_key(names, old) ->
          {new, dispatch?} = names[old]

          node
          |> Map.delete("handed")
          |> Map.put("method", new)
          |> dispatched(old, new, dispatch?)

        node ->
          node
      end)

    %{e | attributes: %{e.attributes | "control_flow" => %{flow | "nodes" => nodes}}}
  end

  defp renamed(element, _names), do: element

  # A dispatched call names the class it is made on, where that is not
  # the class of the method.
  defp dispatched(node, _old, _new, false), do: node

  defp dispatched(node, old, new, true) do
    case {ref(old), ref(new)} do
      {{class, _, _}, {class, _, _}} -> Map.put(node, "dispatch", true)
      {{named, _, _}, _} -> node |> Map.put("dispatch", true) |> Map.put_new("receiver", named)
    end
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  defp ref(key) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, args] = String.split(rest, "(", parts: 2)
    {class, name, "(" <> args}
  end
end
