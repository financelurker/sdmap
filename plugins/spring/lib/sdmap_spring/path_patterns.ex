# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.PathPatterns do
  @moduledoc """
  Which path patterns of the framework (filters, interceptors, security
  rules) meet which endpoints. All patterns are matched with all addresses
  once (`SdmapSpec.PatternPairs.between/3`); each question then looks only
  at the pairs that meet.
  """

  alias SdmapSpec.{Pattern, PatternPairs}

  @typedoc "A list of patterns, by address: its place in the list and what the caller knows it by."
  @type patterns :: %{String.t() => {non_neg_integer(), term()}}

  @typedoc "The pairs that meet, from both sides."
  @type meeting :: %{
          addresses: %{String.t() => [String.t()]},
          patterns: %{String.t() => [String.t()]}
        }

  @doc "The patterns `{address, name}`; of the same address, the first counts."
  @spec new([{String.t(), term()}]) :: patterns()
  def new(list) do
    list
    |> Enum.with_index(fn {address, name}, place -> {address, {place, name}} end)
    |> Enum.reverse()
    |> Map.new()
  end

  @doc "Which of the lists of patterns meet which of the `addresses`."
  @spec meeting([patterns()], [String.t()]) :: meeting()
  def meeting(lists, addresses) do
    pairs = PatternPairs.between("http", Enum.flat_map(lists, &Map.keys/1), addresses)

    %{
      addresses: Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1)),
      patterns: Enum.group_by(pairs, &elem(&1, 1), &elem(&1, 0))
    }
  end

  @doc """
  How a list of patterns takes an address: the first pattern that covers
  it, else the first that meets it, or `nil`.
  """
  @spec fit(patterns(), String.t(), meeting()) :: {:covers | :meets, term()} | nil
  def fit(patterns, address, meeting) do
    met =
      for(p <- Map.get(meeting.patterns, address, []), found = patterns[p], do: {found, p})
      |> Enum.sort()

    case {Enum.find(met, fn {_, p} -> Pattern.covers?("http", p, address) end), met} do
      {{{_, name}, _}, _} -> {:covers, name}
      {nil, [{{_, name}, _} | _]} -> {:meets, name}
      {nil, []} -> nil
    end
  end
end
