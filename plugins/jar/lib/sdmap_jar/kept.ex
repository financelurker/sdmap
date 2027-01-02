# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Kept do
  @moduledoc """
  The code of a source that its code keeps to call it later through a
  library type: lambdas, method references to methods of the source, and
  objects of its classes.

  `handlers.get(key).accept(event)` names `Consumer.accept`, not the
  lambda that `handlers.put(key, this::first)` puts there, nor the
  `accept` of the `new Audit()` that `handlers.put(key, new Audit())`
  does. The control flows of the methods tell what a field of an object, or
  a static one, gets:

    * a write of the field stores it, or
    * a call that adds to the collection in the field (`add`, `put`, …)
      gets it as an argument;
    * in both, it may be in a collection that the JDK makes of its
      arguments (`Map.of("a", new Audit())`), and a parameter of the
      method stands for each one that a caller passes for it
      (`new Adapter(handler::on)`, the constant of an enum), also over other
      methods, an interface or what a super class has: `bus.add(this)` with
      `void add(Runnable r) { keep(r); }`.

  A call on a field, or on what calls on it give (`get(key)`,
  `iterator().next()`), reaches what is there and implements the method it
  names, and so does one on the result of a method that returns the field
  or an object that it creates (`called/3`), or in a lambda that gets it:
  `for (Runnable r : tasks) pool.execute(() -> r.run())`. What an array has at
  an index and the elements of a list of an interface of the source that
  Spring injects are not followed, nor whether something is taken out again.

  What Spring puts into a field or a parameter (`SdmapJar.Injected`) comes there as if
  the code stored or passed it: what a `@Bean` method returns, lambdas too, or an
  object of the class of the bean. So does what `context.getBean("name")` gives.

  An object of a library may keep code of the source as well:
  `new Thread(this::work)`, `ThreadLocal.withInitial(() -> load())` or
  `changes.addPropertyChangeListener(new Audit())`. If it is in a field,
  that field has the code as `:held`: a call on the object may run it
  (`held/3`), and nothing tells which one does. If the field is one of the object that
  registers (`changes.addPropertyChangeListener(this)`), only code of its class, of those
  that extend it and of those above can reach it there.

  The parameters that a method calls (`parameter_calls/3`), or passes on to
  a library, tell what a caller runs that passes an object there.
  """

  alias SdmapJar.{Injected, Keyed}
  alias SdmapJavaArchive.{Descriptor, Hierarchy, Later, Passed}

  @typedoc """
  What is kept: a lambda by the name and descriptor of the interface
  method it implements, with its code, or an object by its class, and
  whether it is the value itself or an element of it, or the code that an
  object of a library holds, or `:other` for what the code passes there and does not
  tell.
  """
  @type entry ::
          {:lambda, String.t(), Hierarchy.ref()}
          | {:object, String.t(), :itself | :element | {:held, String.t()}}
          | {:held, Hierarchy.ref()}
          | :other

  @typedoc """
  The entries in each field, by class and field name; what the methods
  return, by key: objects and fields; what a method does with its
  parameters (`t:use/0`), by key and index; and what Spring passes for these
  (`injected`), and the beans by name (`named`); the classes of the fields
  (`declared`), and those of tasks (`tasks`), by name and by the fields. What fields keep
  under which key (`keyed`), what methods always give (`constants`), and what is there by
  key where all keys are known (`picks`), as `SdmapJar.Keyed` has them.
  """
  @type t :: %{
          fields: %{{String.t(), String.t() | {:below, String.t()}} => [entry()]},
          returns: %{String.t() => [entry() | {:field, {String.t(), String.t()}}]},
          parameters: %{{String.t(), non_neg_integer()} => [use()]},
          injected: %{{String.t(), non_neg_integer()} => [entry()]},
          named: %{String.t() => [entry()]},
          on_parameters: tuple(),
          declared: [{{String.t(), String.t()}, [String.t()]}],
          tasks: %{(String.t() | {String.t(), String.t()}) => [String.t()]},
          keyed: %{{String.t(), String.t()} => [Keyed.entry()]},
          constants: %{String.t() => map()},
          picks: %{{String.t(), String.t()} => %{map() => entry()}}
        }

  @typedoc """
  What a method does with a parameter: it calls a method of a library type
  (name and descriptor), or it passes it on to a library, as a value of a type.
  """
  @type use :: String.t() | {:given, String.t()}

  @typedoc "Where a call is made: what is kept, the class, and the nodes of the method."
  @type place :: %{
          :kept => t(),
          :self => Hierarchy.ref(),
          :nodes => tuple(),
          :hierarchy => Hierarchy.t(),
          optional(atom()) => term()
        }

  @adders ~w(add addAll addFirst addLast offer push put putAll putIfAbsent set)
  # Calls by whose names an object of a library takes code to run it later.
  @registers ~r/^(add|bind|install|listen|on|register|set|subscribe|with)(?![a-z])/
  @collections ~w(java.lang.Iterable java.util.Collection java.util.List java.util.Set
                  java.util.Queue java.util.Deque)
  # What code of a library calls on the elements of a collection to run them.
  @to_run ["run()V", "call()Ljava/lang/Object;", "get()Ljava/lang/Object;"]
  @max_depth 4

  @doc """
  What the methods of `classes` keep, return and call, with the parameters that
  they pass on (see `SdmapJavaArchive.Passed.passing/1`), which method overrides
  which (`SdmapJavaArchive.Hierarchy.overrides/1`), and what Spring injects.
  """
  @spec read(
          [map()],
          Hierarchy.t(),
          [{Passed.parameter(), Passed.parameter()}],
          [Hierarchy.overriding()],
          Injected.t()
        ) :: t()
  def read(classes, hierarchy, passing, overriding, injected) do
    own = MapSet.new(classes, & &1.name)
    known = %{leaves: leaves(classes), hierarchy: hierarchy, fields: declaring(classes)}

    facts =
      for c <- classes,
          m <- c.methods,
          fact <- facts(c, m, known) ++ parameters(c.name, m, own),
          do: fact

    grouped = Enum.group_by(facts, &elem(&1, 0), &Tuple.delete_at(&1, 0))
    stores = by_key(grouped[:stores])
    beans = beans(classes, hierarchy, injected)
    captures = captures(classes)
    given = arriving(beans.(injected.parameters), passing, captures)
    direct = grouped[:kept] || []

    way =
      way(stores, passing, held_captures(captures, direct), Passed.called(hierarchy, overriding))

    arrived = &arrived(Passed.arriving(&1, way), stores, hierarchy)

    {in_lambdas, in_fields} = arrived.(given ++ (grouped[:passed] || []))
    on_parameters = {grouped[:calls] || [], grouped[:given] || [], passing}
    fields = direct ++ in_fields ++ beans.(injected.fields)

    declared = declared_fields(classes)

    kept = %{
      fields: by_key(fields),
      returns: by_key(grouped[:returns]),
      injected: by_key(given ++ in_lambdas),
      named: by_key(beans.(injected.named)),
      parameters: uses(on_parameters, own),
      on_parameters: on_parameters,
      declared: declared,
      tasks: tasks(declared, hierarchy),
      keyed: %{},
      constants: %{},
      picks: %{}
    }

    # The same for what the methods take from the fields known now.
    taken =
      classes |> taken(kept, known, way) |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))

    captured = arriving(taken[:captured] || [], passing, captures)
    {later, more} = arrived.(taken[:passed] || [])

    keyed = Keyed.joined(grouped)

    with_picks(
      %{
        kept
        | fields: by_key(fields ++ more),
          injected: by_key(given ++ in_lambdas ++ captured ++ later),
          keyed: by_key(keyed ++ in_maps(injected.keyed, beans)),
          constants: Map.new(grouped[:constant] || [])
      },
      hierarchy
    )
  end

  # The beans in the maps that Spring injects, by their names as constants.
  defp in_maps(keyed, beans) do
    places = for {field, all} <- keyed, {name, one} <- all, do: {{field, name}, [one]}

    for {{field, name}, entry} <- beans.(places),
        do: {field, {%{"constant" => inspect(name)}, element(entry)}}
  end

  defp with_picks(kept, hierarchy),
    do: %{kept | picks: Keyed.known(kept.keyed, kept.fields, kept.constants, hierarchy)}

  # A lambda that a field keeps runs with what the method that makes it got.
  defp held_captures(captures, kept) do
    lambdas = for {_field, {:lambda, _, to}} <- kept, into: MapSet.new(), do: key(to)
    for {_from, {key, _at}} = capture <- captures, key in lambdas, do: capture
  end

  # The way of what methods pass to the fields and lambdas that keep it.
  defp way(stores, passing, held, called) do
    ends = Map.keys(stores) ++ Enum.map(held, &elem(&1, 1))
    Passed.way(passing ++ for({from, to} <- held, do: {to, from}), called, ends)
  end

  # What arrives at the parameters of lambdas, and in the fields that parameters go to.
  defp arrived(found, stores, hierarchy) do
    {in_fields, in_lambdas} = Enum.split_with(found, &is_map_key(stores, elem(&1, 0)))

    kept =
      for {at, entry} <- in_fields,
          {field, how} <- stores[at],
          entry <- as(entry, how),
          field <- kept_at(field, how, entry, hierarchy),
          do: {field, entry}

    {in_lambdas, kept}
  end

  # An object in a field of its own is met there only by code of its class, of one that
  # extends it, and of the classes above: these have it `:below`. So an object of one of
  # many classes that share the field is no answer for the others.
  defp kept_at({declaring, name} = field, {:own, _type}, {:object, class, _how}, hierarchy) do
    above = Hierarchy.super_classes(hierarchy, class)

    if declaring in above do
      up = Enum.take_while(above, &(&1 != declaring))
      [{class, name}, {declaring, {:below, name}} | Enum.map(up, &{&1, {:below, name}})]
    else
      [field]
    end
  end

  defp kept_at(field, _how, _entry, _hierarchy), do: [field]

  # What the methods take from fields and pass to another method, or a lambda gets of
  # it: `for (Runnable task : tasks) pool.execute(() -> task.run())`.
  defp taken(classes, kept, known, way) do
    for c <- classes,
        %{control_flow: %{"nodes" => nodes}} = m <- c.methods,
        [_ | _] = values <- [Enum.flat_map(nodes, &handing(&1, way))],
        place =
          Map.merge(within(c, m, nodes, known), %{
            kept: kept,
            self: {c.name, m.name, m.descriptor}
          }),
        {kind, at, value} <- values,
        entry <- taken_entries(kind, value, place),
        do: {kind, at, itself(entry)}
  end

  # The values that a node hands on to a lambda, or to a parameter on the way to a field.
  defp handing(%{"method" => key, "from" => [_ | _] = from} = node, way) when is_binary(key) do
    lambda? = is_map_key(node, "lambda")

    for {value, at} <- Enum.with_index(if(lambda?, do: without_this(from), else: from)),
        not match?(%{"parameter" => _}, value),
        lambda? or Passed.leads?(way, {key, at}),
        do: {if(lambda?, do: :captured, else: :passed), {key, at}, value}
  end

  defp handing(_node, _way), do: []

  # Nothing tells what the code passes, unless it is `null` or made there.
  defp taken_entries(kind, value, place) do
    found = entries(value, place, :itself, @max_depth)

    if kind == :captured or found != [] or value == %{"constant" => "null"} or
         itself_or_made(value, place) != [],
       do: found,
       else: [:other]
  end

  defp itself({:object, class, :element}), do: {:object, class, :itself}
  defp itself(entry), do: entry

  # What the beans that arrive at places are.
  defp beans(classes, hierarchy, injected) do
    sources =
      for {part, places} <- injected,
          {_at, sources} <- places,
          source <- sources,
          do: if(part == :keyed, do: elem(source, 1), else: source)

    keys = for {key, _how} <- sources, into: MapSet.new(), do: key

    by_name = if MapSet.size(keys) == 0, do: %{}, else: Map.new(classes, &{&1.name, &1})
    made = Map.new(keys, &{&1, returned_by(&1, by_name, hierarchy, @max_depth)})

    fn places ->
      for {at, sources} <- places,
          {key, how} <- sources,
          entry <- made[key],
          do: {at, if(how == :element, do: element(entry), else: entry)}
    end
  end

  # What the method with the key returns, or one that it returns the result of; for a
  # class an object of it.
  defp returned_by(key, by_name, _hierarchy, _depth) when is_map_key(by_name, key),
    do: [{:object, key, :itself}]

  defp returned_by(key, by_name, hierarchy, depth) do
    for %{name: class, methods: methods} <- [by_name[class(key)]],
        %{control_flow: %{"nodes" => nodes}} = m <- methods,
        key == "#{class}##{m.name}#{m.descriptor}",
        ctx = context(class, m, nodes, hierarchy),
        %{"kind" => "return", "value" => value} <- nodes,
        entry <- made(value, ctx, @max_depth) ++ result(value, ctx, by_name, depth),
        uniq: true,
        do: entry
  end

  defp result(%{"node" => i}, ctx, by_name, depth) when depth > 0 do
    case elem(ctx.nodes, i) do
      %{"kind" => "call", "method" => key} = node
      when is_binary(key) and not is_map_key(node, "lambda") ->
        if is_map_key(by_name, class(key)),
          do: returned_by(key, by_name, ctx.hierarchy, depth - 1),
          else: []

      _ ->
        []
    end
  end

  defp result(_value, _ctx, _by_name, _depth), do: []

  # What Spring passes for the parameters, also of those that the methods pass them to,
  # and of the lambdas that capture them.
  defp arriving([], _passing, _captures), do: []

  defp arriving(given, passing, captures) do
    given
    |> Passed.on(captures ++ for({to, from} <- passing, do: {from, to}))
    |> Enum.to_list()
  end

  # Each parameter of a method with the one of a lambda that captures it.
  defp captures(classes) do
    for c <- classes,
        %{control_flow: %{"nodes" => nodes}} = m <- c.methods,
        %{"lambda" => true, "method" => key, "from" => from} <- nodes,
        {%{"parameter" => n}, at} <- from |> without_this() |> Enum.with_index(),
        do: {{"#{c.name}##{m.name}#{m.descriptor}", n}, {key, at}}
  end

  defp declaring(classes),
    do: for(c <- classes, f <- c.fields, into: MapSet.new(), do: {c.name, f.name})

  # The field by the class that declares it, which code below it may name by its own.
  defp declared({class, name} = field, %{fields: fields, hierarchy: hierarchy}) do
    [class | Hierarchy.super_classes(hierarchy, class)]
    |> Enum.find_value(field, &if({&1, name} in fields, do: {&1, name}))
  end

  # Fields and parameters of a class of the source that no other extends hold an
  # object of it.
  defp leaves(classes) do
    extended = MapSet.new(classes, & &1.super)

    for %{name: name, kind: "class"} <- classes,
        name not in extended,
        into: MapSet.new(),
        do: name
  end

  # The fields declared with a class that no known library has.
  defp declared_fields(classes) do
    for %{name: class, fields: fields} <- classes,
        field <- fields,
        type = own_class(field.descriptor),
        do: {{class, field.name}, [type]}
  end

  @doc "The class of a descriptor, `nil` for a primitive, an array and a type of the JDK."
  @spec own_class(String.t()) :: String.t() | nil
  def own_class("Ljava" <> _), do: nil
  def own_class("L" <> _ = descriptor), do: class_name(descriptor)
  def own_class(_descriptor), do: nil

  # The classes that no other extends with the code of a task, `run()` or `call()`: what a
  # field or parameter declared with one holds is known without what puts it there.
  defp tasks(declared, hierarchy) do
    extended = for {_, class} <- hierarchy.classes, into: MapSet.new(), do: class.super

    tasks =
      for {name, %{kind: "class"}} <- hierarchy.classes,
          name not in extended,
          Enum.any?(["run()V", "call()Ljava/lang/Object;"], &(method(hierarchy, name, &1) != [])),
          into: %{},
          do: {name, [name]}

    for {field, [type]} <- declared, is_map_key(tasks, type), into: tasks, do: {field, [type]}
  end

  defp class_name(descriptor) do
    descriptor
    |> String.trim_leading("L")
    |> String.trim_trailing(";")
    |> String.replace("/", ".")
  end

  # The object of a lambda is none of its parameters.
  defp without_this([%{"this" => true} | from]), do: from
  defp without_this(from), do: List.wrap(from)

  # What the methods do with their parameters, those of the classes `own` with
  # the methods that they pass them to.
  defp uses({calls, given, passing}, own) do
    calls = for {at, {type, signature}} <- calls, type not in own, do: {at, signature}
    given = for {at, {class, type}} <- given, class not in own, do: {at, {:given, type}}
    by_key(calls ++ Enum.to_list(Passed.on(given, passing)))
  end

  @doc """
  What several sources keep, together: a parameter that a method passes to one of
  another source is followed there. `names` are the classes of all of them, which the
  hierarchy knows.
  """
  @spec merge([t()], MapSet.t(String.t()), Hierarchy.t()) :: t()
  def merge(all, names, hierarchy) do
    join = fn part ->
      by_key(for kept <- all, {at, found} <- kept[part], one <- found, do: {at, one})
    end

    declared = Enum.flat_map(all, & &1.declared)

    on_parameters =
      List.to_tuple(for i <- 0..2, do: Enum.flat_map(all, &elem(&1.on_parameters, i)))

    kept = %{
      fields: join.(:fields),
      returns: join.(:returns),
      injected: join.(:injected),
      named: join.(:named),
      parameters: uses(on_parameters, names),
      on_parameters: on_parameters,
      declared: declared,
      tasks: tasks(declared, hierarchy),
      keyed: join.(:keyed),
      constants: all |> Enum.map(& &1.constants) |> Enum.reduce(%{}, &Map.merge/2),
      picks: %{}
    }

    with_picks(kept, hierarchy)
  end

  @doc """
  The fields that keep, and the keys of the methods that return, an object of one
  of the `classes`.
  """
  @spec giving(t(), MapSet.t(String.t())) :: MapSet.t({String.t(), String.t()} | String.t())
  def giving(kept, classes) do
    fields = giving(kept.fields, fn _field -> false end, classes)
    returns = giving(kept.returns, &(&1 in fields), classes)
    tasks = for {at, [class]} <- kept.tasks, class in classes, into: fields, do: at
    MapSet.union(tasks, returns)
  end

  defp giving(given, field?, classes) do
    for {at, entries} <- given,
        Enum.any?(entries, fn
          {:object, class, _how} -> class in classes
          {:field, field} -> field?.(field)
          _ -> false
        end),
        into: MapSet.new(),
        do: read_as(at)
  end

  defp read_as({class, {:below, name}}), do: {class, name}
  defp read_as(at), do: at

  defp by_key(pairs) do
    (pairs || [])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The kept code that a call of the method `ref` on the value `on` reaches,
  made at `place`, or one on the elements of `on`.
  """
  @spec called(
          place(),
          map() | nil,
          {String.t() | nil, String.t(), String.t()},
          :itself | :element
        ) :: [Hierarchy.ref()]
  def called(place, on, ref, how \\ :itself) do
    for entry <- entries(on, place, how, @max_depth),
        target <- target(entry, ref, place),
        uniq: true,
        do: target
  end

  @doc """
  What tells which entry of a field the value `on` is, and the entries there by key, or nil:
  `jobs.get(name)`, and the field of a constant of an enum, also by its getter.
  """
  @spec picks(place(), map() | nil) :: Keyed.picks() | nil
  def picks(%{kept: %{picks: picks}} = place, on) when picks != %{} do
    with {{_class, _name} = field, told} <- got(on, place) || looked_up(on, place),
         %{^field => entries} <- picks,
         do: {told, entries},
         else: (_ -> nil)
  end

  def picks(_place, _on), do: nil

  # `Step.OPEN.action()`, whose method returns the field.
  defp got(%{"node" => i}, place) when i < tuple_size(place.nodes) do
    with %{"kind" => "call", "method" => method, "on" => object} = node
         when not is_map_key(node, "dispatch") <- elem(place.nodes, i),
         [{:field, {_class, name} = field}] <- place.kept.returns[method],
         {_, told} <- Keyed.lookup(%{"field" => name, "of" => object}, place.nodes),
         do: {field, told},
         else: (_ -> nil)
  end

  defp got(_on, _place), do: nil

  defp looked_up(on, place) do
    with {field, told} <- Keyed.lookup(on, place.nodes),
         at when at != nil <- Enum.find(fields_of(field, place), &place.kept.picks[&1]),
         do: {at, told},
         else: (_ -> nil)
  end

  # The field that a value is, also as the classes above inherit it.
  defp fields_of(%{"field" => name, "of" => %{"this" => true}} = value, place) do
    class = value["in"] || elem(place.self, 0)
    for class <- [class | Hierarchy.super_classes(place.hierarchy, class)], do: {class, name}
  end

  defp fields_of(%{"static" => field}, _place), do: [static(field)]

  defp fields_of(%{"field" => name}, place) do
    for %{"kind" => "read", "field" => ^name, "class" => class} <- Tuple.to_list(place.nodes),
        uniq: true,
        do: {class, name}
  end

  defp fields_of(_value, _place), do: []

  @doc "The code that a call of `ref` on a kept entry runs."
  @spec code(place(), entry(), {String.t() | nil, String.t(), String.t()}) :: [Hierarchy.ref()]
  def code(place, entry, ref), do: target(entry, ref, place)

  @doc "The class of a kept object, or the method of a lambda."
  @spec object(entry()) :: String.t() | nil
  def object({:object, class, _how}), do: class
  def object({:lambda, _signature, target}), do: key(target)
  def object(_entry), do: nil

  @doc "Whether the value `on` may be something else than the code kept there, too."
  @spec other?(place(), map() | nil) :: boolean()
  def other?(place, on), do: :other in entries(on, place, :itself, @max_depth)

  @doc """
  The code that a call of a library on the value `on` may run, as the
  object in it holds it, or as the class of the object overrides what the
  library calls (`as` is the type that declares the method called).
  """
  @spec held(place(), map() | nil, String.t()) :: [Hierarchy.ref()]
  def held(place, on, as) do
    for entry <- entries(on, place, :itself, @max_depth),
        target <- held_code(entry, as, place.hierarchy),
        uniq: true,
        do: target
  end

  defp held_code({:held, target}, _as, _hierarchy), do: [target]

  # What a library calls on an object of a class that extends its own: the
  # methods that are there to be overridden, and `run`.
  defp held_code({:object, class, :itself}, as, hierarchy) do
    for {_, name, _} = target <- Hierarchy.handed(hierarchy, class, as),
        name == "run" or Hierarchy.protected?(hierarchy, target),
        do: target
  end

  # An object that the object of a library got as a value of a type.
  defp held_code({:object, class, {:held, type}}, _as, hierarchy),
    do: Hierarchy.handed(hierarchy, class, type)

  defp held_code(_entry, _as, _hierarchy), do: []

  @doc """
  The code in `value`, a field or a collection, that a call gets as a
  parameter of the library type `as`: the lambdas and objects there, and of
  a collection only its elements that are there to be run.
  """
  @spec given(place(), map() | nil, String.t()) :: [Hierarchy.ref()]
  def given(place, value, as) do
    how = if as in @collections, do: :element, else: :itself
    ctx = Map.put_new(place, :lambdas, %{})
    local = if how == :element, do: elements(value, ctx, @max_depth), else: []

    for entry <- entries(value, place, how, @max_depth) ++ local,
        target <- given_code(entry, as, place.hierarchy),
        uniq: true,
        do: target
  end

  defp given_code({:lambda, _signature, target}, _as, _hierarchy), do: [target]

  defp given_code({:object, class, :itself}, as, hierarchy),
    do: Hierarchy.handed(hierarchy, class, as)

  defp given_code({:object, class, :element}, _as, hierarchy),
    do: Enum.flat_map(@to_run, &method(hierarchy, class, &1))

  defp given_code(:other, _as, _hierarchy), do: []
  defp given_code({:held, _target}, _as, _hierarchy), do: []
  defp given_code({:object, _class, {:held, _type}}, _as, _hierarchy), do: []

  # The objects that a method puts into a collection of its own.
  defp elements(%{"node" => i} = value, ctx, depth)
       when depth > 0 and i < tuple_size(ctx.nodes) do
    added =
      for {%{"on" => ^value, "method" => key, "from" => from}, at} <-
            ctx.nodes |> Tuple.to_list() |> Enum.with_index(),
          name(key) in @adders and ctx.lasting[at] != :gone,
          given <- from,
          entry <- made(given, ctx, depth - 1),
          do: element(entry)

    added ++ made_elements(elem(ctx.nodes, i), ctx, depth)
  end

  defp elements(_value, _ctx, _depth), do: []

  # `Stream.of("a").map(Job::new).toList()` and `List.of(new Job())`.
  defp made_elements(%{"method" => "java.util.stream." <> _, "on" => on} = node, ctx, depth) do
    new =
      for %{"node" => i} <- List.wrap(node["from"]),
          %{"constructor" => true, "method" => key} <- [elem(ctx.nodes, i)],
          do: {:object, class(key), :element}

    if new == [], do: elements(on, ctx, depth - 1), else: new
  end

  defp made_elements(%{"method" => "java.util." <> _, "from" => from} = node, ctx, depth)
       when not is_map_key(node, "on"),
       do: from |> Enum.flat_map(&made(&1, ctx, depth - 1)) |> Enum.map(&element/1)

  defp made_elements(_node, _ctx, _depth), do: []

  @doc "Whether the code of a method is not in the source."
  @spec outside?(Hierarchy.t(), Hierarchy.ref()) :: boolean()
  def outside?(hierarchy, ref) do
    case Hierarchy.resolve(hierarchy, ref) do
      {:ok, target} -> Hierarchy.inherited(hierarchy, target) != nil
      {:ambiguous, _candidates} -> false
      _ -> true
    end
  end

  @doc """
  The methods of library types, by name and descriptor, that the method
  `key` calls on its parameter `index`.
  """
  @spec parameter_calls(t(), String.t(), non_neg_integer()) :: [String.t()]
  def parameter_calls(kept, key, index),
    do:
      for(signature when is_binary(signature) <- parameter_uses(kept, key, index), do: signature)

  @doc "What the method `key` does with its parameter `index`."
  @spec parameter_uses(t(), String.t(), non_neg_integer()) :: [use()]
  def parameter_uses(kept, key, index), do: Map.get(kept.parameters, {key, index}, [])

  @doc "The method of an object of `class` that has the name and descriptor, if the source has its code."
  @spec method(Hierarchy.t(), String.t(), String.t()) :: [Hierarchy.ref()]
  def method(hierarchy, class, signature) do
    [name, rest] = String.split(signature, "(", parts: 2)

    with {:ok, target} <- Hierarchy.resolve(hierarchy, {class, name, "(" <> rest}),
         nil <- Hierarchy.inherited(hierarchy, target) do
      [target]
    else
      _ -> []
    end
  end

  defp target({:lambda, signature, target}, {_, name, descriptor}, _place),
    do: if(signature == name <> descriptor, do: [target], else: [])

  defp target(:other, _ref, _place), do: []
  defp target({:held, _target}, _ref, _place), do: []
  defp target({:object, _class, {:held, _type}}, _ref, _place), do: []

  defp target({:object, class, _how}, {_, name, descriptor}, place),
    do: method(place.hierarchy, class, name <> descriptor)

  # What a value may be, or hold: a field, what a method of the source
  # returns, or, of its elements, what other calls on such a value give.
  defp entries(%{"field" => field, "of" => %{"this" => true}} = value, place, how, _depth),
    do: in_fields(place, {value["in"] || elem(place.self, 0), field}, how)

  defp entries(%{"static" => field}, place, how, _depth),
    do: in_field(place.kept, static(field), how)

  # A field of another object: its read names the class.
  defp entries(%{"field" => field}, place, how, _depth) do
    for %{"kind" => "read", "field" => ^field, "class" => class} <- Tuple.to_list(place.nodes),
        entry <- in_fields(place, {class, field}, how),
        uniq: true,
        do: entry
  end

  defp entries(%{"parameter" => n}, %{self: {class, name, descriptor}} = place, how, _depth) do
    place.kept.injected
    |> Map.get({"#{class}##{name}#{descriptor}", n}, [])
    |> Enum.filter(&how?(&1, how))
  end

  # What an array in a field holds.
  defp entries(%{"computed" => values}, place, _how, depth) when depth > 0,
    do: Enum.flat_map(values, &entries(&1, place, :element, depth - 1))

  defp entries(%{"node" => i}, %{nodes: nodes} = place, how, depth)
       when depth > 0 and i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"method" => "org.springframework." <> rest, "from" => [%{"constant" => name} | _]} ->
        if rest =~ ~r/#getBean\(Ljava\/lang\/String;/,
          do: Map.get(place.kept.named, String.trim(name, "\""), []),
          else: []

      %{"kind" => "call", "method" => key} = call when not is_map_key(call, "lambda") ->
        case place.kept.returns[key] do
          nil -> entries(call["on"], place, :element, depth - 1)
          returned -> Enum.flat_map(returned, &returned(&1, place.kept, how))
        end

      _ ->
        []
    end
  end

  defp entries(_value, _place, _how, _depth), do: []

  defp returned({:field, field}, kept, how), do: in_field(kept, field, how)
  defp returned(entry, _kept, how), do: if(how?(entry, how), do: [entry], else: [])

  # A field that the class has, or inherits.
  defp in_fields(place, {class, name} = field, how) do
    above =
      for class <- Hierarchy.super_classes(place.hierarchy, class),
          entry <- there(place.kept, {class, name}, how),
          do: entry

    in_field(place.kept, field, how) ++ above
  end

  defp in_field(kept, {class, name} = field, how),
    do: there(kept, field, how) ++ there(kept, {class, {:below, name}}, how)

  defp there(kept, at, how), do: kept.fields |> Map.get(at, []) |> Enum.filter(&how?(&1, how))

  # A call on a collection reaches none of its elements.
  defp how?({:object, _class, {:held, _type}}, _asked), do: true
  defp how?({:object, _class, how}, asked), do: how == asked
  defp how?(_lambda, _asked), do: true

  # What the nodes of a method tell: what a field keeps, a parameter that
  # the method stores in a field, what it passes to a method, what it
  # returns, and what it calls on a parameter.
  defp facts(class, %{control_flow: %{"nodes" => nodes} = flow} = method, known) do
    ctx = within(class, method, nodes, known)
    static = for w <- flow["static_writes"] || [], do: Map.put(w, "kind", "write")
    made = &itself_or_made(&1, ctx)
    field = &if(at = field(&1, ctx), do: declared(at, ctx))

    Keyed.returned(ctx.own, nodes) ++
      Keyed.facts(nodes, static, ctx.own, made, field) ++
      Enum.flat_map(nodes ++ static, &fact(&1, ctx))
  end

  defp facts(_class, _method, _known), do: []

  defp within(class, method, nodes, known) do
    class.name
    |> context(method, nodes, known.hierarchy)
    |> Map.merge(%{declared: declared(class, method, known.leaves), fields: known.fields})
  end

  # The classes in `leaves` that the fields of the class and the parameters of the
  # method are declared with.
  defp declared(class, method, leaves) do
    fields = for f <- class.fields, do: {f.name, f.descriptor}

    parameters =
      case Descriptor.method(method.descriptor) do
        {:ok, {types, _returns}} ->
          types |> Enum.with_index() |> Enum.map(fn {t, n} -> {n, t} end)

        :error ->
          []
      end

    for {at, type} <- fields ++ parameters,
        name = class_name(type),
        name in leaves,
        into: %{},
        do: {at, name}
  end

  defp context(class, method, nodes, hierarchy) do
    lambdas =
      for {{c, n, d} = code, {_, name, descriptor}} <- method.lambdas,
          {:ok, target} <- [Hierarchy.resolve(hierarchy, code)],
          do: {"#{c}##{n}#{d}", {:lambda, name <> descriptor, target}}

    %{
      nodes: List.to_tuple(nodes),
      reads: reads(nodes),
      class: class,
      own: "#{class}##{method.name}#{method.descriptor}",
      lambdas: Enum.group_by(lambdas, &elem(&1, 0), &elem(&1, 1)),
      hierarchy: hierarchy
    }
  end

  # The class of each field that a method reads of another object.
  defp reads(nodes) do
    for %{"kind" => "read", "field" => field, "class" => class, "of" => of} <- nodes,
        of != %{"this" => true},
        reduce: %{} do
      reads -> Map.update(reads, field, %{of => class}, &Map.put(&1, of, class))
    end
  end

  defp fact(%{"kind" => "write", "class" => class, "field" => field, "value" => value}, ctx),
    do: stored(value, declared({class, field}, ctx), ctx)

  # A lambda that a method returns runs, for the map, where it is made.
  defp fact(%{"kind" => "return", "value" => value}, ctx) do
    for(
      field when field != nil <- [field(value, ctx)],
      do: {:returns, ctx.own, {:field, declared(field, ctx)}}
    ) ++
      for {:object, _, _} = entry <- made(value, ctx, @max_depth), do: {:returns, ctx.own, entry}
  end

  defp fact(%{"method" => "java.util.Collections#addAll(" <> _, "from" => [to | from]}, ctx) do
    case based(to, ctx) do
      nil -> []
      field -> for fact <- Enum.flat_map(from, &stored(&1, field, ctx)), do: added(fact)
    end
  end

  defp fact(%{"method" => key, "from" => from} = node, ctx)
       when is_binary(key) and is_list(from) and not is_map_key(node, "lambda") do
    field = based(node["on"], ctx)

    # `bus.add(task)` of a class of the source is no collection, whatever the name says.
    if field != nil and (name(key) in @adders or name(key) =~ @registers) and library?(key, ctx) do
      given_to(field, node, ctx)
    else
      passed(node, ctx)
    end
  end

  defp fact(_node, _ctx), do: []

  # What a call adds to the collection in a field, or registers with the
  # object of a library there.
  defp given_to(field, %{"method" => key, "from" => from} = node, ctx) do
    if name(key) in @adders do
      # The key of a map is none of its elements.
      from =
        if name(key) in ["put", "putIfAbsent"], do: Enum.drop(from, length(from) - 1), else: from

      for fact <- Enum.flat_map(from, &stored(&1, field, ctx)), do: added(fact)
    else
      own = node["on"]["of"]

      for {value, type} <- typed(node),
          how = {if(value == own, do: :own, else: :held), type},
          fact <- registered(value, how, field, ctx),
          do: fact
    end
  end

  defp passed(%{"method" => key, "from" => from}, ctx) do
    for {value, n} <- Enum.with_index(from),
        entry <- itself_or_made(value, ctx),
        do: {:passed, {key, n}, entry}
  end

  # `bus.add(this)` passes an object of the class of the method.
  defp itself_or_made(%{"this" => true}, ctx), do: [{:object, ctx.class, :itself}]

  defp itself_or_made(value, ctx) do
    at =
      case value do
        %{"parameter" => n} -> n
        %{"field" => name, "of" => %{"this" => true}} -> name
        _ -> nil
      end

    case ctx.declared do
      %{^at => class} -> [{:object, class, :itself}]
      _ -> made(value, ctx, @max_depth)
    end
  end

  defp registered(%{"parameter" => n}, how, field, ctx),
    do: [{:stores, {ctx.own, n}, {field, how}}]

  defp registered(value, how, field, ctx) do
    for entry <- made(value, ctx, @max_depth),
        held <- as(entry, how),
        do: {:kept, field, held}
  end

  # A kept entry as a field has it: an element of it, or the code that the
  # object in it holds, which it got as a parameter of a type.
  defp as(entry, :itself), do: [entry]
  defp as(entry, :element), do: [element(entry)]
  defp as(entry, {:own, type}), do: as(entry, {:held, type})
  defp as({:lambda, _signature, target}, {:held, _type}), do: [{:held, target}]

  defp as({:object, class, :itself}, {:held, _type} = held),
    do: [{:object, class, held}]

  defp as(_entry, {:held, _type}), do: []

  # The arguments of a call with the types of the parameters.
  defp typed(%{"method" => key, "from" => from}) do
    [_class, rest] = String.split(key, "(", parts: 2)

    case Descriptor.method("(" <> rest) do
      {:ok, {types, _returns}} -> Enum.zip(from, types)
      :error -> []
    end
  end

  defp based(value, ctx) do
    with {_, _} = field <- base(value, ctx, @max_depth), do: declared(field, ctx)
  end

  # A call on the field, or on a collection in the collection of the field:
  # `lists.computeIfAbsent(key, k -> new ArrayList<>()).add(task)`.
  defp base(%{"node" => i}, ctx, depth) when depth > 0 and i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"kind" => "call", "method" => "java.util." <> _, "on" => on} -> base(on, ctx, depth - 1)
      _ -> nil
    end
  end

  defp base(value, ctx, _depth), do: field(value, ctx)

  defp library?(key, ctx) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, args] = String.split(rest, "(", parts: 2)
    outside?(ctx.hierarchy, {class, name, "(" <> args})
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"
  defp class(key), do: key |> String.split("#") |> hd()
  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)

  # The field that a value is: one of `this`, a static one, or one of another
  # object, whose read names the class.
  defp field(%{"field" => field, "of" => %{"this" => true}} = value, ctx),
    do: {value["in"] || ctx.class, field}

  defp field(%{"static" => field}, _ctx), do: static(field)

  defp field(%{"field" => field, "of" => of}, ctx) do
    case ctx.reads[field] do
      %{^of => class} -> {class, field}
      _ -> nil
    end
  end

  defp field(_value, _ctx), do: nil

  defp static(field), do: field |> String.split("#", parts: 2) |> List.to_tuple()

  # What a method calls on its parameters and gives a library. A call through
  # a type of the source is a call of its method already.
  defp parameters(class, %{control_flow: %{"nodes" => nodes}} = method, own) do
    self = "#{class}##{method.name}#{method.descriptor}"

    called =
      for %{"kind" => "call", "method" => key, "on" => %{"parameter" => n}} <- nodes,
          [type, signature] = String.split(key, "#", parts: 2),
          type not in own,
          do: {:calls, {self, n}, {type, signature}}

    given =
      for %{"kind" => kind, "method" => key, "from" => _} = node <- nodes,
          kind in ["call", "create"] and not is_map_key(node, "lambda"),
          {%{"parameter" => n}, type} <- typed(node),
          class(key) not in own and type != "java.lang.Object",
          do: {:given, {self, n}, {class(key), type}}

    called ++ given
  end

  defp parameters(_class, _method, _own), do: []

  defp added({:kept, field, entry}), do: {:kept, field, element(entry)}
  defp added({:stores, at, {field, _how}}), do: {:stores, at, {field, :element}}

  defp stored(%{"parameter" => n}, field, ctx), do: [{:stores, {ctx.own, n}, {field, :itself}}]

  defp stored(value, field, ctx),
    do: for(entry <- made(value, ctx, @max_depth), do: {:kept, field, entry})

  # The lambdas and objects that a value is, or holds as a collection that
  # the JDK makes of its arguments.
  defp made(%{"one_of" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))
  defp made(%{"computed" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))

  defp made(%{"node" => i}, ctx, depth) when depth > 0 and i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"lambda" => true, "method" => key} ->
        Map.get(ctx.lambdas, key, [])

      %{"method" => "java.util." <> _ = key, "from" => from} = node
      when not is_map_key(node, "on") ->
        if Later.keeper(key),
          do: holding(node, ctx, depth),
          else: from |> Enum.flat_map(&made(&1, ctx, depth - 1)) |> Enum.map(&element/1)

      %{"kind" => "create", "class" => class} = node ->
        [{:object, class, :itself} | holding(node, ctx, depth)]

      %{"kind" => "call"} = node ->
        holding(node, ctx, depth)

      _ ->
        []
    end
  end

  defp made(_value, _ctx, _depth), do: []

  # The code that an object of a library holds, which a constructor, a
  # static method (`ThreadLocal.withInitial(λ)`) or a method of a lambda
  # (`first.andThen(second)`) makes with it. A collection runs nothing.
  defp holding(%{"method" => key, "from" => [_ | _]} = node, ctx, depth) when is_binary(key) do
    on = if node["on"], do: made(node["on"], ctx, depth - 1), else: []

    if (node["on"] == nil or on != []) and not collection?(key) and library?(key, ctx) do
      given = for {value, type} <- typed(node), do: {made(value, ctx, depth - 1), type}

      for {entries, type} <- [{on, class(key)} | given],
          entry <- entries,
          held <- as(entry, {:held, type}),
          do: held
    else
      []
    end
  end

  defp holding(_node, _ctx, _depth), do: []

  defp collection?(key),
    do:
      class(key) =~
        ~r/^java\.util\.(concurrent\.)?[A-Za-z]*(Collections?|Deque|List|Map|Queue|Set)$/

  defp element({:object, _class, {:held, _type}} = held), do: held
  defp element({:object, class, _how}), do: {:object, class, :element}
  defp element(lambda), do: lambda
end
