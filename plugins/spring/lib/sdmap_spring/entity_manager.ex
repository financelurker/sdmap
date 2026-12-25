# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EntityManager do
  @moduledoc """
  Database access through JPA's `EntityManager`, Hibernate's `Session`
  and Spring's `HibernateTemplate`, from the bytecode of a method: what it
  uses, before `SdmapSpring.Data` resolves that to tables and routines.

    * A query string given as a constant (`createQuery`, `createNativeQuery`,
      Hibernate's `createSQLQuery`, `HibernateTemplate.find` and
      `bulkUpdate`) reads and writes what the query names: `{:query, text,
      native?}`.
    * A named query (`createNamedQuery`, `getNamedQuery`,
      `createNamedStoredProcedureQuery`, `findByNamedQuery`) by its name:
      `{:named, name}`.
    * A stored procedure by its name (`createStoredProcedureQuery`,
      Hibernate's `createStoredProcedureCall`): `{:procedure, name}`.
    * A class constant of the call's statement names the entity of `find`,
      `getReference`, `get`, `load`, `loadAll`, Criteria's `from` (reads)
      and `createCriteriaUpdate` and `createCriteriaDelete` (writes):
      `{:entity, type, classes, false}`, the class constants last first
      (none if the class is not a constant, as in a generic DAO).
    * The type of the argument names the entity of `persist`, `merge`,
      `remove`, `save`, `update`, `saveOrUpdate`, `delete`, `insert`,
      `upsert` (writes) and `refresh` (reads): `{:entity, type, [class],
      heuristic}`, heuristic unless the object is created right there
      (`new X()`); no class if the type is not known. `SdmapSpring.Data`
      follows objects of other methods from there. The type comes from `SdmapJavaArchive.ClassFile.parse/2`
      with the option `arguments: argument_targets()`.

  Querydsl's queries name the entity by the static field of its query
  class (`QOrder.order`): `selectFrom` and `from` read, `update`, `delete`
  and `insert` write, `{:entity, type, classes, false}`, with the entity
  by Querydsl's naming of query classes (`p.QOrder` for `p.Order`).

  A query that the code assembles (`"select p from Product p where " +
  condition`, a `StringBuilder`, `String.format`) or passes in as a
  parameter is `{:assembled, value, native?}`, with the value that
  `SdmapJavaArchive.Addresses` reads of it; this needs `ClassFile.parse/2`
  with the option `addresses: query_targets()`.
  """

  alias SdmapJavaArchive.ClassFile

  @entity_managers ~w(jakarta.persistence.EntityManager javax.persistence.EntityManager)
  @sessions ~w(org.hibernate.Session org.hibernate.StatelessSession
               org.hibernate.SharedSessionContract)
  @templates for v <- ~w(hibernate3 hibernate4 hibernate5),
                 c <- ~w(HibernateTemplate HibernateOperations),
                 do: "org.springframework.orm.#{v}.#{c}"
  @builders ~w(jakarta.persistence.criteria.CriteriaBuilder
               javax.persistence.criteria.CriteriaBuilder
               org.hibernate.query.criteria.HibernateCriteriaBuilder)
  @criteria for p <- ~w(jakarta javax),
                c <- ~w(CriteriaQuery AbstractQuery Subquery),
                do: "#{p}.persistence.criteria.#{c}"

  @querydsl for c <- ~w(jpa.impl.JPAQueryFactory jpa.JPQLQueryFactory jpa.impl.JPAQuery
                       jpa.JPAQueryBase jpa.impl.AbstractJPAQuery jpa.JPQLQuery
                       jpa.hibernate.HibernateQueryFactory jpa.hibernate.HibernateQuery),
                do: "com.querydsl." <> c
  @querydsl_reads ~w(selectFrom from)
  @querydsl_writes ~w(update delete insert)

  # Byte patterns of the class names above, to skip classes without them.
  @markers ~w(jakarta/persistence/EntityManager javax/persistence/EntityManager
              org/hibernate/ HibernateTemplate HibernateOperations
              persistence/criteria/ com/querydsl/)

  @queries %{
    "createQuery" => false,
    "createNativeQuery" => true,
    "createSQLQuery" => true,
    "find" => false,
    "bulkUpdate" => false
  }
  @named ~w(createNamedQuery getNamedQuery createNamedStoredProcedureQuery findByNamedQuery)
  @procedures ~w(createStoredProcedureQuery createStoredProcedureCall)
  @class_reads ~w(find getReference get load loadAll byId)
  @class_writes ~w(createCriteriaUpdate createCriteriaDelete)
  @object_writes ~w(persist merge remove save update saveOrUpdate delete insert upsert)
  @object_reads ~w(refresh)

  @typedoc "What a call uses (see the module documentation)."
  @type use ::
          {:query, String.t(), boolean()}
          | {:named, String.t()}
          | {:procedure, String.t()}
          | {:entity, String.t(), [String.t()], boolean()}
          | {:assembled, SdmapJavaArchive.Addresses.value(), boolean()}

  @doc """
  Whether the bytes of a class may call any of the APIs: a cheap test
  before parsing it with `arguments: argument_targets()`.
  """
  @spec candidate?(binary()) :: boolean()
  def candidate?(bytes), do: :binary.match(bytes, @markers) != :nomatch

  @doc "The calls whose argument types `uses/1` needs, for `ClassFile.parse/2`."
  @spec argument_targets() :: [{String.t(), String.t()}]
  def argument_targets do
    for owner <- @entity_managers ++ @sessions ++ @templates,
        name <- @object_writes ++ @object_reads,
        do: {owner, name}
  end

  @doc """
  The calls whose query `uses/1` reads when the code assembles it, for
  `ClassFile.parse/2` with the option `addresses`.
  """
  @spec query_targets() :: [{String.t(), String.t()}]
  def query_targets do
    for owner <- @entity_managers ++ @sessions ++ @templates,
        name <- Map.keys(@queries),
        do: {owner, name}
  end

  @doc """
  The calls that take the class of an entity, whose `Class` argument a
  caller may give (`SdmapSpring.CodeValues.classes/4`), for the same option.
  """
  @spec class_targets() :: [{String.t(), String.t()}]
  def class_targets do
    for(o <- @entity_managers ++ @sessions ++ @templates, n <- @class_reads, do: {o, n}) ++
      for(o <- @builders, n <- @class_writes, do: {o, n}) ++ for(o <- @criteria, do: {o, "from"})
  end

  @doc """
  What the calls of a parsed method (`SdmapJavaArchive.ClassFile`) use, with
  the call site or argument each comes from (its `call` and `occurrence`),
  in bytecode order.
  """
  @spec uses(map()) :: [{use(), map()}]
  def uses(m) do
    sites = ClassFile.call_sites(m, site_targets())
    Enum.flat_map(sites, &site_uses(m, &1)) ++ Enum.flat_map(m.arguments, &argument_uses/1)
  end

  defp site_targets do
    for(
      owner <- @entity_managers ++ @sessions ++ @templates,
      name <- Map.keys(@queries) ++ @named ++ @procedures ++ @class_reads,
      do: {owner, name}
    ) ++
      for(owner <- @builders, name <- @class_writes, do: {owner, name}) ++
      for(owner <- @criteria, do: {owner, "from"}) ++
      for owner <- @querydsl, name <- @querydsl_reads ++ @querydsl_writes, do: {owner, name}
  end

  defp site_uses(m, %{call: {owner, name, descriptor}} = site) do
    found =
      cond do
        owner in @querydsl -> querydsl(name, site)
        owner in @builders -> entity("writes", site)
        owner in @criteria -> entity("reads", site)
        String.starts_with?(descriptor, "(Ljava/lang/String;") -> by_name(m, name, site)
        name in @class_reads -> entity("reads", site)
        true -> nil
      end

    if found, do: [{found, site}], else: []
  end

  # A call whose first parameter is a string: a query, as the code
  # assembles it (`addresses`) or else as a constant of the statement; a
  # named query or a procedure, if it is a constant; else the entity of its
  # class constant.
  defp by_name(m, name, site) when is_map_key(@queries, name) do
    case {assembled(m, site), site.strings} do
      {[{:text, text}], _} -> {:query, text, @queries[name]}
      {[_ | _] = value, _} -> {:assembled, value, @queries[name]}
      {_, [first | _]} -> {:query, first, @queries[name]}
      _ -> if name in @class_reads, do: entity("reads", site)
    end
  end

  defp by_name(_m, name, %{strings: [first | _]}) when name in @named, do: {:named, first}

  defp by_name(_m, name, %{strings: [first | _]}) when name in @procedures,
    do: {:procedure, first}

  defp by_name(_m, name, site) when name in @class_reads, do: entity("reads", site)
  defp by_name(_m, _name, _site), do: nil

  @doc """
  The value that the code passes as the first argument of a call site
  (`ClassFile.call_sites/2`), from the method's `addresses`, or nil.
  """
  @spec assembled(map(), map()) :: SdmapJavaArchive.Addresses.value() | nil
  def assembled(m, site) do
    Enum.find_value(Map.get(m, :addresses, []), fn a ->
      if a.call == site.call and a.occurrence == site.occurrence and
           is_map_key(a, :lambda) == is_map_key(site, :lambda),
         do: List.first(a.arguments)
    end)
  end

  # The entities of the query classes whose static field of their own type
  # the statement reads (`QOrder.order`).
  defp querydsl(name, %{fields: fields}) do
    entities =
      for {owner, _field, "L" <> descriptor} <- fields,
          String.trim_trailing(descriptor, ";") == String.replace(owner, ".", "/"),
          entity = querydsl_entity(owner),
          entity != nil,
          uniq: true,
          do: entity

    if entities != [],
      do: {:entity, if(name in @querydsl_reads, do: "reads", else: "writes"), entities, false}
  end

  defp querydsl_entity(owner) do
    {package, simple} =
      case String.split(owner, ".") |> Enum.split(-1) do
        {package, [simple]} -> {package, simple}
      end

    case simple do
      "Q" <> rest when rest != "" -> Enum.join(package ++ [rest], ".")
      _ -> nil
    end
  end

  defp entity(type, %{classes: classes}), do: {:entity, type, Enum.reverse(classes), false}

  defp argument_uses(%{call: {_, name, _}, type: {kind, class}} = argument) do
    type = if name in @object_reads, do: "reads", else: "writes"
    [{{:entity, type, [class], kind != :exact}, argument}]
  end

  defp argument_uses(%{call: {_, name, _}} = argument) do
    type = if name in @object_reads, do: "reads", else: "writes"
    [{{:entity, type, [], true}, argument}]
  end
end
