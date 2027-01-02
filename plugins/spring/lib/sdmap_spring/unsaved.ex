# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Unsaved do
  @moduledoc """
  Accesses that no call asks for: JPA stores at the end of a transaction what
  the code changed in the entities that were loaded in it, and loads what an
  association holds when the code first needs it.

      @Transactional
      void pay(Long id) { orders.findById(id).orElseThrow().setStatus(PAID); }

  The method that has the entity gets a `writes` link to the table that stores
  the field, at the place of the change, with `deferred: transaction`,
  `lifecycle` (`update`, so `@PreUpdate` runs) and `operations`.
  `SdmapJavaFlow.Changes` finds the changes, in the methods of the
  entity and in others that the entity is given.

  An entity is one that JPA keeps track of if it comes from a method of a JPA
  repository without code of its own, from a query, or from `find`,
  `getReference`, `merge` and the like of the `EntityManager` or Hibernate's
  `Session`, or once it was given to `persist`. Setting a field that no
  column stores (`@Transient`) is no change. An element that is added
  to a collection of an entity writes the join table, and the table of
  the element if JPA cascades `persist` to it (only possible: the element may
  be stored already); one that is removed is deleted with `orphanRemoval`, and
  with it what its cascades remove (`SdmapSpring.Cascades`).

  Without a transaction, or in one that only reads (`readOnly`), nothing is
  written. A method runs in one if it is transactional and its proxy is
  passed, or if its callers run in one. If only some do, if the
  method detaches entities (`detach`, `clear`, `evict`), or if it always ends
  with an exception (a rollback), or if the code may roll the transaction back
  itself (`setRollbackOnly`), the write has `runs: possible`. If the code does so on every way,
  nothing is written. Nor is it where a method that the provider of JPA added to the class sets a
  field that it loads (`SdmapJavaArchive.Enhanced`).

  In an HTTP request, Spring Boot keeps the loaded entities until its end
  (`spring.jpa.open-in-view`, on by default). So the next transaction that
  writes stores the change as well, whatever it was begun for:

      Order order = orders.findById(id).orElseThrow();
      order.setStatus(PAID);
      tickets.save(new Ticket());

  Where the method that changes the entity makes such a call behind it, the write
  has `runs: possible`. Where only a caller makes it, behind the call that leads
  to the change, the caller has the write, at that call and with `runs: possible`.
  Callers further up store nothing more.

  A call that needs what a lazy association of an entity holds reads its tables:

      order.getLines().size();
      order.getCustomer().getName();

  The method that has the entity gets the `reads` at the call, with `via` and
  `lifecycle` (`load`), and those of what is loaded with it (`SdmapSpring.Fetches`).
  They are always possible: the objects may have been loaded before. An
  element added to a list whose elements have the key (`mappedBy`), the key of the
  object at the other end and its class need no loading.

  A change of an entity that is then given to `save`, `merge`, `remove`
  and the like on every way is part of the write of that call. Not looked at:
  whether the new value differs from the old one, and entities in fields of
  beans.
  """

  alias SdmapJavaArchive.Enhanced
  alias SdmapJavaFlow.{Changes, Classes, Types}
  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{ControlFlow, Diagnostic, Element, Link}
  alias SdmapSpring.{Cascades, Data, Fetches, Java, Lifecycle, Transactions}

  @managers ~w(jakarta.persistence.EntityManager javax.persistence.EntityManager
               org.hibernate.Session org.hibernate.SharedSessionContract)
  @loads ~w(find getReference get load merge byId)
  @takes ~w(persist merge save update saveOrUpdate remove delete)
  @detaches ~w(detach clear evict close)
  @queries ~r/^(jakarta|javax)\.persistence\.(Typed)?Query#get|^org\.hibernate\.(query\.)?\w*Query#(get|list|unique|stream)|^com\.querydsl\.\S+#fetch/
  @needs_given ~r/^java\.util\.\w+#(<init>|copyOf|\w+All)\(|\.CollectionUtils#|^org\.hibernate\.Hibernate#(initialize|unproxy|size|contains|get)\(/
  @library_repository ~r/^org\.springframework\.data\.[\w.]+Repository$/

  @typedoc "What `changes/5` finds: nil if nothing is stored."
  @opaque changes ::
            {stored :: map(), lifecycles :: map(), [Changes.change()], unsettled :: [Element.t()]}
            | nil

  @doc """
  The changes of stored objects, for `accesses/3`. `links` are those of the map so far,
  `settings` those of the transactional methods, `elements` the elements of the map.
  """
  @spec changes(Java.t(), [Element.t()], [Link.t()], Transactions.settings(), [Element.t()]) ::
          changes()
  def changes(java, classes, links, settings, elements) do
    class_by_id = for %{type: "unit"} = e <- elements, into: %{}, do: {e.id, e}
    stored = stored(java, links, class_by_id)

    repositories =
      for r <- Data.jpa_repositories(java, classes), into: %{}, do: {r.class.key, r.entity}

    if stored.fields != %{} do
      lifecycles = Lifecycle.entities(stored.entities, class_by_id)

      {found, unsettled} =
        Changes.find(java, Types.new(java), knowledge(java, stored, repositories, settings))

      {stored, lifecycles, found, unsettled}
    end
  end

  @doc """
  The writes and reads, as accesses for `SdmapSpring.Data.join/2`, of the `changes`
  (`changes/5`) in the `transactions` of the methods. With them the warnings where methods
  that call each other were not read to the end.
  """
  @spec accesses(Java.t(), changes(), Transactions.t()) ::
          {[{String.t(), Element.t(), String.t(), map()}], [Diagnostic.t()]}
  def accesses(_java, nil, _transactions), do: {[], []}

  def accesses(java, {stored, lifecycles, found, unsettled}, transactions) do
    own = for c <- found, is_map_key(java.classes, owner(c.method.key)), do: c
    {loads, changes} = Enum.split_with(own, &match?({:loads, _}, &1.meaning))

    later =
      for {id, method} <- Map.new(changes, &{&1.method.id, &1.method}),
          {calls, before} = before_writing(method, transactions, java),
          into: %{},
          do: {id, MapSet.new(calls ++ before)}

    changes =
      for change <- changes,
          states = Transactions.at(transactions, change.method, change.node),
          do: {change, runs(states, change, change.node in later[change.method.id])}

    tables = stored.tables
    {never, kept} = Enum.split_with(changes, &(elem(&1, 1) == :never))
    by_callers = never |> Enum.map(&elem(&1, 0)) |> by_callers(transactions, java)

    writes =
      for {change, runs} <- kept ++ Enum.map(by_callers, &{&1, :possible}),
          table <- change.meaning.tables,
          write = {"writes", change.method, table, attributes(change, runs, lifecycles)},
          write <- [write | removed(write, change.meaning, java, tables, lifecycles)],
          do: write

    reads = Enum.flat_map(loads, &loaded(&1, java, stored, lifecycles))

    {writes ++ reads,
     for(m <- unsettled, is_map_key(java.classes, owner(m.key)), do: unsettled(m))}
  end

  defp unsettled(method),
    do:
      Diagnostic.warning(
        :limit_exceeded,
        "the methods that this one calls lead back to it in too many ways: " <>
          "changes of stored objects that it makes may be missing",
        %{"element" => method.id}
      )

  defp attributes(change, runs, lifecycles) do
    %{meaning: %{entity: entity, event: event}, method: method, node: at} = change
    node = Enum.at(method.attributes["control_flow"]["nodes"], at)

    %{"deferred" => "transaction"}
    |> Lifecycle.put(lifecycles, entity, List.wrap(event))
    |> Map.merge(operations(event, change.object))
    |> Map.merge(if(runs == :possible, do: %{"runs" => "possible"}, else: %{}))
    # A link names only nodes that call.
    |> Link.put_places([{node["line"], if(node["kind"] != "write", do: at)}])
  end

  # What a call reads that needs what an association holds.
  defp loaded(%{meaning: {:loads, {entity, path, target}}} = load, java, stored, lifecycles) do
    node = Enum.at(load.method.attributes["control_flow"]["nodes"], load.node)

    base =
      %{"runs" => "possible", "via" => [%{"entity" => entity, "path" => path}]}
      |> Link.put_places([{node["line"], load.node}])

    collection =
      for t <- stored.collections[{entity, path}] || [], do: {"reads", load.method, t, base}

    entities =
      for concrete <- Map.get(lifecycles, target, []), table <- stored.tables[concrete] || [] do
        attributes = Lifecycle.put(base, lifecycles, concrete, ["load"])
        {"reads", load.method, table, attributes}
      end

    # The object that has the association is there.
    with_them =
      for access <- entities,
          {_, _, table, _} = more <-
            Fetches.accesses(access, java, lifecycles, stored.tables, stored.collections),
          table not in (stored.tables[entity] || []),
          do: more

    collection ++ entities ++ with_them
  end

  # What is deleted with an element that leaves a collection, by its cascades.
  defp removed(write, %{event: "remove"}, java, tables, lifecycles) do
    for {type, method, table, attributes} <-
          Cascades.accesses(write, java, lifecycles, tables, %{}) do
      operations =
        attributes["lifecycle"] |> Enum.flat_map(& &1["events"]) |> Lifecycle.operations()

      attributes =
        Map.merge(attributes, %{"deferred" => "transaction", "operations" => operations})

      {type, method, table, attributes}
    end
  end

  defp removed(_write, _meaning, _java, _tables, _lifecycles), do: []

  defp operations(nil, _object), do: %{}

  defp operations(event, object) do
    details = if object, do: %{"object" => object}, else: %{}
    %{"operations" => for(o <- Lifecycle.operations([event]), do: Map.merge(o, details))}
  end

  ## What the fields store

  # The tables by the class of an entity and its field, the entities, and the
  # associations by the same.
  defp stored(java, links, class_by_id) do
    maps =
      for %Link{type: "maps", from: from, to: table, attributes: a} <- links,
          class = class_by_id[from],
          class != nil,
          do: {class, table, a}

    fields =
      for {class, table, %{"fields" => fields} = a} <- maps,
          a["collection"] != true,
          %{"field" => path} <- fields,
          [field | _] = String.split(path, "."),
          uniq: true,
          do: {{class.key, field}, table}

    collections =
      for {class, table, %{"collection" => true} = a} <- maps,
          %{"field" => path} <- a["fields"] || [],
          uniq: true,
          do: {{class.key, path}, table}

    associations =
      for {class, _, _} <- maps,
          a <- get_in(class.attributes, ["jpa", "associations"]) || [],
          into: %{},
          do: {{class.key, a["field"]}, a}

    tables = Enum.group_by(fields, fn {{class, _}, _} -> class end, &elem(&1, 1))
    parts = parts(java, Map.keys(tables))

    %{
      fields: Enum.group_by(fields, &elem(&1, 0), &elem(&1, 1)),
      collections: Enum.group_by(collections, &elem(&1, 0), &elem(&1, 1)),
      associations: associations,
      lazy: lazy(java, associations),
      keys: keys(java, maps),
      parts: parts,
      left_out: left_out(java, parts, maps),
      tables: Map.new(tables, fn {class, tables} -> {class, Enum.uniq(tables)} end),
      entities: Map.keys(tables)
    }
  end

  # The associations that do not load with their entity, by the classes that may
  # stand for the one with the field, and the field.
  defp lazy(java, associations) do
    for(
      {{entity, path}, a} <- associations,
      a["fetch"] != "EAGER",
      {classes, field} <- List.wrap(field_at(java, entity, String.split(path, "."))),
      class <- classes,
      uniq: true,
      do: {{class, field["name"]}, {{entity, path, a["target"]}, field["type"], a["inverse"]}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The field at the end of a path from a class, with that and the one that declares it.
  defp field_at(java, name, [first | rest]) do
    class = java.types[name]

    found =
      for c <- if(class, do: Java.super_classes(java, class), else: []),
          %{"name" => ^first} = field <- c.attributes["fields"] || [],
          do: {c.key, field}

    case {found, rest} do
      {[], _} -> nil
      {[{declaring, field} | _], []} -> {Enum.uniq([name, declaring]), field}
      {[{_, field} | _], _} -> field_at(java, field["type"], rest)
    end
  end

  # The getters of the keys of entities, by class and name.
  defp keys(java, maps) do
    for {entity, _, %{"fields" => fields}} <- maps,
        %{"key" => true, "field" => path} <- fields,
        [field | _] = String.split(path, "."),
        {first, rest} = String.split_at(field, 1),
        class <- Java.super_classes(java, entity),
        into: MapSet.new(),
        do: {class.key, "get" <> String.upcase(first) <> rest}
  end

  # The classes that entities inherit fields from or that their fields hold,
  # such as `@Embeddable` ones.
  defp parts(java, entities) do
    for name <- entities,
        entity = java.types[name],
        entity != nil,
        part <- Classes.hierarchy(java, entity),
        key <- [part.key | for(f <- part.attributes["fields"] || [], do: f["type"])],
        into: MapSet.new(),
        do: key
  end

  # Their fields that are not stored, such as a value that a getter computes once.
  # Where JPA reads the getters, it may store the value of a `transient` field.
  defp left_out(java, parts, maps) do
    mapped =
      for {entity, _, %{"fields" => fields}} <- maps,
          %{"field" => path} <- fields,
          {classes, %{"name" => name}} <-
            List.wrap(field_at(java, entity.key, String.split(path, "."))),
          class <- classes,
          into: MapSet.new(),
          do: {class, name}

    for name <- parts,
        part = java.types[name],
        part != nil,
        field <- part.attributes["fields"] || [],
        "transient" in (field["access"] || []) or
          Enum.any?(field["annotations"] || [], &(&1["type"] =~ ~r/\.persistence\.Transient$/)),
        {name, field["name"]} not in mapped,
        into: MapSet.new(),
        do: {name, field["name"]}
  end

  defp field(stored, class, field) do
    cond do
      tables = stored.fields[{class, field}] ->
        [change(class, tables, "update")]

      class in stored.parts and not is_map_key(stored.tables, class) and
          {class, field} not in stored.left_out ->
        :open

      true ->
        []
    end
  end

  # What is in a collection may be stored already, or not yet.
  defp collection(stored, class, field, kind) do
    own = for t <- stored.collections[{class, field}] || [], do: change(nil, [t], nil)
    own = for change <- own, do: {change, true}
    own ++ for(c <- elements(stored, stored.associations[{class, field}], kind), do: {c, false})
  end

  defp elements(stored, %{"target" => target, "cascade" => cascade}, :add) do
    if Enum.any?(cascade, &(&1 in ~w(ALL PERSIST))),
      do: [change(target, stored.tables[target] || [], "persist")],
      else: []
  end

  defp elements(stored, %{"target" => target, "orphan_removal" => true}, :remove),
    do: [change(target, stored.tables[target] || [], "remove")]

  defp elements(_stored, _association, _kind), do: []

  defp change(entity, tables, event), do: %{entity: entity, tables: tables, event: event}

  ## Which calls load and store entities

  defp knowledge(java, stored, repositories, settings) do
    built_in =
      for {_, class} <- java.types,
          m <- Enhanced.loading(class, Classes.methods(java, class)),
          into: MapSet.new(),
          do: m.id

    %{
      source: &source(java, repositories, settings, &1),
      field: &field(stored, &1, &2),
      collection: &collection(stored, &1, &2, &3),
      settles: &settles(java, repositories, &1),
      uses: &uses(java, stored, &1),
      loads: &loads(stored, &1, &2, &3),
      built_in: &(&1.id in built_in)
    }
  end

  # What a call needs of the object that it is called on or of those that it is given.
  defp uses(_java, %{lazy: lazy}, _key) when lazy == %{}, do: []

  defp uses(java, stored, key) do
    {owner, name} = split(key)
    given = if key =~ @needs_given, do: [{:given, :elements}, {:given, :object}], else: []

    cond do
      name == "getClass" or {owner, name} in stored.keys ->
        given

      owner == "java.lang.Object" or is_map_key(java.types, owner) ->
        [{:on, :object} | given]

      String.starts_with?(owner, "java.") ->
        [{:on, if(name in ~w(add addAll), do: :added, else: :elements)} | given]

      true ->
        given
    end
  end

  # A list need not look at its elements before it gets another one.
  defp loads(stored, class, field, kind) do
    for {what, type, inverse?} <- stored.lazy[{class, field}] || [],
        String.starts_with?(type, "java.") == (kind != :object),
        kind != :added or
          not (inverse? == true and type in ~w(java.util.List java.util.Collection)),
        do: what
  end

  defp source(java, repositories, settings, key) do
    {owner, name} = split(key)
    called = Classes.method(java, key)

    cond do
      owner in @managers and name == "persist" -> [{{:argument, 0}, nil, true}]
      gives?(owner, name, key) -> [{:result, nil, true}]
      repository?(repositories, called, owner) -> loaded(repositories[owner], name)
      called && Transactions.own?(settings, called) -> [:none]
      true -> []
    end
  end

  defp gives?(owner, name, key), do: (owner in @managers and name in @loads) or key =~ @queries

  # `save` stores a new object itself, and a copy of one that is not.
  defp loaded(entity, "save" <> _),
    do: [{:result, entity, true}, {{:argument, 0}, entity, false}]

  defp loaded(entity, _name), do: [{:result, entity, true}]

  defp settles(java, repositories, key) do
    {owner, name} = split(key)

    if (owner in @managers and name in @takes) or
         (repository?(repositories, Classes.method(java, key), owner) and
            String.starts_with?(name, ~w(save delete))),
       do: 0
  end

  # A repository of the map, or one that a generic class knows only by its type
  # of Spring Data.
  defp repository?(repositories, called, owner),
    do:
      owner =~ @library_repository or
        (is_map_key(repositories, owner) and
           (called == nil or ControlFlow.nodes(called.attributes["control_flow"]) == []))

  defp split(key) do
    [owner, signature] = String.split(key, "#", parts: 2)
    {owner, signature |> String.split("(", parts: 2) |> hd()}
  end

  ## Whether a change is stored

  # The changes that a caller stores, as changes at its call. What a method does
  # not store goes up to its callers, once each, to the first that does.
  defp by_callers(changes, transactions, java) do
    open = Enum.group_by(changes, & &1.method.id, & &1.meaning)

    groups =
      for {group, _} <- CalleesFirst.order(Enum.sort(Map.keys(open)), transactions.callers),
          reduce: [],
          do: (groups -> [group | groups])

    storing =
      for group <- groups, id <- group, is_binary(id), reduce: %{} do
        storing -> Map.merge(storing, storing(java.by_id[id], transactions, java))
      end

    {_open, found} =
      Enum.reduce(groups, {open, []}, fn group, {open, found} ->
        meanings = group |> Enum.flat_map(&Map.get(open, &1, [])) |> Enum.uniq()
        steps = for at <- group, to <- transactions.callers[at] || [], do: {to, at}
        {stored, up} = Enum.split_with(steps, &is_map_key(storing, &1))

        open =
          for {to, _} <- up, to not in group, reduce: open do
            open -> Map.update(open, to, meanings, &(meanings ++ &1))
          end

        changes =
          for {id, _} = step <- stored, node <- storing[step], meaning <- meanings do
            %{method: java.by_id[id], node: node, meaning: meaning, object: nil}
          end

        {open, changes ++ found}
      end)

    Enum.uniq(found)
  end

  # By a method and what it calls the nodes of these calls from which a way leads
  # to one that stores.
  defp storing(method, transactions, java) do
    {_calls, before} = before_writing(method, transactions, java)
    before = MapSet.new(before)
    nodes = ControlFlow.numbered(method.attributes["control_flow"])
    by_key = for {%{"method" => key}, i} <- nodes, i in before, do: {key, i}

    by_key = Enum.group_by(by_key, &elem(&1, 0), &elem(&1, 1))

    for {to, call} <- Map.get(transactions.calls, method.id, %{}),
        at = by_key[java.by_id[to].key],
        reduce: %{},
        do: (storing -> Map.update(storing, {method.id, call}, at, &(at ++ &1)))
  end

  # The calls of a method that begin a transaction that writes, in a request
  # outside of one, and the nodes from which a way leads to one of them.
  defp before_writing(method, transactions, java) do
    flow = method.attributes["control_flow"]

    keys =
      for id <- Transactions.writing(transactions, method), m = java.by_id[id], do: m.key

    nodes = if keys == [], do: [], else: ControlFlow.numbered(flow)
    calls = for {%{"method" => key}, i} <- nodes, key in keys, do: i

    {calls, if(calls == [], do: [], else: leading(flow, MapSet.new(calls)))}
  end

  # The nodes from which a way leads to one of some others.
  defp leading(flow, others) do
    caught = for r <- flow["regions"], i <- r["nodes"], do: {i, r["handler"]}
    steps = for(%{"from" => from, "to" => to} <- flow["edges"], do: {from, to}) ++ caught
    ends = for {from, to} <- steps, to in others, do: %{"from" => 0, "to" => from}
    back = for {from, to} <- steps, do: %{"from" => to, "to" => from}
    never = ControlFlow.unreached(%{flow | "edges" => ends ++ back, "regions" => []})
    never = MapSet.new(never)
    for i <- 0..(length(flow["nodes"]) - 1), i not in never, do: i
  end

  defp runs(states, change, later?) do
    cond do
      not Enum.any?(states, &(&1 in [:writes, :committing, :undone])) ->
        if later?, do: :possible, else: :never

      states == [:writes] and change.sure and stores?(change.method) ->
        :always

      true ->
        :possible
    end
  end

  # Whether nothing in the method keeps the transaction from storing: it
  # detaches no entity, and does not always end with an exception.
  defp stores?(method),
    do: not (detaches?(method) or throws?(method.attributes["control_flow"]))

  defp throws?(flow) do
    never = ControlFlow.never(flow)

    flow["nodes"]
    |> Enum.with_index()
    |> Enum.all?(fn {n, i} -> n["kind"] != "final" or i in never end)
  end

  defp detaches?(method) do
    calls =
      for %{"method" => key} <- ControlFlow.nodes(method.attributes["control_flow"]), do: key

    Enum.any?(calls, fn key ->
      {owner, name} = split(key)
      owner in @managers and name in @detaches
    end)
  end

  defp owner(key), do: key |> split() |> elem(0)
end
