# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.CanonicalJson do
  @moduledoc """
  The canonical JSON encoding of SDMap documents.

  Every document SDMap writes, and every value an identifier is computed from,
  is encoded this way, so that equal values always give equal bytes:

    * no whitespace outside strings
    * object members sorted by key, comparing the UTF-8 bytes of the keys
      (which is the same as comparing code points); duplicate keys are an error
    * strings are valid UTF-8 and written as is, except `"` and `\\`, which
      are escaped with a backslash, and the control characters U+0000 to
      U+001F, which are written as `\\b`, `\\t`, `\\n`, `\\f`, `\\r` or
      `\\u00xx` with lowercase hexadecimal digits
    * numbers are integers between -(2^53 - 1) and 2^53 - 1, written in
      decimal without leading zeros or a plus sign; fractions and exponents
      are not allowed
    * `true`, `false` and `null` as in JSON

  In Elixir, objects are maps with string or atom keys, arrays are lists,
  and `nil`, `true` and `false` are the JSON literals. No other atoms are
  accepted as values.
  """

  import Bitwise, only: [band: 2, bxor: 2]

  @max_int 9_007_199_254_740_991

  # The highest bit of each of seven bytes.
  @highest 0x80808080808080

  @typedoc "Why a value cannot be encoded, with the JSON Pointer of the value."
  @type reason ::
          {:invalid_utf8, String.t()}
          | {:integer_out_of_range, String.t()}
          | {:unsupported_value, String.t()}
          | {:duplicate_key, String.t()}

  @doc """
  Encodes a value canonically.

      iex> SdmapSpec.CanonicalJson.encode(%{"b" => [1, true], "a" => "x\\n"})
      {:ok, ~s({"a":"x\\\\n","b":[1,true]})}
  """
  @spec encode(term()) :: {:ok, binary()} | {:error, reason()}
  def encode(value) do
    {:ok, append(<<>>, value, [])}
  catch
    {:canonical_json, reason} -> {:error, reason}
  end

  @doc "Like `encode/1`, but raises `ArgumentError` on values that cannot be encoded."
  @spec encode!(term()) :: binary()
  def encode!(value) do
    case encode(value) do
      {:ok, json} -> json
      {:error, reason} -> raise ArgumentError, "cannot encode canonically: #{inspect(reason)}"
    end
  end

  # The document is one binary that grows at its end, which the VM does in
  # place: parts kept apart until the end would be read again by each garbage
  # collection. `path` is the way to the value, innermost first: array
  # indexes and object keys. The JSON Pointer is only built for an error,
  # since most values encode fine.
  defp append(json, string, path) when is_binary(string), do: string(json, string, path)
  defp append(json, nil, _path), do: <<json::binary, "null">>
  defp append(json, true, _path), do: <<json::binary, "true">>
  defp append(json, false, _path), do: <<json::binary, "false">>

  defp append(json, int, path) when is_integer(int) do
    if int in -@max_int..@max_int,
      do: <<json::binary, Integer.to_string(int)::binary>>,
      else: fail(:integer_out_of_range, path)
  end

  defp append(json, [], _path), do: <<json::binary, "[]">>

  defp append(json, [item | rest], path),
    do: <<json::binary, "[">> |> append(item, [0 | path]) |> items(rest, 1, path)

  defp append(json, map, path) when is_map(map) and not is_struct(map) do
    case map |> :maps.to_list() |> by_key(path) do
      [] -> <<json::binary, "{}">>
      [first | rest] -> <<json::binary, "{">> |> member(first, path) |> members(rest, path)
    end
  end

  defp append(_json, _other, path), do: fail(:unsupported_value, path)

  defp items(json, [], _index, _path), do: <<json::binary, "]">>

  defp items(json, [item | rest], index, path),
    do: <<json::binary, ",">> |> append(item, [index | path]) |> items(rest, index + 1, path)

  defp members(json, [], _path), do: <<json::binary, "}">>

  defp members(json, [member | rest], path),
    do: <<json::binary, ",">> |> member(member, path) |> members(rest, path)

  defp member(json, {key, value}, path) do
    json = string(json, key, path)
    append(<<json::binary, ":">>, value, [key | path])
  end

  # Only a key that is an atom can equal another one once it is a string.
  defp by_key(members, path) do
    if Enum.all?(members, fn {key, _value} -> is_binary(key) end) do
      :lists.keysort(1, members)
    else
      members
      |> Enum.map(fn {key, value} -> {key_string(key, path), value} end)
      |> List.keysort(0)
      |> check_unique_keys(path)
    end
  end

  defp key_string(key, _path) when is_binary(key), do: key

  defp key_string(key, _path) when is_atom(key) and key not in [nil, true, false],
    do: Atom.to_string(key)

  defp key_string(_key, path), do: fail(:unsupported_value, path)

  defp check_unique_keys(members, path) do
    members
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.each(fn [{a, _}, {b, _}] ->
      if a == b, do: fail(:duplicate_key, [a | path])
    end)

    members
  end

  defp string(json, string, path) do
    cond do
      plain?(string) -> <<json::binary, ?", string::binary, ?">>
      String.valid?(string) -> <<json::binary, ?", escape(string)::binary, ?">>
      true -> fail(:invalid_utf8, path)
    end
  end

  # Most strings are ASCII without anything to escape, and are taken as they are. They are
  # most of a map, so seven bytes are looked at in one step, as one number that the VM
  # computes with in place. None may have its highest bit set; the three sums each set that
  # bit of the bytes that are at least 0x20, no `"` and no `\\`, without a carry.
  defp plain?(<<bytes::56, rest::binary>>)
       when band(bytes, @highest) == 0 and
              band(
                band(bytes + 0x60606060606060, bxor(bytes, 0x22222222222222) + 0x7F7F7F7F7F7F7F),
                band(bxor(bytes, 0x5C5C5C5C5C5C5C) + 0x7F7F7F7F7F7F7F, @highest)
              ) == @highest,
       do: plain?(rest)

  defp plain?(<<byte, rest::binary>>) when byte in 0x20..0x7F and byte not in [?", ?\\],
    do: plain?(rest)

  defp plain?(rest), do: rest == <<>>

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

  defp fail(reason, path), do: throw({:canonical_json, {reason, pointer(path)}})

  defp pointer(path) do
    path
    |> Enum.reverse()
    |> Enum.map_join(fn
      index when is_integer(index) -> "/" <> Integer.to_string(index)
      key -> "/" <> escape_pointer(key)
    end)
  end
end
