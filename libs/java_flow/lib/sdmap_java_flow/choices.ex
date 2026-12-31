# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Choices do
  @moduledoc """
  Which of the facts that the texts of a value say hold each time a call
  runs, and which only with some of its texts (`SdmapJavaFlow.Texts.placed/3`).

  The values that one call passes are alternatives. Where a method further up
  decides only one of several values, what it says is possible. The effort
  grows with the values and what they say.
  """

  alias SdmapSdk.Link

  @typedoc """
  A value at a place: its method and the place of the call there, the texts it
  gives (`own`), whether it has one of them each time (`one?`), the values that
  each call further up passes for it (`groups`), by their keys, and what tells
  each text (`told_by`): the node of the call that makes it there, or the
  constant that a caller gives for it.
  """
  @type value :: %{
          required(:place) => {SdmapSdk.Element.t(), Link.place()},
          required(:own) => [text],
          required(:one?) => boolean(),
          required(:groups) => [[key]],
          required(:told_by) => %{text => non_neg_integer() | map() | nil},
          optional(atom()) => term()
        }
  @typep key :: term()
  @typep text :: term()

  @opaque t :: %{{String.t(), Link.place(), term()} => :always | Link.choice()}

  @doc "The choices for the values that each of the `calls` takes, and those they come from."
  @spec read([[key]], %{key => value()}, %{text => [term()]}) :: t()
  def read(calls, values, facts),
    do: read(for([_ | _] = keys <- calls, do: {keys, true}), values, facts, %{}, %{})

  @doc "The place `at` of a fact in the method `place`, with its choice if it has one."
  @spec put(Link.place(), t(), SdmapSdk.Element.t(), term()) :: Link.place()
  def put({line, node} = at, choices, place, fact) do
    case choices[{place.id, at, fact}] do
      choice when choice in [nil, :always] -> at
      choice -> {line, node, choice}
    end
  end

  # Each group of values has whether the call they are for surely takes what
  # they decide.
  defp read([], _values, _facts, _seen, choices), do: choices

  defp read([{keys, sure?} = group | rest], values, facts, seen, choices) do
    if is_map_key(seen, group) do
      read(rest, values, facts, seen, choices)
    else
      found = Enum.map(keys, &values[&1])
      choices = add(choices, found, sure?, facts)
      # A call further up passes what one of the values here needs.
      sure? = sure? and match?([_], keys)
      up = for value <- found, keys <- value.groups, do: {keys, sure?}
      read(up ++ rest, values, facts, Map.put(seen, group, true), choices)
    end
  end

  defp add(choices, [%{place: {place, {_line, node} = at}} | _] = found, sure?, facts) do
    for {fact, choice} <- chosen(found, facts), reduce: choices do
      choices ->
        choice = choice(choice, sure?, node)
        Map.update(choices, {place.id, at, fact}, choice, &both(&1, choice))
    end
  end

  # Without its node, a call is not told apart from others on its line.
  defp choice(_choice, false, _node), do: :possible
  defp choice(_choice, true, nil), do: :always
  defp choice(choice, true, _node), do: choice

  defp both(choice, choice), do: choice
  defp both(a, b), do: if(:always in [a, b], do: :always, else: :possible)

  # The choice for what the values of one call say. Where each text says
  # either the same as another one or nothing that the other does, what it
  # says has the numbers of its texts.
  defp chosen(values, facts) do
    texts =
      Enum.flat_map(values, &if(&1.one?, do: Enum.map(&1.own, fn t -> [t] end), else: [&1.own]))

    said = for own <- texts, do: MapSet.new(Enum.flat_map(own, &facts[&1]))
    always = Enum.reduce(said, &MapSet.intersection/2)

    ways =
      said
      |> Enum.map(&MapSet.difference(&1, always))
      |> Enum.with_index()
      |> Enum.zip(tellers(values))
      |> Enum.group_by(fn {{way, _}, _} -> way end, fn
        {{_, number}, [by]} when by != nil -> {number, by}
        {{_, number}, _} -> number
      end)

    some = for {way, numbers} <- ways, fact <- way, do: {fact, numbers}
    apart? = length(some) == some |> Enum.uniq_by(&elem(&1, 0)) |> length()
    choice = &if(apart?, do: {digest(texts), &1, length(texts)}, else: :possible)

    for(fact <- always, do: {fact, :always}) ++
      for {fact, numbers} <- some, do: {fact, choice.(numbers)}
  end

  # For each text that a value counts as, what tells it, `nil` for unknown ones. A constant of
  # a caller does not tell which of several values the call takes.
  defp tellers([value]), do: told(value)

  defp tellers(values),
    do: for(value <- values, by <- told(value), do: Enum.reject(by, &is_map/1))

  defp told(%{one?: true} = value), do: Enum.map(value.own, &[value.told_by[&1]])
  defp told(value), do: [value.told_by |> Map.values() |> Enum.uniq()]

  defp digest(texts) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary(texts, [:deterministic]))
    |> binary_part(0, 4)
    |> Base.encode16(case: :lower)
  end
end
