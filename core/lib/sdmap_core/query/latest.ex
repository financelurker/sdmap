# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Latest do
  @moduledoc """
  The value put last for a number, where values are put for ranges of
  numbers: with the numbers of `SdmapCore.Query.Flow.span/2`, the last of
  the steps that always run before a node.

  A segment tree: a range is made of O(log n) parts, each number lies in
  O(log n) of them, and each part keeps the value put last.
  """

  @typedoc "The values by part, and the number of numbers, a power of two."
  @opaque t(value) :: {%{pos_integer() => {integer(), value}}, pos_integer()}

  @doc "No values, for numbers below `n`."
  @spec new(non_neg_integer()) :: t(term())
  def new(n), do: {%{}, power(n, 1)}

  defp power(n, size) when size >= n, do: size
  defp power(n, size), do: power(n, size * 2)

  @doc "Puts `value` for the numbers `first..last`; `order` grows with each value put."
  @spec put(t(value), non_neg_integer(), integer(), integer(), value) :: t(value)
        when value: term()
  def put({parts, size}, first, last, order, value),
    do: {cover(parts, first + size, last + 1 + size, {order, value}), size}

  defp cover(parts, from, to, _value) when from >= to, do: parts

  defp cover(parts, from, to, value) do
    parts = if rem(from, 2) == 1, do: Map.put(parts, from, value), else: parts
    parts = if rem(to, 2) == 1, do: Map.put(parts, to - 1, value), else: parts
    cover(parts, div(from + 1, 2), div(to, 2), value)
  end

  @doc "The value put last for the number `n`, with its order, or `nil`."
  @spec at(t(value), non_neg_integer()) :: {integer(), value} | nil when value: term()
  def at({parts, size}, n) do
    (n + size)
    |> Stream.iterate(&div(&1, 2))
    |> Stream.take_while(&(&1 > 0))
    |> Enum.flat_map(&List.wrap(parts[&1]))
    |> Enum.max_by(&elem(&1, 0), fn -> nil end)
  end
end
