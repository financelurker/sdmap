# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Access do
  @moduledoc """
  JPA's access type: whether the persistent state of a class is in its
  fields or in its properties (getters).

  A class uses property access if `@Access(AccessType.PROPERTY)` is on it,
  or else if `@Id` or `@EmbeddedId` is on one of its getters; field access
  if `@Access(AccessType.FIELD)` is on it, or else if `@Id` or
  `@EmbeddedId` is on one of its fields. A class that says neither takes
  the access type of its nearest super class that does (JPA's access type
  of the hierarchy); an embeddable that says neither uses property access
  if its getters carry JPA annotations and its fields carry none.

  `apply/2` gives each class with property access the properties of its
  getters as its `fields` (`getName()` and `isActive()` as `name` and
  `active`, with the getter's return type and annotations), and each class
  the members that `@Access` on the member itself puts in the other place:
  a field with `@Access(FIELD)` in a class with property access, a getter
  with `@Access(PROPERTY)` in one with field access. The rest of the
  analyzer reads fields only.
  """

  alias SdmapSdk.Element

  @packages ["jakarta.persistence.", "javax.persistence."]
  @ids ["Id", "EmbeddedId"]
  @max_lineage 16

  @doc """
  The classes, by key, with the `fields` that JPA's access type gives
  them. `methods` holds the methods of the classes, by the class's id.
  """
  @spec apply(%{String.t() => Element.t()}, %{String.t() => [Element.t()]}) ::
          %{String.t() => Element.t()}
  def apply(classes, methods) do
    own = Map.new(classes, fn {key, c} -> {key, own_access(c, getters(methods, c))} end)

    Map.new(classes, fn {key, c} ->
      access = resolve(classes, own, key, 0) || fallback(c, getters(methods, c))
      {key, with_fields(c, access, getters(methods, c))}
    end)
  end

  # The getters of a class as properties: `{name, method}`, sorted by name.
  defp getters(methods, class) do
    for m <- Map.get(methods, class.id, []),
        "static" not in List.wrap(m.attributes["access"]),
        List.wrap(m.attributes["parameters"]) == [],
        name = property_name(m),
        name != nil,
        uniq: true,
        do: {name, m}
  end

  defp property_name(m) do
    name = m.key |> String.split("#", parts: 2) |> List.last() |> String.split("(") |> hd()
    returns = m.attributes["returns"]

    cond do
      returns in [nil, "void"] ->
        nil

      String.starts_with?(name, "get") and byte_size(name) > 3 ->
        decapitalize(binary_part(name, 3, byte_size(name) - 3))

      String.starts_with?(name, "is") and byte_size(name) > 2 and returns == "boolean" ->
        decapitalize(binary_part(name, 2, byte_size(name) - 2))

      true ->
        nil
    end
  end

  # java.beans.Introspector.decapitalize: `URL` stays, `Name` is `name`.
  defp decapitalize(<<a::utf8, b::utf8, _::binary>> = s) when a in ?A..?Z and b in ?A..?Z, do: s
  defp decapitalize(<<a::utf8, rest::binary>>), do: String.downcase(<<a::utf8>>) <> rest
  defp decapitalize(s), do: s

  # What the class itself says: :property, :field or nil.
  defp own_access(class, getters) do
    case access_value(class.attributes["annotations"]) do
      nil ->
        cond do
          Enum.any?(List.wrap(class.attributes["fields"]), &id?(&1["annotations"])) -> :field
          Enum.any?(getters, fn {_, m} -> id?(m.attributes["annotations"]) end) -> :property
          true -> nil
        end

      access ->
        access
    end
  end

  defp resolve(_classes, _own, _key, depth) when depth > @max_lineage, do: nil

  defp resolve(classes, own, key, depth) do
    case {own[key], classes[key]} do
      {nil, %Element{} = c} ->
        c.attributes["super"] && resolve(classes, own, c.attributes["super"], depth + 1)

      {access, _} ->
        access
    end
  end

  defp fallback(class, getters) do
    fields? = Enum.any?(List.wrap(class.attributes["fields"]), &jpa?(&1["annotations"]))
    getters? = Enum.any?(getters, fn {_, m} -> jpa?(m.attributes["annotations"]) end)
    if getters? and not fields?, do: :property, else: :field
  end

  defp with_fields(class, :property, getters) do
    explicit =
      for f <- List.wrap(class.attributes["fields"]),
          access_value(f["annotations"]) == :field,
          do: f

    properties =
      for {name, m} <- getters,
          access_value(m.attributes["annotations"]) != :field,
          not Enum.any?(explicit, &(&1["name"] == name)),
          do: property_field(name, m)

    put_fields(class, explicit ++ properties)
  end

  defp with_fields(class, _field, getters) do
    fields = List.wrap(class.attributes["fields"])

    case for(
           {name, m} <- getters,
           access_value(m.attributes["annotations"]) == :property,
           do: property_field(name, m)
         ) do
      [] ->
        class

      properties ->
        names = MapSet.new(properties, & &1["name"])
        put_fields(class, Enum.reject(fields, &MapSet.member?(names, &1["name"])) ++ properties)
    end
  end

  defp put_fields(class, fields),
    do: %{
      class
      | attributes: Map.put(class.attributes, "fields", Enum.sort_by(fields, & &1["name"]))
    }

  defp property_field(name, m) do
    a = m.attributes

    %{
      "name" => name,
      "type" => a["returns"],
      "access" => [],
      "annotations" => a["annotations"] || []
    }
    |> then(fn f ->
      if a["generic_returns"], do: Map.put(f, "generic_type", a["generic_returns"]), else: f
    end)
  end

  defp access_value(annotations) do
    case jpa(annotations, "Access") do
      %{"values" => %{"value" => v}} -> access_type(v)
      _ -> nil
    end
  end

  defp access_type(%{"constant" => v}), do: access_type(v)

  defp access_type(v) when is_binary(v),
    do:
      if(String.ends_with?(v, "PROPERTY"),
        do: :property,
        else: if(String.ends_with?(v, "FIELD"), do: :field)
      )

  defp access_type(_), do: nil

  defp id?(annotations), do: Enum.any?(@ids, &jpa(annotations, &1))

  defp jpa?(annotations),
    do: Enum.any?(List.wrap(annotations), &String.starts_with?(&1["type"] || "", @packages))

  defp jpa(annotations, simple) do
    Enum.find(List.wrap(annotations), fn a ->
      Enum.any?(@packages, &(a["type"] == &1 <> simple))
    end)
  end
end
