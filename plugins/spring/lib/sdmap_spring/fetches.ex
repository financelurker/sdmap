# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Fetches do
  @moduledoc """
  The tables that JPA reads with an entity it loads: those of the entities
  and collections that the entity's associations load eagerly (`fetch`
  `EAGER`, for `@ManyToOne` and `@OneToOne` the default), and so on from
  the entities reached, each once, so a circle of associations ends. The
  join or collection table of such an association is read too.

  The associations are those that the `jpa` analyzer puts on the entity
  (`associations` of the attribute `jpa`).
  """

  alias SdmapSpring.{Cascades, Java, Lifecycle}

  @doc """
  The `reads` that loading the entities of `access` (the event `load` of
  its `lifecycle`) adds: of the tables of each entity reached (`tables`,
  by class name), which is loaded too, and of the join and collection
  tables (`collections`, by class name and field); each with the path from
  the entity loaded (`via`), and heuristic if the access is.

  They are possible: a query reads them afterwards, and only for the objects
  that it found and that have such an association. An access by key (`by_key`)
  joins them in its own statement, so they are only possible if it is.
  """
  @spec accesses(
          Cascades.access(),
          Java.t(),
          Lifecycle.entities(),
          %{String.t() => [String.t()]},
          %{{String.t(), String.t()} => [String.t()]}
        ) :: [Cascades.access()]
  def accesses({_type, method, _table, attrs}, java, lifecycles, tables, collections) do
    for %{"entity" => root, "events" => events} <- attrs["lifecycle"] || [],
        "load" in events,
        {found, path} <- walk([{root, []}], java, lifecycles, MapSet.new([root])),
        {table, extra} <- read(found, tables, collections) do
      via = [%{"entity" => root, "path" => Enum.join(path, ".")}]

      {"reads", method, table,
       attrs
       |> Map.take(["heuristic", "lines", "nodes", "runs"])
       |> then(&if(attrs["by_key"], do: &1, else: Map.put(&1, "runs", "possible")))
       |> Map.merge(extra)
       |> Map.put("via", via)}
    end
  end

  defp read({:entity, entity}, tables, _collections) do
    lifecycle = [%{"entity" => entity, "events" => ["load"]}]
    for table <- Map.get(tables, entity, []), do: {table, %{"lifecycle" => lifecycle}}
  end

  defp read({:collection, key}, _tables, collections),
    do: for(table <- Map.get(collections, key, []), do: {table, %{}})

  # What is loaded with the entities of a level, then with those reached,
  # each entity by its first, shortest path.
  defp walk([], _java, _lifecycles, _seen), do: []

  defp walk(level, java, lifecycles, seen) do
    fetched =
      for {entity, path} <- level, %{"field" => field} = a <- eager(java, entity) do
        {{:collection, {entity, field}}, path ++ [field], Map.get(lifecycles, a["target"], [])}
      end

    {next, seen} =
      for({_collection, path, targets} <- fetched, target <- targets, do: {target, path})
      |> Enum.flat_map_reduce(seen, fn {target, _path} = reached, seen ->
        if target in seen, do: {[], seen}, else: {[reached], MapSet.put(seen, target)}
      end)

    for({collection, path, _targets} <- fetched, do: {collection, path}) ++
      for({entity, path} <- next, do: {{:entity, entity}, path}) ++
      walk(next, java, lifecycles, seen)
  end

  defp eager(java, entity),
    do: for(%{"fetch" => "EAGER"} = a <- Cascades.associations(java, entity), do: a)
end
