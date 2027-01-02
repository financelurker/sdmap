# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ModifiedUtf8 do
  @moduledoc """
  Decodes the "modified UTF-8" of Java class files into standard UTF-8.

  Modified UTF-8 writes U+0000 as two bytes (`C0 80`) and characters outside
  the Basic Multilingual Plane as two encoded UTF-16 surrogates of three
  bytes each. An unpaired surrogate, which a text of Java may have and UTF-8 cannot, becomes
  the replacement character U+FFFD. Malformed bytes are errors.
  """

  import Bitwise

  @doc """
  Decodes modified UTF-8.

      iex> SdmapJavaArchive.ModifiedUtf8.decode(<<0x41, 0xC0, 0x80>>)
      {:ok, <<?A, 0>>}
  """
  @spec decode(binary()) :: {:ok, String.t()} | {:error, :invalid_modified_utf8}
  def decode(bytes) do
    # Plain ASCII without NUL is identical in both encodings.
    if ascii?(bytes), do: {:ok, bytes}, else: decode_units(bytes, [])
  end

  defp ascii?(<<>>), do: true
  defp ascii?(<<b, rest::binary>>) when b in 1..0x7F, do: ascii?(rest)
  defp ascii?(_), do: false

  defp decode_units(<<>>, acc), do: {:ok, acc |> characters([]) |> List.to_string()}

  defp decode_units(<<b, rest::binary>>, acc) when b in 1..0x7F, do: decode_units(rest, [b | acc])

  defp decode_units(<<0b110::3, x::5, 0b10::2, y::6, rest::binary>>, acc),
    do: decode_units(rest, [x <<< 6 ||| y | acc])

  defp decode_units(<<0b1110::4, x::4, 0b10::2, y::6, 0b10::2, z::6, rest::binary>>, acc),
    do: decode_units(rest, [x <<< 12 ||| y <<< 6 ||| z | acc])

  defp decode_units(_bytes, _acc), do: {:error, :invalid_modified_utf8}

  # The characters of the units, which come in reverse.
  defp characters([low, high | rest], acc) when low in 0xDC00..0xDFFF and high in 0xD800..0xDBFF,
    do: characters(rest, [0x10000 + ((high &&& 0x3FF) <<< 10) + (low &&& 0x3FF) | acc])

  defp characters([unit | rest], acc) when unit in 0xD800..0xDFFF,
    do: characters(rest, [0xFFFD | acc])

  defp characters([unit | rest], acc), do: characters(rest, [unit | acc])
  defp characters([], acc), do: acc
end
