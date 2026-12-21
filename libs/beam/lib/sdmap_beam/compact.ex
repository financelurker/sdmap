# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Compact do
  @moduledoc """
  The compact term encoding of BEAM files, as far as the chunks that this
  library reads use it: a tag in the low three bits and a non-negative
  value of up to #{8 * 8} bits.

  The extended tag (`7`), which encodes lists, floats and literals in the
  `Code` chunk, is not supported.
  """

  @max_bytes 8

  @typedoc "Tags: `0` u, `1` i, `2` a, `3` x, `4` y, `5` f, `6` h."
  @type tag :: 0..6

  @doc "Reads one tagged value; returns the tag, the value and the rest."
  @spec read(binary()) :: {:ok, tag(), non_neg_integer(), binary()} | {:error, :malformed}
  def read(<<byte, rest::binary>>) when Bitwise.band(byte, 7) != 7 do
    tag = Bitwise.band(byte, 7)

    case value(byte, rest) do
      {:ok, value, rest} -> {:ok, tag, value, rest}
      :error -> {:error, :malformed}
    end
  end

  def read(_binary), do: {:error, :malformed}

  @doc """
  Reads a value encoded with the tag u, as the lengths of atoms in an
  `AtU8` chunk with a negative count are.
  """
  @spec read_unsigned(binary()) :: {:ok, non_neg_integer(), binary()} | {:error, :malformed}
  def read_unsigned(binary) do
    case read(binary) do
      {:ok, 0, value, rest} -> {:ok, value, rest}
      _ -> {:error, :malformed}
    end
  end

  defp value(byte, rest) when Bitwise.band(byte, 0x08) == 0, do: {:ok, Bitwise.bsr(byte, 4), rest}

  defp value(byte, <<next, rest::binary>>) when Bitwise.band(byte, 0x10) == 0,
    do: {:ok, Bitwise.bor(Bitwise.bsl(Bitwise.bsr(byte, 5), 8), next), rest}

  defp value(byte, rest) when Bitwise.band(byte, 0x10) != 0 and Bitwise.bsr(byte, 5) < 7 do
    count = Bitwise.bsr(byte, 5) + 2

    case rest do
      <<value::unsigned-size(^count)-unit(8), rest::binary>> when count <= @max_bytes ->
        {:ok, value, rest}

      _ ->
        :error
    end
  end

  defp value(_byte, _rest), do: :error
end
