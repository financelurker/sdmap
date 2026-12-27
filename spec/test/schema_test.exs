# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.SchemaTest do
  use ExUnit.Case, async: true

  alias SdmapSpec.Schema

  test "checks the supported keywords" do
    schema = %{
      "type" => "object",
      "required" => ["a"],
      "additionalProperties" => false,
      "properties" => %{
        "a" => %{"type" => "string", "minLength" => 2, "pattern" => "^x"},
        "b" => %{
          "type" => "array",
          "minItems" => 1,
          "uniqueItems" => true,
          "items" => %{"$ref" => "#/$defs/n"}
        },
        "c" => %{"oneOf" => [%{"type" => "null"}, %{"const" => 1}]}
      },
      "$defs" => %{"n" => %{"type" => "integer", "minimum" => 0, "maximum" => 9}}
    }

    assert Schema.validate(schema, %{"a" => "xy", "b" => [1, 2], "c" => nil}) == :ok

    assert Schema.validate(schema, %{"a" => "y", "b" => [1, 1, 10, "s"], "c" => 2, "d" => 0}) ==
             {:error,
              [
                {"/a", "must have at least 2 characters"},
                {"/a", "must match the pattern ^x"},
                {"/b", "must not contain duplicate items"},
                {"/b/2", "must be at most 9"},
                {"/b/3", "must be of type integer"},
                {"/c", "must match exactly one of 2 alternatives"},
                {"/d", "is not an allowed member"}
              ]}

    assert Schema.validate(schema, []) == {:error, [{"", "must be of type object"}]}
  end

  test "checks every schema of allOf" do
    schema = %{"allOf" => [%{"type" => "integer"}, %{"minimum" => 3}, %{"maximum" => 5}]}

    assert Schema.validate(schema, 4) == :ok
    assert Schema.validate(schema, 2) == {:error, [{"", "must be at least 3"}]}
    assert Schema.validate(schema, "x") == {:error, [{"", "must be of type integer"}]}
  end

  test "checks many values against a schema read once, and says where they fail" do
    tree = %{
      "type" => "object",
      "additionalProperties" => %{"type" => "array", "items" => %{"$ref" => "#/$defs/tree"}}
    }

    checker = Schema.compile(%{"$ref" => "#/$defs/tree", "$defs" => %{"tree" => tree}})

    assert Schema.check(checker, %{"a" => [%{}, %{"b" => []}]}) == :ok

    assert Schema.check(checker, %{"a/b" => [%{}, %{"c~" => [%{"d" => [1]}]}], "e" => 2}) ==
             {:error,
              [
                {"/a~1b/1/c~0/0/d/0", "must be of type object"},
                {"/e", "must be of type array"}
              ]}
  end

  test "counts code points, not bytes" do
    assert Schema.validate(%{"minLength" => 2}, "ü") ==
             {:error, [{"", "must have at least 2 characters"}]}
  end

  test "rejects schemas with keywords it does not support" do
    assert_raise ArgumentError, ~r/unsupported schema keywords/, fn ->
      Schema.validate(%{"format" => "date-time"}, "x")
    end
  end

  test "the SDMap schemas use only supported keywords" do
    for kind <- SdmapSpec.kinds() do
      # Walking an empty object through every schema would not reach all
      # subschemas, so walk the schema documents themselves.
      assert_supported(SdmapSpec.schema(kind))
    end
  end

  @supported ~w(type properties required additionalProperties items enum const pattern
                minLength minItems uniqueItems minimum maximum oneOf allOf if then $ref
                $schema $id $defs title description)

  defp assert_supported(schema) when is_map(schema) do
    assert Map.keys(schema) -- @supported == []

    for {key, value} <- schema do
      case key do
        k when k in ~w(properties $defs) -> Enum.each(Map.values(value), &assert_supported/1)
        k when k in ~w(items additionalProperties if then) -> assert_supported(value)
        k when k in ~w(oneOf allOf) -> Enum.each(value, &assert_supported/1)
        _ -> :ok
      end
    end
  end

  defp assert_supported(bool) when is_boolean(bool), do: :ok
end
