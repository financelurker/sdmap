# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Daos do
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
  """

  alias SdmSdk.Element
  alias SdmSpring.Java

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
  tables (see `SdmSpring.Data`).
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

    bases = MapSet.new(Map.keys(open), &elem(&1, 0))
    implementers = implementers(java)

    for {caller, list} <- calls,
        {owner, name} <- list,
        receiver <- [owner | Map.get(implementers, owner, [])],
        {base, bound} <- lineage(java, receiver),
        MapSet.member?(bases, base.key),
        types = open[{base.key, name}],
        types != nil,
        tables = entity_tables(entities, base, bound),
        type <- types,
        table <- tables,
        uniq: true,
        do: {type, caller, table, %{"heuristic" => true}}
  end

  defp class_of(method), do: method.key |> String.split("#", parts: 2) |> hd()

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
