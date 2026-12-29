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
  link. The entity is found along the super classes (up to five) with their
  type arguments substituted: the one that the type of the field with the
  Spring Data interface names (`JpaRepository<E, K>`), else, as a heuristic
  (`heuristic: true`), the first type argument that is an entity. It is a
  heuristic too where the map does not know the object that is called.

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
  owner of the call and the classes below it (of more than #{@max_below}, the
  access is only possible); behind an interface, there may be others.

  With each access comes how it is made (`t:made/0`), so that it says the same
  as one that the caller makes itself.
  """

  alias SdmapJavaFlow.{Classes, Texts, Unchanged}
  alias SdmapReach.EveryWay
  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @typedoc """
  Access of a method whose entity its class does not know: the method, the
  type of the link, the node of its `control_flow` that makes it, if known,
  and the call there.
  """
  @type unresolved :: {Element.t(), String.t(), non_neg_integer() | nil, call()}

  @typedoc "A call: owner, name and descriptor."
  @type call :: {String.t(), String.t(), String.t()}

  @typedoc """
  How an access is made: the class name of the `entity`, the `call` in the
  generic method, what the caller gives as the first argument of that
  (`given`, a value of its control flow; nil if not known or if the generic
  method may change the object before or after the call), and whether the
  caller gets what the call returns, as it is.
  """
  @type made :: %{
          entity: String.t(),
          call: call(),
          given: map() | nil,
          returned?: boolean()
        }

  @typedoc "The calls of a method: `{method, [{owner, name, descriptor}]}`."
  @type calls :: {Element.t(), [call()]}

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
  `{type, caller, table, attributes, made}`. `entities` maps class names to their
  tables (see `SdmapSpring.Data`), `injected` are the beans in fields
  (`SdmapSpring.Injection.in_fields/2`), and `entity_of` tells the type
  argument of a generic type that is the entity of a Spring Data interface.
  """
  @spec access(
          Java.t(),
          %{String.t() => [String.t()]},
          [unresolved()],
          [calls()],
          Classes.in_fields(),
          (String.t() -> String.t() | nil)
        ) :: [{String.t(), Element.t(), String.t(), map(), made()}]
  def access(_java, _entities, [], _calls, _injected, _entity_of), do: []

  def access(java, entities, unresolved, calls, injected, entity_of) do
    ctx = %{
      java: java,
      entities: entities,
      open: Enum.group_by(unresolved, &elem(&1, 0).key, &Tuple.delete_at(&1, 0)),
      entity_of: entity_of,
      calls: Map.new(calls, fn {m, list} -> {m.key, list} end),
      implementers: implementers(java),
      below: below(java),
      injected: injected,
      replaced: replaced(java),
      getters: Unchanged.getters(java)
    }

    named = Enum.flat_map(unresolved, &named(ctx, &1))

    {found, _known} =
      for({m, _} = caller <- calls, not bridge?(m), do: caller)
      |> Enum.flat_map_reduce(%{}, fn {caller, list}, known ->
        caller
        |> sites(list)
        |> Enum.flat_map_reduce(known, fn site, known ->
          {found, known} = at_site(ctx, caller, site, known)
          {links(caller, site, found), known}
        end)
      end)

    named ++ found
  end

  # What a method does itself for an entity that its class names: with a
  # repository in a field (`JpaRepository<Order, Long> orders`), or with a
  # method that the class inherits from the framework (`class CachedOrders
  # extends SimpleJpaRepository<Order, Long>` calls `super.save(order)`).
  defp named(ctx, {method, type, at, {_, name, descriptor} = call}) when at != nil do
    class = class_of(method)
    nodes = nodes(method)
    node = called_at(nodes, at)
    on = Classes.called_on(node, nodes)
    entity = if on == :this, do: extended(ctx, class), else: parameter(ctx, class, on)

    with {:ok, tables} <- Map.fetch(ctx.entities, entity),
         runs when runs != :never <- framework(ctx, class, on, name <> descriptor) do
      how = %{entity: entity, call: call, given: List.first(node["from"] || []), returned?: true}
      attrs = put_places(%{}, [{node["line"], at}], method, runs == :always)
      for table <- tables, do: {type, method, table, attrs, how}
    else
      _ -> []
    end
  end

  defp named(_ctx, _unresolved), do: []

  defp extended(ctx, class) do
    with above when is_binary(above) <- ctx.java.types[class].attributes["generic_super"],
         do: ctx.entity_of.(above)
  end

  defp links(caller, site, found) do
    for {{type, table}, sure?, known?, made} <- found, how <- made do
      attrs = attributes(caller, site, sure?, known? and how.exact?)
      {type, caller, table, attrs, Map.delete(how, :exact?)}
    end
  end

  defp attributes(caller, site, sure?, exact?) do
    attrs = if exact?, do: %{}, else: %{"heuristic" => true}
    put_places(attrs, site.places, caller, sure?)
  end

  defp put_places(attrs, places, method, sure?) do
    attrs = Texts.put_places(attrs, places, method)
    if sure?, do: attrs, else: Map.put(attrs, "runs", "possible")
  end

  # The calls of a method, each at every node that makes it: `on` is the
  # object that it is called on, as the node or `nodes` before it tell.
  defp sites(method, calls) do
    nodes = nodes(method)

    for {owner, name, descriptor} = call <- calls,
        place <- places(method, call) do
      node = with {_line, at} <- place, do: elem(nodes, at)

      %{
        owner: owner,
        signature: name <> descriptor,
        places: List.wrap(place),
        at: if(node && !node["lambda"], do: elem(place, 1)),
        exact?: node != nil and node["dispatch"] != true,
        on: Classes.called_on(node, nodes),
        from: if(node && !node["lambda"], do: node["from"]) || []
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
        {tables(ctx, effects, class, %{}, site), known}
      end)

    {joined(found, found, site.at != nil and objects != nil), known}
  end

  defp on_other(ctx, class, site, known) do
    {receivers, others, sure?} = receivers(ctx, class, site)

    {found, known} =
      Enum.flat_map_reduce(receivers, known, fn receiver, known ->
        {effects, known} = effects_of(ctx, %{site | exact?: false}, receiver, known)
        bounds = if effects == %{}, do: [%{}], else: bounds(ctx, class, site, receiver)
        {for(bound <- bounds, do: tables(ctx, effects, receiver, bound, site)), known}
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
      {for(bound <- bounds, do: tables(ctx, effects, other, bound, site)), known}
    end)
  end

  # An access is sure if each object that may be there surely makes it.
  defp joined(found, all, known?) do
    for {access, made} <- found |> Enum.concat() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) do
      sure? = known? and Enum.all?(all, &match?({true, _}, &1[access]))
      {access, sure?, known?, made |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()}
    end
  end

  # The classes whose methods a call on another object may run, those below
  # them that may be there too, if they are not all, and whether the map
  # knows the object. A method without code that the map sees no object for
  # may be one of a class that it does not know, as may one that the map
  # does not find in a bean.
  defp receivers(ctx, class, %{owner: owner, on: on} = site) do
    case Classes.objects(ctx.java, class, on, site.signature, ctx.injected) do
      {classes, true} ->
        {classes, nil, true}

      {beans, false} ->
        {receivers, others, sure?} = open(ctx, owner, false)
        {Enum.uniq(beans ++ receivers), others, sure?}

      nil ->
        open(ctx, owner, site.at != nil and Classes.runs(ctx.java, owner, site.signature) != nil)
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
    Map.new(Classes.concrete(java), fn {type, keys} ->
      {type, if(length(keys) <= @max_below, do: keys)}
    end)
  end

  # The accesses of the method that a call runs on an object of a class,
  # where its class leaves the entity open.
  defp effects_of(ctx, site, object, known, left \\ @max_depth) do
    from = if site.exact?, do: site.owner, else: object

    case Classes.runs(ctx.java, from, site.signature) do
      nil -> {%{}, known}
      method -> effects(ctx, method, object, known, left)
    end
  end

  defp effects(ctx, method, object, known, left) do
    key = {method.key, object, left}

    case known do
      %{^key => effects} ->
        {effects, known}

      _ ->
        {passed, known} = passed(ctx, method, known)

        {called, known} =
          if left == 0, do: {[], known}, else: called(ctx, method, passed, object, known, left)

        effects = by_access(method, own(ctx, method, object, passed) ++ called)
        {effects, Map.put(known, key, effects)}
    end
  end

  # What a method may change of the objects it gets, and the result of the
  # node that all its returns give. Saving an object does not change it.
  defp passed(_ctx, %{key: key}, known) when is_map_key(known, key), do: {known[key], known}

  defp passed(ctx, method, known) do
    saves = for {_type, at, _call} <- Map.get(ctx.open, method.key, []), at != nil, do: at
    passed = Unchanged.index(method, ctx.getters, saves)

    returned =
      for %{"kind" => "return"} = n <- Tuple.to_list(passed.nodes),
          uniq: true,
          do: Unchanged.origin(n["value"], passed.nodes)

    passed = Map.put(passed, :returned, returned)
    {passed, Map.put(known, method.key, passed)}
  end

  defp by_access(method, found) do
    flow = method.attributes["control_flow"]

    found
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Map.new(fn {access, found} ->
      on_way = for {at, _how} <- found, is_integer(at), do: at
      hows = found |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
      {access, {EveryWay.passes?(flow, on_way), hows}}
    end)
  end

  # What a method does itself for an entity that its class leaves open. The
  # field of the call tells which type parameter that is, and for an object
  # of the class `object`, which beans are there: one with code of its own
  # for the call does not do what the framework does.
  defp own(ctx, method, object, %{nodes: nodes} = passed) do
    class = class_of(method)

    for {type, at, {_, name, descriptor} = call} <- Map.get(ctx.open, method.key, []),
        node = called_at(nodes, at),
        framework = framework(ctx, object, Classes.called_on(node, nodes), name <> descriptor),
        framework != :never do
      how = %{
        call: call,
        parameter: parameter(ctx, class, Classes.called_on(node, nodes)),
        given: handed(passed, at, node["from"] || [], %{"parameter" => 0}),
        returned?: returns?(passed, at)
      }

      {{type, class}, framework == :always && at, how}
    end
  end

  # The node of a call, without what it says if a lambda makes the call.
  defp called_at(_nodes, nil), do: %{}

  defp called_at(nodes, at),
    do: with(%{"lambda" => true} <- elem(nodes, at), do: %{})

  # Whether a call runs the framework's method on its object: on the beans of
  # the field, or, where these are not all known, on any repository.
  defp framework(_ctx, _object, :this, _signature), do: :always

  defp framework(ctx, object, on, signature) do
    case with({:field, name} <- on, do: ctx.injected[{object, name}]) do
      {[_ | _] = beans, true} ->
        case Enum.reject(beans, &Classes.runs(ctx.java, &1, signature, :all)) do
          [] -> :never
          ^beans -> :always
          _some -> :sometimes
        end

      _ ->
        if MapSet.member?(ctx.replaced, signature), do: :sometimes, else: :always
    end
  end

  # The names and descriptors of the methods that classes of the application
  # below a type of Spring Data have code for.
  defp replaced(java) do
    types =
      for {_key, class} <- java.classes,
          class.attributes["kind"] != "interface",
          above = Classes.hierarchy(java, class),
          Enum.any?(above, &repository?/1),
          type <- above,
          uniq: true,
          do: type

    for type <- types,
        method <- Java.methods(java, type),
        "abstract" not in access_of(method) and not is_map_key(method.attributes, "inherited"),
        into: MapSet.new(),
        do: method.key |> String.split("#", parts: 2) |> List.last()
  end

  defp repository?(%{attributes: a}) do
    [a["super"] | a["interfaces"] || []]
    |> Enum.any?(&(is_binary(&1) and String.starts_with?(&1, "org.springframework.data.")))
  end

  defp parameter(ctx, class, {:field, name}) do
    case Java.fields(ctx.java, ctx.java.types[class])[name] do
      %{"generic_type" => type} when is_binary(type) -> ctx.entity_of.(type)
      _ -> nil
    end
  end

  defp parameter(_ctx, _class, _on), do: nil

  # What a method does through others of its object (`update(e)` calls
  # `save(e)`), with the node that surely does it. An access whose entity
  # the method's class knows is the method's own, unless it is a bridge.
  defp called(ctx, method, passed, object, known, left) do
    class = class_of(method)

    method
    |> sites(Map.get(ctx.calls, method.key, []))
    |> Enum.filter(&(&1.owner == class or itself?(ctx, class, &1)))
    |> Enum.flat_map_reduce(known, fn site, known ->
      {effects, known} = effects_of(ctx, site, object, known, left - 1)

      at = if itself?(ctx, class, site), do: site.at

      found =
        for {{_type, base} = access, {sure?, hows}} <- Enum.sort(effects),
            how <- hows,
            bridge?(method) or entity(ctx, base, class, %{}, how) == nil,
            do: {access, sure? && at, handed_on(how, passed, site)}

      {found, known}
    end)
  end

  defp handed_on(how, passed, site) do
    given = handed(passed, site.at, site.from, how.given)
    %{how | given: given, returned?: how.returned? and returns?(passed, site.at)}
  end

  # The parameter of a method that a call in it hands on, unless the method
  # may change the object, also as what the call returns.
  defp handed(passed, at, from, %{"parameter" => i}) when at != nil do
    with %{"parameter" => _} = parameter <- Unchanged.origin(Enum.at(from, i), passed.nodes),
         true <- Unchanged.at?(passed, parameter, at),
         true <- Unchanged.at?(passed, %{"node" => at}, at),
         do: parameter,
         else: (_ -> nil)
  end

  defp handed(_passed, _at, _from, _given), do: nil

  # Whether all that a method returns is the result of a node, unchanged.
  defp returns?(_passed, nil), do: false

  defp returns?(passed, at) do
    result = %{"node" => at}
    passed.returned == [result] and Unchanged.at?(passed, result, at)
  end

  defp nodes(method),
    do: List.to_tuple(get_in(method.attributes, ["control_flow", "nodes"]) || [])

  defp class_of(method), do: method.key |> String.split("#", parts: 2) |> hd()
  defp access_of(method), do: method.attributes["access"] || []

  # javac adds it to a class whose method narrows the types of the one it
  # overrides; it only calls that method.
  defp bridge?(method), do: "bridge" in access_of(method)

  # What the caller at `site` reads and writes, by type and table: whether
  # surely, and how.
  defp tables(ctx, effects, class, bound, site) do
    for {{type, base}, {sure?, hows}} <- effects,
        how <- hows,
        entity = entity(ctx, base, class, bound, how),
        entity != nil,
        made = made(entity, how, site),
        table <- ctx.entities[entity],
        reduce: %{} do
      acc ->
        Map.update(acc, {type, table}, {sure?, [made]}, fn {s, m} -> {s or sure?, [made | m]} end)
    end
  end

  defp made(entity, how, site) do
    %{
      entity: entity,
      call: how.call,
      given: if(how.given, do: Enum.at(site.from, how.given["parameter"])),
      returned?: how.returned?,
      exact?: how.parameter != nil
    }
  end

  # The entity that `class` binds a type parameter of the generic class `base`
  # to: the one that is known to be it, else the first that is an entity.
  defp entity(ctx, base, class, bound, how) do
    with {c, bound} <- Enum.find(classes(ctx, class, bound), fn {c, _} -> c.key == base end) do
      parameters = List.wrap(how.parameter || c.attributes["type_parameters"])
      Enum.find_value(parameters, &(is_map_key(ctx.entities, bound[&1]) && bound[&1]))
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
