# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Maps do
  @moduledoc """
  A question about an element, asked of several maps: which map answers it.

  Each map answers on its own, as `SdmapCore.Query` does for one map; this
  module only decides from their outcomes, so that every client (the CLI,
  a server, a web app) decides alike. The maps come sorted by name.

    * exactly one map answers: that one, and only that one
    * several answer: the reference is ambiguous across maps; none is
      chosen in silence (`{:several, names}`)
    * none answers, but one map knows the first element of a question
      about two (`path`), another map the second and no map both: the two lie in
      different maps (`{:different_maps, from_map, to_map}`), and `route/4`
      looks for the way between them; if several maps know one of them, it
      is ambiguous (`{:several, names}`)
    * none answers otherwise: the first reason other than `:not_found` in
      the order of the maps, such as an ambiguous reference within one map,
      with its map; else `:not_found`

  A map that cannot answer at all, such as one that is not built, is
  `:skipped` and counts as not knowing the element. One pass over the
  outcomes: linear in the number of maps.

  Once a map answers, a flow goes on in other maps where its contracts
  meet theirs (`SdmapCore.Across`): `follow/4` follows an answer such as
  that of `impact` or `chain` from map to map, `route/3` finds the way
  from an element of one map to one of another. Each element of each map
  is asked once, and at most `bound` maps (16) are crossed one after the
  other: the work grows with the length of the flow, not with the size of
  the maps.
  """

  alias SdmapCore.Across

  @bound 16

  @typedoc """
  How one map answered: with its answer, with the reason it has none (and,
  for a question about two elements, which of them it knows), or not at
  all.
  """
  @type outcome(answer) ::
          {:ok, answer}
          | {:error, term()}
          | {:error, term(), known :: [boolean()]}
          | :skipped

  @typedoc "Which map answers, or why none does."
  @type pick(answer) ::
          {:ok, String.t(), answer}
          | {:error, {:several, [String.t()]}}
          | {:error, {:different_maps, String.t(), String.t()}}
          | {:error, {String.t(), term()}}
          | {:error, :not_found}

  @doc """
  Decides which of the maps, given with their outcomes, answers.

  For a question about two elements (`path`), options `from` and `to` name
  the map in which the first and the second element are looked for: what
  another map knows of that element counts as not known, so that a map
  that knows both answers only if both may lie in it.
  """
  @spec pick([{String.t(), outcome(answer)}], keyword()) :: pick(answer) when answer: term()
  def pick(outcomes, opts \\ []) do
    outcomes = restrict(outcomes, opts[:from], opts[:to])

    case for({name, {:ok, answer}} <- outcomes, do: {name, answer}) do
      [{name, answer}] -> {:ok, name, answer}
      [_, _ | _] = several -> {:error, {:several, Enum.map(several, &elem(&1, 0))}}
      [] -> none(outcomes)
    end
  end

  defp restrict(outcomes, nil, nil), do: outcomes

  defp restrict(outcomes, from, to) do
    for {name, outcome} <- outcomes do
      allowed = [from in [nil, name], to in [nil, name]]

      case outcome do
        _ when allowed == [true, true] ->
          {name, outcome}

        # The map may not answer: it only tells which element it knows.
        {:ok, _answer} ->
          {name, {:error, {:not_found, nil}, allowed}}

        {:error, _reason, known} ->
          {name, {:error, {:not_found, nil}, Enum.zip_with(known, allowed, &(&1 and &2))}}

        _ ->
          {name, outcome}
      end
    end
  end

  defp none(outcomes) do
    with nil <- apart(outcomes),
         nil <- Enum.find_value(outcomes, &reason/1) do
      {:error, :not_found}
    end
  end

  # The map that knows the first element and another that knows the
  # second, unless one map knows both: then that map's reason stands. If
  # several know one of them, none is chosen in silence.
  defp apart(outcomes) do
    froms = for outcome <- outcomes, name = knows(outcome, 0), do: name
    tos = for outcome <- outcomes, name = knows(outcome, 1), do: name
    both = Enum.any?(outcomes, &match?({_name, {:error, _reason, [true, true]}}, &1))

    cond do
      froms == [] or tos == [] or both -> nil
      length(froms) > 1 -> {:error, {:several, froms}}
      length(tos) > 1 -> {:error, {:several, tos}}
      true -> {:error, {:different_maps, hd(froms), hd(tos)}}
    end
  end

  defp knows({name, {:error, _reason, known}}, i), do: if(Enum.at(known, i), do: name)
  defp knows(_outcome, _i), do: nil

  defp reason({_name, {:error, {:not_found, _}, _}}), do: nil
  defp reason({_name, {:error, {:not_found, _}}}), do: nil
  defp reason({name, {:error, reason, _known}}), do: {:error, {name, reason}}
  defp reason({name, {:error, reason}}), do: {:error, {name, reason}}
  defp reason(_outcome), do: nil

  @typedoc """
  An answer of one map and where its flow goes on: for each contract
  element of the map that the flow leaves through and that meets
  contracts of other maps, the steps into them.
  """
  @type followed(answer) :: %{
          map: String.t(),
          answer: answer,
          onward: %{String.t() => [step(answer)]}
        }

  @typedoc """
  A step into another map: the map, its contract element, whether they
  meet for certain and why (see `SdmapCore.Across`), and what follows:
  the answer there, `:above` where that element was asked before in the
  flow (a cycle, or two ways to it), `:cut` past the bound, or the reason
  the map cannot answer.
  """
  @type step(answer) :: %{
          map: String.t(),
          id: String.t(),
          certain: boolean(),
          basis: String.t(),
          then: followed(answer) | :above | :cut | {:error, term()}
        }

  @typedoc """
  How a flow is followed: `pairs` of `SdmapCore.Across`, `leaves.(answer)`
  the contract elements a map's answer leaves through, in its order,
  and `ask.(map, id)` the answer of another map for one of its elements.
  """
  @type ways(answer) :: %{
          pairs: Across.pairs(),
          leaves: (answer -> [String.t()]),
          ask: (String.t(), String.t() -> {:ok, answer} | {:error, term()})
        }

  @doc """
  Follows `answer`, given by `map` for the element `id`, into other maps,
  depth first in the order of `leaves`. An element that the flow reaches
  again stands as `:above`. Option `bound`: how many maps may follow one
  another (16).
  """
  @spec follow(String.t(), String.t(), answer, ways(answer), keyword()) :: followed(answer)
        when answer: term()
  def follow(map, id, answer, ways, opts \\ []) do
    bound = Keyword.get(opts, :bound, @bound)
    {followed, _seen} = expand(map, answer, 0, MapSet.new([{map, id}]), {ways, bound})
    followed
  end

  defp expand(map, answer, depth, seen, {ways, _bound} = ctx) do
    {onward, seen} =
      answer
      |> ways.leaves.()
      |> Enum.uniq()
      |> Enum.flat_map_reduce(seen, fn id, seen ->
        case Map.get(ways.pairs, {map, id}, []) do
          [] ->
            {[], seen}

          meets ->
            {steps, seen} = Enum.map_reduce(meets, seen, &step(&1, &2, depth, ctx))
            {[{id, steps}], seen}
        end
      end)

    {%{map: map, answer: answer, onward: Map.new(onward)}, seen}
  end

  defp step(meet, seen, depth, {ways, bound} = ctx) do
    place = {meet.map, meet.id}

    {then, seen} =
      cond do
        MapSet.member?(seen, place) ->
          {:above, seen}

        depth + 1 > bound ->
          {:cut, seen}

        true ->
          seen = MapSet.put(seen, place)

          case ways.ask.(meet.map, meet.id) do
            {:ok, answer} -> expand(meet.map, answer, depth + 1, seen, ctx)
            {:error, reason} -> {{:error, reason}, seen}
          end
      end

    {Map.put(meet, :then, then), seen}
  end

  @typedoc """
  A way from one map to another: the contract elements it crosses, each
  as the map and element the flow leaves through and the step it takes
  into the next map, and at the end the answer of the last map.
  """
  @type route(answer) :: %{
          crossings: [%{map: String.t(), id: String.t(), step: Across.onward()}],
          answer: answer
        }

  @doc """
  The way from the element `from` of the map `from_map` into the map
  `to_map`: breadth first over the contracts that meet, so that it crosses
  as few maps as there are. `ways.leaves.(map, id)` gives the contract
  elements that the flow from the element `id` of `map` leaves through,
  and `arrive.(id)` the answer of `to_map` from its element `id`, or `nil`
  if it does not reach the target. Each element of each map is asked once;
  at most `bound` maps follow one another. `{:error, :cut}` if the bound
  stopped the search, else `{:error, :no_way}`.
  """
  @spec route({String.t(), String.t()}, String.t(), %{
          pairs: Across.pairs(),
          leaves: (String.t(), String.t() -> [String.t()]),
          arrive: (String.t() -> answer | nil)
        }) :: {:ok, route(answer)} | {:error, :no_way | :cut}
        when answer: term()
  def route({from_map, from}, to_map, ways, opts \\ []) do
    bound = Keyword.get(opts, :bound, @bound)
    start = {from_map, from, []}
    search(:queue.from_list([start]), MapSet.new([{from_map, from}]), to_map, ways, bound, false)
  end

  defp search(queue, seen, to_map, ways, bound, cut?) do
    case :queue.out(queue) do
      {:empty, _} ->
        {:error, if(cut?, do: :cut, else: :no_way)}

      {{:value, {map, id, trail}}, queue} ->
        answer = map == to_map && ways.arrive.(id)

        if answer,
          do: {:ok, %{crossings: Enum.reverse(trail), answer: answer}},
          else: search_on({map, id, trail}, queue, seen, to_map, ways, bound, cut?)
    end
  end

  defp search_on({map, id, trail}, queue, seen, to_map, ways, bound, cut?) do
    {next, cut} = onward(map, id, trail, seen, ways, bound)
    seen = Enum.reduce(next, seen, fn {m, i, _}, s -> MapSet.put(s, {m, i}) end)
    queue = Enum.reduce(next, queue, &:queue.in/2)
    search(queue, seen, to_map, ways, bound, cut? or cut)
  end

  # The elements of other maps that the flow from `id` of `map` reaches,
  # not seen before, within the bound; and whether the bound cut any.
  defp onward(map, id, trail, seen, ways, bound) do
    next =
      for leave <- Enum.uniq(ways.leaves.(map, id)),
          meet <- Map.get(ways.pairs, {map, leave}, []),
          not MapSet.member?(seen, {meet.map, meet.id}),
          do: {meet.map, meet.id, [%{map: map, id: leave, step: meet} | trail]}

    {next, cut} = Enum.split_with(next, fn {_, _, t} -> length(t) <= bound end)
    {Enum.uniq_by(next, fn {m, i, _} -> {m, i} end), cut != []}
  end
end
