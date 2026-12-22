# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.Model do
  @moduledoc """
  The graph that the classes of an object-graph mapper, such as Spring
  Data Neo4j, describe, whatever its annotations: what an entity is stored
  as (`facts/2`, `mappings/2`) and what its relationships reach
  (`reach/3`, `along/3`). The analyzer of each mapper reads its classes
  into a `t:t/0`.
  """

  alias SdmapCypher.Contracts

  @max_depth 16

  @typedoc "A property: the field, its name in the graph, its type, and whether it identifies."
  @type property :: {String.t(), String.t(), String.t() | nil, boolean()}

  @typedoc """
  A field that holds relationships: their type (nil if not known), whether
  they lead to the entity itself (`incoming`), the class `held` that holds
  their properties, if any, and the entity `target` they lead to with the
  path of fields to it, such as `["actors", "person"]`.
  """
  @type relation :: %{
          field: String.t(),
          type: String.t() | nil,
          incoming: boolean(),
          held: String.t() | nil,
          target_path: [String.t()],
          target: String.t() | nil
        }

  @typedoc """
  The classes by name: entities with their labels, their own first, and
  classes that hold the properties of relationships, without labels. Such
  a class has a `type` if the mapper also loads and saves its objects by
  themselves, as relationships of that type; its relations then lead to
  the two ends and have no type.
  """
  @type t :: %{
          String.t() => %{
            labels: [String.t()],
            type: String.t() | nil,
            properties: [property()],
            relations: [relation()]
          }
        }

  @typedoc "Something in the graph that an entity reaches, with the path of fields to it."
  @type reached :: {Contracts.ref(), [String.t()]}

  @doc "Whether the class of this name is stored as nodes."
  @spec node?(t(), String.t() | nil) :: boolean()
  def node?(model, name), do: labels(model, name) != []

  @doc "What the objects of a class are stored as; nothing for a class that is no entity."
  @spec refs(t(), String.t() | nil) :: [Contracts.ref()]
  def refs(model, name) do
    case model do
      %{^name => %{type: type}} when type != nil -> [{:relationship, type}]
      _ -> for label <- labels(model, name), do: {:node, label}
    end
  end

  @doc "The labels of an entity, its own first; none for another class."
  @spec labels(t(), String.t() | nil) :: [String.t()]
  def labels(model, name), do: get(model, name, :labels)

  defp get(model, name, key) do
    case model do
      %{^name => class} -> Map.fetch!(class, key)
      _ -> []
    end
  end

  @doc """
  The classes that the entities `roots` reach through their
  relationships, themselves included, sorted.
  """
  @spec closure(t(), [String.t()]) :: [String.t()]
  def closure(model, roots),
    do: model |> closure(Enum.sort(roots), %{}) |> Map.keys() |> Enum.sort()

  defp closure(_model, [], seen), do: seen

  defp closure(model, [name | rest], seen) do
    if Map.has_key?(seen, name) or refs(model, name) == [] do
      closure(model, rest, seen)
    else
      targets = for r <- get(model, name, :relations), r.target != nil, do: r.target
      closure(model, targets ++ rest, Map.put(seen, name, true))
    end
  end

  @doc "What an entity says about its labels and relationship types."
  @spec facts(t(), String.t()) :: [Contracts.fact()]
  def facts(model, name) do
    {stored, identifier} = stored(model, name)

    nodes =
      for label <- labels(model, name),
          do: {{:node, label}, %{properties: stored, identifier: identifier}}

    own =
      for {:relationship, _} = ref <- refs(model, name),
          do: {ref, %{properties: stored, identifier: identifier, ends: ends(model, name)}}

    relationships =
      for %{type: type} = r when type != nil <- get(model, name, :relations) do
        {held, identifier} = stored(model, r.held)
        others = if r.target, do: labels(model, r.target), else: [nil]

        {{:relationship, type},
         %{
           properties: held,
           identifier: identifier,
           ends:
             for(
               own <- labels(model, name),
               other <- others,
               do: if(r.incoming, do: {other, own}, else: {own, other})
             )
         }}
      end

    nodes ++ own ++ relationships
  end

  # Between which labels the relationships of a class lead.
  defp ends(model, name) do
    {from, to} = model |> get(name, :relations) |> Enum.split_with(& &1.incoming)

    labels = fn relations ->
      case Enum.flat_map(relations, &labels(model, &1.target)) do
        [] -> [nil]
        labels -> labels
      end
    end

    for a <- labels.(from), b <- labels.(to), do: {a, b}
  end

  defp stored(model, name) do
    properties = get(model, name, :properties)

    {for({_, property, type, _} <- properties, do: {property, type}),
     for({_, property, _, true} <- properties, do: property)}
  end

  @doc """
  What an entity and the classes that hold its relationships
  are stored as: class, ref, the fields with their names there, and
  whether the fields hold relationships.
  """
  @spec mappings(t(), String.t()) ::
          [{String.t(), Contracts.ref(), [{String.t(), String.t()}], boolean()}]
  def mappings(model, name) do
    relations = Enum.filter(get(model, name, :relations), & &1.type)

    for(ref <- refs(model, name), do: {name, ref, columns(model, name), false}) ++
      for {type, same} <- Enum.group_by(relations, & &1.type) do
        {name, {:relationship, type}, for(r <- same, do: {r.field, type}), true}
      end ++
      for %{held: held} = r when held != nil <- relations do
        {held, {:relationship, r.type}, columns(model, held), false}
      end
  end

  defp columns(model, name),
    do: for({field, property, _, _} <- get(model, name, :properties), do: {field, property})

  @doc """
  What an entity reaches through its relationships, each with the first
  shortest path of fields, as mappers load and save it; `depth`
  limits how far (1 for the entity's own relationships).
  """
  @spec reach(t(), String.t(), non_neg_integer()) :: [reached()]
  def reach(model, name, depth \\ @max_depth),
    do: walk(model, [{name, []}], %{name => true}, depth, [])

  defp walk(_model, [], _seen, _depth, acc), do: Enum.reverse(acc)
  defp walk(_model, _current, _seen, 0, acc), do: Enum.reverse(acc)

  defp walk(model, current, seen, depth, acc) do
    steps = for {name, path} <- current, r <- get(model, name, :relations), do: {r, path}
    acc = Enum.reduce(steps, acc, fn {r, path}, acc -> refs(model, r, path) ++ acc end)

    next =
      for {%{target: target} = r, path} when target != nil <- steps,
          not Map.has_key?(seen, target),
          do: {target, path ++ r.target_path}

    next = Enum.uniq_by(next, &elem(&1, 0))
    walk(model, next, Enum.into(next, seen, &{elem(&1, 0), true}), depth - 1, acc)
  end

  defp refs(model, r, path) do
    for(label <- labels(model, r.target), do: {{:node, label}, path ++ r.target_path}) ++
      if r.type, do: [{{:relationship, r.type}, path ++ [r.field]}], else: []
  end

  @doc """
  How a mapper accesses an entity: loading and saving reads and writes what
  it is stored as and, up to `depth`, all it reaches, with the path in
  `via`; deleting it also deletes its own relationships; counting reads
  only the entity's own.
  """
  @spec access(t(), String.t(), :load | :save | :delete | :count, non_neg_integer() | :all) ::
          [{Contracts.access(), Contracts.ref(), map()}]
  def access(model, entity, how, depth \\ :all) do
    type = if how in [:save, :delete], do: "writes", else: "reads"
    own = refs(model, entity)

    reached =
      case how do
        :count -> []
        :delete -> for {{:relationship, _}, _} = r <- reach(model, entity, 1), do: r
        _ when depth == :all -> reach(model, entity)
        _ -> reach(model, entity, depth)
      end

    for(ref <- own, do: {type, ref, %{}}) ++
      for {ref, path} <- reached, ref not in own, do: {type, ref, via(entity, path)}
  end

  @doc "The attribute `via` of what a path of fields from an entity reaches."
  @spec via(String.t(), [String.t()]) :: map()
  def via(entity, path),
    do: %{"via" => [%{"entity" => entity, "path" => Enum.join(path, ".")}]}

  @doc "What a path of fields from an entity reaches (`actors.person.name`)."
  @spec along(t(), String.t(), [String.t()]) :: [reached()]
  def along(model, name, fields), do: along(model, name, fields, [])

  defp along(_model, _name, [], _path), do: []

  defp along(model, name, [field | rest], path) do
    case Enum.find(get(model, name, :relations), &(&1.field == field)) do
      nil ->
        []

      r ->
        # A path through a relationship's own class names its target too.
        rest =
          if List.starts_with?(rest, tl(r.target_path)), do: rest -- tl(r.target_path), else: rest

        refs(model, r, path) ++ along(model, r.target, rest, path ++ r.target_path)
    end
  end
end
