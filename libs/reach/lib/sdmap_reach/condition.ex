# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Condition do
  @moduledoc """
  A condition on which ways decisions go: `true`, `false`, or the first
  decision with what is left to ask on each of its ways. Decisions are
  asked in the order of their numbers, and one that makes no difference is
  not asked, so two conditions that mean the same are equal.

  The number of decisions in one condition can double with each decision
  joined. `all/2` and `any/2` give up on a condition with more than
  #{64} of them (`:unknown`), so each step takes a bounded time.
  """

  @max 64

  @typedoc "The way of a decision, such as `\"true\"`."
  @type way :: term()

  @typedoc "A condition; `:unknown` if it has too many decisions."
  @type t :: boolean() | :unknown | {non_neg_integer(), [{way(), t()}]}

  @doc "The condition that decision `n`, which has the ways `all`, goes one of `ways`."
  @spec goes(non_neg_integer(), [way()], [way()]) :: t()
  def goes(n, ways, all), do: decision(n, for(way <- all, do: {way, way in ways}))

  @doc """
  Whether both hold.

      iex> a = SdmapReach.Condition.goes(1, ["true"], ["false", "true"])
      iex> SdmapReach.Condition.all(a, SdmapReach.Condition.negate(a))
      false
  """
  @spec all(t(), t()) :: t()
  def all(false, _b), do: false
  def all(_a, false), do: false
  def all(true, b), do: b
  def all(a, true), do: a
  def all(a, a), do: a
  def all(a, b), do: bounded(a, b, &all/2)

  @doc "Whether one of them holds."
  @spec any(t(), t()) :: t()
  def any(true, _b), do: true
  def any(_a, true), do: true
  def any(false, b), do: b
  def any(a, false), do: a
  def any(a, a), do: a
  def any(a, b), do: bounded(a, b, &any/2)

  @doc "Whether it does not hold."
  @spec negate(t()) :: t()
  def negate(:unknown), do: :unknown
  def negate(c) when is_boolean(c), do: not c
  def negate({n, ways}), do: {n, for({way, c} <- ways, do: {way, negate(c)})}

  @doc """
  What is left of condition `c` to ask where `known` holds: a condition as
  small as that allows, which is the same as `c` there.

      iex> [a, b] = for n <- [1, 2], do: SdmapReach.Condition.goes(n, ["true"], ["false", "true"])
      iex> SdmapReach.Condition.given(SdmapReach.Condition.all(a, b), a) == b
      true
  """
  @spec given(t(), t()) :: t()
  def given(c, known) when is_boolean(c) or is_boolean(known), do: c
  def given(:unknown, _known), do: :unknown
  def given(c, :unknown), do: c
  def given(c, c), do: true
  def given(c, known), do: left(c, known)

  defp left(c, _known) when is_boolean(c), do: c
  defp left(c, true), do: c

  defp left({n, ways}, {m, _} = known) when n < m,
    do: decision(n, for({way, c} <- ways, do: {way, left(c, known)}))

  # What `known` asks first and `c` does not.
  defp left({n, _} = c, {m, ways}) when m < n do
    case ways |> Enum.map(&elem(&1, 1)) |> Enum.reject(&(&1 == false)) |> Enum.uniq() do
      [known] -> left(c, known)
      _ -> c
    end
  end

  defp left({n, ways}, {n, known}) do
    ways =
      Enum.zip_with(ways, known, fn {way, c}, {way, k} -> {way, k != false && {left(c, k)}} end)

    # On a way that is out of the question, it may be anything: the same as
    # on the others.
    any = Enum.find_value(ways, fn {_way, c} -> c && elem(c, 0) == false && {false} end)
    any = any || Enum.find_value(ways, &elem(&1, 1))
    same? = ways |> Enum.map(&elem(&1, 1)) |> Enum.filter(& &1) |> Enum.uniq() |> length() == 1
    other = if same?, do: any, else: {false}
    decision(n, for({way, c} <- ways, do: {way, elem(c || other, 0)}))
  end

  @doc "How many decisions it asks at most, each counted where it is asked."
  @spec size(t()) :: non_neg_integer()
  def size({_n, ways}), do: Enum.reduce(ways, 1, fn {_way, c}, size -> size + size(c) end)
  def size(_c), do: 0

  defp bounded(a, b, fun) do
    if a == :unknown or b == :unknown do
      :unknown
    else
      c = join(a, b, fun)
      if size(c) > @max, do: :unknown, else: c
    end
  end

  defp join({n, a}, {n, b}, fun),
    do: decision(n, Enum.zip_with(a, b, fn {way, a}, {way, b} -> {way, fun.(a, b)} end))

  defp join({n, a}, {m, _} = b, fun) when n < m,
    do: decision(n, for({way, a} <- a, do: {way, fun.(a, b)}))

  defp join(a, b, fun), do: join(b, a, fun)

  defp decision(n, [{_way, first} | rest] = ways) do
    cond do
      Enum.any?(ways, &match?({_way, :unknown}, &1)) -> :unknown
      Enum.all?(rest, fn {_way, c} -> c == first end) -> first
      true -> {n, ways}
    end
  end
end
