# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Chunks do
  @moduledoc """
  Splits a BEAM file into its chunks.

  A BEAM file is an IFF container: `FOR1`, the size of the rest, `BEAM`,
  then chunks of a four-byte id, a size and the data, each padded to a
  multiple of four bytes. A file that is compressed with gzip, as
  `compile` writes it with the option `compressed`, is reported as
  `:compressed` and not inflated.
  """

  @max_size 64 * 1024 * 1024
  @max_chunks 64

  @typedoc "Why a file is not a BEAM file that can be read."
  @type reason :: :not_beam | :compressed | :too_large | :truncated | :too_many_chunks

  @doc """
  The chunks of a BEAM file, as a map from chunk id (such as `"AtU8"`) to
  its data. Of a chunk id that occurs more than once, the first one counts.
  Files larger than #{div(@max_size, 1024 * 1024)} MiB or with more than
  #{@max_chunks} chunks are refused.
  """
  @spec read(binary()) :: {:ok, %{String.t() => binary()}} | {:error, reason()}
  def read(binary) when byte_size(binary) > @max_size, do: {:error, :too_large}
  def read(<<0x1F, 0x8B, _::binary>>), do: {:error, :compressed}

  def read(<<"FOR1", size::32, "BEAM", rest::binary>>) do
    if size - 4 > byte_size(rest),
      do: {:error, :truncated},
      else: chunks(binary_part(rest, 0, size - 4), %{}, 0)
  end

  def read(_binary), do: {:error, :not_beam}

  defp chunks(<<>>, acc, _count), do: {:ok, acc}
  defp chunks(_rest, _acc, @max_chunks), do: {:error, :too_many_chunks}

  defp chunks(<<id::binary-4, size::32, rest::binary>>, acc, count) do
    padded = size + rem(4 - rem(size, 4), 4)

    if size > byte_size(rest) do
      {:error, :truncated}
    else
      <<data::binary-size(^size), _::binary>> = rest
      next = binary_part(rest, min(padded, byte_size(rest)), max(byte_size(rest) - padded, 0))
      chunks(next, Map.put_new(acc, id, data), count + 1)
    end
  end

  defp chunks(_rest, _acc, _count), do: {:error, :truncated}
end
