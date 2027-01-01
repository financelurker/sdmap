# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Kept do
  @moduledoc """
  The activities of the last rendering, to take those again that would be the same, beside
  the diagrams that it arranged (see `SdmapUml.Layout.Arranged`).

  The activities of a method are made at once (`unit/3`), from the answers to the
  questions that `SdmapWebmap.Activity.Known` notes. `state/3` keeps them with these
  questions and digests of the answers. The next rendering asks the questions again:
  first those that several methods share, each once (`valid/2`), then for each method
  its own. The activities are taken as they are if every answer is the same; only
  the others are made.

  Asking again grows with the steps of the code, like making the activities, but takes a
  fraction of the time; making grows with what the change affects.
  """

  alias SdmapSdk.Parallel
  alias SdmapUml.Layout.Arranged
  alias SdmapWebmap.Activity.{Known, Shared}

  # With more questions answered in another way than this, all is made: few methods
  # would be the same.
  @most_changed 20_000

  @typedoc "The method, the number of the bean that it is made for, and whether in the file of its class."
  @type unit :: {String.t(), non_neg_integer() | nil, boolean()}

  @typedoc "The activities at their places and the code that they reach; `nil` for a method without any."
  @type made :: {[{term(), Shared.t()}], [term()]} | nil

  @typedoc """
  A unit, what was asked for it, which of the shared questions first, and what was made;
  or a unit whose activities are still the same (see `completed/2`).
  """
  @type kept :: {unit(), Known.asked() | nil, [Known.answered()], made()} | {unit(), :same}

  @typedoc """
  The units whose shared questions have the same answers, each with its own questions, the
  digest of their answers and what it reaches.
  """
  @type valid :: %{unit() => {[Known.question()], Known.digest(), [term()]}}

  @typedoc """
  What `state/3` keeps: the `effects` of the map by their digests, the `shared`
  questions, each `list` of activities (`t:SdmapWebmap.Activity.Shared.t/0`) and each
  one of effects once, by its key, and the `units` with the keys of theirs.
  """
  @opaque state :: %{
            effects: tuple(),
            shared: [Known.answered()],
            lists: %{String.t() => String.t()},
            listed: %{String.t() => [non_neg_integer()]},
            units: %{unit() => tuple()}
          }

  @doc """
  What the activities of a unit reach, and the unit with these as `fun` makes them, or
  without if those of the last rendering are still the same: `env.valid` has the units
  that may be (see `valid/2`). With the `tables` of the map in `env`, elements are ids:
  this may go to another process.
  """
  @spec unit(map(), unit(), (-> {[{term(), map()}], [term()]} | nil)) :: {[term()], kept()}
  def unit(%{tables: _, kept: kept, valid: valid} = env, {id, _own, _in_class?} = unit, fun) do
    with %{^unit => {own, digest, reached}} <- valid,
         true <- Known.same?(own, digest, env) do
      {reached, {unit, :same}}
    else
      _ ->
        {made, asked, first} =
          Known.asked(env, fn ->
            Known.ask(env, {:element, id})
            written(fun.(), kept)
          end)

        {reached(made), {unit, asked, first, made}}
    end
  end

  def unit(_env, unit, fun) do
    made = fun.()
    {reached(made), {unit, nil, [], made}}
  end

  # Written where they are made, activities are not copied between processes, and take a
  # fraction of the memory until all are there.
  defp written(nil, _kept), do: nil

  defp written({placed, reached}, kept) do
    {for({at, activity} <- placed, do: {at, Shared.written(activity, kept)}), with_ids(reached)}
  end

  defp reached(nil), do: []
  defp reached({_placed, reached}), do: reached

  defp with_ids(reached) do
    Enum.map(reached, fn
      {kind, file, element} -> {kind, file, element.id}
      element -> element.id
    end)
  end

  @doc "The units of `kept` with the activities, those that are the same from `last`."
  @spec completed([kept()], state()) :: [kept()]
  def completed(kept, last) do
    Enum.map(kept, fn
      {unit, :same} ->
        {asked, made} = Map.fetch!(last.units, unit)
        {unit, asked, [], whole(made, last)}

      made ->
        made
    end)
  end

  @doc "The activities of `kept`, by their places."
  @spec placed([kept()]) :: %{term() => map() | Shared.t()}
  def placed(kept), do: for({_, _, _, {placed, _}} <- kept, at <- placed, into: %{}, do: at)

  @doc """
  The state for the `tables` of a map: with the effects at their places in it. A list
  with an effect that the map no longer has is of activities that are made again.
  """
  @spec ready(state(), map()) :: state()
  def ready(%{effects: same} = state, %{digests: same}), do: state

  def ready(state, tables) do
    places = tables.digests |> Tuple.to_list() |> Enum.with_index() |> Map.new()

    moved =
      for digest <- Tuple.to_list(state.effects), do: Map.get(places, digest)

    moved = List.to_tuple(moved)

    listed =
      for {key, numbers} <- state.listed,
          numbers = Enum.map(numbers, &at_place(&1, moved)),
          nil not in numbers,
          into: %{},
          do: {key, numbers}

    %{state | listed: listed}
  end

  defp at_place(number, moved) do
    <<before::16, place::32, behind::16>> = <<number::64>>

    with place when place != nil <- elem(moved, place) do
      <<number::64>> = <<before::16, place::32, behind::16>>
      number
    end
  end

  @doc """
  The units of `state` for which all shared questions still have the same answer. `map` is
  a function as `SdmapSdk.Parallel.with_workers/3` gives it, with the `env` for asking.
  """
  @spec valid(state(), (Enumerable.t(), (term(), map() -> term()) -> Enumerable.t())) :: valid()
  def valid(state, map) do
    changed =
      state.shared
      |> Parallel.chunks()
      |> map.(fn answered, env ->
        for a <- answered, not Known.same_answer?(a, env), do: elem(a, 0)
      end)
      |> Enum.concat()

    if length(changed) > @most_changed do
      %{}
    else
      changed = Map.from_keys(changed, true)

      for {unit, {{numbers, own, digest}, made}} <- state.units,
          not Enum.any?(numbers, &is_map_key(changed, &1)),
          into: %{},
          do: {unit, {own, digest, reached(made)}}
    end
  end

  @doc """
  The state from the text that `unpacked/1` gives; one without activities for `nil`, and
  for what cannot be read.
  """
  @spec decode(binary() | nil) :: state()
  def decode(nil), do: %{effects: {}, shared: [], lists: %{}, listed: %{}, units: %{}}

  def decode(text) do
    :erlang.binary_to_term(text, [:safe])
  rescue
    ArgumentError -> decode(nil)
  end

  @doc "The diagrams from the text that `unpacked/1` gives; none for `nil` or what cannot be read."
  @spec arranged(binary() | nil) :: Arranged.kept()
  def arranged(nil), do: %{}

  def arranged(text) do
    :erlang.binary_to_term(text, [:safe])
  rescue
    ArgumentError -> %{}
  end

  @doc """
  The text of a state or of diagrams that are arranged, for `packed/1`: it goes to another
  process without a copy.
  """
  @spec encode(state() | Arranged.kept()) :: binary()
  def encode(kept), do: :erlang.term_to_binary(kept)

  @doc "The texts of a state and of the diagrams in less space."
  @spec packed([binary()]) :: binary()
  def packed([_state, _arranged] = texts), do: :erlang.term_to_binary(texts, compressed: 1)

  @doc "The texts that `packed/1` got, `nil` each for `nil` and for what cannot be read."
  @spec unpacked(binary() | nil) :: [binary() | nil]
  def unpacked(nil), do: [nil, nil]

  def unpacked(packed) do
    case :erlang.binary_to_term(packed, [:safe]) do
      [state, arranged] when is_binary(state) and is_binary(arranged) -> [state, arranged]
      _ -> [nil, nil]
    end
  rescue
    ArgumentError -> [nil, nil]
  end

  @doc """
  What to keep of `kept` for the next rendering, with what `last` has of it; `digests` are
  those of the effects of the map.
  """
  @spec state([kept()], state(), tuple()) :: state()
  def state(kept, last, digests) do
    used = for {_, {numbers, _, _}, _, _} <- kept, n <- numbers, into: %{}, do: {n, true}
    first = for {_, _, first, _} <- kept, {n, _, _} = a <- first, into: %{}, do: {n, a}

    shared =
      for {n, _, _} = a <- last.shared,
          is_map_key(used, n) and not is_map_key(first, n),
          into: first,
          do: {n, a}

    activities = for {_, _, _, {placed, _}} <- kept, {_, activity} <- placed, do: activity

    %{
      effects: digests,
      shared: Map.values(shared),
      lists: for(%{lists: lists} <- activities, list <- lists, into: %{}, do: list),
      listed: for(%{listed: listed} <- activities, list <- listed, into: %{}, do: list),
      units: for({unit, asked, _, made} <- kept, into: %{}, do: {unit, {asked, short(made)}})
    }
  end

  # An activity with the keys of its lists, and again with the lists.
  defp short(nil), do: nil

  defp short({placed, reached}) do
    {for {at, activity} <- placed do
       {at, {activity.text, keys(activity.lists), keys(activity.named), keys(activity.listed)}}
     end, reached}
  end

  defp keys(map), do: Map.keys(map)

  defp whole(nil, _last), do: nil

  defp whole({placed, reached}, last) do
    {for {at, {text, lists, named, listed}} <- placed do
       {at,
        %{
          text: text,
          lists: Map.take(last.lists, lists),
          named: Map.from_keys(named, true),
          listed: Map.take(last.listed, listed)
        }}
     end, reached}
  end
end
