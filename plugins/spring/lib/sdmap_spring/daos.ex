# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Daos do
  @max_depth 5
  # Classes below another that a call on an object of that one looks at.
  @max_below 50

  @moduledoc """
  Generic DAOs and services: a class such as `GenericDao<T>` or
  `EntityService<K, E>` reads and writes the entity of its type parameter,
  through the EntityManager (`em.find(type, id)`, `em.persist(entity)`) or
  through a Spring Data interface (`repository.save(entity)`). Its own
  code does not tell which entity that is; a subclass that binds the type
  parameter (`OwnerDao extends GenericDao<Owner>`) does.

  A call of such a method through a subclass, or through an interface that
  a subclass implements (`ownerService.save(owner)`), reads or writes the
  tables of the entity the subclass binds. The calling method gets the
  link, as a heuristic (`heuristic: true`): the entity is the first type
  argument that is an entity, found along the super classes (up to five)
  with their type arguments substituted.

  Deeper:

    * A method of the generic class that calls one of the class's own
      such methods (`update(e)` calls `save(e)`) reads and writes as that
      one does, also over several calls (up to five).
    * A method of a subclass that calls the generic method itself
      (`super.save(e)`) takes the entity from its own class.
    * A call through a field of a generic type (`GenericDao<Owner> dao`,
      or an interface that the generic class implements with its type
      parameters) takes the entity from the field's type arguments.

  The method that counts is the one that runs: the nearest from the class
  of the object upwards, so that one that overrides the generic method
  replaces it. If it calls the generic one itself (`super.save(e)`), it has
  the link, not its callers; a bridge method, which javac adds, has none.

  The access is `runs: possible` unless the call surely makes it: the
  generic method makes it on every way that ends normally
  (`SdmapReach.EveryWay`), and does so in every class that the object may
  have. These are the beans that Spring injects into the field, if the map
  has the method of each, the class that the code creates, or else the
  owner of the call and the classes below it (of more than #{@max_below}, the access is only possible); behind an
  interface, there may be others.
  """

  alias SdmapReach.EveryWay
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.Java

  @typedoc """
  Access of a method whose entity its class does not know: the method, the
  type of the link, and the node of its `control_flow` that makes it, if known.
  """
  @type unresolved :: {Element.t(), String.t(), non_neg_integer() | nil}

  @typedoc "The calls of a method: `{method, [{owner, name, descriptor}]}`."
  @type calls :: {Element.t(), [{String.t(), String.t(), String.t()}]}

  @doc """
  The classes of the artifact by the interfaces they implement directly,
  each list sorted by class name.
  """
  @spec implementers(Java.t()) :: %{String.t() => [String.t()]}
  def implementers(java) do
    for(
      c <- Java.classes(java),
      c.attributes["kind"] != "interface",
      i <- c.attributes["interfaces"] || [],
      do: {i, c.key}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The `reads` and `writes` of the callers of generic DAO methods, as
  `{type, caller, table, attributes}`. `entities` maps class names to their
  tables (see `SdmapSpring.Data`), `injects` are the links of
  `SdmapSpring.Injection.injects/2`.
  """
  @spec access(Java.t(), %{String.t() => [String.t()]}, [unresolved()], [calls()], [Link.t()]) ::
          [{String.t(), Element.t(), String.t(), map()}]
  def access(_java, _entities, [], _calls, _injects), do: []

  def access(java, entities, unresolved, calls, injects) do
    ctx = %{
      java: java,
      entities: entities,
      open: Enum.group_by(unresolved, fn {m, _, _} -> m.key end, fn {_, t, at} -> {t, at} end),
      calls: Map.new(calls, fn {m, list} -> {m.key, list} end),
      implementers: implementers(java),
      below: below(java),
      injected: injected(java, injects)
    }

    {found, _known} =
      for({m, _} = caller <- calls, not bridge?(m), do: caller)
      |> Enum.flat_map_reduce(%{}, fn {caller, list}, known ->
        caller
        |> sites(list)
        |> Enum.flat_map_reduce(known, fn site, known ->
          {found, known} = at_site(ctx, caller, site, known)

          {for({{type, table}, sure?} <- found, do: link(type, caller, table, site, sure?)),
           known}
        end)
      end)

    found
  end

  defp link(type, caller, table, site, sure?) do
    attrs = Link.put_places(%{"heuristic" => true}, site.places)
    {type, caller, table, if(sure?, do: attrs, else: Map.put(attrs, "runs", "possible"))}
  end

  # The calls of a method, each at every node that makes it: `on` is the
  # object that it is called on, as the node or `nodes` before it tell.
  defp sites(method, calls) do
    nodes = List.to_tuple(get_in(method.attributes, ["control_flow", "nodes"]) || [])

    for {owner, name, descriptor} = call <- calls,
        place <- places(method, call) do
      node = with {_line, at} <- place, do: elem(nodes, at)

      %{
        owner: owner,
        signature: name <> descriptor,
        places: List.wrap(place),
        at: if(node && !node["lambda"], do: elem(place, 1)),
        exact?: node != nil and node["dispatch"] != true,
        on: on(node, nodes)
      }
    end
  end

  # Without a control flow, a call has no place.
  defp places(method, call) do
    case Java.call_places(method, call) do
      [] -> [nil]
      places -> places
    end
  end

  defp on(%{"on" => %{"node" => i}}, nodes) do
    case elem(nodes, i) do
      %{"kind" => "read", "field" => field, "of" => %{"this" => true}} -> {:field, field}
      %{"kind" => "create", "class" => class} -> {:created, class}
      _ -> nil
    end
  end

  defp on(%{"on" => %{"field" => field, "of" => %{"this" => true}}}, _nodes), do: {:field, field}
  defp on(%{"on" => %{"this" => true}}, _nodes), do: :this
  defp on(_node, _nodes), do: nil

  # What a call of the caller reads and writes, by type and table, and
  # whether it surely does.
  defp at_site(ctx, caller, site, known) do
    class = class_of(caller)

    if itself?(ctx, class, site),
      do: on_this(ctx, class, site, known),
      else: on_other(ctx, class, site, known)
  end

  # Whether a call is made on the object of the method. `super.save(e)` is,
  # also where the control flow does not tell the object.
  defp itself?(_ctx, _class, %{on: :this}), do: true

  defp itself?(ctx, class, %{owner: owner} = site) do
    (site.exact? or site.at == nil) and
      Enum.any?(classes(ctx, class, %{}), fn {c, _bound} -> c.key == owner end)
  end

  # On the object itself: its class is the caller's or one below. The
  # caller has the access only if its own class binds the entity.
  defp on_this(ctx, class, site, known) do
    objects = concrete(ctx, class)

    {found, known} =
      Enum.map_reduce(objects || [class], known, fn object, known ->
        {effects, known} = effects_of(ctx, site, object, known)
        {tables(ctx, effects, class, %{}), known}
      end)

    {joined(found, found, site.at != nil and objects != nil), known}
  end

  defp on_other(ctx, class, site, known) do
    {receivers, others, sure?} = receivers(ctx, class, site)

    {found, known} =
      Enum.flat_map_reduce(receivers, known, fn receiver, known ->
        {effects, known} = effects_of(ctx, %{site | exact?: false}, receiver, known)
        bounds = if effects == %{}, do: [%{}], else: bounds(ctx, class, site, receiver)
        {for(bound <- bounds, do: tables(ctx, effects, receiver, bound)), known}
      end)

    if others == nil or Enum.all?(found, &(&1 == %{})) do
      {joined(found, found, sure?), known}
    else
      {all, known} = all(ctx, class, site, others, known)
      {joined(found, all, sure?), known}
    end
  end

  # What each class below the receiver's does that may be there instead.
  defp all(ctx, class, site, others, known) do
    Enum.flat_map_reduce(others, known, fn other, known ->
      {effects, known} = effects_of(ctx, %{site | exact?: false}, other, known)
      bounds = bounds(ctx, class, site, other)
      {for(bound <- bounds, do: tables(ctx, effects, other, bound)), known}
    end)
  end

  # An access is sure if each object that may be there surely makes it.
  defp joined(found, all, sure?) do
    for map <- found,
        {access, _} <- Enum.sort(map),
        uniq: true,
        do: {access, sure? and Enum.all?(all, &(&1[access] == true))}
  end

  # The classes whose methods a call on another object may run, those below
  # them that may be there too, if they are not all, and whether the map
  # knows the object. A method without code that the map sees no object for
  # may be one of a class that it does not know, as may one that the map
  # does not find in a bean.
  defp receivers(ctx, class, %{owner: owner, on: on} = site) do
    case on do
      {:created, created} ->
        {[created], nil, true}

      {:field, field} when is_map_key(ctx.injected, {class, field}) ->
        {beans, all?} = ctx.injected[{class, field}]

        if all? and Enum.all?(beans, &runs(ctx, &1, site.signature)) do
          {beans, nil, true}
        else
          {receivers, others, sure?} = open(ctx, owner, false)
          {Enum.uniq(beans ++ receivers), others, sure?}
        end

      _ ->
        open(ctx, owner, site.at != nil and runs(ctx, owner, site.signature) != nil)
    end
  end

  defp open(ctx, owner, sure?) do
    others = concrete(ctx, owner)
    {[owner | Map.get(ctx.implementers, owner, [])], others, sure? and others != nil}
  end

  # The classes of the objects of a class: itself and those below that may
  # have some, or the class alone; `nil` if they are too many to look at.
  defp concrete(ctx, class), do: Map.get(ctx.below, class, [class])

  defp below(java) do
    for(
      {key, %{attributes: %{"kind" => kind} = a}} <- java.types,
      kind not in ["interface", "annotation"] and "abstract" not in (a["access"] || []),
      type <- [key | Enum.map(Java.lineage(java, key), fn {base, _} -> base.key end)],
      do: {type, key}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {type, keys} ->
      {type, if(length(keys) <= @max_below, do: Enum.sort(keys))}
    end)
  end

  # The classes of the beans in the fields of a class and of those below
  # it, whose fields its own methods read, and whether the map knows all.
  defp injected(java, injects) do
    by_id = Map.new(java.classes, fn {_key, c} -> {c.id, c} end)

    for(
      %Link{attributes: %{"points" => points}} = l <- injects,
      class = by_id[l.from],
      class != nil,
      %{"field" => field} = point <- points,
      holder <- [class.key | Enum.map(Java.lineage(java, class.key), fn {c, _} -> c.key end)],
      do: {{holder, field}, point["beans"]}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, beans} ->
      known = beans |> Enum.reject(&(&1 in [nil, []])) |> Enum.concat() |> Enum.uniq()
      {field, {known, Enum.all?(beans, &(&1 not in [nil, []]))}}
    end)
  end

  # The accesses of the method that a call runs on an object of a class,
  # where its class leaves the entity open.
  defp effects_of(ctx, site, object, known, left \\ @max_depth) do
    from = if site.exact?, do: site.owner, else: object

    case runs(ctx, from, site.signature) do
      nil -> {%{}, known}
      method -> effects(ctx, method, object, known, left)
    end
  end

  # The nearest method with code from the class upwards: one that overrides
  # the generic one runs in its place.
  defp runs(%{java: java}, class, signature) do
    supers = Enum.map(Java.lineage(java, class), &elem(&1, 0))

    Enum.find_value(List.wrap(java.types[class]) ++ supers, fn c ->
      method = Java.method(java, c.key <> "#" <> signature)
      if method && "abstract" not in access_of(method), do: method
    end)
  end

  defp effects(ctx, method, object, known, left) do
    key = {method.key, object, left}

    case known do
      %{^key => effects} ->
        {effects, known}

      _ ->
        class = class_of(method)
        own = for {type, at} <- Map.get(ctx.open, method.key, []), do: {{type, class}, at}

        {called, known} =
          if left == 0, do: {[], known}, else: called(ctx, method, object, known, left)

        flow = method.attributes["control_flow"]

        effects =
          (own ++ called)
          |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
          |> Map.new(fn {access, at} ->
            {access, EveryWay.passes?(flow, Enum.reject(at, &(&1 == nil)))}
          end)

        {effects, Map.put(known, key, effects)}
    end
  end

  # What a method does through others of its object (`update(e)` calls
  # `save(e)`), with the node that surely does it. An access whose entity
  # the method's class knows is the method's own, unless it is a bridge.
  defp called(ctx, method, object, known, left) do
    class = class_of(method)

    method
    |> sites(Map.get(ctx.calls, method.key, []))
    |> Enum.filter(&(&1.owner == class or itself?(ctx, class, &1)))
    |> Enum.flat_map_reduce(known, fn site, known ->
      {effects, known} = effects_of(ctx, site, object, known, left - 1)

      found =
        for {{_type, base} = access, sure?} <- Enum.sort(effects),
            bridge?(method) or tables_of(ctx, base, class, %{}) == [],
            do: {access, if(sure? and itself?(ctx, class, site), do: site.at)}

      {found, known}
    end)
  end

  defp class_of(method), do: method.key |> String.split("#", parts: 2) |> hd()
  defp access_of(method), do: method.attributes["access"] || []

  # javac adds it to a class whose method narrows the types of the one it
  # overrides; it only calls that method.
  defp bridge?(method), do: "bridge" in access_of(method)

  defp tables(ctx, effects, class, bound) do
    for {{type, base}, sure?} <- effects,
        table <- tables_of(ctx, base, class, bound),
        reduce: %{},
        do: (acc -> Map.update(acc, {type, table}, sure?, &(&1 or sure?)))
  end

  # The tables of the first type argument of the generic class `base`, as
  # `class` binds it, that is an entity.
  defp tables_of(ctx, base, class, bound) do
    case Enum.find(classes(ctx, class, bound), fn {c, _} -> c.key == base end) do
      nil ->
        []

      {c, bound} ->
        parameters = c.attributes["type_parameters"] || []
        Enum.find_value(parameters, [], &(is_binary(bound[&1]) && ctx.entities[bound[&1]]))
    end
  end

  # The class and its super classes with their type parameters bound.
  defp classes(%{java: java}, class, bound) do
    supers =
      for {base, args} <- Java.lineage(java, class),
          do: {base, Map.new(args, fn {p, arg} -> {p, Map.get(bound, arg, arg)} end)}

    case java.types[class] do
      nil -> []
      type -> [{type, bound} | supers]
    end
  end

  # What the field that a call is made on binds of the type parameters of
  # the receiver, a field of the call's owner with type arguments. A call
  # on a value may be one on each such field.
  defp bounds(ctx, class, %{owner: owner, on: on}, receiver) do
    with %Element{} = type <- ctx.java.types[class],
         %Element{} = target <- ctx.java.types[receiver] do
      fields = Java.fields(ctx.java, type)

      case on do
        {:field, name} -> [bound(target, owner, fields[name])]
        {:created, _} -> [%{}]
        nil -> [%{} | for({_, f} <- Enum.sort(fields), do: bound(target, owner, f))]
      end
      |> Enum.uniq()
    else
      _ -> [%{}]
    end
  end

  defp bound(target, owner, %{"generic_type" => type}) when is_binary(type) do
    case Java.type_arguments(type) do
      {^owner, [_ | _] = args} -> bind(target, owner, args)
      _ -> %{}
    end
  end

  defp bound(_target, _owner, _field), do: %{}

  defp bind(%Element{key: owner} = target, owner, args),
    do: zip_params(target.attributes["type_parameters"] || [], args)

  defp bind(target, interface, args) do
    vars =
      Enum.find_value(target.attributes["generic_interfaces"] || [], [], fn i ->
        case Java.type_arguments(i) do
          {^interface, vars} -> vars
          _ -> nil
        end
      end)

    by_var = vars |> Enum.zip(args) |> Map.new()

    for p <- target.attributes["type_parameters"] || [],
        Map.has_key?(by_var, p),
        into: %{},
        do: {p, by_var[p]}
  end

  defp zip_params(params, args) when length(params) == length(args),
    do: Map.new(Enum.zip(params, args))

  defp zip_params(_params, _args), do: %{}
end
