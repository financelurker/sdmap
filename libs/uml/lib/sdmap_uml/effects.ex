# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Effects do
  @moduledoc """
  What runs with the methods of a map without a call of theirs, as the
  diagrams show it, for `SdmapReach.Effects`.
  """

  alias SdmapReach.{CallTargets, Surely}
  alias SdmapReach.Effects, as: Reached
  alias SdmapSdk.Aspect.Index
  alias SdmapUml.{Aspects, Interceptors, Sequence}

  @typedoc """
  What the outputs of a map read of its code, found once for all of them:

    * `interceptors`: see `SdmapUml.Interceptors.new/3`
    * `proceeds`: see `SdmapUml.Sequence.proceeds/2`
    * `leaving`: the links by which code leaves the application (see
      `SdmapReach.Effects.leaving/3`)
    * `follow`: what runs with the methods (`runs/4`), what intercepts their
      calls, and the methods that these run
  """
  @type facts :: %{
          interceptors: Interceptors.t(),
          proceeds: Sequence.proceeds(),
          leaving: [{String.t(), SdmapSdk.Link.t()}],
          follow: Reached.follow()
        }

  @typedoc """
  The effects of the methods themselves as one output tells them apart: each a
  number, its place in `all`.
  """
  @type own :: %{
          optional(atom()) => term(),
          own: [{String.t(), non_neg_integer(), SdmapSdk.Link.t()}],
          all: tuple()
        }

  @typedoc """
  What the diagrams of a map read of its code: the elements and links with what the methods
  do for the constants of a call apart, `of` which methods that is, and what the calls run
  (`SdmapReach.CallTargets.apart/3`); the elements by id; and the `facts`.
  """
  @type code :: %{
          elements: [SdmapSdk.Element.t()],
          links: [SdmapSdk.Link.t()],
          by_id: %{String.t() => SdmapSdk.Element.t()},
          targets: CallTargets.t(),
          of: %{String.t() => String.t()},
          facts: facts()
        }

  @doc "The `t:code/0` of a map; `targets` is what its calls run, if the caller has it."
  @spec code([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil) :: code()
  def code(elements, links, targets \\ nil) do
    targets = targets || CallTargets.find(elements, links)
    {targets, elements, links, of} = CallTargets.apart(targets, elements, links)
    by_id = Map.new(elements, &{&1.id, &1})

    %{
      elements: elements,
      links: links,
      by_id: by_id,
      targets: targets,
      of: of,
      facts: facts(elements, links, by_id, targets)
    }
  end

  @doc "The `t:facts/0` of a map; `targets` is what its calls run."
  @spec facts(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          CallTargets.t()
        ) :: facts()
  def facts(elements, links, by_id, targets) do
    interceptors = Interceptors.new(links, by_id, CallTargets.object(targets, by_id))
    proceeds = Sequence.proceeds(elements, links)

    conditional = CallTargets.conditional(targets)

    {runs_for, runs} =
      links |> runs(by_id, proceeds, interceptors.callbacks, conditional) |> Map.pop!(:runs_for)

    %{
      interceptors: interceptors,
      proceeds: proceeds,
      leaving: Reached.leaving(links, by_id, runs_for),
      follow:
        Map.merge(runs, %{
          implementations: CallTargets.implementations(targets, by_id),
          reached: CallTargets.reached(targets),
          certain: CallTargets.certain(targets),
          conditional: conditional,
          intercepted:
            &Interceptors.running(interceptors, &2, by_id[&2] && by_id[&2].parent, by_id[&1])
        })
    }
  end

  @doc """
  What the methods of a map reach outside the application, for each of `owns`
  as `SdmapReach.Effects.reached_each/4` finds it, with its `all` and
  `elsewhere` (`SdmapReach.Effects.elsewhere/3`). `onward` are further `calls`
  links to follow, such as those from a request to the methods of the map that
  take it on.
  """
  @spec reached(
          facts(),
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          [own()],
          [SdmapSdk.Link.t()]
        ) :: [map()]
  def reached(facts, links, by_id, owns, onward \\ []) do
    each = Enum.map(owns, & &1.own)
    reached = Reached.reached_each(each, onward ++ links, by_id, facts.follow)
    elsewhere = Reached.elsewhere(each, links, by_id)

    for {%{all: all}, reached, elsewhere} <- Enum.zip([owns, reached, elsewhere]),
        do: Map.merge(reached, %{all: all, elsewhere: elsewhere})
  end

  @doc """
  The code that runs with the methods: the `callbacks` of their accesses
  (`found`, see `SdmapUml.Aspects.callbacks/3`), what intercepts their `steps`, and the
  `sides` of the place where they go on to what they intercept (`proceeds`, see
  `SdmapUml.Sequence.proceeds/2`), as in `t:SdmapReach.Effects.follow/0`; and
  `runs_for`, which `SdmapReach.Effects.leaving/3` takes: for the code of
  each callback, the methods it runs for, with the entities of their access and
  whether it runs there: also not always where the access is one of the
  `conditional` links (`SdmapReach.Surely.conditional_links/2`).
  """
  @spec runs(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          Sequence.proceeds(),
          %{term() => [Aspects.callbacks()]},
          Surely.links()
        ) :: %{
          callbacks: [{String.t(), SdmapSdk.Link.t(), SdmapReach.Effects.code()}],
          steps: [{String.t(), SdmapSdk.Link.t(), SdmapReach.Effects.code()}],
          sides: %{String.t() => (SdmapSdk.Link.t() -> [:ahead | :behind])},
          runs_for: %{String.t() => [{String.t(), [String.t()], Index.runs() | :conditional}]}
        }
  def runs(links, by_id, proceeds, found, conditional) do
    callbacks =
      for {method, frames} when is_binary(method) <- found,
          %{before: before, after: later, entities: entities, runs: runs} = frame <- frames,
          entry <- before ++ later,
          code <- [entry] |> Aspects.codes(runs) |> elem(0),
          do: {method, entry.link, frame.access, code, entities}

    own =
      for {method, %{from: id}, access, {id, runs}, entities} <- callbacks do
        only_if? = runs == :always and Surely.conditional?(conditional, access)
        {id, {method, entities, if(only_if?, do: :conditional, else: runs)}}
      end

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
