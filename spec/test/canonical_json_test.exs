# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.CanonicalJsonTest.Reference do
  @moduledoc false
  # The encoder as it was before it was made faster, to check that the
  # faster one gives the same bytes and errors.

  @max_int 9_007_199_254_740_991

  def encode(value) do
    {:ok, IO.iodata_to_binary(do_encode(value, ""))}
  catch
    {:canonical_json, reason} -> {:error, reason}
  end

  defp do_encode(nil, _), do: "null"
  defp do_encode(true, _), do: "true"
  defp do_encode(false, _), do: "false"

  defp do_encode(int, path) when is_integer(int) do
    if int in -@max_int..@max_int,
      do: Integer.to_string(int),
      else: fail({:integer_out_of_range, path})
  end

  defp do_encode(string, path) when is_binary(string), do: string(string, path)

  defp do_encode(list, path) when is_list(list) do
    items =
      list
      |> Enum.with_index()
      |> Enum.map(fn {item, index} ->
        do_encode(item, path <> "/" <> Integer.to_string(index))
      end)
      |> Enum.intersperse(",")

    ["[", items, "]"]
  end

  defp do_encode(map, path) when is_map(map) and not is_struct(map) do
    members =
      map
      |> Enum.map(fn {key, value} -> {key_string(key, path), value} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> check_unique_keys(path)
      |> Enum.map(fn {key, value} ->
        [string(key, path), ":", do_encode(value, path <> "/" <> escape_pointer(key))]
      end)
      |> Enum.intersperse(",")

    ["{", members, "}"]
  end

  defp do_encode(_other, path), do: fail({:unsupported_value, path})

  defp key_string(key, _path) when is_binary(key), do: key

  defp key_string(key, path) when is_atom(key) and key not in [nil, true, false],
    do: key_string(Atom.to_string(key), path)

  defp key_string(_key, path), do: fail({:unsupported_value, path})

  defp check_unique_keys(members, path) do
    members
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.each(fn [{a, _}, {b, _}] ->
      if a == b, do: fail({:duplicate_key, path <> "/" <> escape_pointer(a)})
    end)

    members
  end

  defp string(string, path) do
    if String.valid?(string),
      do: [?", escape(string), ?"],
      else: fail({:invalid_utf8, path})
  end

  @short_escapes %{
    ?" => "\\\"",
    ?\\ => "\\\\",
    ?\b => "\\b",
    ?\t => "\\t",
    ?\n => "\\n",
    ?\f => "\\f",
    ?\r => "\\r"
  }

  defp escape(string) do
    for <<byte <- string>>, into: "", do: escape_byte(byte)
  end

  for {byte, escaped} <- @short_escapes do
    defp escape_byte(unquote(byte)), do: unquote(escaped)
  end

  defp escape_byte(byte) when byte < 0x20, do: "\\u00" <> hex2(byte)
  defp escape_byte(byte), do: <<byte>>

  defp hex2(byte),
    do: byte |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(2, "0")

  defp escape_pointer(key), do: key |> String.replace("~", "~0") |> String.replace("/", "~1")

  defp fail(reason), do: throw({:canonical_json, reason})
end

defmodule SdmapSpec.CanonicalJsonTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpec.CanonicalJson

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

  property "gives the same bytes and errors as the reference encoder" do
    check all(value <- any_value()) do
      assert CanonicalJson.encode(value) == __MODULE__.Reference.encode(value)
    end
  end

  test "finds each byte to escape or to refuse wherever it stands in a longer text" do
    for byte <- 0..255, before <- 0..8 do
      text = String.duplicate("a", before) <> <<byte>> <> String.duplicate("~", 15 - before)
      assert CanonicalJson.encode(text) == __MODULE__.Reference.encode(text)
    end
  end

  # JSON values and values that cannot be encoded.
  defp any_value do
    leaf =
      one_of([
        constant(nil),
        boolean(),
        integer(),
        integer(-(2 ** 53 - 1)..(2 ** 53 - 1)),
        string(:printable),
        string(0..0x7F),
        binary(max_length: 3),
        float(),
        atom(:alphanumeric)
      ])

    key = one_of([string(:printable), string(0..0x7F), atom(:alphanumeric), integer()])

    tree(leaf, fn child ->
      one_of([
        list_of(child, max_length: 4),
        map(list_of(tuple({key, child}), max_length: 4), &Map.new/1)
      ])
    end)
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
