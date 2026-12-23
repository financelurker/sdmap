# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Daos do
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
  """

  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @max_depth 5

  @typedoc "Access of a method whose entity its class does not know: `{method, type}`."
  @type unresolved :: {Element.t(), String.t()}

  @typedoc "The calls of a method: `{method, [{owner, name}]}`."
  @type calls :: {Element.t(), [{String.t(), String.t()}]}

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
  tables (see `SdmapSpring.Data`).
  """
  @spec access(Java.t(), %{String.t() => [String.t()]}, [unresolved()], [calls()]) :: [
          {String.t(), Element.t(), String.t(), map()}
        ]
  def access(_java, _entities, [], _calls), do: []

  def access(java, entities, unresolved, calls) do
    open =
      unresolved
      |> Enum.group_by(fn {m, _} -> {class_of(m), Java.method_name(m)} end, &elem(&1, 1))
      |> Map.new(fn {k, types} -> {k, types |> Enum.uniq() |> Enum.sort()} end)
      |> spread(calls, 0)

    bases = MapSet.new(Map.keys(open), &elem(&1, 0))
    implementers = implementers(java)

    for {caller, list} <- calls,
        {owner, name} <- list,
        {base, bound} <- bindings(java, caller, owner, implementers),
        MapSet.member?(bases, base.key),
        types = open[{base.key, name}],
        types != nil,
        tables = entity_tables(entities, base, bound),
        type <- types,
        table <- tables,
        uniq: true,
        do:
          {type, caller, table,
           Java.with_lines(%{"heuristic" => true}, Java.call_lines(caller, {owner, name}))}
  end

  defp class_of(method), do: method.key |> String.split("#", parts: 2) |> hd()

  # A method of a generic class that calls an open method of its own class
  # is open with the same accesses, up to @max_depth calls deep.
  defp spread(open, _calls, depth) when depth >= @max_depth, do: open

  defp spread(open, calls, depth) do
    found =
      for {caller, list} <- calls,
          class = class_of(caller),
          {^class, name} <- list,
          types <- [open[{class, name}]],
          types != nil,
          reduce: %{} do
        acc -> Map.update(acc, {class, Java.method_name(caller)}, types, &(&1 ++ types))
      end

    next =
      Map.merge(open, found, fn _key, a, b -> (a ++ b) |> Enum.uniq() |> Enum.sort() end)

    if next == open, do: open, else: spread(next, calls, depth + 1)
  end

  # The generic classes a call may run in, each with its type parameters
  # bound: along the super classes of the receiver (the owner of the call
  # or a class that implements it), of the caller's own class for a call
  # of the generic class itself, and by the type of a field of the
  # caller's class.
  defp bindings(java, caller, owner, implementers) do
    own = for {base, _} = pair <- lineage(java, class_of(caller)), base.key == owner, do: pair

    for(
      receiver <- [owner | Map.get(implementers, owner, [])],
      pair <- lineage(java, receiver),
      do: pair
    ) ++
      own ++ field_bindings(java, caller, owner, implementers)
  end

  # A field of the caller's class whose type is the call's owner with type
  # arguments binds the owner's type parameters, or, for an interface, the
  # type parameters of a class that implements it with its own.
  defp field_bindings(java, caller, owner, implementers) do
    case java.types[class_of(caller)] do
      nil ->
        []

      class ->
        for {_name, field} <- Enum.sort(Java.fields(java, class)),
            is_binary(field["generic_type"]),
            {^owner, [_ | _] = args} <- [Java.type_arguments(field["generic_type"])],
            key <- [owner | Map.get(implementers, owner, [])],
            %Element{} = target <- [java.types[key]],
            bound = bind(target, owner, args),
            bound != %{},
            uniq: true,
            do: {target, bound}
    end
  end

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

  # The super classes of a class that the map knows, each with its type
  # parameters bound to the arguments the class below gives them.
  defp lineage(java, key), do: lineage(java, java.types[key], %{}, 0)

  defp lineage(_java, nil, _bound, _depth), do: []
  defp lineage(_java, _class, _bound, depth) when depth > @max_depth, do: []

  defp lineage(java, class, bound, depth) do
    super = class.attributes["generic_super"] || class.attributes["super"]

    case super && java.types[raw(super)] do
      nil ->
        []

      base ->
        {_raw, args} = Java.type_arguments(super)
        args = Enum.map(args, &Map.get(bound, &1, &1))
        params = base.attributes["type_parameters"] || []
        bound = Map.new(params, &{&1, nil}) |> Map.merge(Map.new(Enum.zip(params, args)))
        [{base, bound} | lineage(java, base, bound, depth + 1)]
    end
  end

  defp raw(type), do: type |> Java.type_arguments() |> elem(0)

  # The tables of the first type argument of the base that is an entity.
  defp entity_tables(entities, base, bound) do
    Enum.find_value(base.attributes["type_parameters"] || [], [], fn p ->
      with arg when is_binary(arg) <- bound[p], do: entities[arg]
    end)
  end
end
