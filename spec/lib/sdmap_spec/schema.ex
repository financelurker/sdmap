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

  @typedoc "A schema made ready by `compile/1`."
  @opaque checker :: {check(), %{String.t() => check()}}

  # The errors of a value at a path, whose steps are listed last first. The
  # path only becomes a pointer in `check/2`: most errors come from
  # alternatives of `oneOf` and `if` that are tried, and are dropped. The
  # checks behind `$ref` are given by name, as they may refer to each other.
  @typep path :: [String.t() | non_neg_integer()]
  @typep check :: (term(), path(), %{String.t() => check()} -> [{path(), String.t()}])

  @doc """
  Validates a decoded JSON value against a decoded schema. Returns all errors,
  sorted by pointer, each as `{json_pointer, message}`.
  """
  @spec validate(map(), term()) :: :ok | {:error, [SdmapSpec.error()]}
  def validate(schema, value) when is_map(schema), do: schema |> compile() |> check(value)

  @doc """
  Reads a schema once, to check many values with `check/2`. Reading it takes
  longer than checking a small value.
  """
  @spec compile(map()) :: checker()
  def compile(schema) when is_map(schema) do
    defs = Map.get(schema, "$defs", %{})
    names = Map.keys(defs)
    {node(schema, names), Map.new(defs, fn {name, def} -> {name, node(def, names)} end)}
  end

  @doc "Validates a value as `validate/2` does, against a schema from `compile/1`."
  @spec check(checker(), term()) :: :ok | {:error, [SdmapSpec.error()]}
  def check({check, defs}, value) do
    case check.(value, [], defs) do
      [] -> :ok
      errors -> {:error, errors |> Enum.map(&located/1) |> Enum.uniq() |> Enum.sort()}
    end
  end

  defp node(true, _names), do: fn _value, _path, _defs -> [] end
  defp node(false, _names), do: fn _value, path, _defs -> error(path, "is not allowed") end

  defp node(schema, names) when is_map(schema) do
    case Map.keys(schema) -- @supported do
      [] ->
        :ok

      unknown ->
        raise ArgumentError, "unsupported schema keywords: #{inspect(Enum.sort(unknown))}"
    end

    case schema do
      %{"$ref" => ref} -> reference(ref, names)
      _ -> for({key, arg} <- schema, check = keyword(key, arg, schema, names), do: check) |> all()
    end
  end

  defp reference("#/$defs/" <> name, names) do
    if name in names,
      do: fn value, path, defs -> Map.fetch!(defs, name).(value, path, defs) end,
      else: raise(ArgumentError, "unknown schema reference #/$defs/#{name}")
  end

  defp reference(ref, _names),
    do: raise(ArgumentError, "unsupported schema reference #{ref}")

  defp all([check]), do: check
  defp all(checks), do: fn value, path, defs -> run(checks, value, path, defs) end

  defp run([], _value, _path, _defs), do: []

  defp run([check | rest], value, path, defs) do
    case check.(value, path, defs) do
      [] -> run(rest, value, path, defs)
      errors -> errors ++ run(rest, value, path, defs)
    end
  end

  # The check of a keyword, or `nil` for one without a check of its own. All
  # but `type`, `const` and `enum` only apply to values of their type, as in
  # JSON Schema.
  defp keyword("type", type, _schema, _names) do
    type? = type(type)
    test(type?, "must be of type #{type}")
  end

  defp keyword("const", const, _schema, _names),
    do: test(&(&1 === const), "must be #{JSON.encode!(const)}")

  defp keyword("enum", values, _schema, _names) do
    known = Map.new(values, &{&1, true})
    test(&is_map_key(known, &1), "must be one of #{Enum.map_join(values, ", ", &JSON.encode!/1)}")
  end

  defp keyword("pattern", pattern, _schema, _names) do
    regex = Regex.compile!(pattern, "u")

    test(
      &(not is_binary(&1) or Regex.match?(regex, &1)),
      "must match the pattern #{pattern}"
    )
  end

  defp keyword("minLength", min, _schema, _names),
    do: test(&(not is_binary(&1) or longer?(&1, min)), "must have at least #{min} characters")

  defp keyword("minimum", min, _schema, _names),
    do: test(&(not is_integer(&1) or &1 >= min), "must be at least #{min}")

  defp keyword("maximum", max, _schema, _names),
    do: test(&(not is_integer(&1) or &1 <= max), "must be at most #{max}")

  defp keyword("required", keys, _schema, _names) do
    fn
      value, path, _defs when is_map(value) ->
        for key <- keys,
            not is_map_key(value, key),
            do: {path, "is missing the member #{key}"}

      _value, _path, _defs ->
        []
    end
  end

  # Goes through the members of the value, which are often far fewer than
  # those the schema knows.
  defp keyword("properties", props, _schema, names) do
    props = for {key, schema} <- props, schema != true, into: %{}, do: {key, node(schema, names)}

    members(fn key, item, path, defs ->
      case props do
        %{^key => check} -> check.(item, [key | path], defs)
        _ -> []
      end
    end)
  end

  defp keyword("additionalProperties", false, schema, _names) do
    known = Map.get(schema, "properties", %{})

    members(fn key, _item, path, _defs ->
      if is_map_key(known, key), do: [], else: error([key | path], "is not an allowed member")
    end)
  end

  defp keyword("additionalProperties", subschema, schema, names) do
    known = Map.get(schema, "properties", %{})
    check = node(subschema, names)

    members(fn key, item, path, defs ->
      if is_map_key(known, key), do: [], else: check.(item, [key | path], defs)
    end)
  end

  defp keyword("items", subschema, _schema, names) do
    check = node(subschema, names)

    fn
      value, path, defs when is_list(value) -> items(value, 0, check, path, defs)
      _value, _path, _defs -> []
    end
  end

  defp keyword("minItems", min, _schema, _names),
    do: test(&(not is_list(&1) or length(&1) >= min), "must have at least #{min} items")

  defp keyword("uniqueItems", true, _schema, _names) do
    test(
      &(not is_list(&1) or length(Enum.uniq(&1)) == length(&1)),
      "must not contain duplicate items"
    )
  end

  defp keyword("oneOf", schemas, _schema, names) do
    checks = Enum.map(schemas, &node(&1, names))

    fn value, path, defs ->
      case Enum.count(checks, &(&1.(value, path, defs) == [])) do
        1 -> []
        _ -> error(path, "must match exactly one of #{length(checks)} alternatives")
      end
    end
  end

  defp keyword("allOf", schemas, _schema, names),
    do: schemas |> Enum.map(&node(&1, names)) |> all()

  defp keyword("if", condition, schema, names) do
    condition = node(condition, names)
    then = node(Map.get(schema, "then", true), names)

    fn value, path, defs ->
      if condition.(value, path, defs) == [], do: then.(value, path, defs), else: []
    end
  end

  defp keyword(_keyword, _arg, _schema, _names), do: nil

  defp test(valid?, message) do
    fn value, path, _defs -> if valid?.(value), do: [], else: error(path, message) end
  end

  defp members(check) do
    fn
      value, path, defs when is_map(value) ->
        add = fn key, item, errors -> check.(key, item, path, defs) ++ errors end
        :maps.fold(add, [], value)

      _value, _path, _defs ->
        []
    end
  end

  defp items([], _index, _check, _path, _defs), do: []

  defp items([item | rest], index, check, path, defs) do
    case check.(item, [index | path], defs) do
      [] -> items(rest, index + 1, check, path, defs)
      errors -> errors ++ items(rest, index + 1, check, path, defs)
    end
  end

  defp type("object"), do: &is_map/1
  defp type("array"), do: &is_list/1
  defp type("string"), do: &is_binary/1
  defp type("integer"), do: &is_integer/1
  defp type("boolean"), do: &is_boolean/1
  defp type("null"), do: &is_nil/1
  defp type(type), do: raise(ArgumentError, "unsupported schema type #{inspect(type)}")

  # Whether a text has at least `min` code points.
  defp longer?(_text, 0), do: true

  defp longer?(text, min) do
    case String.next_codepoint(text) do
      nil -> false
      {_, rest} -> longer?(rest, min - 1)
    end
  end

  defp error(path, message), do: [{path, message}]

  defp located({path, message}) do
    {path |> Enum.reverse() |> Enum.map_join(&("/" <> (&1 |> to_string() |> escape()))), message}
  end

  defp escape(key), do: key |> String.replace("~", "~0") |> String.replace("/", "~1")
end
