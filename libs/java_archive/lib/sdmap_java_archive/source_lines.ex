# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.SourceLines do
  @moduledoc """
  The source line that an instruction of a method is from: the line of the
  last entry of its `LineNumberTable` that starts at or before it. A method
  is asked for the line of each of its nodes, so an answer takes a binary
  search, not a walk through the table.
  """

  @typedoc "The entries of a method, sorted by where they start."
  @opaque t :: tuple()

  @doc "The lines of a method from the entries `{start_pc, line}` in any order."
  @spec new([{non_neg_integer(), non_neg_integer()}]) :: t()
  def new(entries),
    do: entries |> Enum.sort_by(fn {start, line} -> {start, -line} end) |> List.to_tuple()

  @doc """
  The line of the instruction at `pc`, or `nil` before the first entry. Of
  several entries that start at the same instruction, the lowest line counts.

      iex> lines = SdmapJavaArchive.SourceLines.new([{8, 12}, {0, 10}, {4, 11}, {4, 14}])
      iex> for pc <- [0, 3, 4, 7, 20], do: SdmapJavaArchive.SourceLines.at(lines, pc)
      [10, 10, 11, 11, 12]
      iex> SdmapJavaArchive.SourceLines.at(SdmapJavaArchive.SourceLines.new([{4, 11}]), 3)
      nil
  """
  @spec at(t(), non_neg_integer()) :: non_neg_integer() | nil
  def at(lines, pc), do: search(lines, pc, 0, tuple_size(lines), nil)

  # Entries before `from` start at or before `pc`, `found` being the line of
  # the last of them; those from `to` on start behind it.
  defp search(_lines, _pc, same, same, found), do: found

  defp search(lines, pc, from, to, found) do
    middle = div(from + to, 2)

    case elem(lines, middle) do
      {start, line} when start <= pc -> search(lines, pc, middle + 1, to, line)
      _ -> search(lines, pc, from, middle, found)
    end
  end
end
