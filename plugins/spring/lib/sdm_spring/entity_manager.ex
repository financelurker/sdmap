# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.EntityManager do
  @moduledoc """
  Database access through JPA's `EntityManager`, Hibernate's `Session`
  and Spring's `HibernateTemplate`, from the bytecode of a method: what it
  uses, before `SdmSpring.Data` resolves that to tables and routines.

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
      (`new X()`); no class if the type is not known. The type comes from `SdmJavaArchive.ClassFile.parse/2`
      with the option `arguments: argument_targets()`.

  A query given as a variable is not followed.
  """

  alias SdmJavaArchive.ClassFile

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

  # Byte patterns of the class names above, to skip classes without them.
  @markers ~w(jakarta/persistence/EntityManager javax/persistence/EntityManager
              org/hibernate/ HibernateTemplate HibernateOperations
              persistence/criteria/)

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
  What the calls of a parsed method (`SdmJavaArchive.ClassFile`) use, with
  the call each comes from, in bytecode order.
  """
  @spec uses(map()) :: [{use(), {String.t(), String.t(), String.t()}}]
  def uses(m) do
    sites = ClassFile.call_sites(m, site_targets())
    Enum.flat_map(sites, &site_uses/1) ++ Enum.flat_map(m.arguments, &argument_uses/1)
  end

  defp site_targets do
    for(
      owner <- @entity_managers ++ @sessions ++ @templates,
      name <- Map.keys(@queries) ++ @named ++ @procedures ++ @class_reads,
      do: {owner, name}
    ) ++
      for(owner <- @builders, name <- @class_writes, do: {owner, name}) ++
      for owner <- @criteria, do: {owner, "from"}
  end

  defp site_uses(%{call: {owner, name, descriptor} = call} = site) do
    found =
      cond do
        owner in @builders -> entity("writes", site)
        owner in @criteria -> entity("reads", site)
        String.starts_with?(descriptor, "(Ljava/lang/String;") -> by_name(name, site)
        name in @class_reads -> entity("reads", site)
        true -> nil
      end

    if found, do: [{found, call}], else: []
  end

  # A call whose first parameter is a string: a query, a named query or a
  # procedure, if it is a constant; else the entity of its class constant.
  defp by_name(name, %{strings: [first | _]}) when is_map_key(@queries, name),
    do: {:query, first, @queries[name]}

  defp by_name(name, %{strings: [first | _]}) when name in @named, do: {:named, first}
  defp by_name(name, %{strings: [first | _]}) when name in @procedures, do: {:procedure, first}
  defp by_name(name, site) when name in @class_reads, do: entity("reads", site)
  defp by_name(_name, _site), do: nil

  defp entity(type, %{classes: classes}), do: {:entity, type, Enum.reverse(classes), false}

  defp argument_uses(%{call: {_, name, _} = call, type: {kind, class}}) do
    type = if name in @object_reads, do: "reads", else: "writes"
    [{{:entity, type, [class], kind != :exact}, call}]
  end

  defp argument_uses(%{call: {_, name, _} = call}) do
    type = if name in @object_reads, do: "reads", else: "writes"
    [{{:entity, type, [], true}, call}]
  end
end
