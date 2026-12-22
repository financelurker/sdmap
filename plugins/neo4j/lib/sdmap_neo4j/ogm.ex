# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j.Ogm do
  @moduledoc """
  Neo4j-OGM: the graph that its classes describe (`read/1`), and the
  methods of its `Session` (`targets/0`, `access/2`).

    * A class with `@NodeEntity`, or below one, is stored as nodes with its
      label (`label`, `value`, else the class's simple name) and those of
      its super classes, except abstract ones without the annotation.
    * A class with `@RelationshipEntity` is stored as relationships of its
      type (`type`, `value`, else the simple name in upper case) from its
      `@StartNode` to its `@EndNode`.
    * A field whose type, or the element type of whose collection or array,
      is one of these holds relationships. Their type is that of the
      field's `@Relationship`, else the field's name as Neo4j-OGM writes it
      (`actedIn` is `ACTED_IN`), also where a `@RelationshipEntity` names
      another one.
    * Other fields are properties (`@Property`, else the field's name),
      except transient ones, `@Labels`, `@Properties`, and the id of the
      database: an `@Id` that it generates, `@GraphId`, or a field `id` of
      type `Long` without annotation.

  Loading reaches one relationship far, saving as far as they lead, unless
  the code passes another depth.
  """

  alias SdmapCypher.Model
  alias SdmapJavaArchive.Addresses
  alias SdmapSdk.Element

  @annotation "org.neo4j.ogm.annotation."
  @not_stored ~w(Transient Labels Properties StartNode EndNode)
  @sessions ~w(org.neo4j.ogm.session.Session org.neo4j.ogm.session.Neo4jSession)
  @by_object ~w(save delete)
  @by_class ~w(load loadAll deleteAll count countEntitiesOfType)
  @by_query ~w(query queryForObject queryDto)

  @typedoc "Classes by name."
  @type types :: %{String.t() => Element.t()}

  @doc "The methods of a session, each as class and name."
  @spec targets() :: [{String.t(), String.t()}]
  def targets, do: for(s <- @sessions, n <- @by_object ++ @by_class ++ @by_query, do: {s, n})

  @doc "Whether a class is one of Neo4j-OGM's, by its own annotations."
  @spec entity?(Element.t()) :: boolean()
  def entity?(class), do: annotation(class, "NodeEntity", "RelationshipEntity") != nil

  ## Calls

  @doc """
  The class whose objects a call loads, saves, deletes or counts, how, and
  how far; `:unknown` if the code does not show the class, nil for a call
  that does not go by a class. `declared` is the type of the call's last
  argument (`t:SdmapJavaArchive.ClassFile.argument/0`).
  """
  @spec access(Addresses.site(), {:exact | :declared, String.t()} | nil) ::
          {String.t(), how, non_neg_integer() | :all, exact? :: boolean()} | :unknown | nil
        when how: :load | :save | :delete | :count
  def access(%{call: {_, name, "(Ljava/lang/Class;" <> _}} = site, _declared)
      when name in @by_class or name == "delete" do
    case site.details do
      [{:class, class} | _] -> {class, how(name), depth(site, 1), true}
      _ -> :unknown
    end
  end

  def access(%{call: {_, name, _}} = site, declared) when name in ["loadAll" | @by_object] do
    default = if name == "loadAll", do: 1, else: :all

    case {site.details, declared} do
      {[{:object, class} | _], _} -> {class, how(name), depth(site, default), true}
      {[_], {kind, class}} -> {class, how(name), default, kind == :exact}
      _ -> :unknown
    end
  end

  def access(_site, _declared), do: nil

  defp how("save"), do: :save
  defp how("delete" <> _), do: :delete
  defp how("load" <> _), do: :load
  defp how("count" <> _), do: :count

  # The last argument, if it is a number; -1 has no limit.
  defp depth(%{call: {_, _, descriptor}, details: details}, default) do
    case {String.contains?(descriptor, "I)"), List.last(details)} do
      {true, {:int, depth}} when depth >= 0 -> depth
      {true, {:int, _}} -> :all
      _ -> default
    end
  end

  ## Classes

  @doc "The graph that the classes among `types` describe."
  @spec read(types()) :: Model.t()
  def read(types) do
    for {name, class} <- types, kind = kind(types, name), into: %{} do
      fields = stored_fields(types, class)
      relations = if kind == :node, do: relations(types, fields), else: ends(types, class)
      related = MapSet.new(relations, & &1.field)

      {name,
       %{
         labels: if(kind == :node, do: labels(types, class), else: []),
         type: if(kind == :relationship, do: type(class)),
         properties:
           for({field, f} <- fields, field not in related, p = property(field, f), do: p),
         relations: relations
       }}
    end
  end

  # A class that is not annotated itself is a node below one that is.
  defp kind(types, name) do
    case types[name] do
      nil ->
        nil

      class ->
        cond do
          annotation(class, "RelationshipEntity") -> :relationship
          Enum.any?(super_classes(types, class), &annotation(&1, "NodeEntity")) -> :node
          true -> nil
        end
    end
  end

  defp labels(types, class) do
    for c <- super_classes(types, class),
        annotation(c, "NodeEntity") || "abstract" not in (c.attributes["access"] || []),
        uniq: true,
        do: string(annotation(c, "NodeEntity"), ["label", "value"]) || simple_name(c)
  end

  defp type(class) do
    string(annotation(class, "RelationshipEntity"), ["type", "value"]) ||
      class |> simple_name() |> String.upcase()
  end

  defp simple_name(class), do: class.key |> String.split([".", "$"]) |> List.last()

  defp super_classes(types, class, seen \\ []) do
    parent = types[class.attributes["super"]]

    if parent == nil or parent.key in seen,
      do: [class],
      else: [class | super_classes(types, parent, [class.key | seen])]
  end

  ## Fields

  defp stored_fields(types, class) do
    for {field, f} <- fields(types, class),
        "transient" not in (f["access"] || []),
        not Enum.any?(@not_stored, &annotation(f, &1)),
        do: {field, f}
  end

  # A field hides one of the same name in a super class.
  defp fields(types, class) do
    types
    |> super_classes(class)
    |> Enum.reverse()
    |> Enum.flat_map(&(&1.attributes["fields"] || []))
    |> Enum.reject(&("static" in (&1["access"] || [])))
    |> Map.new(&{&1["name"], &1})
    |> Enum.sort()
  end

  defp property(field, f) do
    if not native_id?(field, f),
      do: {field, property_name(f) || field, f["generic_type"] || f["type"], id?(f)}
  end

  defp id?(f), do: annotation(f, "Id") != nil

  defp native_id?(field, f) do
    generated = annotation(f, "GeneratedValue")

    cond do
      annotation(f, "GraphId") -> true
      id?(f) -> generated != nil and internal?(generated["values"]["strategy"])
      true -> field == "id" and f["type"] == "java.lang.Long"
    end
  end

  defp internal?(nil), do: true
  defp internal?(strategy), do: inspect(strategy) =~ "InternalIdStrategy"

  defp property_name(f), do: string(annotation(f, "Property"), ["name", "value"])

  defp relations(types, fields),
    do: for({field, f} <- fields, relation = relation(types, field, f), do: relation)

  defp relation(types, field, f) do
    annotation = annotation(f, "Relationship")
    element = element_type(f)
    kind = if f["type"] != "java.util.Map", do: kind(types, element)
    incoming? = incoming?(annotation)

    if annotation != nil or kind != nil do
      {target_path, target} =
        case kind do
          :relationship -> other_end(types, field, element, incoming?)
          :node -> {[field], element}
          nil -> {[field], nil}
        end

      %{
        field: field,
        type: string(annotation, ["type", "value"]) || derived_type(field),
        incoming: incoming?,
        held: if(kind == :relationship, do: element),
        target_path: target_path,
        target: target
      }
    end
  end

  defp other_end(types, field, held, incoming?) do
    case Enum.find(ends(types, types[held]), &(&1.incoming == incoming?)) do
      nil -> {[field], nil}
      relation -> {[field, relation.field], relation.target}
    end
  end

  # What a relationship leads from (`incoming`) and to.
  defp ends(types, class) do
    for {field, f} <- fields(types, class),
        annotation(f, "StartNode", "EndNode") do
      %{
        field: field,
        type: nil,
        incoming: annotation(f, "StartNode") != nil,
        held: nil,
        target_path: [field],
        target: if(kind(types, f["type"]) == :node, do: f["type"])
      }
    end
  end

  # As Neo4j-OGM derives it: `myB2Field` is `MY_B_2_FIELD`.
  defp derived_type(field),
    do: ~r/(?<!^)(?=\P{Ll})/u |> Regex.replace(field, "_") |> String.upcase()

  defp incoming?(annotation),
    do: match?(%{"values" => %{"direction" => %{"constant" => "INCOMING"}}}, annotation)

  # The last class that the type names: `List<Role>` and `Role[]` are `Role`.
  defp element_type(f) do
    ~r/[\p{L}\p{N}_.$]+/u
    |> Regex.scan(f["generic_type"] || f["type"] || "")
    |> List.last([nil])
    |> hd()
  end

  ## Annotations

  defp annotation(%Element{attributes: attributes}, name), do: annotation(attributes, name)

  defp annotation(described, name),
    do: Enum.find(described["annotations"] || [], &(&1["type"] == @annotation <> name))

  defp annotation(class, name, or_name), do: annotation(class, name) || annotation(class, or_name)

  defp string(nil, _keys), do: nil

  defp string(annotation, keys),
    do: keys |> Enum.map(&annotation["values"][&1]) |> Enum.find(&(is_binary(&1) and &1 != ""))
end
