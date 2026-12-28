# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Columns do
  @moduledoc """
  Lines of text in aligned columns, for the terminal: `sdmap ls` and the
  lists of `sdmap query`.

  Each row is a list of cells. Every cell but the last of its row is padded
  to the width of its column, and two spaces separate the cells; the last
  cell is never padded, so no line ends in spaces. A column is as wide as
  its widest cell, counting only the rows in which it is not the last
  cell. With `max_width`, a cell wider than that does not widen its column
  but pushes the rest of its row to the right, so that one long key of a
  method does not move every other row. Widths are counted in characters
  (graphemes). Two passes over the rows: linear in their size.
  """

  @gap "  "

  @doc "The rows as lines, each without its line end."
  @spec align([[String.t()]], pos_integer() | :infinity) :: [String.t()]
  def align(rows, max_width \\ :infinity) do
    widths = Enum.reduce(rows, %{}, &widen(&1, &2, max_width))

    for row <- rows do
      last = length(row) - 1

      row
      |> Enum.with_index()
      |> Enum.map_join(@gap, fn
        {cell, ^last} -> cell
        {cell, i} -> String.pad_trailing(cell, Map.fetch!(widths, i))
      end)
    end
  end

  # The widths of the columns, with the cells of one more row.
  defp widen(row, widths, max_width) do
    row
    |> Enum.drop(-1)
    |> Enum.with_index()
    |> Enum.reduce(widths, fn {cell, i}, acc ->
      width = String.length(cell)
      width = if width > max_width, do: 0, else: width
      Map.update(acc, i, width, &max(&1, width))
    end)
  end

  @doc """
  Lines whose cells are separated by tabs, aligned as `align/2` does. Lines
  without a tab stay as they are.
  """
  @spec align_tabbed([String.t()], pos_integer() | :infinity) :: [String.t()]
  def align_tabbed(lines, max_width \\ :infinity),
    do: lines |> Enum.map(&String.split(&1, "\t")) |> align(max_width)
end
