# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

# The browser fixtures are written only on request; see
# test/browser_fixtures_test.exs.
ExUnit.start(exclude: [:browser_fixtures])

defmodule SdmapWebmap.Facts do
  @moduledoc """
  What the page reads of the code of a map, as `SdmapWebmap.Uml` finds it, but of
  elements by any id and of what the calls run as a test gives it.
  """

  alias SdmapWebmap.Activity

  def aspects(links, by_id, object \\ fn _from, _to -> nil end),
    do: links |> SdmapUml.Interceptors.new(by_id, object) |> Activity.Aspects.index(links, by_id)

  @doc "Lists of places as sets, wherever they stand in `term`."
  def places(term) when is_tuple(term),
    do: term |> Tuple.to_list() |> Enum.map(&places/1) |> List.to_tuple()

  def places(list), do: SdmapReach.Places.new(list)

  def effects(links, by_id, implementations \\ %{}, reached \\ %{}, opts \\ []) do
    proceeds = Keyword.get(opts, :proceeds, %{})
    callbacks = SdmapUml.Aspects.callbacks(by_id, links)
    conditional = by_id |> Map.values() |> SdmapReach.Surely.conditional_links(links)
    runs = SdmapUml.Effects.runs(links, by_id, proceeds, callbacks, conditional)

    follow = %{
      implementations: implementations,
      reached: reached,
      conditional: conditional,
      intercepted: Keyword.get(opts, :intercepted, fn _from, _to -> nil end)
    }

    facts = %{
      interceptors: nil,
      proceeds: proceeds,
      leaving: SdmapReach.Effects.leaving(links, by_id, runs.runs_for),
      follow: Map.merge(Map.delete(runs, :runs_for), follow)
    }

    outside = Activity.outside(facts.leaving, links, by_id)
    [found] = SdmapUml.Effects.reached(facts, links, by_id, [outside])
    Activity.effects(outside, found, links, by_id)
  end
end
