# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Cascades do
  @moduledoc """
  The entities that JPA cascades an access to: an access that persists,
  updates or removes objects of an entity does the same to the objects
  its associations (`@OneToOne`, `@OneToMany`, `@ManyToOne`,
  `@ManyToMany`, of `jakarta.persistence` or `javax.persistence`) reach,
  where the association says so, and writes their tables, so their
  callbacks run there too.

  | Event | Cascades along an association with |
  |---|---|
  | `persist` | `cascade` `PERSIST`, `MERGE` or `ALL` |
  | `update` | `cascade` `MERGE` or `ALL`; `orphanRemoval = true` removes the orphans (`remove`) |
  | `remove` | `cascade` `REMOVE` or `ALL`, or `orphanRemoval = true` |
  | `load` | never (fetching is not cascading) |

  Cascades go on from the entities reached, each entity and event once,
  so a circle of associations ends. The fields are those of the entity
  and its super classes (`SdmapSpring.Java.fields/2`); the target is the
  field's class or its collection's element type, and its concrete
  entities are those of `SdmapSpring.Lifecycle.entities/2`.
  """

  alias SdmapSpring.{Java, Lifecycle}

  @packages ["jakarta.persistence.", "javax.persistence."]
  @associations ~w(OneToOne OneToMany ManyToOne ManyToMany)
  @max_depth 16

  @typedoc "An access: its kind, the method, the table and its attributes."
  @type access :: {String.t(), SdmapSdk.Element.t(), String.t(), map()}

  @doc """
  The accesses of cascades from `access`: for each concrete entity that
  the cascades of its `lifecycle` reach, a `writes` of each of its
  tables (`tables`, by class name) with the events cascaded to it,
  heuristic if the access is. None for an access without `lifecycle`.
  """
  @spec accesses(access(), Java.t(), Lifecycle.entities(), %{String.t() => [String.t()]}) ::
          [access()]
  def accesses({_type, method, _table, attrs}, java, lifecycles, tables) do
    start = for %{"entity" => e, "events" => events} <- attrs["lifecycle"] || [], do: {e, events}

    for {entity, events} <- reach(start, java, lifecycles),
        table <- Map.get(tables, entity, []),
        do: {"writes", method, table, cascaded_attrs(attrs, entity, events)}
  end

  defp cascaded_attrs(attrs, entity, events) do
    lifecycle = %{"lifecycle" => [%{"entity" => entity, "events" => events}]}
    if attrs["heuristic"] == true, do: Map.put(lifecycle, "heuristic", true), else: lifecycle
  end

  @doc """
  The concrete entities that cascades from `start` (concrete entities by
  class name, each with its events) reach, each with the events cascaded
  to it, sorted; `start` itself only where a cascade comes back to it
  with other events.
  """
  @spec reach([{String.t(), [String.t()]}], Java.t(), Lifecycle.entities()) ::
          [{String.t(), [String.t()]}]
  def reach(start, java, lifecycles) do
    seen = MapSet.new(for {e, events} <- start, event <- events, do: {e, event})

    start
    |> Enum.sort()
    |> walk(java, lifecycles, seen, %{}, 0)
    |> Enum.map(fn {e, events} -> {e, Enum.sort(events)} end)
    |> Enum.sort()
  end

  defp walk([], _java, _lifecycles, _seen, found, _depth), do: found
  defp walk(_next, _java, _lifecycles, _seen, found, @max_depth), do: found

  defp walk(current, java, lifecycles, seen, found, depth) do
    reached =
      for {entity, events} <- current,
          {target, cascaded} <- targets(java, entity, events),
          concrete <- Map.get(lifecycles, target, []),
          event <- cascaded,
          not MapSet.member?(seen, {concrete, event}),
          uniq: true,
          do: {concrete, event}

    seen = Enum.into(reached, seen)

    found =
      Enum.reduce(reached, found, fn {e, event}, acc ->
        Map.update(acc, e, [event], &[event | &1])
      end)

    next =
      reached
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()

    walk(next, java, lifecycles, seen, found, depth + 1)
  end

  # The classes that the associations of an entity reach, each with the
  # events cascaded to it from `events`, by field name.
  defp targets(java, entity, events) do
    case java.types[entity] do
      nil ->
        []

      class ->
        for {_name, field} <- java |> Java.fields(class) |> Enum.sort(),
            association = association(field),
            association != nil,
            cascaded = cascaded(association, events),
            cascaded != [],
            target = Java.element_type(field),
            is_binary(target),
            do: {target, cascaded}
    end
  end

  defp association(field) do
    Enum.find(field["annotations"] || [], fn
      %{"type" => type} when is_binary(type) ->
        Enum.any?(@packages, fn p -> Enum.any?(@associations, &(type == p <> &1)) end)

      _ ->
        false
    end)
  end

  defp cascaded(association, events) do
    types =
      for %{"constant" => c} <- Java.values(association, "cascade"), into: MapSet.new(), do: c

    orphans? = true in Java.values(association, "orphanRemoval")
    any? = &Enum.any?(&1, fn t -> MapSet.member?(types, t) end)

    events
    |> Enum.flat_map(fn
      "persist" -> if any?.(~w(PERSIST MERGE ALL)), do: ["persist"], else: []
      "update" -> if(any?.(~w(MERGE ALL)), do: ["update"], else: []) ++ orphan(orphans?)
      "remove" -> if any?.(~w(REMOVE ALL)) or orphans?, do: ["remove"], else: []
      _load -> []
    end)
    |> Enum.uniq()
  end

  defp orphan(true), do: ["remove"]
  defp orphan(false), do: []
end
