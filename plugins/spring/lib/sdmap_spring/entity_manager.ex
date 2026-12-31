# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EntityManager do
  @moduledoc """
  Database access through JPA's `EntityManager`, Hibernate's `Session`
  and Spring's `HibernateTemplate`, from the bytecode of a method: what it
  uses, before `SdmapSpring.Data` resolves that to tables and routines.

    * A statement by its text (`createQuery`, `createNativeQuery`, Hibernate's
      `createSQLQuery`, `HibernateTemplate.find` and `bulkUpdate`), its name
      (`createNamedQuery`, `getNamedQuery`, `createNamedStoredProcedureQuery`,
      `findByNamedQuery`) or the procedure that it calls
      (`createStoredProcedureQuery`, Hibernate's `createStoredProcedureCall`):
      `{:statement, value}`, which `statement/1` reads. The text may be one that
      the code assembles or that a caller passes; this needs
      `ClassFile.parse/2` with the option `addresses: query_targets()`.
    * A class constant of the call's statement names the entity of `find`,
      `getReference`, `get`, `load`, `loadAll`, Criteria's `from` (reads)
      and `createCriteriaUpdate` and `createCriteriaDelete` (writes, which
      `createQuery` makes a statement):
      `{:entity, type, classes, false}`, the class constants last first
      (none if the class is not a constant, as in a generic DAO).
    * The type of the argument names the entity of `persist`, `merge`,
      `remove`, `save`, `update`, `saveOrUpdate`, `delete`, `insert`,
      `upsert` (writes) and `refresh` (reads): `{:entity, type, [class],
      declared?}`, only declared unless the object is created right there
      (`new X()`); no class if the type is not known. `SdmapSpring.Data`
      follows objects of other methods from there. The type comes from `SdmapJavaArchive.ClassFile.parse/2`
      with the option `arguments: argument_targets()`.

  Querydsl's queries name the entity by the static field of its query
  class (`QOrder.order`): `selectFrom` and `from` read, `update`, `delete`
  and `insert` write, `{:entity, type, classes, false}`, with the entity
  by Querydsl's naming of query classes (`p.QOrder` for `p.Order`).

  Only `HibernateTemplate` executes a statement at once. The others create one,
  which does nothing until a call such as `executeUpdate` or `getResultList`
  (`executes?/1`) runs it, maybe in another method. `gives/1` lets
  `SdmapJavaFlow.Texts` follow it there.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile, TextFlow}
  alias SdmapJavaFlow.Texts
  alias SdmapSpring.CodePaths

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

  @criteria_writes for p <- ~w(jakarta javax),
                       c <- ~w(Update Delete),
                       do: "#{p}.persistence.criteria.Criteria#{c}"

  @querydsl for c <- ~w(jpa.impl.JPAQueryFactory jpa.JPQLQueryFactory jpa.impl.JPAQuery
                       jpa.JPAQueryBase jpa.impl.AbstractJPAQuery jpa.JPQLQuery
                       jpa.hibernate.HibernateQueryFactory jpa.hibernate.HibernateQuery),
                do: "com.querydsl." <> c
  @querydsl_reads ~w(selectFrom from)
  @querydsl_writes ~w(update delete insert)

  @transactions for c <- ~w(TransactionTemplate TransactionOperations),
                    do: "org.springframework.transaction.support." <> c

  # The statements that the calls below create, and the calls that execute one.
  @statements for(
                p <- ~w(jakarta javax),
                c <- ~w(Query TypedQuery StoredProcedureQuery),
                do: "#{p}.persistence.#{c}"
              ) ++
                ~w(org.hibernate.Query org.hibernate.SQLQuery org.hibernate.query.Query
                   org.hibernate.query.NativeQuery org.hibernate.query.SelectionQuery
                   org.hibernate.query.MutationQuery org.hibernate.query.CommonQueryContract
                   org.hibernate.procedure.ProcedureCall)
  @makers @entity_managers ++ @sessions
  @executing ~w(execute executeUpdate getResultList getResultStream getSingleResult
                getSingleResultOrNull getResultCount getKeyedResultList getOutputs iterate list scroll stream uniqueResult
                uniqueResultOptional)
  # The calls that create a statement, and those that execute one at once, with
  # what they take: a query of JPA, one in SQL, or the name of one or a routine.
  @creating %{
    "createQuery" => "jpql",
    "createNativeQuery" => "sql",
    "createSQLQuery" => "sql",
    "createNamedQuery" => "named",
    "getNamedQuery" => "named",
    "createNamedStoredProcedureQuery" => "named",
    "createStoredProcedureQuery" => "procedure",
    "createStoredProcedureCall" => "procedure"
  }
  @queries Map.merge(@creating, %{
             "find" => "jpql",
             "bulkUpdate" => "jpql",
             "findByNamedQuery" => "named"
           })

  # Byte patterns of the class names above, to skip classes without them.
  @markers ~w(jakarta/persistence/EntityManager javax/persistence/EntityManager
              persistence/Query persistence/TypedQuery persistence/StoredProcedureQuery
              org/hibernate/ HibernateTemplate HibernateOperations
              persistence/criteria/ com/querydsl/)

  @class_reads ~w(find getReference get load loadAll byId)
  @class_writes ~w(createCriteriaUpdate createCriteriaDelete)
  @object_writes ~w(persist merge remove save update saveOrUpdate delete insert upsert)
  @object_reads ~w(refresh)

  @typedoc "What a call uses (see the module documentation)."
  @type use ::
          {:statement, Addresses.value()}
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
  What a call gives, for `SdmapJavaFlow.Texts.context/7`: `createQuery` a
  statement, which stands for its text, or for the `CriteriaUpdate` that it
  takes and that stands for its class; `setParameter` the same one again; a
  transaction what its callback gives; and a step of a path the path with it
  (`SdmapSpring.CodePaths`).
  """
  @spec gives(Addresses.member()) :: :first | :same | :called | :of | nil
  def gives({class, name, descriptor}) when is_map_key(@creating, name) and class in @makers do
    type = first_type(descriptor)
    if type == "java.lang.String" or type in @criteria_writes, do: :first
  end

  def gives({class, name, _}) when class in @builders and name in @class_writes, do: :first
  def gives({class, "execute", _}) when class in @transactions, do: :called

  def gives({class, _name, descriptor} = call)
      when class in @statements or class in @criteria_writes do
    type = descriptor |> String.split(")L") |> List.last() |> class_name()
    if type in @statements or type in @criteria_writes, do: :same, else: step(call)
  end

  def gives(call), do: step(call)

  defp step(call), do: if(CodePaths.keeps?(call), do: :of)

  defp first_type("(L" <> types), do: types |> String.split(";", parts: 2) |> hd() |> class_name()
  defp first_type(_descriptor), do: nil

  defp class_name(type), do: type |> String.trim_trailing(";") |> String.replace("/", ".")

  @doc """
  What becomes of a statement that a call is made on, by the key of the call, for
  `SdmapJavaFlow.Reaching.leaving/2`.
  """
  @spec on(String.t()) :: atom()
  def on(key) do
    [_, class, name, descriptor] = Regex.run(~r/^(.*)#(.*?)(\(.*)$/, key)
    call = {class, name, descriptor}
    if executes?(call), do: :done, else: gives(call)
  end

  @doc """
  What a statement does, `nil` if its text is not known; one of Criteria has no
  class if that is not known.
  """
  @spec statement(TextFlow.value()) ::
          {:query, TextFlow.value(), boolean()}
          | {:named | :procedure, String.t()}
          | {:entity, String.t() | nil, Addresses.member()}
          | nil
  def statement(value) do
    with {%{call: {_, name, descriptor} = call}, text} <- Texts.made(value) do
      query? = first_type(descriptor) == "java.lang.String"

      case {@queries[name], text} do
        {nil, [{:class, class}]} -> {:entity, class, call}
        {nil, _} -> {:entity, nil, call}
        {"jpql", [{:text, "\0" <> _} | _]} -> statement(text)
        {"jpql", _} when query? -> {:query, text, false}
        {"sql", _} -> {:query, text, true}
        {"named", [{:text, name}]} -> {:named, name}
        {"procedure", [{:text, name}]} -> {:procedure, name}
        _ -> nil
      end
    end
  end

  @doc "Whether a call executes the statement that it is made on."
  @spec executes?(Addresses.member()) :: boolean()
  def executes?({class, name, _}), do: class in @statements and name in @executing

  @doc """
  The calls whose query `uses/1` reads when the code assembles it, and those
  that execute one, for `ClassFile.parse/2` with the option `addresses`.
  """
  @spec query_targets() :: [{String.t(), String.t()}]
  def query_targets do
    for(o <- @entity_managers ++ @sessions ++ @templates, {n, _} <- @queries, do: {o, n}) ++
      for o <- @statements, n <- @executing, do: {o, n}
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
  in bytecode order. The site of a `from` has the `events` `["load"]` where
  the method makes a query of Criteria that selects this entity
  (`builder.createQuery(Order.class)`).
  """
  @spec uses(map(), String.t()) :: [{use(), map()}]
  def uses(m, method \\ "") do
    first = first_arguments(m)
    sites = ClassFile.call_sites(m, site_targets())
    selected = selected(m, sites)

    Enum.flat_map(sites, &site_uses(first, method, selecting(&1, selected))) ++
      Enum.flat_map(m.arguments, &argument_uses/1)
  end

  # The classes of the queries of Criteria that a method makes, `nil` for one that is
  # no constant, as in a generic DAO.
  defp selected(m, sites) do
    created = for owner <- @builders, Enum.any?(sites, &from?/1), do: {owner, "createQuery"}

    for %{call: {_, _, "(Ljava/lang/Class;)" <> _}} = site <- ClassFile.call_sites(m, created),
        do: List.last(site.classes)
  end

  defp from?(%{call: {owner, name, _}}),
    do: name == "from" and String.ends_with?(owner, ".CriteriaQuery")

  defp selecting(site, selected) do
    if from?(site) and List.last(site.classes) in selected,
      do: Map.put(site, :events, ["load"]),
      else: site
  end

  defp site_targets do
    for(
      owner <- @entity_managers ++ @sessions ++ @templates,
      name <- Map.keys(@queries) ++ @class_reads,
      do: {owner, name}
    ) ++
      for(owner <- @builders, name <- @class_writes, do: {owner, name}) ++
      for(owner <- @criteria, do: {owner, "from"}) ++
      for owner <- @querydsl, name <- @querydsl_reads ++ @querydsl_writes, do: {owner, name}
  end

  defp site_uses(first, method, %{call: {owner, name, descriptor}} = site) do
    text? = first_type(descriptor) == "java.lang.String" or gives(site.call) == :first

    found =
      cond do
        owner in @querydsl -> querydsl(name, site)
        owner in @criteria -> entity("reads", site)
        text? -> by_text(first, method, name, site)
        name in @class_reads -> entity("reads", site)
        true -> nil
      end

    if found, do: [{found, site}], else: []
  end

  # A call whose first parameter is a string: a statement, as the code
  # assembles it (`addresses`) or else as a constant of the call; else the
  # entity of its class constant.
  defp by_text(first, method, name, site) do
    case {@queries[name], first[site(site)] || Enum.map(Enum.take(site.strings, 1), &{:text, &1})} do
      {kind, [_ | _] = value} when kind != nil or name in @class_writes ->
        {:statement,
         Addresses.join([{:text, Texts.mark(site.call, method, site.occurrence)}], value)}

      _ when name in @class_writes ->
        entity("writes", site)

      _ ->
        if name in @class_reads, do: entity("reads", site)
    end
  end

  @doc """
  The value that the code passes as the first argument of a call site
  (`ClassFile.call_sites/2`), from the method's `addresses`, or nil.
  """
  @spec assembled(map(), map()) :: Addresses.value() | nil
  def assembled(m, site), do: first_arguments(m)[site(site)]

  @doc "The values that `assembled/2` gives for each `site/1` of a method."
  @spec first_arguments(map()) :: %{term() => Addresses.value() | nil}
  def first_arguments(m),
    do: Map.new(Map.get(m, :addresses, []), &{site(&1), List.first(&1.arguments)})

  @doc "What tells a call site of a method from the others."
  @spec site(map()) :: {Addresses.member(), non_neg_integer(), boolean()}
  def site(site), do: {site.call, site.occurrence, is_map_key(site, :lambda)}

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
