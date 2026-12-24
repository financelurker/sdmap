# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Compact do
  @moduledoc """
  The compact term encoding of BEAM files, as far as the chunks that this
  library reads use it: a tag in the low three bits and a non-negative
  value of up to #{8 * 8} bits.

  `operand/1` reads an operand of an instruction in the `Code` chunk,
  which may also be an integer of more bytes or use the extended tag
  (`7`): a list, a floating point register, an allocation list, a
  literal or a register with a type.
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

  @typedoc """
  An operand of an instruction: a tagged value (`:big` for an integer of
  more than #{8 * 8} bits, whose value is not needed; an integer, tag
  `1`, may be negative), or an operand with the extended tag.
  """
  @type operand ::
          {tag(), integer() | :big}
          | {:list, [operand()]}
          | {:fpreg, non_neg_integer()}
          | {:alloc, [{non_neg_integer(), non_neg_integer()}]}
          | {:literal, non_neg_integer()}
          | {:typed, {3 | 4, non_neg_integer()}, non_neg_integer()}

  @doc "Reads one operand of an instruction; returns it and the rest."
  @spec operand(binary()) :: {:ok, operand(), binary()} | {:error, :malformed}
  def operand(<<byte, rest::binary>>) when Bitwise.band(byte, 0x0F) == 0x07,
    do: extended(Bitwise.bsr(byte, 4), rest)

  def operand(<<byte, rest::binary>>) when Bitwise.band(byte, 0xF8) == 0xF8 do
    # More than 8 bytes: their number minus 9 follows as a value with tag u.
    with {:ok, n, rest} <- read_unsigned(rest),
         count = n + 9,
         <<_::binary-size(^count), rest::binary>> <- rest do
      {:ok, {Bitwise.band(byte, 7), :big}, rest}
    else
      _ -> {:error, :malformed}
    end
  end

  def operand(<<byte, _::binary>> = binary) do
    case read(binary) do
      {:ok, 1, value, rest} -> {:ok, {1, signed(byte, value)}, rest}
      {:ok, tag, value, rest} -> {:ok, {tag, value}, rest}
      error -> error
    end
  end

  def operand(_binary), do: {:error, :malformed}

  # An integer (tag i) of two or more bytes is in two's complement.
  defp signed(byte, value) when Bitwise.band(byte, 0x18) == 0x18 do
    bits = 8 * (Bitwise.bsr(byte, 5) + 2)
    if value >= Bitwise.bsl(1, bits - 1), do: value - Bitwise.bsl(1, bits), else: value
  end

  defp signed(_byte, value), do: value

  defp extended(1, rest) do
    with {:ok, count, rest} <- read_unsigned(rest),
         true <- count <= byte_size(rest) || {:error, :malformed} do
      operands(count, rest, [])
    end
  end

  defp extended(2, rest) do
    with {:ok, _tag, value, rest} <- read(rest), do: {:ok, {:fpreg, value}, rest}
  end

  defp extended(3, rest) do
    with {:ok, count, rest} <- read_unsigned(rest),
         true <- 2 * count <= byte_size(rest) || {:error, :malformed} do
      pairs(count, rest, [])
    end
  end

  defp extended(4, rest) do
    with {:ok, index, rest} <- read_unsigned(rest), do: {:ok, {:literal, index}, rest}
  end

  defp extended(5, rest) do
    with {:ok, tag, register, rest} when tag in [3, 4] <- read(rest),
         {:ok, type, rest} <- read_unsigned(rest) do
      {:ok, {:typed, {tag, register}, type}, rest}
    else
      _ -> {:error, :malformed}
    end
  end

  defp extended(_kind, _rest), do: {:error, :malformed}

  defp operands(0, rest, acc), do: {:ok, {:list, Enum.reverse(acc)}, rest}

  # A list holds no lists, so that nesting cannot grow the stack.
  defp operands(n, rest, acc) do
    case operand(rest) do
      {:ok, {:list, _}, _rest} -> {:error, :malformed}
      {:ok, operand, rest} -> operands(n - 1, rest, [operand | acc])
      error -> error
    end
  end

  defp pairs(0, rest, acc), do: {:ok, {:alloc, Enum.reverse(acc)}, rest}

  defp pairs(n, rest, acc) do
    with {:ok, kind, rest} <- read_unsigned(rest),
         {:ok, value, rest} <- read_unsigned(rest) do
      pairs(n - 1, rest, [{kind, value} | acc])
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
