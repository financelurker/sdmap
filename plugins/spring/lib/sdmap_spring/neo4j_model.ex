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

  `read/1` gives them as a `t:SdmapCypher.Model.t/0`.
  """

  alias SdmapCypher.Model
  alias SdmapSpring.Java

  @schema "org.springframework.data.neo4j.core.schema."
  @ids [@schema <> "Id", "org.springframework.data.annotation.Id"]
  @not_stored [
    "org.springframework.data.annotation.Transient",
    @schema <> "DynamicLabels",
    @schema <> "RelationshipId",
    @schema <> "TargetNode"
  ]

  @doc "The `@Node` and `@RelationshipProperties` classes among the types of an index."
  @spec read(Java.t()) :: Model.t()
  def read(java) do
    for {name, class} <- java.types,
        annotated?(java, name, ["Node", "RelationshipProperties"]),
        into: %{} do
      fields = stored_fields(java, class)

      relations =
        for {field, f} <- fields, relation = relation(java, field, f), do: relation

      related = MapSet.new(relations, & &1.field)

      properties =
        for {field, f} <- fields,
            field not in related,
            not (id?(f) and generated?(f)),
            do: {field, property_name(f) || field, f["generic_type"] || f["type"], id?(f)}

      {name,
       %{labels: labels(java, class), type: nil, properties: properties, relations: relations}}
    end
  end

  defp labels(java, class) do
    for c <- Java.super_classes(java, class),
        a <- Enum.take(Java.find(java, Java.annotations(c), @schema <> "Node"), 1),
        label <- own_labels(a, c),
        uniq: true,
        do: label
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

  ## Fields

  defp stored_fields(java, class) do
    for {field, f} <- java |> Java.fields(class) |> Enum.sort(),
        "transient" not in (f["access"] || []),
        not Enum.any?(@not_stored, &annotation(f, &1)),
        do: {field, f}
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

  @spec relation(Java.t(), String.t(), map()) :: Model.relation() | nil
  defp relation(java, field, f) do
    annotation = annotation(f, @schema <> "Relationship")
    element = element_type(f["generic_type"] || f["type"])
    held? = annotated?(java, element, ["RelationshipProperties"])
    node? = annotated?(java, element, ["Node"])

    if annotation != nil or held? or node? do
      {target_path, target} =
        if held?, do: target(java, field, element), else: {[field], if(node?, do: element)}

      %{
        field: field,
        type: named(annotation, ["type", "value"]) || derived_type(field, f),
        incoming: incoming?(annotation),
        held: if(held?, do: element),
        target_path: target_path,
        target: target
      }
    end
  end

  defp target(java, field, held) do
    fields = Java.fields(java, java.types[held])

    case Enum.find(Enum.sort(fields), fn {_, f} -> annotation(f, @schema <> "TargetNode") end) do
      nil -> {[field], nil}
      {name, f} -> {[field, name], if(annotated?(java, f["type"], ["Node"]), do: f["type"])}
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

  defp annotated?(java, name, simple_names) do
    case java.types[name] do
      nil ->
        false

      class ->
        Enum.any?(simple_names, &(Java.find(java, Java.annotations(class), @schema <> &1) != []))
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
