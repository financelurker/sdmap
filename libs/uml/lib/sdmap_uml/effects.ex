# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Effects do
  @moduledoc """
  What runs with the methods of a map without a call of theirs, as the
  diagrams show it, for `SdmapReach.Effects`.
  """

  alias SdmapSdk.Aspect.Index
  alias SdmapUml.{Aspects, Sequence}

  @doc """
  The code that runs with the methods: the `callbacks` of their accesses
  (`SdmapUml.Aspects.callbacks/2`), what intercepts their `steps`, and the
  `sides` of the place where they go on to what they intercept (`proceeds`, see
  `SdmapUml.Sequence.proceeds/2`), as in `t:SdmapReach.Effects.follow/0`; and
  `runs_for`, which `SdmapReach.Effects.leaving/3` takes: for the code of
  each callback, the methods it runs for, with the entities of their access and
  whether it runs there.
  """
  @spec runs(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          Sequence.proceeds()
        ) :: %{
          callbacks: [{String.t(), SdmapSdk.Link.t(), SdmapReach.Effects.code()}],
          steps: [{String.t(), SdmapSdk.Link.t(), SdmapReach.Effects.code()}],
          sides: %{String.t() => (SdmapSdk.Link.t() -> [:ahead | :behind])},
          runs_for: %{String.t() => [{String.t(), [String.t()], Index.runs()}]}
        }
  def runs(links, by_id, proceeds) do
    callbacks =
      for {method, frames} <- Aspects.callbacks(by_id, links),
          %{before: before, after: later, entities: entities, runs: runs} <- frames,
          entry <- before ++ later,
          code <- [entry] |> Aspects.codes(runs) |> elem(0),
          do: {method, entry.link, code, entities}

    own =
      for {method, %{from: id}, {id, runs}, entities} <- callbacks,
          do: {id, {method, entities, runs}}

    %{
      callbacks: for({method, link, code, _entities} <- callbacks, do: {method, link, code}),
      steps: steps(links, by_id),
      sides: Map.new(proceeds, fn {id, at} -> {id, &Sequence.sides(at, &1)} end),
      runs_for: Enum.group_by(own, &elem(&1, 0), &elem(&1, 1))
    }
  end

  defp steps(links, by_id) do
    access = Aspects.access(by_id, links)

    for {from, %{nodes: nodes}} <- Sequence.at_steps(Map.values(by_id), links),
        {_node, at_step} <- nodes,
        {link, runs} <- at_step |> Index.runs() |> elem(0),
        runs != :never,
        entry = link |> SdmapReach.Interceptions.nested(access) |> Aspects.entry(by_id),
        code <- [entry] |> Aspects.codes(runs) |> elem(0),
        do: {from, link, code}
  end
end
