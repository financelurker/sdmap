# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Across do
  @moduledoc """
  Joins the Java structure of the `jar` sources of one map, which each
  source finds among its own classes only: what leads to a class of
  another source is resolved over the classes of all sources, as the JVM
  resolves it (see `SdmapJavaArchive.Hierarchy`). An application and the
  JARs that only it bundles are analyzed as one and are one source here.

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
    * A method that hands an object to a library, whose class or a super
      class of it another source has, gets what `SdmapJar.Handed` finds with
      the classes of all sources: `new Mail().start()` runs `Step.run()` of
      another source if `Mail` extends `Step`, and `Step` is a `Thread`. The
      code there runs beside the method where a thread or executor starts it
      (see `SdmapJavaArchive.Concurrent`), also in a method of another source
      that gets the object. Only the methods that use such an object are read
      again.

  A class that several sources hold counts for the first source by id.
  The result does not depend on the order of the sources.
  """

  alias SdmapJar.{Handed, Kept}
  alias SdmapJavaArchive.{Concurrent, Conditional, Descriptor, Hierarchy}
  alias SdmapSdk.{Element, Link}

  @typedoc """
  What a source contributes: its id, the ids of all sources that it stands for, its classes with what the hierarchy
  reads of them, and per method (by key) the calls it could not resolve:
  the reference, whether a call of it is virtual, and the number of calls
  resolved before it; what its code keeps, what it starts beside a method, and
  what its methods use (`uses/1`).
  """
  @type source :: %{
          id: String.t(),
          sources: [String.t(), ...],
          classes: [map()],
          open: %{String.t() => [{Hierarchy.ref(), boolean(), non_neg_integer()}]},
          kept: Kept.t(),
          concurrent: Concurrent.t(),
          uses: [{String.t() | {String.t(), String.t()}, String.t()}]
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
          %{"nodes" => nodes} = flow <- [a["control_flow"]],
          into: %{},
          do: {id, Conditional.methods(nodes, Conditional.lambdas(flow, &own?(&1, known)))}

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
          do: {id, known.ids[{known.groups[source], key}]}

    calls =
      Enum.reject(calls, &(&1.attributes["handed"] == true and {&1.from, &1.to} not in handed))

    calls = ranked(calls, Enum.group_by(gained, &elem(&1, 0), &elem(&1, 1)), possible)
    handed_over(elements, Enum.uniq(others ++ across) ++ calls, known)
  end

  # The calls that methods gain by handing over objects whose class, or a super
  # class of it, another source has.
  defp handed_over(elements, links, known) do
    kept =
      Kept.merge(
        Enum.map(known.sources, & &1.kept),
        MapSet.new(Map.keys(known.owner)),
        known.hierarchy
      )

    far = far(kept, known)
    {_calls, _given, passing} = kept.on_parameters

    concurrent =
      Concurrent.merge(Enum.map(known.sources, & &1.concurrent), known.hierarchy, passing)

    more =
      for %{id: id, concurrent: one} <- known.sources,
          more = Concurrent.more(concurrent, one),
          MapSet.size(more) > 0,
          into: %{},
          do: {id, more}

    keys = Map.new(known.ids, fn {{_source, key}, id} -> {id, key} end)
    given = Map.new(far, fn {source, far} -> {source, far.given} end)
    sources = Map.new(known.ids, fn {{source, _key}, id} -> {id, source} end)

    # The callers of a method that gives such an object.
    getting =
      for %Link{type: "calls", from: from, to: to} <- links,
          keys[to] in given[sources[from]],
          into: MapSet.new(),
          do: from

    users = &(&1.id in getting or &1.key in far[known.groups[&1.source]].users)

    asked =
      for %Element{type: "function"} = e <- elements, users.(e), into: MapSet.new(), do: e.id

    {own, others} = Enum.split_with(links, &(&1.type == "calls" and &1.from in asked))
    own = Enum.group_by(own, & &1.from)

    {elements, calls} =
      Enum.map_reduce(elements, own, fn e, calls ->
        {e, calls} =
          if e.id in asked,
            do: handing(e, calls, far[known.groups[e.source]].classes, {known, kept, keys}),
            else: {e, calls}

        more = more[known.groups[e.source]]
        {if(more, do: beside(e, concurrent, more), else: e), calls}
      end)

    {elements, others ++ (calls |> Enum.sort() |> Enum.flat_map(&elem(&1, 1)))}
  end

  # What the source itself took a library to run of such an object goes: it did
  # not know what the class inherits.
  defp handing(
         %{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}} = e,
         calls,
         classes,
         {known, kept, keys}
       ) do
    methods = for %{"method" => key} <- nodes, into: MapSet.new(), do: key
    own = calls |> Map.get(e.id, []) |> Enum.sort_by(& &1.attributes["order"])
    named = Enum.filter(own, &(keys[&1.to] in methods))
    called = Enum.map(named, &keys[&1.to])

    left = Enum.map(nodes, &without(&1, classes))

    {%{"nodes" => new}, gained} =
      Handed.flow(%{flow | "nodes" => left}, ref(e.key), called, known.hierarchy, kept)

    new = Enum.zip_with(left, new, &both/2)
    gone = keys(nodes) -- keys(new)
    own = Enum.reject(own, &(&1.attributes["handed"] == true and keys[&1.to] in gone))
    places = [-1 | Enum.map(named, & &1.attributes["order"])] |> List.to_tuple()
    gained = for {to, how, before} <- gained, do: {to, how, elem(places, before)}

    {put_in(e.attributes["control_flow"], %{flow | "nodes" => new}),
     Map.put(calls, e.id, with_handed(own, gained, e, known))}
  end

  defp handing(e, calls, _classes, _known), do: {e, calls}

  # What a key picks is read again, as another source may put more there.
  defp without(%{"handed" => keys} = node, classes) do
    node |> Map.delete("picks") |> with_keys(Enum.reject(keys, &(class(&1) in classes)))
  end

  defp without(node, _classes), do: Map.delete(node, "picks")

  # The node with what each reading found that it hands over.
  defp both(%{"handed" => old}, %{"handed" => new} = node),
    do: with_keys(node, Enum.uniq(old ++ new))

  defp both(_old, new), do: new

  defp with_keys(node, []), do: Map.delete(node, "handed")
  defp with_keys(node, keys), do: Map.put(node, "handed", keys)

  defp keys(nodes), do: for(%{"handed" => keys} <- nodes, key <- keys, do: key)

  # What the method starts beside itself and waits for, where that depends on a
  # class of another source.
  defp beside(%Element{attributes: %{"control_flow" => %{"nodes" => _} = flow}} = e, all, more),
    do: put_in(e.attributes["control_flow"], Concurrent.again(flow, all, more))

  defp beside(element, _all, _more), do: element

  # The calls links of a caller with those it gains, each after the call that
  # stands before it in the code.
  defp with_handed(calls, gained, caller, known) do
    gained =
      for {{target, how, before}, i} <- Enum.with_index(gained),
          key = key(target),
          to = known.ids[{known.groups[caller.source], key}] || id(known, target),
          to not in [nil, caller.id] do
        {{before, 2, i}, to,
         %{
           "handed" => how in [:handed, :dispatched],
           "dispatch" => how in [:virtual, :dispatched]
         }}
      end

    in_order(Enum.map(calls, &{{&1.attributes["order"], 1, 0}, &1.to, &1.attributes}) ++ gained)
    |> Enum.map(fn {to, attributes} -> Link.new("calls", caller.id, to, attributes) end)
  end

  # By source, the methods that use an object of a class that another source, too,
  # tells of, or a field with one, and the methods that give one.
  defp far(kept, known) do
    handed =
      for %{uses: uses} <- known.sources,
          {class, _method} when is_binary(class) <- uses,
          uniq: true,
          do: class

    handed =
      for class <- handed, Hierarchy.handed?(known.hierarchy, class) do
        {class, [class | Hierarchy.super_classes(known.hierarchy, class)]}
      end

    for %{id: source, uses: uses} <- known.sources, into: %{} do
      own = known.classes[source]

      classes =
        for {class, up} <- handed, Enum.any?(up, &(&1 not in own)), into: MapSet.new(), do: class

      given = Kept.giving(kept, classes)
      far = MapSet.union(classes, given)
      users = for {used, method} <- uses, used in far, into: MapSet.new(), do: method
      {source, %{classes: classes, users: users, given: given}}
    end
  end

  @doc """
  What each method of `classes` creates an object of, or gives one of as `this` or as a
  field or parameter declared with it, and the fields that it reads or gives.
  """
  @spec uses([map()]) :: [{String.t() | {String.t(), String.t()}, String.t()}]
  def uses(classes) do
    for class <- classes,
        fields = for(f <- class.fields, type = Kept.own_class(f.descriptor), do: {f.name, type}),
        fields = Map.new(fields),
        %{control_flow: %{"nodes" => nodes}} = method <- class.methods,
        self = {class.name, fields, List.to_tuple(types(method.descriptor))},
        own = key({class.name, method.name, method.descriptor}),
        used <- nodes |> Enum.flat_map(&used(&1, self)) |> Enum.uniq(),
        do: {used, own}
  end

  defp used(%{"kind" => "read", "class" => class, "field" => field}, _self), do: [{class, field}]

  defp used(%{"kind" => kind} = node, self) when kind in ["call", "create"],
    do: made(node) ++ Enum.flat_map([node["on"] | List.wrap(node["from"])], &value(&1, self))

  defp used(_node, _self), do: []

  defp made(%{"kind" => "create", "class" => class}), do: [class]
  defp made(%{"constructor" => true, "method" => key}), do: [key |> ref() |> elem(0)]
  defp made(_node), do: []

  defp types(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {types, _returns}} -> types
      :error -> []
    end
  end

  defp value(%{"this" => true}, {self, _fields, _parameters}), do: [self]
  defp value(%{"static" => at}, _self), do: [at |> String.split("#", parts: 2) |> List.to_tuple()]

  defp value(%{"field" => field, "of" => %{"this" => true}} = value, {self, fields, _parameters}),
    do: [{value["in"] || self, field} | List.wrap(fields[field])]

  defp value(%{"parameter" => n}, {_self, _fields, parameters}) when n < tuple_size(parameters),
    do: [elem(parameters, n)]

  defp value(_value, _self), do: []

  # What the sources know together: the source that each class counts
  # for, the hierarchy of these classes with the inherited methods that
  # stay inherited, and the ids of the methods by source and key.
  defp known(elements, sources) do
    owner =
      for %{id: id, classes: classes} <- Enum.reverse(sources),
          class <- classes,
          into: %{},
          do: {class.name, id}

    names =
      for %{id: id, classes: classes} <- sources,
          into: %{},
          do: {id, MapSet.new(classes, & &1.name)}

    classes = for %{id: id, classes: classes} <- sources, c <- classes, owner[c.name] == id, do: c
    methods = for %Element{type: "function"} = e <- elements, do: e
    inherited = for %Element{attributes: %{"inherited" => _}} = e <- methods, do: ref(e.key)

    groups = for %{id: id, sources: all} <- sources, source <- all, into: %{}, do: {source, id}

    libraries =
      for %{libraries: known} <- Enum.reverse(sources), {k, v} <- known, into: %{}, do: {k, v}

    %{
      sources: sources,
      groups: groups,
      owner: owner,
      classes: names,
      hierarchy: classes |> Hierarchy.new([], nil, libraries) |> Hierarchy.inherit(inherited),
      ids: Map.new(methods, &{{groups[&1.source], &1.key}, &1.id})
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
    asked =
      for %{open: open} <- known.sources,
          {_caller, refs} <- open,
          {{class, _, _} = ref, virtual?, _before} <- refs,
          is_map_key(known.owner, class),
          uniq: true,
          do: {ref, virtual?}

    found = Map.new(asked, fn {ref, virtual?} = call -> {call, found(known, ref, virtual?)} end)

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
        {to, attributes} <- in_order(Map.get(old, from, []) ++ new),
        do: Link.new("calls", from, to, attributes)
  end

  # The methods called, `{place, id, attributes}`, each once with its `order`.
  defp in_order(calls) do
    calls = Enum.sort(calls)
    same = Enum.group_by(calls, &elem(&1, 1), &elem(&1, 2))

    for {{_at, to, _}, order} <- calls |> Enum.uniq_by(&elem(&1, 1)) |> Enum.with_index(),
        do: {to, Map.put(flags(same[to]), "order", order)}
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

  defp class(key), do: key |> :binary.split("#") |> hd()

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  defp ref(key) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, args] = String.split(rest, "(", parts: 2)
    {class, name, "(" <> args}
  end
end
