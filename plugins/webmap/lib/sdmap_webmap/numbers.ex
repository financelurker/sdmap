# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Numbers do
  @moduledoc """
  The numbers by which the files of the web map name elements, data structures
  and classes: short ones that come from the id of each alone. A new element
  thus changes the files that show it, and not every file that names one after
  it.
  """

  @per_file 4096

  @doc "How many numbers a file has room for, most of them free (see `range/1`)."
  @spec per_file() :: pos_integer()
  def per_file, do: @per_file

  @doc """
  The range of numbers for items that `count` files or up to twice as many
  hold, where number `n` is in the file `n` div `per_file/0`. It doubles as the
  items do, and is the same in between.

      iex> for count <- [0, 1, 3, 4], do: div(SdmapWebmap.Numbers.range(count), 4096)
      [1, 1, 4, 4]
  """
  @spec range(non_neg_integer()) :: pos_integer()
  def range(count), do: double(@per_file, count * @per_file)

  defp double(range, least) when range >= least, do: range
  defp double(range, least), do: double(2 * range, least)

  @doc """
  A number for each id. Of ids that lead to the same one, the first in the list
  has it, and the next ones the free numbers after it. Without a `range`, it is
  the least power of ten of which the ids take a quarter at most: the numbers
  are as short as they can be with few ids that lead to the same one, and only
  a map that grows by ten times gets new ones.

      iex> numbers = SdmapWebmap.Numbers.of(["a", "b"])
      iex> SdmapWebmap.Numbers.of(["c", "a"])["a"] == numbers["a"]
      true
  """
  @spec of([String.t()], pos_integer() | nil) :: %{String.t() => non_neg_integer()}
  def of(ids, range \\ nil) do
    range = range || short(10, 4 * length(ids))

    {numbers, _taken} =
      Enum.map_reduce(ids, MapSet.new(), fn id, taken ->
        <<first::32, _rest::binary>> = :crypto.hash(:sha256, id)
        n = free(rem(first, range), taken)
        {{id, n}, MapSet.put(taken, n)}
      end)

    Map.new(numbers)
  end

  defp short(range, least) when range >= least, do: range
  defp short(range, least), do: short(10 * range, least)

  defp free(n, taken), do: if(MapSet.member?(taken, n), do: free(n + 1, taken), else: n)
end
