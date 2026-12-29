# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Effects do
  @moduledoc """
  What runs with the methods of a map without a call of theirs, as the
  diagrams show it, for `SdmapReach.Effects`.
  """

  alias SdmapReach.CallTargets
  alias SdmapReach.Effects, as: Reached
  alias SdmapSdk.Aspect.Index
  alias SdmapUml.{Aspects, Interceptors, Sequence}

  @doc """
  What the methods of a map reach outside the application, as
  `SdmapReach.Effects.reached/4` finds it, with what runs with them
  (`runs/3`), what intercepts their calls, and the methods that `targets`
  says their calls run. `own_of` gives the effects of the methods
  themselves (`t:SdmapReach.Effects.own/0`) from the `runs_for` of
  `runs/3`; in the result, each effect is a number in `all` (sorted),
  `elsewhere` is `SdmapReach.Effects.elsewhere/3` and `interceptors`
  `SdmapUml.Interceptors.new/3`. `onward` are further `calls` links to
  follow, such as those from a request to the methods of the map that
  take it on.
  """
  @spec reached(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          CallTargets.t(),
          (map() -> [Reached.own()]),
          [SdmapSdk.Link.t()]
        ) :: map()
  def reached(elements, links, by_id, targets, own_of, onward \\ []) do
    interceptors = Interceptors.new(links, by_id, CallTargets.object(targets, by_id))
    runs = runs(links, by_id, Sequence.proceeds(elements, links))
    own = own_of.(runs.runs_for)

    all = own |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
    place = all |> Enum.with_index() |> Map.new()
    own = for {from, use, l} <- own, do: {from, place[use], l}

    follow = %{
      callbacks: runs.callbacks,
      steps: runs.steps,
      sides: runs.sides,
      implementations: CallTargets.implementations(targets, by_id),
      reached: CallTargets.reached(targets),
      certain: CallTargets.certain(targets),
      intercepted:
        &Interceptors.running(interceptors, &2, by_id[&2] && by_id[&2].parent, by_id[&1])
    }

    own
    |> Reached.reached(onward ++ links, by_id, follow)
    |> Map.merge(%{
      all: List.to_tuple(all),
      elsewhere: Reached.elsewhere(own, links, by_id),
      interceptors: interceptors
    })
  end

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
      for {method, frames} when is_binary(method) <- Aspects.callbacks(by_id, links),
          %{before: before, after: later, entities: entities, runs: runs} = frame <- frames,
          entry <- before ++ later,
          code <- [entry] |> Aspects.codes(runs) |> elem(0),
          do: {method, entry.link, frame.access, code, entities}

    own =
      for {method, %{from: id}, _access, {id, runs}, entities} <- callbacks,
          do: {id, {method, entities, runs}}

    %{
      callbacks: for({method, _, access, code, _} <- callbacks, do: {method, access, code}),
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
