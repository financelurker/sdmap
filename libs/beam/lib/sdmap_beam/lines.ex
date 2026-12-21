# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Lines do
  @moduledoc """
  The names of the source files and the line numbers that the `Line`
  chunk of a BEAM file records.

  The chunk has a header (version, flags, the number of instructions, of
  line items and of file names), the line items in the compact term
  encoding (a line as tag i; a switch to another file as tag a, followed
  by its line), and the file names, each with a 16-bit length. The
  compiler records only the names of files other than the module's own
  source, as it knew it: Elixir modules have their source file there,
  Erlang modules usually none.
  """

  alias SdmapBeam.Compact

  @doc """
  The file names in the order of the chunk. A file without a `Line` chunk
  has none.
  """
  @spec files(%{String.t() => binary()}) :: {:ok, [String.t()]} | {:error, :malformed}
  def files(%{"Line" => data}) do
    case data do
      <<0::32, _flags::32, _instructions::32, items::32, names::32, rest::binary>>
      when items <= byte_size(rest) and names * 2 <= byte_size(rest) ->
        with {:ok, rest} <- skip_items(items, rest), do: names(names, rest, [])

      _ ->
        {:error, :malformed}
    end
  end

  def files(_chunks), do: {:ok, []}

  @doc """
  The line numbers of the line items, in the order of the chunk: item `n`
  of a `line` instruction is the `n`-th of them (`0` means none). A file
  without a `Line` chunk has none.
  """
  @spec items(%{String.t() => binary()}) :: {:ok, [non_neg_integer()]} | {:error, :malformed}
  def items(%{"Line" => data}) do
    case data do
      <<0::32, _flags::32, _instructions::32, items::32, _names::32, rest::binary>>
      when items <= byte_size(rest) ->
        read_items(items, rest, [])

      _ ->
        {:error, :malformed}
    end
  end

  def items(_chunks), do: {:ok, []}

  defp read_items(0, _rest, acc), do: {:ok, Enum.reverse(acc)}

  defp read_items(n, rest, acc) do
    case Compact.read(rest) do
      {:ok, 1, line, rest} -> read_items(n - 1, rest, [line | acc])
      {:ok, 2, _file, rest} -> read_items(n, rest, acc)
      _ -> {:error, :malformed}
    end
  end

  defp skip_items(0, rest), do: {:ok, rest}

  defp skip_items(n, rest) do
    case Compact.read(rest) do
      {:ok, 1, _line, rest} -> skip_items(n - 1, rest)
      {:ok, 2, _file, rest} -> skip_items(n, rest)
      _ -> {:error, :malformed}
    end
  end

  defp names(0, <<>>, acc), do: {:ok, Enum.reverse(acc)}

  defp names(n, <<length::16, name::binary-size(length), rest::binary>>, acc) when n > 0 do
    if String.valid?(name), do: names(n - 1, rest, [name | acc]), else: {:error, :malformed}
  end

  defp names(_n, _rest, _acc), do: {:error, :malformed}
end
