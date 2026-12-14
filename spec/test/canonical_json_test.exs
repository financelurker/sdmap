# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSpec.CanonicalJsonTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmSpec.CanonicalJson

  doctest CanonicalJson

  test "sorts keys by code point and writes no whitespace" do
    value = %{"é" => 1, "b" => [true, false, nil], "a" => %{"z" => "", "y" => -3}}
    assert CanonicalJson.encode!(value) == ~s({"a":{"y":-3,"z":""},"b":[true,false,null],"é":1})
  end

  test "accepts atom keys like the equal string keys" do
    assert CanonicalJson.encode!(%{b: 1, a: 2}) == CanonicalJson.encode!(%{"a" => 2, "b" => 1})
  end

  test "escapes quotes, backslashes and control characters only" do
    assert CanonicalJson.encode!(<<?", ?\\, 0, 8, 9, 10, 12, 13, 31, 127>> <> "ü€😀/") ==
             ~s("\\"\\\\\\u0000\\b\\t\\n\\f\\r\\u001f) <> <<127>> <> ~s(ü€😀/")
  end

  test "rejects values outside the canonical form, with the pointer to them" do
    assert CanonicalJson.encode(%{"a" => [1, 1.5]}) == {:error, {:unsupported_value, "/a/1"}}
    assert CanonicalJson.encode(%{"a/b" => :x}) == {:error, {:unsupported_value, "/a~1b"}}
    assert CanonicalJson.encode([<<0xFF>>]) == {:error, {:invalid_utf8, "/0"}}
    assert CanonicalJson.encode(%{"a" => 2 ** 53}) == {:error, {:integer_out_of_range, "/a"}}
    assert CanonicalJson.encode(%{"a" => 1, a: 2}) == {:error, {:duplicate_key, "/a"}}
    assert CanonicalJson.encode(%{1 => 2}) == {:error, {:unsupported_value, ""}}
  end

  test "accepts the integer range limits" do
    assert CanonicalJson.encode!([2 ** 53 - 1, -(2 ** 53 - 1)]) ==
             "[9007199254740991,-9007199254740991]"
  end

  property "decoding the encoding gives the value back" do
    check all(value <- json_value()) do
      assert value |> CanonicalJson.encode!() |> JSON.decode!() == value
    end
  end

  property "equal values give equal bytes, whatever order maps were built in" do
    check all(
            pairs <-
              map(
                list_of(tuple({string(:printable), json_value()})),
                &Enum.uniq_by(&1, fn {key, _} -> key end)
              )
          ) do
      forward = Map.new(pairs)
      backward = pairs |> Enum.reverse() |> Map.new()
      assert CanonicalJson.encode!(forward) == CanonicalJson.encode!(backward)
    end
  end

  defp json_value do
    leaf =
      one_of([
        constant(nil),
        boolean(),
        integer(-(2 ** 53 - 1)..(2 ** 53 - 1)),
        string(:printable),
        string(0..0x7F)
      ])

    tree(leaf, fn child ->
      # Maps come from key-value lists rather than map_of/3: map_of/3 needs unique keys and
      # raises when small generation sizes keep producing the same key, such as "".
      one_of([
        list_of(child, max_length: 4),
        map(list_of(tuple({string(:printable), child}), max_length: 4), &Map.new/1)
      ])
    end)
  end
end
