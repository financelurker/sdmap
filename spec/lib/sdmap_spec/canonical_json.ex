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

  @max_int 9_007_199_254_740_991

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
    {:ok, IO.iodata_to_binary(do_encode(value, []))}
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

  # `path` is the way to the value, innermost first: array indexes and
  # object keys. The JSON Pointer is only built for an error, since most
  # values encode fine.
  defp do_encode(nil, _), do: "null"
  defp do_encode(true, _), do: "true"
  defp do_encode(false, _), do: "false"

  defp do_encode(int, path) when is_integer(int) do
    if int in -@max_int..@max_int,
      do: Integer.to_string(int),
      else: fail(:integer_out_of_range, path)
  end

  defp do_encode(string, path) when is_binary(string), do: string(string, path)
  defp do_encode([], _path), do: "[]"

  defp do_encode([item | rest], path),
    do: ["[", do_encode(item, [0 | path]) | items(rest, 1, path)]

  defp do_encode(map, path) when is_map(map) and not is_struct(map) do
    members =
      map
      |> Enum.map(fn {key, value} -> {key_string(key, path), value} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> check_unique_keys(path)

    case members do
      [] -> "{}"
      [{key, value} | rest] -> ["{", member(key, value, path) | members(rest, path)]
    end
  end

  defp do_encode(_other, path), do: fail(:unsupported_value, path)

  defp items([], _index, _path), do: ["]"]

  defp items([item | rest], index, path),
    do: [",", do_encode(item, [index | path]) | items(rest, index + 1, path)]

  defp members([], _path), do: ["}"]

  defp members([{key, value} | rest], path),
    do: [",", member(key, value, path) | members(rest, path)]

  defp member(key, value, path), do: [string(key, path), ":" | do_encode(value, [key | path])]

  defp key_string(key, _path) when is_binary(key), do: key

  defp key_string(key, path) when is_atom(key) and key not in [nil, true, false],
    do: key_string(Atom.to_string(key), path)

  defp key_string(_key, path), do: fail(:unsupported_value, path)

  defp check_unique_keys(members, path) do
    members
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.each(fn [{a, _}, {b, _}] ->
      if a == b, do: fail(:duplicate_key, [a | path])
    end)

    members
  end

  defp string(string, path) do
    cond do
      not String.valid?(string) -> fail(:invalid_utf8, path)
      :binary.match(string, escapes()) == :nomatch -> [?", string, ?"]
      true -> [?", escape(string), ?"]
    end
  end

  # The bytes that need escaping, as a compiled pattern, which cannot be a
  # module attribute; kept in a persistent term after the first use.
  defp escapes do
    case :persistent_term.get({__MODULE__, :escapes}, nil) do
      nil ->
        pattern = :binary.compile_pattern(["\"", "\\" | for(byte <- 0..0x1F, do: <<byte>>)])
        :persistent_term.put({__MODULE__, :escapes}, pattern)
        pattern

      pattern ->
        pattern
    end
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
