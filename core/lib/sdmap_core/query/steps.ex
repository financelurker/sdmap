# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Steps do
  @moduledoc """
  Where a chain goes on from code and from a contract, read from an index
  (`SdmapCore.Query.Index`), for the questions that follow chains.
  """

  alias SdmapCore.Query.{Aspects, Impact, Index}
  alias SdmapReach, as: Reach
  alias SdmapReach.{CallTargets, Concurrent, Dispatch}
  alias SdmapSdk.{Element, Link}

  @effect_links ~w(requests publishes writes reads)
  @chosen "sdmap.chosen"

  @doc """
  How `SdmapReach` reads the index.
  """
  @spec reach(Index.t()) :: SdmapReach.access()
  def reach(index) do
    %{
      same: &Index.contracts(index, &1),
      matched: fn contract ->
        for l <- Index.links(index, :out, contract.id) ++ Index.links(index, :in, contract.id),
            l.type == "matches",
            other = Index.element(index, if(l.from == contract.id, do: l.to, else: l.from)),
            other != nil,
            do: other
      end,
      offers: fn contract ->
        for l <- Index.links(index, :offered, contract.id), do: {l, Index.element(index, l.from)}
      end
    }
  end

  @doc """
  The steps of code along `reads` and `writes` links with `entities`.
  """
  @spec scoped(String.t(), Index.t()) :: [Aspects.step()]
  def scoped(id, index) do
    for l <- Index.links(index, :uses, id),
        Map.has_key?(l.attributes, "entities"),
        do: {l, Index.element(index, l.to), false}
  end

  @doc """
  The code that a chain goes on to from a contract (`SdmapReach.offerers/2`).
  The link of one that only a pattern joins with it has `runs: possible`
  (`SdmapCore.Query.Aspects.runs/1`).
  """
  @spec offered(Element.t(), Reach.access()) :: [Aspects.step()]
  def offered(contract, reach) do
    for {link, code, possible} <- Reach.offerers(contract, reach) do
      runs = if possible, do: %{"runs" => "possible"}, else: %{}
      {%{link | attributes: Map.merge(link.attributes, runs)}, code, false}
    end
  end

  @doc "The links of code that a chain in the application `home` follows (rule 9)."
  @spec own([Link.t()], SdmapReach.home(), Index.t()) :: [Link.t()]
  def own(links, nil, _index), do: links
  def own(links, home, index), do: Reach.own(links, home, &{&1, Index.element(index, &1.to)})

  @doc """
  Where a link leads a chain in `home` (`followed/3`).
  """
  @spec served(Link.t(), Index.t(), SdmapReach.home()) :: [Aspects.step()]
  def served(link, index, home) do
    followed(link, home, %{
      element: &Index.element(index, &1),
      reached: fn -> Index.reaches(index, link.from, link.to) end,
      below: fn -> Index.memo(index, {:below, link.to}, fn -> below(link.to, index) end) end,
      counts?: &counts?(&1, index)
    })
  end

  @doc """
  Where a link leads a chain in `home`: to its element, and for a call marked
  `dispatch: true` to the methods it may reach instead (see
  `SdmapReach.Dispatch.followed/4`): those overriding the called method,
  directly or further down (`below`), and of those that count only the ones that
  the places of the call reach (`reached`), where the reader knows them. Of a method
  that the entry of the chain names, it leads only to what serves this entry.
  The links to those of which a caller has chosen one say so (`chosen?/1`).
  """
  @spec followed(Link.t(), SdmapReach.home(), %{
          element: (String.t() -> Element.t() | nil),
          reached: (-> [String.t()] | nil),
          below: (-> [String.t()]),
          counts?: (Element.t() | nil -> boolean())
        }) :: [Aspects.step()]
  def followed(%Link{type: "calls", attributes: %{"dispatch" => true}} = link, home, read) do
    reached = read.reached.()

    steps =
      link
      |> Dispatch.followed(reached, read.below, &read.counts?.(read.element.(&1)))
      |> Enum.flat_map(&List.wrap(read.element.(&1)))
      |> Enum.sort_by(&{&1.id != link.to, &1.key, &1.id})
      |> Enum.map(&{link, &1, Dispatch.one_of?(&1.id, link, reached)})
      |> Reach.serving(home, read.counts?)

    if match?([_, _ | _], reached),
      do: marked(steps, link, MapSet.new(reached)),
      else: steps
  end

  def followed(link, home, read),
    do: Reach.serving([{link, read.element.(link.to), false}], home, read.counts?)

  defp marked(steps, link, reached) do
    methods = for {_link, method, _dispatch} <- steps, method.id in reached, do: method

    case Dispatch.chosen(methods, link.to) do
      [] ->
        steps

      chosen ->
        marked = %{link | attributes: Map.put(link.attributes, @chosen, true)}
        links = Map.from_keys(chosen, marked)

        for {link, method, dispatch} <- steps,
            do: {Map.get(links, method.id, link), method, dispatch}
    end
  end

  @doc """
  Whether a step leads to one of several methods of which each caller has chosen one
  (`SdmapReach.Dispatch.chosen/2`): a chain goes on from it only if it starts at the
  method that makes the call.
  """
  @spec chosen?(Link.t()) :: boolean()
  def chosen?(link), do: is_map_key(link.attributes, @chosen)

  # Whether a method is one that a dispatched call may run (`SdmapReach.Dispatch.counts?/3`).
  defp counts?(method, index) do
    code?(method) or
      (method != nil and
         Dispatch.counts?(
           method,
           Index.element(index, method.parent),
           index |> Index.representing(method.parent) |> Enum.map(&Index.element(index, &1))
         ))
  end

  defp code?(%Element{attributes: attributes}), do: is_map(attributes["control_flow"])
  defp code?(nil), do: false

  defp below(id, index),
    do: id |> overriders(index, MapSet.new([id])) |> MapSet.delete(id) |> MapSet.to_list()

  defp overriders(id, index, seen) do
    index
    |> Index.overriders(id)
    |> Enum.reduce(seen, fn from, seen ->
      if MapSet.member?(seen, from),
        do: seen,
        else: overriders(from, index, MapSet.put(seen, from))
    end)
  end

  @doc """
  The methods that use a contract, or one that leads to it (`SdmapReach.to/2`), with
  the link by which they do.
  """
  @spec users(Element.t(), Index.t()) :: [{Element.t(), Link.t()}]
  def users(contract, index) do
    for c <- Reach.to(contract, reach(index)),
        l <- Index.links(index, :in, c.id),
        l.type in @effect_links,
        m = Index.element(index, l.from),
        m != nil and m.type == "function",
        do: {m, l}
  end

  @doc """
  The links of a map, those of methods with what they do not wait for
  (`SdmapReach.Concurrent.waiting/3`), read once from the control flow of `elements`.
  """
  @spec waiting([Link.t()], [Element.t()], %{String.t() => Element.t()}) :: [Link.t()]
  def waiting(links, elements, by_id) do
    beside = Concurrent.all(elements)

    for l <- links do
      concurrent = beside[l.from]
      Concurrent.waiting(l, concurrent && by_id[l.to].key, concurrent)
    end
  end

  @doc """
  How `SdmapCore.Query.Impact` reads the index (`t:SdmapCore.Query.Impact.access/0`).
  """
  @spec access(Index.t()) :: Impact.access()
  def access(index) do
    reach = reach(index)
    aspects = memoized_aspects(index)
    homes = Index.homes(index)

    %{
      element: &Index.element(index, &1),
      home: &Reach.home(&1, homes),
      behind: &Reach.behind(&1, &2, fn id -> Index.element(index, id) end, homes),
      outgoing: &outgoing(&1, index, aspects, &2),
      receivers: &receivers(&1, reach, aspects),
      ends?: &Reach.ends?(&1, reach)
    }
  end

  # What a method does (`t:SdmapCore.Query.Aspects.out/0`), each step with
  # whether it is only possible, read in the order the index holds.
  defp outgoing(method, index, aspects, home) do
    index
    |> Index.steps(method.id)
    |> Aspects.out(Index.going_on(index, method.id), fn links ->
      for link <- own(links, home, index),
          link.type in ["calls", "intercepts"] or link.type in @effect_links,
          steps = onward(link, method, index, aspects, home),
          steps != [],
          do: {link, if(Aspects.conditional?(link), do: conditional(steps), else: steps)}
    end)
  end

  # What runs round a step runs under its condition too.
  defp conditional(:proceed), do: :proceed

  defp conditional(steps) do
    for {link, target, possible, inner} <- steps,
        do: {Aspects.conditional(link), target, possible, conditional(inner)}
  end

  # What a method does along one of its links: the step, or for a
  # dispatched call the steps, with the code that intercepts them (rule 7)
  # and the callbacks of their data (rule 8).
  defp onward(link, method, index, aspects, home) do
    sure = sure(index, link, home)
    steps = along(link, index, home)

    if aspects.none?,
      do:
        for(
          {l, target, dispatch} when target != nil <- steps,
          do: plain(l, target, dispatch, sure)
        ),
      else: intercepted(steps, link, method, index, aspects, {sure, home})
  end

  defp along(%{type: "reads"} = link, index, _home),
    do: [{link, Index.element(index, link.to), false}]

  # Code at a step of the method (`Aspects.apart/3`).
  defp along(%{type: "intercepts"} = link, index, _home),
    do: [{link, Index.element(index, link.from), false}]

  defp along(link, index, home), do: served(link, index, home)

  @doc """
  What a method does, as `SdmapCore.Query.Aspects.out_of/4` gives it for a chain in `home`, read
  in the order that the index holds. A link that the code follows only under a condition says
  so (`SdmapCore.Query.Aspects.conditional/1`); `unconditional/2` takes that off again.
  """
  @spec taken(Element.t(), SdmapReach.home(), Index.t()) :: Aspects.out()
  def taken(method, home, index) do
    aspects = memoized_aspects(index)

    index
    |> Index.steps(method.id)
    |> Aspects.out(Index.going_on(index, method.id), fn links ->
      for link <- own(links, home, index) do
        steps = link |> along(index, home) |> Enum.reject(&match?({_, nil, _}, &1))
        {link, Aspects.nested(steps, method, aspects, &scoped(&1, index))}
      end
    end)
  end

  @doc "A link of `taken/3` as the map has it, without what the index adds to it."
  @spec unconditional(Link.t(), Index.t()) :: Link.t()
  def unconditional(link, index) do
    if Aspects.conditional?(link) do
      kind =
        Map.get(%{"calls" => :calls, "reads" => :reads, "intercepts" => :out}, link.type, :uses)

      same? = &(&1.type == link.type and &1.to == link.to)
      own = index |> Index.links(kind, link.from) |> Enum.find(link, same?)
      runs = Map.take(own.attributes, ["runs"])
      %{link | attributes: link.attributes |> Map.delete("runs") |> Map.merge(runs)}
    else
      link
    end
  end

  defp plain(link, target, dispatch, sure) do
    possible = dispatch and target.id not in sure
    {link, target, possible or Aspects.runs(link) == :possible, []}
  end

  defp intercepted(steps, link, method, index, aspects, {sure, home}) do
    found =
      for {_link, target, dispatch} = step when target != nil <- steps,
          do: {
            Aspects.nested([step], method, aspects, &scoped(&1, index)),
            dispatch and target.id not in sure
          }

    # What intercepts a target that is only possible is as sure as a call
    # that passes it at every target.
    everywhere =
      if Enum.any?(found, fn {tree, possible} -> possible and intercepted?(tree) end),
        do: link |> served(index, home) |> running() |> Aspects.everywhere(method, aspects),
        else: MapSet.new()

    Enum.flat_map(found, &likely(&1, everywhere))
  end

  defp likely({tree, possible}, everywhere) do
    Aspects.likely(tree, fn link, target, _dispatch ->
      link.attributes["handed"] == true or
        (possible and not (link.type == "intercepts" and target.id in everywhere))
    end)
  end

  defp intercepted?(tree), do: Enum.any?(tree, fn {l, _, _, _} -> l.type == "intercepts" end)

  # Of the methods a call may run, those that can: a declaration without
  # code stands for the others.
  defp running(steps) do
    case Enum.reject(steps, fn {_link, target, dispatch} -> not dispatch and not code?(target) end) do
      [] -> steps
      running -> running
    end
  end

  # The methods that receive a contract, each with the code that
  # intercepts it there (rule 7), in the order in which they run: what two of them do is
  # found at the first.
  defp receivers(contract, reach, aspects) do
    contract
    |> Reach.offerers(reach)
    |> Enum.map(fn {link, _method, possible} = receiver ->
      {link,
       [receiver]
       |> Aspects.nested(contract, aspects, fn _id -> [] end)
       |> Aspects.likely(fn l, code, _dispatch ->
         if l.type != "intercepts" or code.type == "function" or
              SdmapSdk.Aspect.provided?(code),
            do: possible
       end)}
    end)
    |> Enum.reject(fn {_link, steps} -> steps == [] end)
  end

  # The aspect access of the index, which resolves what intercepts an
  # element once per question; without `intercepts` links in the map,
  # nothing does.
  defp memoized_aspects(index) do
    access = Index.aspect_access(index)

    resolve =
      if Index.intercepts?(index),
        do:
          &Index.memo(index, {:aspects, &1}, fn -> SdmapSdk.Aspect.Index.resolve(access, &1) end),
        else: fn _id -> [] end

    index
    |> aspect_access()
    |> Map.merge(%{resolve: resolve, none?: not Index.intercepts?(index)})
  end

  @doc "How `SdmapCore.Query.Aspects` reads the index."
  @spec aspect_access(Index.t()) :: Aspects.access()
  def aspect_access(index),
    do: index |> Index.aspect_access() |> Map.put(:object, &Index.object(index, &1, &2))

  @doc """
  The methods that a dispatched call reaches for sure, as far as the map
  proves it (`SdmapReach.CallTargets.sure/3`).
  """
  @spec sure(Index.t(), Link.t(), SdmapReach.home()) :: [String.t()]
  def sure(index, %Link{type: "calls", attributes: %{"dispatch" => true}} = link, home) do
    reached = Index.reaches(index, link.from, link.to)
    CallTargets.sure(reached, named(link, home), Index.certain(index, link.from, link.to))
  end

  def sure(_index, _link, _home), do: []

  @doc "The methods that the entry of a chain in `home` names for a call, or nil."
  @spec named(Link.t(), SdmapReach.home()) :: [String.t()] | nil
  def named(link, {:reading, home}), do: named(link, home)
  def named(link, home), do: if(is_tuple(home), do: elem(home, 1)[link.from])
end
