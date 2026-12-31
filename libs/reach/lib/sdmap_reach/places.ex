# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Places do
  @moduledoc """
  Sets of places in a list, such as the effects of a method among all of the map
  (`SdmapReach.Effects`).

  The many methods of a map reach largely the same few hundred effects. A set has
  the places in blocks of 256, each a number with a bit for each place, and only the
  blocks that it has places in: joining and comparing sets goes through a block at
  once, and a set takes no more room than a few words for each place, however
  many places there are in all. The same places are always the same term.
  """

  import Bitwise

  @size 256

  @typedoc "A set of places, from 0: its blocks in order, none empty."
  @type t :: [{block :: non_neg_integer(), bits :: pos_integer()}]

  @doc "The set of these places."
  @spec new([non_neg_integer()]) :: t()
  def new(places) do
    places
    |> Enum.group_by(&div(&1, @size), &rem(&1, @size))
    |> Enum.sort()
    |> Enum.map(fn {block, places} -> {block, Enum.reduce(places, 0, &(&2 ||| 1 <<< &1))} end)
  end

  @doc "The places in both or either of two sets."
  @spec union(t(), t()) :: t()
  def union(same, same), do: same
  def union([], b), do: b
  def union(a, []), do: a
  def union([{i, x} | a], [{i, y} | b]), do: [{i, x ||| y} | union(a, b)]
  def union([{i, _} = x | a], [{j, _} | _] = b) when i < j, do: [x | union(a, b)]
  def union(a, [y | b]), do: [y | union(a, b)]

  @doc "The places in both of two sets."
  @spec intersection(t(), t()) :: t()
  def intersection(same, same), do: same
  def intersection([{i, x} | a], [{i, y} | b]), do: block(i, x &&& y, intersection(a, b))
  def intersection([{i, _} | a], [{j, _} | _] = b) when i < j, do: intersection(a, b)
  def intersection([_ | _] = a, [_ | b]), do: intersection(a, b)
  def intersection(_a, _b), do: []

  @doc "The places of `a` that are not in `b`."
  @spec difference(t(), t()) :: t()
  def difference(same, same), do: []
  def difference([{i, x} | a], [{i, y} | b]), do: block(i, x &&& bnot(y), difference(a, b))
  def difference([{i, _} = x | a], [{j, _} | _] = b) when i < j, do: [x | difference(a, b)]
  def difference([_ | _] = a, [_ | b]), do: difference(a, b)
  def difference(a, _b), do: a

  defp block(_i, 0, set), do: set
  defp block(i, bits, set), do: [{i, bits} | set]

  @doc "How many places a set has."
  @spec size(t()) :: non_neg_integer()
  def size(set), do: Enum.sum_by(set, fn {_block, bits} -> count(bits) end)

  # The bits of each two, four, eight and sixteen digits, added side by side: what
  # is left are numbers of sixteen digits, whose sum is the rest of a division.
  @twos div(1 <<< @size, 3)
  @fours div(1 <<< @size, 5)
  @eights div(1 <<< @size, 17)
  @sixteens div(1 <<< @size, 257)

  defp count(bits) do
    bits = bits - (bits >>> 1 &&& @twos)
    bits = (bits &&& @fours) + (bits >>> 2 &&& @fours)
    bits = bits + (bits >>> 4) &&& @eights
    bits = bits + (bits >>> 8) &&& @sixteens
    rem(bits, 0xFFFF)
  end

  @doc "The first `most` places of a set, as a set."
  @spec first(t(), non_neg_integer()) :: t()
  def first([{i, bits} = block | set], most) when most > 0 do
    case count(bits) do
      count when count <= most -> [block | first(set, most - count)]
      _more -> [{i, lowest(bits, most)}]
    end
  end

  def first(_set, _most), do: []

  defp lowest(_bits, 0), do: 0

  defp lowest(bits, most) do
    lowest = bits &&& -bits
    lowest ||| lowest(bits - lowest, most - 1)
  end

  @doc "The places of a set, in order."
  @spec to_list(t()) :: [non_neg_integer()]
  def to_list(set), do: Enum.flat_map(set, fn {block, bits} -> places(bits, block * @size) end)

  # Goes from bit to bit, as most of a block may be empty. A float holds each power
  # of two exactly.
  defp places(0, _at), do: []

  defp places(bits, at) do
    lowest = bits &&& -bits
    [at + round(:math.log2(lowest)) | places(bits - lowest, at)]
  end
end
