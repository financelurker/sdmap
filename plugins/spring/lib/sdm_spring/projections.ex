# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Projections do
  @moduledoc """
  Spring Data projections: an interface of the artifact that a repository
  method returns instead of its entity (`List<OrderSummary>`,
  `Optional<OrderSummary>`, `Page<OrderSummary>` …) is a view of the
  entity that Spring fills at run time. It gets a `derives` link to the
  entity (UML: an abstraction «derive»), with the attribute `fields`: each
  property of its getters and the path of entity fields it is derived
  from, as Spring resolves it (`customerName` → `customer.name`: a field,
  else a field whose name starts the property and, in its class, the
  rest). Properties that resolve to no path are left out. The link is
  `heuristic: true`, since the pairing is by name.
  """

  alias SdmSdk.{Element, Link}
  alias SdmSpring.Java

  @containers ~w(java.util.List java.util.Collection java.util.Set java.util.Optional
                 java.lang.Iterable java.util.stream.Stream org.springframework.data.domain.Page
                 org.springframework.data.domain.Slice org.springframework.data.domain.Window
                 org.springframework.data.util.Streamable reactor.core.publisher.Flux
                 reactor.core.publisher.Mono)
  @max_depth 3

  @doc """
  The `derives` links of the projections that the `repositories` return:
  each repository as `%{entity: entity class name, methods: methods}`.
  `classes` are the artifact's classes by name, and `methods` returns the
  methods of a class (`SdmSpring.Java.methods/2`).
  """
  @spec links(%{String.t() => Element.t()}, (Element.t() -> [Element.t()]), [map()]) ::
          [Link.t()]
  def links(classes, methods, repositories) do
    for repo <- repositories,
        entity = classes[repo.entity],
        entity != nil,
        method <- repo.methods,
        name = projection_type(method),
        name != nil and name != entity.key,
        projection = classes[name],
        projection != nil and projection.attributes["kind"] == "interface",
        fields = fields(classes, methods.(projection), entity),
        fields != [],
        uniq: true do
      Link.new("derives", projection.id, entity.id, %{"fields" => fields, "heuristic" => true})
    end
    |> Enum.uniq_by(&Link.sort_key/1)
  end

  # The class a method returns, unwrapped from its containers.
  defp projection_type(method) do
    a = method.attributes
    type = a["generic_returns"] || a["returns"]
    if is_binary(type), do: unwrap(type, 0)
  end

  defp unwrap(_type, depth) when depth > 3, do: nil

  defp unwrap(type, depth) do
    case Regex.run(~r/\A([\w.$]+)<(.*)>\z/, String.trim(type)) do
      [_, outer, inner] ->
        if outer in @containers and not String.contains?(inner, ","),
          do: unwrap(inner, depth + 1),
          else: nil

      _ ->
        if type =~ ~r/\A[\w.$]+\z/, do: type
    end
  end

  # Each getter's property and its path in the entity, sorted by property.
  defp fields(classes, getters, entity) do
    for m <- getters,
        prop = property(m),
        prop != nil,
        path = path(classes, entity, prop, 0),
        path != nil,
        uniq: true do
      %{"field" => prop, "path" => Enum.join(path, ".")}
    end
    |> Enum.sort_by(& &1["field"])
  end

  defp property(method) do
    sig = Java.signature(method)

    case Regex.run(~r/\A(get|is)([A-Z]\w*)\(\)/, sig) do
      [_, _, rest] -> decapitalize(rest)
      _ -> nil
    end
  end

  # The path of entity fields for a property: the field itself, else a
  # field whose name starts it, followed by the rest in that field's class.
  defp path(_classes, _class, _prop, depth) when depth >= @max_depth, do: nil

  defp path(classes, class, prop, depth) do
    fields = Map.new(class.attributes["fields"] || [], &{&1["name"], &1})

    case fields[prop] do
      %{} ->
        [prop]

      nil ->
        fields
        |> Enum.filter(fn {name, _} -> starts_property?(prop, name) end)
        |> Enum.sort_by(fn {name, _} -> {-byte_size(name), name} end)
        |> Enum.find_value(&prefix_path(classes, &1, prop, depth))
    end
  end

  # Whether a field's name starts a property: `customer` in `customerName`.
  defp starts_property?(prop, name),
    do:
      String.starts_with?(prop, name) and byte_size(prop) > byte_size(name) and
        String.at(prop, byte_size(name)) =~ ~r/[A-Z]/

  # The path through a field whose name starts the property, or nil.
  defp prefix_path(classes, {name, field}, prop, depth) do
    rest = binary_part(prop, byte_size(name), byte_size(prop) - byte_size(name))

    with %{} = target <- classes[field["type"]],
         tail when tail != nil <- path(classes, target, decapitalize(rest), depth + 1) do
      [name | tail]
    else
      _ -> nil
    end
  end

  defp decapitalize(<<c::utf8, rest::binary>>), do: String.downcase(<<c::utf8>>) <> rest
  defp decapitalize(""), do: ""
end
