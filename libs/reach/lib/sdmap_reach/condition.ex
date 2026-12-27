# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Condition do
  @moduledoc """
  A condition on which ways decisions go: `true`, `false`, or the first
  decision with what is left to ask on each of its ways. Decisions are
  asked in the order of their numbers, and one that makes no difference is
  not asked, so two conditions that mean the same are equal.

  A decision names only the ways on which the condition may hold, so the
  condition for one case of a `switch` is small, however many cases there
  are. The number of decisions in one condition can double with each decision
  joined. `all/2` and `any/2` give up on a condition with more than
  #{64} of them (`:unknown`), so that this stays bounded.
  """

  @max 64

  @typedoc "The way of a decision, such as `\"true\"`."
  @type way :: term()

  @typedoc """
  A condition; `:unknown` if it has too many decisions. A decision has its
  number (any term in the order of the decisions), all its ways, how many
  decisions are asked in all, and what is left to ask on each way; a way
  that is not there is `false`.
  """
  @type t ::
          boolean() | :unknown | {number :: term(), tuple(), pos_integer(), %{way() => t()}}

  @doc "The condition that decision `n`, which has the ways `all`, goes one of `ways`."
  @spec goes(term(), [way()], tuple()) :: t()
  def goes(n, ways, all), do: decision(n, all, Map.new(ways, &{&1, true}))

  @doc """
  Whether both hold.

      iex> a = SdmapReach.Condition.goes(1, ["true"], {"false", "true"})
      iex> SdmapReach.Condition.all(a, SdmapReach.Condition.negate(a))
      false
  """
  @spec all(t(), t()) :: t()
  def all(false, _b), do: false
  def all(_a, false), do: false
  def all(true, b), do: b
  def all(a, true), do: a
  def all(a, b) when a == :unknown or b == :unknown, do: :unknown
  def all(a, a), do: a

  def all({n, all, _, a}, {n, _, _, b}) do
    {a, b} = by_size(a, b)
    decision(n, all, for({way, c} <- a, is_map_key(b, way), into: %{}, do: {way, all(c, b[way])}))
  end

  def all({n, all, _, ways}, {m, _, _, _} = b) when n < m,
    do: decision(n, all, Map.new(ways, fn {way, c} -> {way, all(c, b)} end))

  def all(a, b), do: all(b, a)

  @doc "Whether one of them holds."
  @spec any(t(), t()) :: t()
  def any(true, _b), do: true
  def any(_a, true), do: true
  def any(false, b), do: b
  def any(a, false), do: a
  def any(a, b) when a == :unknown or b == :unknown, do: :unknown
  def any(a, a), do: a

  # The ways of the smaller one go into the other: joining all cases of a
  # `switch`, one after the other, looks at each once.
  def any({n, all, size, a}, {n, _, other, b}) do
    {a, b, size} = if map_size(a) < map_size(b), do: {a, b, other}, else: {b, a, size}

    {ways, size} =
      Enum.reduce(a, {b, size}, fn {way, c}, {ways, size} ->
        old = Map.get(ways, way, false)
        new = any(c, old)
        {Map.put(ways, way, new), size + size(new) - size(old)}
      end)

    decision(n, all, ways, size)
  end

  def any({n, all, _, ways}, {m, _, _, _} = b) when n < m do
    rest = for way <- Tuple.to_list(all), not is_map_key(ways, way), into: %{}, do: {way, b}
    decision(n, all, Map.merge(rest, Map.new(ways, fn {way, c} -> {way, any(c, b)} end)))
  end

  def any(a, b), do: any(b, a)

  @doc "Whether it does not hold."
  @spec negate(t()) :: t()
  def negate(:unknown), do: :unknown
  def negate(c) when is_boolean(c), do: not c

  def negate({n, all, _, ways}) do
    ways = Map.new(Tuple.to_list(all), &{&1, negate(Map.get(ways, &1, false))})
    decision(n, all, ways)
  end

  @doc """
  What is left of condition `c` to ask where `gone` does not hold: a
  condition as small as that allows, which is the same as `c` there.

      iex> [a, b] = for n <- [1, 2], do: SdmapReach.Condition.goes(n, ["x"], {"x", "y"})
      iex> SdmapReach.Condition.without(SdmapReach.Condition.any(a, b), a) == b
      true
  """
  @spec without(t(), t()) :: t()
  def without(c, gone) when is_boolean(c) or c == :unknown or is_boolean(gone), do: c
  def without(c, :unknown), do: c

  def without({n, all, _, ways}, {n, _, _, gone}) do
    left =
      for {way, c} <- ways, g = {Map.get(gone, way, false)}, g != {true}, into: %{} do
        {way, without(c, elem(g, 0))}
      end

    # On a way that is out of the question it may be anything: the same as
    # on the others.
    with true <- map_size(left) + map_size(gone) >= tuple_size(all),
         [c] <- left |> Map.values() |> Enum.uniq(),
         true <- Enum.count(gone, &(elem(&1, 1) == true)) + map_size(left) == tuple_size(all) do
      c
    else
      _ -> decision(n, all, left)
    end
  end

  def without({n, all, _, ways}, {m, _, _, _} = gone) when n < m,
    do: decision(n, all, Map.new(ways, fn {way, c} -> {way, without(c, gone)} end))

  # What `gone` asks first and `c` does not.
  def without(c, {_m, all, _, gone}) do
    with true <- map_size(gone) == tuple_size(all),
         [gone] <- gone |> Map.values() |> Enum.uniq() |> List.delete(true) do
      without(c, gone)
    else
      _ -> c
    end
  end

  @doc """
  What is left of condition `c` to ask where its first decision goes one of
  `count` ways, which are all that `c` may hold on.
  """
  @spec within(t(), pos_integer()) :: t()
  def within({_n, _all, _size, ways} = c, count) do
    left = Map.values(ways)
    if map_size(ways) == count and same?(left), do: hd(left), else: c
  end

  @doc "How many decisions it asks at most, each counted where it is asked."
  @spec size(t()) :: non_neg_integer()
  def size({_n, _all, size, _ways}), do: size
  def size(:unknown), do: @max + 1
  def size(c) when is_boolean(c), do: 0

  defp by_size(a, b), do: if(map_size(a) <= map_size(b), do: {a, b}, else: {b, a})

  defp decision(n, all, ways) do
    ways = Map.reject(ways, fn {_way, c} -> c == false end)
    decision(n, all, ways, Enum.reduce(ways, 1, fn {_way, c}, size -> size + size(c) end))
  end

  defp decision(_n, _all, ways, _size) when ways == %{}, do: false

  defp decision(n, all, ways, size) do
    cond do
      size > @max -> :unknown
      map_size(ways) == tuple_size(all) and same?(Map.values(ways)) -> hd(Map.values(ways))
      true -> {n, all, size, ways}
    end
  end

  defp same?([first | rest]), do: Enum.all?(rest, &(&1 == first))
end
