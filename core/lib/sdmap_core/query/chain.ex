# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Chain do
  @moduledoc """
  The steps of a chain, depth first, as `SdmapCore.Query.chain/4` gives
  them without the option `abstract`, for the index
  (`SdmapCore.Query`) and for a list of elements
  (`SdmapCore.Query.Scan`).

  Code that intercepts a step and goes on to it is there twice if it does
  something afterwards: before the step with what it does until then, and
  behind the step, marked `resumed`, with the rest. A step that leads
  deeper than asked for is marked `cut`.
  """

  alias SdmapCore.Query.{Aspects, Steps}
  alias SdmapReach.{Blocks, Concurrent, Flow, MethodRun}
  alias SdmapSdk.{Element, Link}

  @typedoc """
  How the chain reads the map: `out` what an element does in an
  application (`t:SdmapCore.Query.Aspects.out/0`), `behind` the
  application the chain is in where a link of an element leads to another,
  and `ends?` whether a contract ends it.
  """
  @type access :: %{
          out: (Element.t(), SdmapReach.home() -> Aspects.out()),
          behind: (Element.t(), Link.t(), Element.t(), SdmapReach.home() -> SdmapReach.home()),
          ends?: (Element.t() -> boolean())
        }

  @doc "The steps from `start` in the application `home`, at most `max` deep."
  @spec steps(Element.t(), SdmapReach.home(), access(), pos_integer() | :all) ::
          [SdmapCore.Query.step()]
  def steps(start, home, access, max) do
    at = %{
      element: start,
      home: home,
      depth: 1,
      max: max,
      access: access,
      start: true,
      way: {[], false}
    }

    {steps, rest, expanded} = expand(at, MapSet.new([{home, start.id}]))
    {behind, _expanded} = resume(rest, expanded)
    steps ++ behind
  end

  @doc """
  A page of steps with when the code of `via` takes each (`condition`, see
  `SdmapReach.MethodRun.condition/3`), and whether again and again each time it runs
  (`repeated`), where its control flow tells. `element` gives an element by its id.
  The steps of an abstract chain have that already.
  """
  @spec timed(page, keyword(), (String.t() -> Element.t() | nil)) :: page
        when page: SdmapCore.Query.page(SdmapCore.Query.step())
  def timed(page, opts, element),
    do: if(opts[:abstract], do: page, else: Map.update!(page, :items, &timed(&1, element)))

  defp timed(steps, element) do
    reads =
      for %{via: %Element{attributes: %{"control_flow" => %{}}} = via} <-
            Enum.uniq_by(steps, & &1.via.id),
          into: %{},
          do: {via.id, MethodRun.read(via)}

    placed =
      for step <- steps do
        case reads[step.via.id] do
          nil -> {step, [], nil}
          read -> placed(step, read, element)
        end
      end

    repeated =
      placed
      |> Enum.group_by(fn {step, _, _} -> step.via.id end)
      |> Map.new(fn {id, [{%{via: via}, _, _} | _] = all} ->
        {id, repeated(via, Enum.flat_map(all, &elem(&1, 1)))}
      end)

    for {step, nodes, condition} <- placed do
      condition = with_hidden(condition, step.link)
      again? = nodes != [] and Enum.all?(nodes, &(&1 in repeated[step.via.id]))
      Map.merge(step, %{condition: condition, repeated: again?})
    end
  end

  # A step with its nodes in the code, and when that gets there.
  defp placed(%{link: %Link{type: "calls"} = link} = step, read, element) do
    nodes =
      with nil <- link.attributes["nodes"],
           %{key: key} <- element.(link.to) do
        Flow.calls_to(read.flow, key)
      else
        nil -> []
        nodes -> nodes
      end

    surely? = Aspects.runs(link) == :always and not Aspects.conditional?(link)
    {step, nodes, MethodRun.condition(read, nodes, surely?)}
  end

  defp placed(%{link: %Link{type: type} = link} = step, read, _element) do
    if match?({_, :out}, SdmapSpec.Contract.realization_links()[type]) or type == "reads" do
      {nodes, condition} = MethodRun.use(read, link, step.via)
      {step, nodes, condition}
    else
      {step, [], nil}
    end
  end

  # A view that hides code says so of what has further conditions there.
  defp with_hidden(nil, _link), do: nil

  defp with_hidden(condition, %Link{attributes: %{"hidden_conditions" => true}}),
    do: (List.wrap(condition) -- [:always]) ++ ["if hidden code gets there"]

  defp with_hidden(condition, _link), do: condition

  defp repeated(_via, []), do: MapSet.new()

  defp repeated(via, nodes),
    do: (Blocks.of(via, Enum.uniq(nodes)) || []) |> Blocks.repeated() |> MapSet.new()

  # The steps below an element up to where it goes on to what it
  # intercepts, what is left behind that (for `resume/2`), and the elements
  # expanded so far, each with the application.
  defp expand(at, expanded) do
    trees =
      Enum.flat_map(at.access.out.(at.element, at.home), fn
        :proceed -> [:proceed]
        {_link, trees} -> trees
      end)

    walk(trees, at, [], expanded)
  end

  defp walk([], _at, done, expanded), do: {joined(done), nil, expanded}

  defp walk([:proceed | trees], at, done, expanded),
    do: {joined(done), %{trees: trees, at: at, within: nil}, expanded}

  defp walk([{_, _, _, :proceed} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    within = if rest, do: {step, rest}
    {joined([[step | below] | done]), %{trees: trees, at: at, within: within}, expanded}
  end

  defp walk([{_, _, _, inner} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    {inside, nil, expanded} = walk(inner, at, [], expanded)
    {behind, expanded} = resumed({step, rest}, expanded)
    walk(trees, at, [behind, inside, [step | below] | done], expanded)
  end

  defp joined(done), do: done |> Enum.reverse() |> Enum.concat()

  # What code does behind the place where it goes on.
  defp resume(nil, expanded), do: {[], expanded}

  defp resume(%{trees: trees, at: at, within: within}, expanded) do
    {inside, expanded} = resumed(within, expanded)
    {steps, nil, expanded} = walk(trees, at, [], expanded)
    {inside ++ steps, expanded}
  end

  defp resumed(nil, expanded), do: {[], expanded}

  defp resumed({step, rest}, expanded) do
    case resume(rest, expanded) do
      {[], expanded} -> {[], expanded}
      {steps, expanded} -> {[%{step | resumed: true} | steps], expanded}
    end
  end

  defp step({link, target, dispatch, _inner}, at, expanded) do
    ends = SdmapSpec.Contract.concept(target.type) != nil and at.access.ends?.(target)
    home = at.access.behind.(at.element, link, target, at.home)
    goes_on? = Aspects.runs(link) != :never and (at.start or not Steps.chosen?(link))
    seen = goes_on? and MapSet.member?(expanded, {home, target.id})

    way = Concurrent.along(at.way, link)

    step = %{
      depth: at.depth,
      link: link,
      via: at.element,
      element: target,
      seen: seen,
      ends: ends,
      dispatch: dispatch,
      resumed: false,
      cut: false,
      condition: nil,
      repeated: false,
      later: elem(way, 0)
    }

    if seen or ends or not goes_on?,
      do: {step, [], nil, expanded},
      else: follow(step, %{at | home: home, way: way}, expanded)
  end

  # Not expanded where the depth ends: a shorter way to it may still show what follows.
  defp follow(%{element: target} = step, %{depth: max, max: max} = at, expanded) do
    cut = Enum.any?(at.access.out.(target, at.home), &match?({_link, [_ | _]}, &1))
    {%{step | cut: cut}, [], nil, expanded}
  end

  defp follow(%{element: target} = step, at, expanded) do
    start = SdmapSpec.Contract.concept(at.element.type) != nil
    below = %{at | element: target, depth: at.depth + 1, start: start}
    {steps, rest, expanded} = expand(below, MapSet.put(expanded, {at.home, target.id}))
    {step, steps, rest, expanded}
  end
end
