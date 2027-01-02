# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Literals do
  @moduledoc """
  The literal table of a BEAM file, its `LitT` chunk: the size of the
  table uncompressed, then the table, which is the number of literals and
  each literal in the external term format after its size.

  Erlang/OTP 28 and later write the table uncompressed, with the size
  `0`; earlier versions compress it with zlib. A compressed table is
  inflated in steps and only up to the size it states, which may be at
  most #{div(64 * 1024 * 1024, 1024 * 1024)} MiB, so that a small chunk
  cannot inflate without limit.
  """

  @max_size 64 * 1024 * 1024

  @typedoc "The literals, each still encoded, by their index from 0."
  @type t :: tuple()

  @doc """
  The literals of a BEAM file, each still encoded (`SdmapBeam.Term.decode/1`
  decodes one); none if the file has no `LitT` chunk.
  """
  @spec read(%{String.t() => binary()}) :: {:ok, t()} | {:error, :malformed | :too_large}
  def read(%{"LitT" => <<0::32, table::binary>>}), do: split(table)
  def read(%{"LitT" => <<size::32, _::binary>>}) when size > @max_size, do: {:error, :too_large}

  def read(%{"LitT" => <<size::32, compressed::binary>>}) do
    with {:ok, table} <- inflate(compressed, size), do: split(table)
  end

  def read(%{"LitT" => _}), do: {:error, :malformed}
  def read(_chunks), do: {:ok, {}}

  @doc """
  The literals with other texts: each binary and each list of bytes that
  is a key of `texts`, at any depth, becomes its value.
  """
  @spec replace(t(), %{String.t() => String.t()}) :: t()
  def replace(literals, texts) when map_size(texts) == 0, do: literals

  def replace(literals, texts) do
    encoded =
      for {from, to} <- texts,
          {a, b} <- Enum.zip(encoded(from), encoded(to)),
          into: %{},
          do: {a, b}

    pattern = encoded |> Map.keys() |> :binary.compile_pattern()

    literals
    |> Tuple.to_list()
    |> Enum.map(&:binary.replace(&1, pattern, fn text -> encoded[text] end, [:global]))
    |> List.to_tuple()
  end

  # A text in the external term format, as a binary and as a list of bytes.
  defp encoded(text) when byte_size(text) < 65_536,
    do: [<<109, byte_size(text)::32, text::binary>>, <<107, byte_size(text)::16, text::binary>>]

  defp encoded(text), do: [<<109, byte_size(text)::32, text::binary>>]

  defp split(<<count::32, rest::binary>>), do: split(rest, count, [])
  defp split(_table), do: {:error, :malformed}

  defp split(<<>>, 0, acc), do: {:ok, acc |> Enum.reverse() |> List.to_tuple()}

  defp split(<<size::32, literal::binary-size(size), rest::binary>>, n, acc) when n > 0,
    do: split(rest, n - 1, [literal | acc])

  defp split(_rest, _n, _acc), do: {:error, :malformed}

  defp inflate(compressed, size) do
    z = :zlib.open()

    try do
      :ok = :zlib.inflateInit(z)
      inflate(z, :zlib.safeInflate(z, compressed), size, [])
    catch
      :error, _ -> {:error, :malformed}
    after
      :zlib.close(z)
    end
  end

  # Each step inflates a bounded part; more than the stated size stops it.
  defp inflate(z, {:continue, out}, left, acc) do
    left = left - IO.iodata_length(out)

    if left < 0,
      do: {:error, :malformed},
      else: inflate(z, :zlib.safeInflate(z, []), left, [acc | out])
  end

  defp inflate(_z, {:finished, out}, left, acc) do
    if IO.iodata_length(out) == left,
      do: {:ok, IO.iodata_to_binary([acc | out])},
      else: {:error, :malformed}
  end

  defp inflate(_z, _other, _left, _acc), do: {:error, :malformed}
end
