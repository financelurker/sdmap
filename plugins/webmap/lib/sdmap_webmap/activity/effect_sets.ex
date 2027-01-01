# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.EffectSets do
  @moduledoc """
  The effects of steps that have more than their activity draws, for the
  panel (`uml/effects.js`).

  A method has the effects of all methods it calls. Written out, the
  lists of a chain of calls would grow with the square of its length. So
  an activity only has the key of a list (`key/1`), and the file has each
  list once, as the difference to the one of another step that is most
  like it (`differences/1`): along a chain of calls, that is what each
  method adds.
  """

  @typedoc "The effects of a step: numbers, in order."
  @type set :: [non_neg_integer()]

  @typedoc """
  A list as the difference to another one: the place of that one (or
  `nil`), what it has besides, and what it does not have.
  """
  @type difference :: {non_neg_integer() | nil, set(), set()}

  @doc """
  The key of a list: the same for the same effects, whatever others the map has.
  `digests` are those of all effects, by their places
  (`t:SdmapWebmap.Activity.effects/0`), which the numbers hold.
  """
  @spec key(set(), tuple()) :: String.t()
  def key(set, digests) do
    set
    |> Enum.map(fn number ->
      <<before::binary-size(2), place::32, behind::binary-size(2)>> = <<number::64>>
      [before, elem(digests, place), behind]
    end)
    |> SdmapSpec.Id.digest()
    |> binary_part(0, 16)
  end

  @doc """
  The lists `sets` by their keys, each as the difference to one before it,
  with its key, smaller ones first.

  Of the lists before it, the one compared is that which was the last to
  have most of its effects. The steps are those of reading each list once
  or twice.
  """
  @spec differences(%{String.t() => set()}) :: [{String.t(), difference()}]
  def differences(sets) do
    {found, _state} =
      sets
      |> Enum.sort_by(fn {key, set} -> {length(set), key} end)
      |> Enum.with_index()
      |> Enum.map_reduce({%{}, %{}}, fn {{key, set}, place}, {last, by_place} ->
        difference = set |> likest(last) |> difference(set, by_place)
        last = Enum.reduce(set, last, &Map.put(&2, &1, place))
        {{key, difference}, {last, Map.put(by_place, place, set)}}
      end)

    found
  end

  # The list that was the last to have most of the effects of `set`.
  defp likest(set, last) do
    case set |> Enum.flat_map(&List.wrap(last[&1])) |> Enum.frequencies() do
      none when none == %{} -> nil
      counts -> counts |> Enum.max_by(fn {place, count} -> {count, place} end) |> elem(0)
    end
  end

  defp difference(nil, set, _by_place), do: {nil, set, []}

  defp difference(place, set, by_place) do
    other = by_place[place]
    {added, removed} = {:ordsets.subtract(set, other), :ordsets.subtract(other, set)}

    if length(added) + length(removed) < length(set),
      do: {place, added, removed},
      else: {nil, set, []}
  end
end
