# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Neo4jModel do
  @moduledoc """
  The graph that the classes of Spring Data Neo4j describe:

    * A class with `@Node` is stored as nodes with its labels (`value`,
      `labels`, `primaryLabel`, else the class's simple name) and those of
      its super classes with `@Node`.
    * Its fields are properties (`@Property`, else the field's name),
      except an `@Id` that the database generates, `@DynamicLabels`,
      transient fields and relationships.
    * A field with `@Relationship`, or whose type is a `@Node` or
      `@RelationshipProperties` class, holds relationships: their type is
      the annotation's (`type`, `value`), else the field's name as
      Spring Data writes it (`actedIn` is `ACTED_IN`). The keys of a map
      of nodes are types that are not known.
    * A `@RelationshipProperties` class holds the properties of a
      relationship and, with `@TargetNode`, the node it leads to.

  Classes are looked up in the types of a `SdmapSpring.Java` index.
  """

  alias SdmapCypher.Contracts
  alias SdmapSpring.Java

  @schema "org.springframework.data.neo4j.core.schema."
  @ids [@schema <> "Id", "org.springframework.data.annotation.Id"]
  @not_stored [
    "org.springframework.data.annotation.Transient",
    @schema <> "DynamicLabels",
    @schema <> "RelationshipId",
    @schema <> "TargetNode"
  ]
  @max_depth 16

  @typedoc "Something in the graph that an entity reaches, with the path of fields to it."
  @type reached :: {Contracts.ref(), [String.t()]}

  @typep relation :: %{
           field: String.t(),
           type: String.t() | nil,
           incoming: boolean(),
           properties_class: String.t() | nil,
           target_path: [String.t()],
           target: String.t() | nil
         }

  @doc "Whether the class of this name is a `@Node`."
  @spec node?(Java.t(), String.t()) :: boolean()
  def node?(java, name), do: annotated?(java, name, "Node")

  @doc "The labels of a `@Node` class, its own first; none for another class."
  @spec labels(Java.t(), String.t()) :: [String.t()]
  def labels(java, name) do
    case java.types[name] do
      nil ->
        []

      class ->
        for c <- Java.super_classes(java, class),
            a <- Enum.take(Java.find(java, Java.annotations(c), @schema <> "Node"), 1),
            label <- own_labels(a, c),
            uniq: true,
            do: label
    end
  end

  defp own_labels(annotation, class) do
    named =
      List.wrap(Java.string(annotation, "primaryLabel")) ++
        Java.values(annotation, "value") ++ Java.values(annotation, "labels")

    case Enum.filter(named, &(is_binary(&1) and &1 != "")) do
      [] -> [class.key |> String.split([".", "$"]) |> List.last()]
      labels -> labels
    end
  end

  @doc """
  The classes that the `@Node` classes `roots` reach through their
  relationships, themselves included, sorted.
  """
  @spec closure(Java.t(), [String.t()]) :: [String.t()]
  def closure(java, roots),
    do: java |> closure(Enum.sort(roots), %{}) |> Map.keys() |> Enum.sort()

  defp closure(_java, [], seen), do: seen

  defp closure(java, [name | rest], seen) do
    if Map.has_key?(seen, name) or not node?(java, name) do
      closure(java, rest, seen)
    else
      targets = for r <- relations(java, name), r.target != nil, do: r.target
      closure(java, targets ++ rest, Map.put(seen, name, true))
    end
  end

  @doc "What a `@Node` class says about its labels and relationship types."
  @spec facts(Java.t(), String.t()) :: [Contracts.fact()]
  def facts(java, name) do
    {properties, identifier} = properties(java, name)
    stored = for {_field, property, type} <- properties, do: {property, type}

    nodes =
      for label <- labels(java, name),
          do: {{:node, label}, %{properties: stored, identifier: identifier}}

    relationships =
      for %{type: type} = r when type != nil <- relations(java, name) do
        {held, identifier} = held_properties(java, r)
        others = if r.target, do: labels(java, r.target), else: [nil]

        {{:relationship, type},
         %{
           properties: for({_, property, t} <- held, do: {property, t}),
           identifier: identifier,
           ends:
             for(
               own <- labels(java, name),
               other <- others,
               do: if(r.incoming, do: {other, own}, else: {own, other})
             )
         }}
      end

    nodes ++ relationships
  end

  defp held_properties(_java, %{properties_class: nil}), do: {[], []}
  defp held_properties(java, %{properties_class: name}), do: properties(java, name)

  @doc """
  What a `@Node` class and the `@RelationshipProperties` classes it uses
  are stored as: class, ref, the fields with their names there, and
  whether the fields hold relationships.
  """
  @spec mappings(Java.t(), String.t()) ::
          [{String.t(), Contracts.ref(), [{String.t(), String.t()}], boolean()}]
  def mappings(java, name) do
    relations = Enum.filter(relations(java, name), & &1.type)

    for(label <- labels(java, name), do: {name, {:node, label}, columns(java, name), false}) ++
      for {type, same} <- Enum.group_by(relations, & &1.type) do
        {name, {:relationship, type}, for(r <- same, do: {r.field, type}), true}
      end ++
      for %{properties_class: held} = r when held != nil <- relations do
        {held, {:relationship, r.type}, columns(java, held), false}
      end
  end

  defp columns(java, name) do
    {properties, _identifier} = properties(java, name)
    for {field, property, _type} <- properties, do: {field, property}
  end

  @doc """
  What an entity reaches through its relationships, each with the first
  shortest path of fields, as Spring Data loads and saves it; `depth`
  limits how far (1 for the entity's own relationships).
  """
  @spec reach(Java.t(), String.t(), pos_integer()) :: [reached()]
  def reach(java, name, depth \\ @max_depth),
    do: walk(java, [{name, []}], %{name => true}, depth, [])

  defp walk(_java, [], _seen, _depth, acc), do: Enum.reverse(acc)
  defp walk(_java, _current, _seen, 0, acc), do: Enum.reverse(acc)

  defp walk(java, current, seen, depth, acc) do
    steps = for {name, path} <- current, r <- relations(java, name), do: {r, path}
    acc = Enum.reduce(steps, acc, fn {r, path}, acc -> refs(java, r, path) ++ acc end)

    next =
      for {%{target: target} = r, path} when target != nil <- steps,
          not Map.has_key?(seen, target),
          do: {target, path ++ r.target_path}

    next = Enum.uniq_by(next, &elem(&1, 0))
    walk(java, next, Enum.into(next, seen, &{elem(&1, 0), true}), depth - 1, acc)
  end

  defp refs(java, r, path) do
    for(label <- labels(java, r.target), do: {{:node, label}, path ++ r.target_path}) ++
      if r.type, do: [{{:relationship, r.type}, path ++ [r.field]}], else: []
  end

  @doc "What a path of fields from an entity reaches (`actors.person.name`)."
  @spec along(Java.t(), String.t(), [String.t()]) :: [reached()]
  def along(java, name, fields), do: along(java, name, fields, [])

  defp along(_java, _name, [], _path), do: []

  defp along(java, name, [field | rest], path) do
    case Enum.find(relations(java, name), &(&1.field == field)) do
      nil ->
        []

      r ->
        # A path through a relationship's own class names its target too.
        rest =
          if List.starts_with?(rest, tl(r.target_path)), do: rest -- tl(r.target_path), else: rest

        refs(java, r, path) ++ along(java, r.target, rest, path ++ r.target_path)
    end
  end

  ## Fields

  defp stored_fields(java, name) do
    case java.types[name] do
      nil ->
        []

      class ->
        for {field, f} <- java |> Java.fields(class) |> Enum.sort(),
            "transient" not in (f["access"] || []),
            not Enum.any?(@not_stored, &annotation(f, &1)),
            do: {field, f}
    end
  end

  # The properties of a class as field, name and type, and the names of
  # those that identify it.
  defp properties(java, name) do
    fields =
      for {field, f} <- stored_fields(java, name),
          relation(java, field, f) == nil,
          not (id?(f) and generated?(f)),
          do: {field, property_name(f) || field, f["generic_type"] || f["type"], id?(f)}

    {for({field, property, type, _} <- fields, do: {field, property, type}),
     for({_, property, _, true} <- fields, do: property)}
  end

  defp id?(f), do: Enum.any?(@ids, &annotation(f, &1))

  # An id without a generator class is the database's own, no property.
  defp generated?(f) do
    case annotation(f, @schema <> "GeneratedValue") do
      nil -> false
      a -> (a["values"] || %{}) == %{}
    end
  end

  defp property_name(f), do: named(annotation(f, @schema <> "Property"), ["name", "value"])

  @spec relations(Java.t(), String.t()) :: [relation()]
  defp relations(java, name) do
    for {field, f} <- stored_fields(java, name),
        r = relation(java, field, f),
        r != nil,
        do: r
  end

  defp relation(java, field, f) do
    annotation = annotation(f, @schema <> "Relationship")
    element = element_type(f["generic_type"] || f["type"])
    held? = annotated?(java, element, "RelationshipProperties")
    node? = node?(java, element)

    if annotation != nil or held? or node? do
      {target_path, target} =
        if held?, do: target(java, field, element), else: {[field], if(node?, do: element)}

      %{
        field: field,
        type: named(annotation, ["type", "value"]) || derived_type(field, f),
        incoming: incoming?(annotation),
        properties_class: if(held?, do: element),
        target_path: target_path,
        target: target
      }
    end
  end

  defp target(java, field, held) do
    fields = Java.fields(java, java.types[held])

    case Enum.find(Enum.sort(fields), fn {_, f} -> annotation(f, @schema <> "TargetNode") end) do
      nil -> {[field], nil}
      {name, f} -> {[field, name], if(node?(java, f["type"]), do: f["type"])}
    end
  end

  # As Spring Data Neo4j derives it; the keys of a map are the types.
  defp derived_type(_field, %{"type" => "java.util.Map"}), do: nil

  defp derived_type(field, _f),
    do: ~r/(?<=\p{Ll})(?=\p{Lu})/u |> Regex.replace(field, "_") |> String.upcase()

  defp incoming?(nil), do: false

  defp incoming?(annotation),
    do: Enum.any?(Java.values(annotation, "direction"), &match?(%{"constant" => "INCOMING"}, &1))

  # The innermost last type argument: `Map<String, List<Role>>` is `Role`.
  defp element_type(nil), do: nil

  defp element_type(type) do
    case type |> String.replace_prefix("? extends ", "") |> Java.type_arguments() do
      {raw, []} -> raw
      {_raw, args} -> args |> List.last() |> element_type()
    end
  end

  defp annotated?(java, name, simple) do
    case java.types[name] do
      nil -> false
      class -> Java.find(java, Java.annotations(class), @schema <> simple) != []
    end
  end

  defp annotation(f, type), do: Enum.find(f["annotations"] || [], &(&1["type"] == type))

  defp named(nil, _keys), do: nil

  defp named(annotation, keys) do
    Enum.find_value(keys, fn key ->
      case Java.string(annotation, key) do
        "" -> nil
        name -> name
      end
    end)
  end
end
