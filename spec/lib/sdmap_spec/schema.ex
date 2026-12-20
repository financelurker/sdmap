# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Schema do
  @moduledoc """
  A validator for the subset of JSON Schema (draft 2020-12) that the SDMap
  schemas use.

  Supported keywords: `type`, `properties`, `required`,
  `additionalProperties`, `items`, `enum`, `const`, `pattern`, `minLength`,
  `minItems`, `uniqueItems`, `minimum`, `maximum`, `oneOf`, `allOf`, `if`/`then`,
  and `$ref` to `#/$defs/...`. `$schema`, `$id`, `$defs`, `title` and
  `description` are accepted and ignored. Any other keyword raises an
  `ArgumentError`, so the schemas cannot silently rely on more than this
  validator checks.

  Patterns use the regular expression syntax that ECMA-262 and PCRE share.
  `minLength` counts code points.
  """

  @annotations ~w($schema $id $defs title description)
  @supported ~w(type properties required additionalProperties items enum const pattern
                minLength minItems uniqueItems minimum maximum oneOf allOf if then $ref) ++
               @annotations

  @doc """
  Validates a decoded JSON value against a decoded schema. Returns all errors,
  sorted by pointer, each as `{json_pointer, message}`.
  """
  @spec validate(map(), term()) :: :ok | {:error, [SdmapSpec.error()]}
  def validate(schema, value) when is_map(schema) do
    case errors(schema, value, "", schema) do
      [] -> :ok
      errors -> {:error, errors |> Enum.uniq() |> Enum.sort()}
    end
  end

  defp errors(true, _value, _path, _root), do: []
  defp errors(false, _value, path, _root), do: [{path, "is not allowed"}]

  defp errors(schema, value, path, root) when is_map(schema) do
    case Map.keys(schema) -- @supported do
      [] ->
        :ok

      unknown ->
        raise ArgumentError, "unsupported schema keywords: #{inspect(Enum.sort(unknown))}"
    end

    case Map.fetch(schema, "$ref") do
      {:ok, ref} ->
        errors(resolve(ref, root), value, path, root)

      :error ->
        schema
        |> Enum.sort()
        |> Enum.flat_map(fn {keyword, arg} -> check(keyword, arg, schema, value, path, root) end)
    end
  end

  defp resolve("#/$defs/" <> name, root) do
    case root do
      %{"$defs" => %{^name => schema}} -> schema
      _ -> raise ArgumentError, "unknown schema reference #/$defs/#{name}"
    end
  end

  defp resolve(ref, _root), do: raise(ArgumentError, "unsupported schema reference #{ref}")

  # The type check runs first; the other keywords only apply to values of
  # their type, as in JSON Schema.
  defp check("type", type, _schema, value, path, _root) do
    if type?(type, value), do: [], else: [{path, "must be of type #{type}"}]
  end

  defp check("const", const, _schema, value, path, _root) do
    if value === const, do: [], else: [{path, "must be #{JSON.encode!(const)}"}]
  end

  defp check("enum", values, _schema, value, path, _root) do
    if Enum.any?(values, &(&1 === value)),
      do: [],
      else: [{path, "must be one of #{Enum.map_join(values, ", ", &JSON.encode!/1)}"}]
  end

  defp check("pattern", pattern, _schema, value, path, _root) when is_binary(value) do
    if Regex.match?(regex(pattern), value),
      do: [],
      else: [{path, "must match the pattern #{pattern}"}]
  end

  defp check("minLength", min, _schema, value, path, _root) when is_binary(value) do
    if length(String.codepoints(value)) >= min,
      do: [],
      else: [{path, "must have at least #{min} characters"}]
  end

  defp check("minimum", min, _schema, value, path, _root) when is_integer(value) do
    if value >= min, do: [], else: [{path, "must be at least #{min}"}]
  end

  defp check("maximum", max, _schema, value, path, _root) when is_integer(value) do
    if value <= max, do: [], else: [{path, "must be at most #{max}"}]
  end

  defp check("required", keys, _schema, value, path, _root) when is_map(value) do
    for key <- keys, not Map.has_key?(value, key), do: {path, "is missing the member #{key}"}
  end

  defp check("properties", props, _schema, value, path, root) when is_map(value) do
    for {key, subschema} <- Enum.sort(props),
        Map.has_key?(value, key),
        error <- errors(subschema, Map.fetch!(value, key), child(path, key), root),
        do: error
  end

  defp check("additionalProperties", subschema, schema, value, path, root) when is_map(value) do
    known = Map.get(schema, "properties", %{})

    for {key, item} <- Enum.sort(value),
        not Map.has_key?(known, key),
        error <- additional(subschema, item, child(path, key), root),
        do: error
  end

  defp check("items", subschema, _schema, value, path, root) when is_list(value) do
    for {item, index} <- Enum.with_index(value),
        error <- errors(subschema, item, child(path, Integer.to_string(index)), root),
        do: error
  end

  defp check("minItems", min, _schema, value, path, _root) when is_list(value) do
    if length(value) >= min, do: [], else: [{path, "must have at least #{min} items"}]
  end

  defp check("uniqueItems", true, _schema, value, path, _root) when is_list(value) do
    if length(Enum.uniq(value)) == length(value),
      do: [],
      else: [{path, "must not contain duplicate items"}]
  end

  defp check("oneOf", schemas, _schema, value, path, root) do
    case Enum.count(schemas, &(errors(&1, value, path, root) == [])) do
      1 -> []
      _ -> [{path, "must match exactly one of #{length(schemas)} alternatives"}]
    end
  end

  defp check("allOf", schemas, _schema, value, path, root),
    do: Enum.flat_map(schemas, &errors(&1, value, path, root))

  defp check("if", condition, schema, value, path, root) do
    if errors(condition, value, path, root) == [],
      do: errors(Map.get(schema, "then", true), value, path, root),
      else: []
  end

  defp check(_keyword, _arg, _schema, _value, _path, _root), do: []

  defp additional(false, _item, path, _root), do: [{path, "is not an allowed member"}]
  defp additional(subschema, item, path, root), do: errors(subschema, item, path, root)

  defp type?("object", value), do: is_map(value)
  defp type?("array", value), do: is_list(value)
  defp type?("string", value), do: is_binary(value)
  defp type?("integer", value), do: is_integer(value)
  defp type?("boolean", value), do: is_boolean(value)
  defp type?("null", value), do: is_nil(value)
  defp type?(type, _value), do: raise(ArgumentError, "unsupported schema type #{inspect(type)}")

  defp child(path, key),
    do: path <> "/" <> (key |> String.replace("~", "~0") |> String.replace("/", "~1"))

  # Compiled patterns are cached, because the schemas apply the same few
  # patterns to many values.
  defp regex(pattern) do
    key = {__MODULE__, :regex, pattern}

    case :persistent_term.get(key, nil) do
      nil ->
        regex = Regex.compile!(pattern, "u")
        :persistent_term.put(key, regex)
        regex

      regex ->
        regex
    end
  end
end
