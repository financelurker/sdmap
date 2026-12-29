# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Unsaved do
  @moduledoc """
  Writes that no call asks for: JPA stores at the end of a transaction what
  the code changed in the entities that were loaded in it.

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
  be stored already); one that is removed is deleted with `orphanRemoval`.

  Without a transaction, or in one that only reads (`readOnly`), nothing is
  written. A method runs in one if it is transactional and its proxy is
  passed, or if its callers run in one. If only some do, if the
  method detaches entities (`detach`, `clear`, `evict`), or if it always ends
  with an exception (a rollback), the write has `runs: possible`.

  A change of an entity that is then given to `save`, `merge`, `remove`
  and the like on every way is part of the write of that call. Not looked at:
  whether the new value differs from the old one, and entities in fields of
  beans.
  """

  alias SdmapJavaFlow.{Changes, Classes, Types}
  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Aspect, ControlFlow, Diagnostic, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.{Data, Java, Lifecycle}

  @managers ~w(jakarta.persistence.EntityManager javax.persistence.EntityManager
               org.hibernate.Session org.hibernate.SharedSessionContract)
  @loads ~w(find getReference get load merge byId)
  @takes ~w(persist merge save update saveOrUpdate remove delete)
  @detaches ~w(detach clear evict close)
  @queries ~r/^(jakarta|javax)\.persistence\.(Typed)?Query#get|^org\.hibernate\.(query\.)?\w*Query#(get|list|unique|stream)|^com\.querydsl\.\S+#fetch/
  @library_repository ~r/^org\.springframework\.data\.[\w.]+Repository$/
  @begins ~r/^(jakarta|javax)\.persistence\.EntityTransaction#begin|TransactionManager#getTransaction\(/
  @templates ~r/^org\.springframework\.transaction\.support\.Transaction(Template|Operations)#/

  @doc """
  The writes, as accesses for `SdmapSpring.Data.join/2`. `links` are those of
  the map so far, `aspects` those of `SdmapSpring.Aspects`, `elements` the
  elements of the map. With them the warnings where methods that call each
  other were not read to the end.
  """
  @spec writes(Java.t(), [Element.t()], [Link.t()], [Link.t()], [Element.t()]) ::
          {[{String.t(), Element.t(), String.t(), map()}], [Diagnostic.t()]}
  def writes(java, classes, links, aspects, elements) do
    class_by_id = for %{type: "unit"} = e <- elements, into: %{}, do: {e.id, e}
    stored = stored(java, links, class_by_id)

    repositories =
      for r <- Data.jpa_repositories(java, classes), into: %{}, do: {r.class.key, r.entity}

    if stored.fields == %{} do
      {[], []}
    else
      lifecycles = Lifecycle.entities(stored.entities, class_by_id)
      settings = settings(java, aspects)

      {found, unsettled} =
        Changes.find(java, Types.new(java), knowledge(java, stored, repositories, settings))

      changes = for c <- found, is_map_key(java.classes, owner(c.method.key)), do: c

      transactions = transactions(java, links, settings, Enum.map(changes, & &1.method.id))

      writes =
        for change <- changes,
            runs = runs(transactions[change.method.id], change),
            runs != :never,
            table <- change.meaning.tables,
            do: {"writes", change.method, table, attributes(change, runs, lifecycles)}

      {writes, for(m <- unsettled, is_map_key(java.classes, owner(m.key)), do: unsettled(m))}
    end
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

    %{
      fields: Enum.group_by(fields, &elem(&1, 0), &elem(&1, 1)),
      collections: Enum.group_by(collections, &elem(&1, 0), &elem(&1, 1)),
      associations: associations,
      parts: parts(java, Map.keys(tables)),
      tables: Map.new(tables, fn {class, tables} -> {class, Enum.uniq(tables)} end),
      entities: Map.keys(tables)
    }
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

  defp field(stored, class, field) do
    cond do
      tables = stored.fields[{class, field}] ->
        [change(class, tables, "update")]

      class in stored.parts and not is_map_key(stored.tables, class) ->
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
    %{
      source: &source(java, repositories, settings, &1),
      field: &field(stored, &1, &2),
      collection: &collection(stored, &1, &2, &3),
      settles: &settles(java, repositories, &1)
    }
  end

  defp source(java, repositories, settings, key) do
    {owner, name} = split(key)
    called = Classes.method(java, key)

    cond do
      owner in @managers and name == "persist" -> [{{:argument, 0}, nil, true}]
      gives?(owner, name, key) -> [{:result, nil, true}]
      repository?(repositories, called, owner) -> loaded(repositories[owner], name)
      called && own_transaction?(settings[called.id]) -> [:none]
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

  ## Transactions

  # The settings of the transactional methods by their ids: a link to a class
  # stands for its methods.
  defp settings(java, aspects) do
    from = Aspect.id(java.artifact, "spring", "transaction")
    index = Index.new(java.by_id, [])

    for %Link{type: "intercepts", from: ^from} = link <- aspects,
        id <- Index.places(index, link),
        into: %{},
        do: {id, link.attributes["transaction"] || %{}}
  end

  defp own_transaction?(nil), do: false

  defp own_transaction?(settings),
    do: settings["propagation"] in ~w(requires_new not_supported never)

  # For each of the methods `ids`, whether it runs in a transaction that writes
  # (`:writes`), in one that only reads (`:reads`), outside of one
  # (`:none`), or in several ways: what its callers, and theirs, hand down to
  # it, once for each of the three.
  defp transactions(java, links, settings, ids) do
    methods = for {_, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}

    calls =
      for %{type: "calls", from: from, to: to} <- links,
          is_map_key(methods, from) and is_map_key(methods, to),
          do: {from, to}

    callers = Enum.group_by(calls, &elem(&1, 1), &elem(&1, 0))
    # The methods and all that lead to them.
    above =
      for {group, _} <- CalleesFirst.order(ids, callers), id <- group, into: MapSet.new(), do: id

    calls = calls |> Enum.filter(fn {_, to} -> to in above end) |> calls(methods)

    start =
      for id <- above,
          state <- alone(settings[id], is_map_key(callers, id), begins?(methods[id])),
          do: {id, state}

    spread(Enum.sort(start), calls, settings, %{})
  end

  # The state of a method that something outside of the map calls. One that is
  # transactional may always be called from there.
  defp alone(nil, _called?, true), do: [:writes, :none]
  defp alone(nil, true, _begins?), do: []
  defp alone(nil, false, _begins?), do: [:none]
  defp alone(settings, _called?, _begins?), do: within(settings, :none)

  defp begins?(method) do
    Enum.any?(
      ControlFlow.nodes(method.attributes["control_flow"]),
      &(is_binary(&1["method"]) and &1["method"] =~ @begins)
    )
  end

  # What a call of a transactional method makes of the caller's state.
  defp within(%{"propagation" => p}, _outer) when p in ~w(not_supported never), do: [:none]
  defp within(%{"propagation" => "supports"}, outer), do: [outer]

  defp within(%{"propagation" => "requires_new"} = s, _outer),
    do: within(Map.delete(s, "propagation"), :none)

  defp within(%{"read_only" => true}, :none), do: [:reads]
  defp within(_settings, :none), do: [:writes]
  defp within(_settings, outer), do: [outer]

  defp spread([], _calls, _settings, found), do: found

  defp spread([{id, state} | rest], calls, settings, found) do
    known = Map.get(found, id, [])

    if state in known do
      spread(rest, calls, settings, found)
    else
      next =
        for {to, how} <- Map.get(calls, id, []),
            state <- handed(how, settings[to], state),
            do: {to, state}

      spread(next ++ rest, calls, settings, Map.put(found, id, [state | known]))
    end
  end

  defp handed(:template, _settings, _state), do: [:writes]
  defp handed(:unknown, _settings, :writes), do: [:writes, :none]
  defp handed(:proxy, %{} = settings, state), do: within(settings, state)
  defp handed(_how, _settings, state), do: [state]

  # The calls of each method: the called one and how: past its proxy
  # (`:inside`), through it, as a lambda that a `TransactionTemplate` runs, or
  # one that is run at an unknown time.
  defp calls(calls, methods) do
    calls
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, called} ->
      nodes = Map.get(methods[from].attributes["control_flow"] || %{}, "nodes", [])
      by_key = nodes |> Enum.with_index() |> Enum.group_by(fn {n, _} -> n["method"] end)

      users =
        for %{"kind" => "call", "from" => values} = n <- Enum.reverse(nodes),
            %{"node" => at} <- values,
            into: %{},
            do: {at, n}

      {from, for(to <- called, do: {to, how(by_key[methods[to].key], users)})}
    end)
  end

  defp how(nil, _users), do: :proxy
  defp how([{%{"lambda" => true} = node, at} | _], users), do: lambda(node, users[at] || %{})

  defp how(nodes, _users),
    do:
      if(Enum.all?(nodes, fn {n, _} -> n["on"] == %{"this" => true} end),
        do: :inside,
        else: :proxy
      )

  defp lambda(node, user) do
    cond do
      (user["method"] || "") =~ @templates -> :template
      node["kept"] || user["parallel"] -> :unknown
      true -> :inside
    end
  end

  defp runs(states, change) do
    cond do
      :writes not in (states || []) -> :never
      states == [:writes] and change.sure and stores?(change.method) -> :always
      true -> :possible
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
