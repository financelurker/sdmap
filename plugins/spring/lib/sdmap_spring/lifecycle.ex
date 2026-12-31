# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Lifecycle do
  @moduledoc """
  The attribute `lifecycle` of `reads` and `writes` links (see the
  specification's link types): where an access surely goes through the
  life of an entity's objects, which entities and events, so that readers
  run the entity's callbacks there.

  Only these accesses have it:

  | Access | Events |
  |---|---|
  | Spring Data `save…` | `persist`, `update` |
  | `delete` and `remove` (an entity) | `remove` |
  | other `delete…` and `remove…`, which find what they remove first | `load`, `remove` |
  | `find…`, `get…`, `read…`, `query…`, `search…`, `stream…` | `load` |
  | `EntityManager` or Hibernate `Session`: `persist`, `save` | `persist` |
  | `merge`, `saveOrUpdate` | `persist`, `update` |
  | `update` | `update` |
  | `remove`, `delete` | `remove` |
  | `find`, `get`, `byId`, `loadAll`, `refresh`, a query that selects entities | `load` |

  Batch deletes (`…InBatch`), `count…`, `exists…`, references
  (`getReference…`, `getById`, `getOne`, Hibernate's `load`), queries
  that select no entities, bulk updates and deletes, SQL, `StatelessSession`
  and JDBC go past the life of objects and have none.

  An access also goes through the life of the entities that JPA cascades
  it to (`SdmapSpring.Cascades`), on links to their tables.

  The entities are the concrete ones: the class that an access names and
  each entity below it that is not abstract, by class name, sorted.

  The same events tell the `operations` of a `writes` link: `persist`
  creates, `update` updates and `remove` deletes objects.
  """

  alias SdmapReach.EveryWay
  alias SdmapSdk.Element

  @sessions ~w(jakarta.persistence.EntityManager javax.persistence.EntityManager
               org.hibernate.Session org.hibernate.SharedSessionContract)

  @operations %{
    "persist" => "create",
    "update" => "update",
    "remove" => "delete",
    "load" => "read"
  }

  @typedoc "The concrete entities below each entity, by class name."
  @type entities :: %{String.t() => [String.t()]}

  @doc """
  The concrete entities below each of `entity_keys` (itself included, if
  it is not abstract), over the classes of the map by id.
  """
  @spec entities([String.t()], %{String.t() => Element.t()}) :: entities()
  def entities(entity_keys, class_by_id) do
    by_key = class_by_id |> Map.values() |> Enum.sort_by(& &1.id) |> Map.new(&{&1.key, &1})
    keys = MapSet.new(entity_keys)

    for key <- Enum.sort(entity_keys),
        class = by_key[key],
        not abstract?(class),
        above <- lineage(class, by_key, keys),
        reduce: %{} do
      acc -> Map.update(acc, above, [key], &[key | &1])
    end
    |> Map.new(fn {k, v} -> {k, v |> Enum.uniq() |> Enum.sort()} end)
  end

  # The entity itself and the entities above it.
  defp lineage(class, by_key, keys), do: lineage(class, by_key, keys, [], 0)

  defp lineage(nil, _by_key, _keys, acc, _depth), do: acc

  defp lineage(class, by_key, keys, acc, depth) do
    acc =
      if MapSet.member?(keys, class.key) and class.key not in acc,
        do: [class.key | acc],
        else: acc

    parent = class.attributes["super"]

    if depth < 16 and is_binary(parent) and parent not in acc,
      do: lineage(by_key[parent], by_key, keys, acc, depth + 1),
      else: acc
  end

  defp abstract?(%Element{attributes: a}), do: "abstract" in List.wrap(a["access"])

  @doc "The events of a Spring Data repository method, by its name."
  @spec repository_events(String.t()) :: [String.t()]
  def repository_events(name) do
    cond do
      String.ends_with?(name, "InBatch") -> []
      name in ~w(getReferenceById getById getOne) -> []
      String.starts_with?(name, "save") -> ~w(persist update)
      name in ~w(delete remove) -> ["remove"]
      prefixed?(name, ~w(delete remove)) -> ~w(load remove)
      prefixed?(name, ~w(find get read query search stream)) -> ["load"]
      true -> []
    end
  end

  @doc """
  The events of a Spring Data repository method of the map: as
  `repository_events/1` says, but a finder loads entities only if what it
  returns may hold them (`generic_returns`, else `returns`): not if it
  names a class of the map that is no entity, such as a projection, nor
  if it returns a value of `java.lang` or a primitive.
  """
  @spec method_events(Element.t(), %{String.t() => term()}, %{String.t() => term()}) ::
          [String.t()]
  def method_events(%Element{attributes: a} = method, entities, classes) do
    events = method |> SdmapSpring.Java.method_name() |> repository_events()

    if events == ["load"] and not returns_entities?(a, entities, classes),
      do: [],
      else: events
  end

  @doc """
  The entities that a query method (`@Query` or a named query that
  selects, not `@Modifying`) loads: the entities its return type names
  (`generic_returns`, else `returns`), sorted; `default` (the entity of
  its repository) if the type may hold entities but names none, such as
  `Object`; none for a projection, a value of `java.lang` or a primitive.
  """
  @spec query_entities(Element.t(), %{String.t() => term()}, %{String.t() => term()}, term()) ::
          [String.t()]
  def query_entities(%Element{attributes: a}, entities, classes, default) do
    case a |> types() |> Enum.filter(&Map.has_key?(entities, &1)) do
      [] -> if returns_entities?(a, entities, classes) and default, do: [default], else: []
      named -> named |> Enum.uniq() |> Enum.sort()
    end
  end

  defp types(a) do
    Regex.scan(
      ~r/[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*/,
      a["generic_returns"] || a["returns"] || ""
    )
    |> List.flatten()
  end

  defp returns_entities?(a, entities, classes) do
    types = types(a)

    cond do
      Enum.any?(types, &Map.has_key?(entities, &1)) ->
        true

      Enum.any?(types, &Map.has_key?(classes, &1)) ->
        false

      Enum.any?(types, &(String.starts_with?(&1, "java.lang.") and &1 != "java.lang.Object")) ->
        false

      types in [[], ["void"], ["long"], ["int"], ["boolean"]] ->
        false

      true ->
        true
    end
  end

  defp prefixed?(name, prefixes), do: Enum.any?(prefixes, &String.starts_with?(name, &1))

  @doc """
  The events of a call of `EntityManager`, `Session` or
  `HibernateTemplate` that names an entity, by its owner and name.
  """
  @spec call_events(String.t(), String.t()) :: [String.t()]
  def call_events(owner, name) do
    cond do
      owner in @sessions or String.starts_with?(owner, "org.springframework.orm.hibernate") ->
        session_events(name)

      String.starts_with?(owner, "com.querydsl.") and name == "selectFrom" ->
        ["load"]

      true ->
        []
    end
  end

  defp session_events(name) when name in ~w(persist save), do: ["persist"]
  defp session_events(name) when name in ~w(merge saveOrUpdate), do: ~w(persist update)
  defp session_events("update"), do: ["update"]
  defp session_events(name) when name in ~w(remove delete), do: ["remove"]
  defp session_events(name) when name in ~w(find get byId loadAll refresh), do: ["load"]
  defp session_events(_name), do: []

  @doc """
  `attrs` with the `lifecycle` of an access to `entity` (a class name)
  with `events`; unchanged if there are none or no concrete entity.
  """
  @spec put(map(), entities(), String.t() | nil, [String.t()]) :: map()
  def put(attrs, _entities, _entity, []), do: attrs
  def put(attrs, _entities, nil, _events), do: attrs

  def put(attrs, entities, entity, events) do
    case Map.get(entities, entity, []) do
      [] -> attrs
      keys -> merge(attrs, for(k <- keys, do: %{"entity" => k, "events" => Enum.sort(events)}))
    end
  end

  @doc """
  The `operations` of an access with `events`, sorted; what is loaded only to
  be removed is no operation of its own.
  """
  @spec operations([String.t()]) :: [map()]
  def operations(events) do
    events = if events -- ["load"] == [], do: events, else: events -- ["load"]

    for(event <- events, do: %{"operation" => @operations[event]}) |> Enum.uniq() |> Enum.sort()
  end

  @doc "`attrs` with `lifecycle` joined with that of `other`: events by entity, sorted."
  @spec merge(map(), [map()] | nil) :: map()
  def merge(attrs, nil), do: attrs
  def merge(attrs, []), do: attrs

  def merge(attrs, other) do
    joined =
      (Map.get(attrs, "lifecycle", []) ++ other)
      |> Enum.group_by(& &1["entity"], & &1["events"])
      |> Enum.sort()
      |> Enum.map(fn {entity, events} ->
        %{"entity" => entity, "events" => events |> Enum.concat() |> Enum.uniq() |> Enum.sort()}
      end)

    Map.put(attrs, "lifecycle", joined)
  end

  @either ["persist", "update"]

  @doc """
  The attributes of a link that stands for the `found` ones of a `method`, which with
  both of `persist` and `update` say which of the two happens on every way through the
  method (`surely`): by calls that only create, such as `persist(order)`, or only update.
  """
  @spec put_surely(map(), [map()], Element.t()) :: map()
  def put_surely(%{"lifecycle" => lifecycle} = attrs, found, method) do
    lifecycle =
      for %{"entity" => entity, "events" => events} = entry <- lifecycle do
        surely = if @either -- events == [], do: surely(entity, found, method), else: []
        if surely == [], do: entry, else: Map.put(entry, "surely", surely)
      end

    %{attrs | "lifecycle" => lifecycle}
  end

  def put_surely(attrs, _found, _method), do: attrs

  defp surely(entity, found, method) do
    # What each node does: of a call that may do several things, none is sure.
    by_node =
      for %{"nodes" => nodes, "lifecycle" => entries} = access <- found,
          %{"entity" => ^entity, "events" => events} <- entries,
          node <- nodes,
          reduce: %{} do
        by_node ->
          does = if access["runs"] == "possible", do: :possible, else: events -- ["load"]
          Map.update(by_node, node, [does], &[does | &1])
      end

    for event <- @either,
        nodes = for({node, does} <- by_node, Enum.uniq(does) == [[event]], do: node),
        EveryWay.passes?(method.attributes["control_flow"], nodes),
        do: event
  end
end
