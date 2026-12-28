# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Cascades do
  @moduledoc """
  The entities that JPA cascades an access to: an access that persists,
  updates or removes objects of an entity does the same to the objects
  its associations reach, where the association says so, and writes their
  tables, so their callbacks run there too. The associations are those
  that the `jpa` analyzer puts on the entity (`associations` of the
  attribute `jpa`), from annotations and XML.

  Each of these events also writes the join and collection tables of the
  entity's own to-many fields (`@ManyToMany`, `@ElementCollection` …),
  which need no cascade.

  | Event | Cascades along an association with |
  |---|---|
  | `persist` | `cascade` `PERSIST`, `MERGE` or `ALL` |
  | `update` | `cascade` `MERGE` or `ALL`; `orphanRemoval = true` removes the orphans (`remove`) |
  | `remove` | `cascade` `REMOVE` or `ALL`, or `orphanRemoval = true` |
  | `load` | never (see `SdmapSpring.Fetches`) |

  Cascades go on from the entities reached, each entity and event once,
  so a circle of associations ends. The concrete entities of a target are
  those of `SdmapSpring.Lifecycle.entities/2`.
  """

  alias SdmapSpring.{Java, Lifecycle}

  @changes ~w(persist update remove)
  @max_depth 16

  @typedoc "An access: its kind, the method, the table and its attributes."
  @type access :: {String.t(), SdmapSdk.Element.t(), String.t(), map()}

  @doc """
  The accesses of cascades from `access`: for each concrete entity that
  the cascades of its `lifecycle` reach, a `writes` of each of its
  tables (`tables`, by class name) with the events cascaded to it, and,
  for it and the entities of `access`, a `writes` of the tables of their
  to-many fields (`collections`, by class name); heuristic or
  possible if the access is. None for an access without `lifecycle`.
  """
  @spec accesses(access(), Java.t(), Lifecycle.entities(), tables, tables) :: [access()]
        when tables: %{String.t() => [String.t()]}
  def accesses({_type, method, _table, attrs}, java, lifecycles, tables, collections) do
    start = for %{"entity" => e, "events" => events} <- attrs["lifecycle"] || [], do: {e, events}
    reached = reach(start, java, lifecycles)
    base = Map.take(attrs, ["heuristic", "lines", "nodes", "runs"])

    cascaded =
      for {entity, events} <- reached, table <- Map.get(tables, entity, []) do
        lifecycle = [%{"entity" => entity, "events" => events}]
        {"writes", method, table, Map.put(base, "lifecycle", lifecycle)}
      end

    collected =
      for {entity, events} <- start ++ reached,
          Enum.any?(events, &(&1 in @changes)),
          table <- Map.get(collections, entity, []),
          uniq: true,
          do: {"writes", method, table, base}

    cascaded ++ collected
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
    for %{"target" => target} = association <- associations(java, entity),
        cascaded = cascaded(association, events),
        cascaded != [],
        do: {target, cascaded}
  end

  @doc "The associations that the `jpa` analyzer put on an entity (a class name)."
  @spec associations(Java.t(), String.t()) :: [map()]
  def associations(java, entity) do
    case java.types[entity] do
      %{attributes: %{"jpa" => %{"associations" => associations}}} -> associations
      _ -> []
    end
  end

  defp cascaded(association, events) do
    types = association["cascade"] || []
    orphans? = association["orphan_removal"] == true
    any? = &Enum.any?(&1, fn t -> t in types end)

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
