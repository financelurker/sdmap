# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Structures do
  @moduledoc """
  The data structures of a map in one form, whatever their technology:
  each with its element id, its name tokens (`SdmapSimilarity.Names`) and
  its fields, each with its name, name tokens and type kind
  (`SdmapSimilarity.Types`).

  Structures are:

    * Java classes and records that hold data: at least two instance
      fields, not an enum, interface or abstract class, no Spring
      stereotype annotation, and at least half of their methods (besides
      constructors, `equals`, `hashCode` and `toString`) plain accessors.
      Classes that code generated for an interface description (those a
      `data_type` represents, and Protocol Buffers messages) are left out:
      their `data_type` stands for them.
    * tables (`dataset` elements with `sql` columns)
    * nodes and relationships of a graph database (`dataset` elements with
      `graph` properties)
    * Protocol Buffers messages (`data_type` elements with `grpc` fields)

  A structure keeps at most #{100} fields, sorted by name.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSimilarity.{Names, Types}

  @max_fields 100
  @plain_methods ~w(<init> <clinit> equals hashCode toString)
  @stereotypes ~w(Component Service Repository Controller RestController Configuration
                  SpringBootApplication)
  @generated_supers [
    "com.google.protobuf.GeneratedMessage",
    "com.google.protobuf.GeneratedMessageV3"
  ]

  @type field :: %{name: String.t(), tokens: [String.t()], kind: Types.kind()}
  @type t :: %{
          id: String.t(),
          name: String.t(),
          technology: String.t(),
          tokens: [String.t()],
          fields: [field()],
          cut: boolean()
        }

  @doc "How many fields of a structure count; `cut` tells that it has more."
  @spec max_fields() :: pos_integer()
  def max_fields, do: @max_fields

  @doc "The structures among `elements`, sorted by id."
  @spec all([Element.t()], [Link.t()]) :: [t()]
  def all(elements, links) do
    children = Enum.group_by(elements, & &1.parent)
    classes = for e <- elements, e.type == "unit", into: MapSet.new(), do: e.key
    messages = for e <- elements, e.type == "data_type", into: MapSet.new(), do: grpc_name(e)
    by_id = Map.new(elements, &{&1.id, &1})

    generated =
      for %Link{type: "represents", from: from, to: to} <- links,
          match?(%{type: "data_type"}, by_id[from]),
          into: MapSet.new(),
          do: to

    elements
    |> Enum.flat_map(fn e ->
      structure(e, %{
        children: children,
        classes: classes,
        messages: messages,
        generated: generated
      })
    end)
    |> Enum.sort_by(& &1.id)
  end

  defp structure(%Element{type: "unit"} = e, ctx) do
    if data_class?(e, ctx) do
      fields =
        for f <- List.wrap(e.attributes["fields"]),
            not Enum.any?(f["access"] || [], &(&1 in ["static", "synthetic"])),
            do: {f["name"], Types.java(f["type"], ctx.classes)}

      [new(e, "java", fields)]
    else
      []
    end
  end

  defp structure(
         %Element{type: "dataset", attributes: %{"sql" => %{"columns" => columns}}} = e,
         _ctx
       )
       when is_list(columns) do
    # Columns of a table that only JPA describes carry the Java type.
    fields =
      for c <- columns, is_binary(c["name"]) do
        {c["name"], Types.sql(c["type"]) || Types.java(c["type"], MapSet.new())}
      end

    [new(e, "sql", fields)]
  end

  defp structure(
         %Element{type: "dataset", attributes: %{"graph" => %{"properties" => properties}}} = e,
         ctx
       )
       when is_list(properties) do
    fields =
      for p <- properties, is_binary(p["name"]) do
        type = p["type"] && p["type"] |> String.split("<") |> hd()
        {p["name"], Types.java(type, ctx.classes)}
      end

    [new(e, "graph", fields)]
  end

  defp structure(
         %Element{type: "data_type", attributes: %{"grpc" => %{"kind" => "message"} = grpc}} = e,
         ctx
       ) do
    fields =
      for f <- List.wrap(grpc["fields"]), is_binary(f["name"]) do
        {f["name"], Types.proto(f["type"], f["label"], ctx.messages)}
      end

    [new(e, "grpc", fields)]
  end

  defp structure(_element, _ctx), do: []

  defp new(e, technology, fields) do
    tokens = Names.structure_tokens(e.name || e.key)

    fields =
      fields
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.sort()

    {fields, more} = Enum.split(fields, @max_fields)

    fields =
      Enum.map(fields, fn {name, kind} ->
        %{name: name, tokens: Names.field_tokens(name, tokens), kind: kind}
      end)

    %{
      id: e.id,
      name: e.name || e.key,
      technology: technology,
      tokens: tokens,
      fields: fields,
      cut: more != []
    }
  end

  defp data_class?(e, ctx) do
    attrs = e.attributes

    attrs["kind"] in ["class", "record"] and "abstract" not in (attrs["access"] || []) and
      instance_fields(attrs) >= 2 and not stereotype?(attrs["annotations"]) and
      not generated?(e, ctx) and mostly_accessors?(e, ctx)
  end

  defp instance_fields(attrs),
    do: Enum.count(List.wrap(attrs["fields"]), &("static" not in (&1["access"] || [])))

  defp generated?(e, ctx),
    do: e.attributes["super"] in @generated_supers or MapSet.member?(ctx.generated, e.id)

  # At least half of the methods, besides constructors, equals, hashCode
  # and toString, are plain accessors.
  defp mostly_accessors?(e, ctx) do
    methods =
      for m <- Map.get(ctx.children, e.id, []),
          m.type == "function",
          method_name(m.key) not in @plain_methods,
          "synthetic" not in (m.attributes["access"] || []),
          do: m

    Enum.count(methods, &is_map(&1.attributes["property"])) * 2 >= length(methods)
  end

  # A method key is `class#name(descriptor)`.
  defp method_name(key) do
    case String.split(key, "#", parts: 2) do
      [_class, rest] -> rest |> String.split("(", parts: 2) |> hd()
      _ -> key
    end
  end

  defp stereotype?(annotations) when is_list(annotations) do
    Enum.any?(annotations, fn
      %{"type" => type} when is_binary(type) ->
        simple = type |> String.split(".") |> List.last()
        simple in @stereotypes

      _ ->
        false
    end)
  end

  defp stereotype?(_), do: false

  defp grpc_name(%Element{attributes: %{"grpc" => %{"name" => name}}}) when is_binary(name),
    do: name

  defp grpc_name(e), do: e.key
end
