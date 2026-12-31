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

defmodule SdmapWebmap.Goldens do
  @moduledoc "Maps of the test applications of other plugins, from their golden files."

  alias SdmapSdk.{Element, Link}

  @doc "The elements and links that the golden files of some analyzers have together."
  def map(goldens) do
    lines =
      goldens
      |> Enum.flat_map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
      |> Enum.map(&JSON.decode!/1)

    enrichments =
      lines |> Enum.filter(&Map.has_key?(&1, "enrich")) |> Enum.group_by(& &1["enrich"])

    elements =
      for l <- lines, Map.has_key?(l, "id") do
        e = %Element{
          id: l["id"],
          type: l["type"],
          key: l["key"],
          name: l["name"],
          source: l["source"],
          parent: l["parent"],
          layers: l["layers"],
          attributes: l["attributes"]
        }

        for en <- Map.get(enrichments, e.id, []), reduce: e do
          e ->
            %{
              e
              | layers: Enum.sort(Enum.uniq(e.layers ++ en["layers"])),
                attributes:
                  Map.merge(e.attributes, en["attributes"], fn
                    "containers", old, new -> Map.merge(new, old)
                    _key, _old, new -> new
                  end)
            }
        end
      end

    links =
      for l <- lines,
          Map.has_key?(l, "from"),
          do: Link.new(l["type"], l["from"], l["to"], l["attributes"])

    {elements, links}
  end
end
