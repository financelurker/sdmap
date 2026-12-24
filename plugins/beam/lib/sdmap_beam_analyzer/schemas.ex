# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Schemas do
  @moduledoc """
  The JSON schemas that the applications of a release ship in `priv/`, as
  `data_type`s of the layer `json_schema` (see the specification's "Data
  types of JSON schemas").

  A file `priv/**/*.json` of an application that Erlang/OTP or Elixir do
  not ship is a schema if it is a JSON object whose `$schema` names a
  draft of json-schema.org. Its data types, in the order of the file:
  the schema itself and each definition of its `$defs` (or
  `definitions`), if it is an object with `properties` or an `enum` with
  at least two values; and each such `enum` in a property of these
  objects or in the `items` of one. The rest, such as conditions (`if`,
  `allOf`), patterns and bounds, is left out.

  The file is only decoded: no atom is created, a file of more than
  #{4} MiB is not decoded, and a schema gives at most #{1000} data
  types. A schema that is not valid JSON is reported as a warning.
  """

  alias SdmapSdk.{Diagnostic, Element}

  @max_bytes 4 * 1024 * 1024
  @max_types 1000

  @doc """
  The data types of the schemas among `keys`, the items of a release, with
  the warnings. `apps` are the release's applications (with `dir`,
  `name`, `otp?` and their `library` `element`); `read` reads an item.
  Two schemas with the same `$id` give their data types once, from the
  first file by key.
  """
  @spec data_types([String.t()], [map()], String.t(), (String.t() -> term())) ::
          {[Element.t()], [Diagnostic.t()]}
  def data_types(keys, apps, source, read) do
    by_dir = for app <- apps, not app.otp?, into: %{}, do: {app.dir, app}

    results =
      for key <- keys,
          [_, dir, path] <- [Regex.run(~r{^lib/([^/]+)/(priv/.+\.json)$}, key)],
          app = by_dir[dir],
          app != nil,
          do: {key, schema(key, path, app, source, read)}

    {elements, _ids, duplicates} =
      for {key, {types, _}} <- results, t <- types, reduce: {[], MapSet.new(), []} do
        {kept, ids, dups} ->
          if MapSet.member?(ids, t.id),
            do:
              {kept, ids,
               [warning(source, :duplicate_schema, "#{t.key} is defined twice", key) | dups]},
            else: {[t | kept], MapSet.put(ids, t.id), dups}
      end

    diagnostics = for {_key, {_types, diags}} <- results, d <- diags, do: d
    {Enum.reverse(elements), diagnostics ++ Enum.reverse(duplicates)}
  end

  defp schema(key, path, app, source, read) do
    case read.(key) do
      {:ok, bytes} when is_binary(bytes) -> decode(bytes, key, path, app, source)
      _ -> {[], [warning(source, :unreadable_schema, "the file cannot be read", key)]}
    end
  end

  defp decode(bytes, key, path, app, source) do
    cond do
      :binary.match(bytes, "\"$schema\"") == :nomatch ->
        {[], []}

      byte_size(bytes) > @max_bytes ->
        {[], [warning(source, :unreadable_schema, "the file is larger than 4 MiB", key)]}

      true ->
        case parse(bytes) do
          {:ok, {:object, _} = doc} -> document(doc, key, path, app, source)
          {:ok, _other} -> {[], []}
          :error -> {[], [warning(source, :unreadable_schema, "the file is not JSON", key)]}
        end
    end
  end

  # The JSON value of the file, with each object as `{:object, members}`
  # in the order of the file.
  defp parse(bytes) do
    case JSON.decode(bytes, nil, object_finish: &{{:object, Enum.reverse(&1)}, &2}) do
      {value, _, rest} -> if String.trim(rest) == "", do: {:ok, value}, else: :error
      {:error, _} -> :error
    end
  end

  ## One schema

  defp document(doc, key, path, app, source) do
    with dialect when is_binary(dialect) <- get(doc, "$schema"),
         true <- Regex.match?(~r{^https?://json-schema\.org/}, dialect) do
      base =
        case get(doc, "$id") do
          id when is_binary(id) and id not in ["", "#"] -> String.trim_trailing(id, "#")
          _ -> app.name <> "/" <> path
        end

      types = [{"", doc, top_name(doc, path)} | definitions(doc)] |> Enum.flat_map(&types/1)
      names = Map.new(types, fn {pointer, _schema, name} -> {pointer, name} end)

      elements =
        for {pointer, schema, name} <- Enum.take(types, @max_types) do
          Element.new("data_type", source, "json_schema " <> full(base, pointer),
            name: name,
            parent: app.element.id,
            layers: ["json_schema"],
            attributes: %{
              "json_schema" => describe(schema, pointer, names, base, path),
              "shown_in" => "JSON schemas"
            }
          )
        end

      if length(types) > @max_types,
        do:
          {elements,
           [
             warning(
               source,
               :schema_limit,
               "the schema has more than #{@max_types} data types",
               key
             )
           ]},
        else: {elements, []}
    else
      _ -> {[], []}
    end
  end

  defp top_name(doc, path) do
    case get(doc, "title") do
      title when is_binary(title) and title != "" -> title
      _ -> Path.basename(path)
    end
  end

  defp definitions(doc) do
    {member, defs} =
      case get(doc, "$defs") do
        {:object, pairs} -> {"$defs", pairs}
        _ -> {"definitions", pairs(get(doc, "definitions"))}
      end

    for {name, schema} <- uniq(defs), do: {"/" <> member <> "/" <> escape(name), schema, name}
  end

  # The data types of a root (the schema or a definition): the root if it
  # is one, and for an object the enums of its properties.
  defp types({pointer, schema, _name} = root) do
    case kind(schema) do
      "object" ->
        enums =
          for {field, property} <- properties(schema),
              {element, at, _label} = element(property, field_pointer(pointer, field), false),
              kind(element) == "enum",
              do: {at, element, field}

        [root | enums]

      "enum" ->
        [root]

      nil ->
        []
    end
  end

  defp kind({:object, _} = schema) do
    cond do
      match?({:object, _}, get(schema, "properties")) -> "object"
      match?([_, _ | _], get(schema, "enum")) -> "enum"
      true -> nil
    end
  end

  defp kind(_schema), do: nil

  defp describe(schema, pointer, names, base, path) do
    case kind(schema) do
      "object" ->
        required = for name <- List.wrap(get(schema, "required")), is_binary(name), do: name

        fields =
          for {name, property} <- properties(schema),
              do: field(name, property, pointer, name in required, names, base)

        %{"file" => path, "kind" => "object", "fields" => fields}

      "enum" ->
        values = for value <- get(schema, "enum"), do: %{"name" => text(value)}
        %{"file" => path, "kind" => "enum", "values" => values}
    end
  end

  defp field(name, property, pointer, required?, names, base) do
    {element, at, label} = element(property, field_pointer(pointer, name), required?)

    case type_of(element, at, names, base) do
      {type, nil} -> %{"name" => name, "type" => type, "label" => label}
      {type, ref} -> %{"name" => name, "type" => type, "label" => label, "ref" => ref}
    end
  end

  # What a field holds: the property, or the items of an array, with the
  # pointer to it and the field's label.
  defp element(property, at, required?) do
    case {get(property, "type"), get(property, "items")} do
      {"array", {:object, _} = items} -> {items, at <> "/items", "repeated"}
      _ -> {property, at, if(required?, do: "required", else: "optional")}
    end
  end

  # The type of a field as text, and the full name of its data type if it
  # is one: a reference by the name of the data type or definition it
  # points to, a constant as JSON, an enum by its data type, alternatives
  # joined with `|`, and `any` where the schema does not say.
  defp type_of({:object, _} = schema, at, names, base) do
    ref = get(schema, "$ref")

    cond do
      is_binary(ref) -> ref_type(ref, names, base)
      has?(schema, "const") -> {json(get(schema, "const")), nil}
      Map.has_key?(names, at) -> {names[at], full(base, at)}
      true -> {simple_type(schema, base), nil}
    end
  end

  defp type_of(_schema, _at, _names, _base), do: {"any", nil}

  defp simple_type(schema, base) do
    alternatives = get(schema, "oneOf") || get(schema, "anyOf")

    case {get(schema, "enum"), alternatives, get(schema, "type")} do
      {[value], _, _} ->
        json(value)

      {_, [_ | _], _} ->
        Enum.map_join(alternatives, " | ", &elem(type_of(&1, nil, %{}, base), 0))

      {_, _, type} when is_binary(type) ->
        type

      {_, _, [_ | _] = types} ->
        if Enum.all?(types, &is_binary/1), do: Enum.join(types, " | "), else: "any"

      _ ->
        "any"
    end
  end

  defp ref_type("#" <> pointer, names, base) do
    case names do
      %{^pointer => name} -> {name, full(base, pointer)}
      _ -> {pointer |> String.split("/") |> List.last() |> unescape(), nil}
    end
  end

  defp ref_type(ref, _names, _base), do: {ref, nil}

  ## Helpers

  defp full(base, ""), do: base
  defp full(base, pointer), do: base <> "#" <> pointer

  defp field_pointer(pointer, name), do: pointer <> "/properties/" <> escape(name)

  defp properties(schema), do: uniq(pairs(get(schema, "properties")))

  defp pairs({:object, pairs}), do: pairs
  defp pairs(_value), do: []

  # The first of the members of an object with the same name.
  defp uniq(pairs), do: Enum.uniq_by(pairs, &elem(&1, 0))

  defp has?({:object, pairs}, name), do: List.keymember?(pairs, name, 0)

  defp get({:object, pairs}, name) do
    case List.keyfind(pairs, name, 0) do
      {_, value} -> value
      nil -> nil
    end
  end

  defp get(_value, _name), do: nil

  defp escape(name), do: name |> String.replace("~", "~0") |> String.replace("/", "~1")
  defp unescape(name), do: name |> String.replace("~1", "/") |> String.replace("~0", "~")

  # A value of an enum as text: a string as it is, anything else as JSON.
  defp text(value) when is_binary(value), do: value
  defp text(value), do: json(value)

  defp json(value), do: value |> plain() |> JSON.encode!()

  defp plain({:object, pairs}), do: Map.new(pairs, fn {k, v} -> {k, plain(v)} end)
  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value), do: value

  defp warning(source, code, message, key),
    do: Diagnostic.warning(code, message, %{"source" => source, "item" => key})
end
