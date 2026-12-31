# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Impact do
  @moduledoc """
  What an element sets off and what sets it off, and the way from one
  element to another: the answers behind `SdmapCore.Query.impact/4` and
  `SdmapCore.Query.path/5`.

  **Effects** (`effects/2`), downstream from methods or contracts: every
  contract that the code reads, writes, requests or sends to, in the
  methods themselves or in the code they call, directly or by dispatch.
  From a request, a message or written data that code of the map
  receives, the search goes on to the methods that receive it
  (`receivers`), as a chain does (`SdmapReach`). Stored data
  that no trigger watches and configuration end it. Each effect comes
  once, with the methods that make it, without the decisions on the way:
  where the fewest requests, messages and written data lie between the
  start and it, and there at its first place in the code. Where the code
  right behind another request, message or written data makes it too, it
  is `repeated`.

  **Triggers** (`triggers/3`), upstream: the entries of the map (as
  `SdmapCore.Query.entries/5` chooses them) from which the elements can be
  reached, each with the methods that receive it on the way (those that
  offer it, or else those a `matches` link joins to it).

  Both are searches over the whole graph, on the numbers of
  `SdmapCore.Query.Ways`: each method and contract is visited once, so
  neither needs a depth. The search for effects stops after #{100_000}
  visits and says so (`cut`).

  A **path** (`path/4`) holds the way from one element to another with
  its decisions: the effects before the target, the decisions it depends
  on with the branch it needs (`must`) and the branches that leave
  (`exits`), and the target itself. Its tree is at most `depth` links
  deep; the methods expanded and the items of a tree are bounded too
  (#{100_000} and #{5_000}). First a search backwards from the target finds
  how far each method is from it: only what may lead there in time is
  built at once, the rest only where it comes before the target.

  Everything is sorted by the order of the code, then by link type, key
  and id, so the result does not depend on the order of the map.
  """

  alias SdmapCore.Query.{Aspects, Flow, Index, Steps, Ways}
  alias SdmapSdk.{Element, Link}

  @max_expansions 100_000
  @max_size 5_000
  @max_visits 100_000
  # How a path starts (see `prune/3`).
  @from_here %{own: true, loop: false, possible: false, around: false, among: nil, beside: nil}
  @receiving ["requests", "publishes", "writes"]

  @typedoc """
  How the searches read the map (`SdmapCore.Query.Steps.access/1`).
  `outgoing` gives what a method does
  (`t:SdmapCore.Query.Aspects.out/0`), for a chain in an application
  (`SdmapReach.own/3`), and `receivers` the same for a contract: the
  methods that receive it. `home` gives the
  application a chain is in at an element (`SdmapReach.home/2`), and `behind`
  the one it is in at the code a link leads to from a contract
  (`SdmapReach.behind/4`).
  """
  @type access :: %{
          element: (String.t() -> Element.t() | nil),
          outgoing: (Element.t(), SdmapReach.home() -> Aspects.out()),
          receivers: (Element.t() -> [{Link.t(), [Aspects.tree()]}]),
          ends?: (Element.t() -> boolean()),
          home: (Element.t() | nil -> SdmapReach.home()),
          behind: (Link.t(), SdmapReach.home() -> SdmapReach.home())
        }

  @typedoc """
  An item of the tree that `path/4` prunes. Every item has `kind` and
  `hit` (whether the target of a path is in it). By kind:

    * `:effect`: `link`, `via` (the method), `element` (the contract),
      `possible` (it may not run, or is reached by dispatch),
      `receivers` (items of kind `:handler`), `unknown` (`true` if the map
      cannot tell when it happens), and on a path `among`
      (`SdmapCore.Query.Aspects.among/1` of the code it happens in);
    * `:call`: `link`, `element` (the called method), `possible` (reached
      by dispatch, or it may not run), `items`, `unknown`; code that
      intercepts holds what it goes on to among its items (with `inside`,
      which runs as surely as the code round it does not say);
    * `:handler`: `link` (the realization link of the method that
      receives), `element` (the method), `possible` (reached through a
      `matches` link), `items`;
    * `:decision`: `method`, `node`, `condition`, `computed`, `line`,
      `branches` (each `guard`, `items`, `ends`);
    * `:loop`: as a decision, with `body` (the items that repeat) and
      `stay` (the guards that stay in the loop) instead of branches;
    * `:catch`: `exception`, `items`;
    * `:unless`: `exceptions`, and the `items` that do not run if one is thrown;
    * `:cut`: `reason` (`:depth`, `:size` or `:expansions`).
  """
  @type item :: map()

  @typedoc """
  An effect: the first `link` of its kind to `element` (the contract), or
  the first that does not only write later (`deferred`),
  the methods that make it (`via`, those with the fewest contracts between first,
  then in the order of the code), the contract it
  lies behind (`through`: the last request, message or data it was
  reached across, or nil), whether every way to it goes a step that code takes only
  under a condition (`conditional`, not where it is `possible`), whether it may happen only by dispatch, in
  code or behind code that intercepts a place and may not run or not go on
  (`SdmapCore.Query.Aspects.runs/1`), or through a `matches` link
  (`possible`) and, for a request or a message,
  whether a method of the map receives it (`received`; `true` for other
  links). `later` says that an effect behind `through` does not happen
  while its sender waits, as the `listens` link of the method that
  received it tells: the `phase` of the sender's transaction after which the listener
  runs (such as `after_commit`), or else `asynchronous` for a listener
  that does not run in the sender's thread (no `synchronous: true`) and for
  a request that the method does not wait for (`SdmapReach.Concurrent.open?/2`)
  and what serves it; nil
  otherwise, and so for an effect that a method running while the sender
  waits makes too.
  """
  @type effect :: %{
          link: Link.t(),
          element: Element.t(),
          via: [Element.t()],
          through: Element.t() | nil,
          possible: boolean(),
          conditional: boolean(),
          received: boolean(),
          later: String.t() | nil
        }

  @typedoc """
  An effect that the code right behind the contract `through` makes too,
  while the list of effects holds it elsewhere: `link`, `element`, `via`,
  `possible` and `conditional` as for an effect, for this place; `before`: how many of
  the effects come before it in the order of the code.
  """
  @type repeated :: %{
          link: Link.t(),
          element: Element.t(),
          via: [Element.t()],
          through: Element.t(),
          possible: boolean(),
          conditional: boolean(),
          before: non_neg_integer()
        }

  @typedoc """
  A trigger: an entry of the map (`entry`) and the methods that receive
  it on the way to the target (`via`), `self: true` if it is a target
  itself, and `called`: whether code of the map requests, sends or writes
  to it.
  """
  @type trigger :: %{
          entry: Element.t(),
          via: [Element.t()],
          self: boolean(),
          called: boolean()
        }

  @doc """
  The effects of `starts` (methods and contracts, with the code that
  intercepts them), one for each link type
  and contract, in the order the code makes them: depth first, by the
  order of the steps of each method (`access.outgoing`), and what code
  intercepts where that code goes on to it. An effect that
  is made at several places stands where the fewest contracts lie
  between (`through`), and there at the first one; `repeated` holds it
  for each other contract right behind which the code makes it too. `cut`
  is `true` if the search stopped at its bound. `gaps` are the elements
  among those visited, and the classes of the methods among them, with
  the attribute `diagnostics`, by key and id: there the map may miss an
  effect.
  """
  @spec effects([Aspects.tree()], Index.t()) ::
          %{
            effects: [effect()],
            repeated: [repeated()],
            gaps: [Element.t()],
            cut: boolean()
          }
  def effects(starts, index) do
    access = Map.put(Steps.access(index), :index, index)
    starts = Ways.numbered(starts, index)
    all = search(starts, access, [:always, :conditional, :possible], nil)
    # The other searches only tell which of these effects always happen and which
    # surely may, with as few contracts between; each ends once it has found them all.
    depths = Map.new(all.effects, fn {key, e} -> {key, e.depth} end)
    wanted = {depths, map_size(all.effects) + map_size(all.made)}
    always = search(starts, access, [:always], wanted)

    sure =
      if found_all?(always),
        do: always,
        else: search(starts, access, [:always, :conditional], wanted)

    at? = fn found, key, e -> found.effects[key][:depth] == e.depth end

    effects =
      all.effects
      |> Enum.sort_by(fn {_key, e} -> e.place end)
      |> Enum.map(fn {{type, _} = key, e} ->
        element = element(e.element, index)

        %{
          link: Ways.link(index, e.link),
          element: element,
          via: via(e.via, index),
          through: element(e.through, index),
          possible: not at?.(sure, key, e),
          conditional: at?.(sure, key, e) and not at?.(always, key, e),
          received: received?(type, element, access),
          later: e.later
        }
      end)

    places = all.effects |> Enum.map(fn {_key, e} -> e.place end) |> Enum.sort()

    made =
      for {{_behind, key}, m} = made <- all.made, m.through != all.effects[key].through, do: made

    {repeated, _} =
      made
      |> Enum.sort_by(fn {_at, m} -> m.place end)
      |> Enum.map_reduce({places, 0}, fn {at, m}, {places, before} ->
        {passed, places} = Enum.split_while(places, &(&1 < m.place))
        before = before + length(passed)

        repeated = %{
          link: Ways.link(index, m.link),
          element: element(m.element, index),
          via: via(m.via, index),
          through: element(m.through, index),
          possible: not Map.has_key?(sure.made, at),
          conditional: Map.has_key?(sure.made, at) and not Map.has_key?(always.made, at),
          before: before
        }

        {repeated, {places, before}}
      end)

    %{effects: effects, repeated: repeated, gaps: gaps(all, index), cut: all.cut}
  end

  @doc """
  The elements that `effects/2` gives as `gaps`, without the effects.
  """
  @spec gaps_behind([Aspects.tree()], Index.t()) :: [Element.t()]
  def gaps_behind(starts, index) do
    if Index.gaps(index) == [] do
      []
    else
      access = Map.put(Steps.access(index), :index, index)

      starts
      |> Ways.numbered(index)
      |> search(access, [:always, :conditional, :possible], nil)
      |> gaps(index)
    end
  end

  defp gaps(%{seen: seen}, index) do
    case Index.gaps(index) do
      [] ->
        []

      gaps ->
        visited = MapSet.new(seen, fn {{_home, n}, _} -> n end)
        ids = for {n, id, _parent} <- gaps, MapSet.member?(visited, n), uniq: true, do: id
        index |> Index.elements(ids) |> Enum.sort_by(&{&1.key, &1.id})
    end
  end

  defp element(nil, _index), do: nil
  defp element(n, index), do: Index.element(index, Index.id(index, n))

  defp via(numbers, index) do
    numbers
    |> Enum.reverse()
    |> Enum.map(&element(&1, index))
    |> Enum.uniq_by(&{&1.source, &1.type, &1.key})
  end

  @doc """
  The entries from which any of `targets` (methods and contracts) can be
  reached, sorted by type, key and id; entries that are targets
  themselves come first. Of the others, `limit` are read, and `total`
  counts all.
  """
  @spec triggers([Element.t()], Index.t(), pos_integer()) ::
          %{items: [trigger()], total: non_neg_integer()}
  def triggers(targets, index, limit) do
    self =
      for t <- Enum.sort_by(targets, &{&1.type, &1.key, &1.id}),
          contract?(t),
          n = Index.exposed(index, t.id),
          do: {n, %{entry: t, via: [], self: true, called: Steps.users(t, index) != []}}

    {found, came?} = Ways.entries(index, for({n, _links} <- places(targets, index), do: n))
    others = found -- Enum.map(self, &elem(&1, 0))

    read =
      for n <- Enum.take(others, limit) do
        {id, called, sure, possible} = Index.trigger(index, n)
        via = with [] <- Enum.filter(sure, came?), do: Enum.filter(possible, came?)
        via = Index.elements(index, via)
        %{entry: Index.element(index, id), via: via, self: false, called: called}
      end

    %{items: Enum.map(self, &elem(&1, 1)) ++ read, total: length(self) + length(others)}
  end

  ## Effects

  # A search from the starts along the steps that are as sure as `kinds` says:
  # depth first in the code between contracts, but what lies behind a contract
  # comes after all with fewer contracts between (`next`), so that nothing is found
  # nearer later and visited again. It ends
  # early once it has found the effects that are `wanted` (nil: never), each
  # as deep as it says there (`placed` counts them). Each element
  # is on the stack with what runs where it goes on to what it intercepts
  # (`inner`, a stack too) and its level: the contract it lies behind
  # (`through`), how many lie between the start and it (`depth`), `later`
  # (see `t:effect/0`), the place of that contract in the order of the code (`at`)
  # and the application the search is in there (`home`,
  # rule 9): an element is visited for each. What the entry there names is
  # `named`; `home` only has the link that names it, as a short key. `made` holds each
  # effect for every contract it is made right behind: there the search
  # looks once more (`again`, `extra` visits) at what it has visited
  # behind another contract (`behind`: the elements by contract).
  # `start` says that the search comes to an element from no method that calls it.
  defp search(starts, access, kinds, wanted) do
    level = %{
      through: nil,
      depth: 0,
      later: nil,
      again: false,
      start: true,
      home: nil,
      named: nil,
      at: []
    }

    home = fn _link, n -> %{level | home: access.home.(element(n, access.index))} end
    stack = stacked(starts, [], kinds, nil, home)
    state = %{seen: %{}, effects: %{}, visits: 0, cut: false, wanted: wanted}
    state = Map.merge(state, %{made: %{}, behind: %{}, extra: 0, placed: 0, next: []})

    walk(stack, access, kinds, state)
  end

  defp walk([], _access, _kinds, %{next: []} = state), do: state

  defp walk(_stack, _access, _kinds, %{wanted: {_, wanted}, placed: n, made: made} = state)
       when n + map_size(made) == wanted,
       do: state

  defp walk(_stack, _access, _kinds, %{visits: v} = state) when v >= @max_visits,
    do: %{state | cut: true}

  defp walk([], access, kinds, state),
    do: state.next |> Enum.reverse() |> walk(access, kinds, %{state | next: []})

  defp walk(
         [{:effect, use, to, by, %{again: true} = level} | rest],
         access,
         kinds,
         state
       ) do
    state = made(state, use, to, by, level)
    walk(rest, access, kinds, %{state | extra: state.extra + 1})
  end

  defp walk([{:effect, use, contract, method, level} | rest], access, kinds, state) do
    {type, link, open} = use
    key = {type, contract}
    at = place(level, state)
    state = if level.through, do: made(state, use, contract, method, level), else: state
    beside = if open, do: "asynchronous"
    known = Map.get(state.effects, key, %{link: link, element: contract, via: [], depth: nil})
    e = placed(known, method, %{level | later: beside || level.later}, state)
    e = %{e | link: undeferred(type, e.link, link, access.index)}
    state = %{state | effects: Map.put(state.effects, key, e), visits: state.visits + 1}

    state =
      if e.depth != known.depth and as_deep?(state, key, e),
        do: %{state | placed: state.placed + 1},
        else: state

    behind = %{
      level
      | through: contract,
        depth: level.depth + 1,
        later: beside,
        again: false,
        at: at
    }

    behind = %{behind | home: SdmapReach.application(level.home)}
    next = if type in @receiving, do: [{:contract, contract, [], behind}], else: []
    walk(rest, access, kinds, %{state | next: next ++ state.next})
  end

  # Behind a contract, the search also looks once more at what it has
  # visited before (`again`),
  # for what is made here too; these visits have a bound of their own.
  defp walk([{kind, n, inner, level} | rest], access, kinds, state) do
    seen = is_map_key(state.seen, {level.home, n})
    again = level.through != nil and (level.again or seen)

    cond do
      if(again, do: is_map_key(state.behind, {level.through, level.home, n}), else: seen) ->
        walk(inner ++ rest, access, kinds, state)

      again and state.extra >= @max_visits ->
        walk(inner ++ rest, access, kinds, %{state | cut: true})

      true ->
        level = %{level | again: again}
        steps = steps(kind, n, inner, level, access, kinds)
        walk(steps ++ rest, access, kinds, visit(state, n, level))
    end
  end

  defp found_all?(%{wanted: {_, wanted}, placed: n, made: made}), do: n + map_size(made) == wanted

  defp as_deep?(%{wanted: {depths, _}}, key, %{depth: depth}), do: depths[key] == depth
  defp as_deep?(_state, _key, _effect), do: false

  # What is written at once at one place is not only written later, and what is
  # surely stored at one not only possibly.
  defp undeferred("writes", known, link, index) when known != link do
    of = &Ways.link(index, &1)
    late = &{SdmapReach.unstored?(of.(&1)), SdmapReach.deferred(of.(&1)) != nil}
    if late.(link) < late.(known), do: link, else: known
  end

  defp undeferred(_type, known, _link, _index), do: known

  defp visit(state, n, level) do
    state =
      if level.through do
        at = {level.through, level.home, n}
        %{state | behind: Map.put(state.behind, at, true)}
      else
        state
      end

    if level.again do
      %{state | extra: state.extra + 1}
    else
      seen = Map.put(state.seen, {level.home, n}, true)
      %{state | seen: seen, visits: state.visits + 1}
    end
  end

  # What the code right behind a contract makes, by contract and effect:
  # the methods and the place, as for an effect.
  defp made(state, {type, link, _open}, contract, method, level) do
    at = {level.through, {type, contract}}
    m = Map.get(state.made, at, %{link: link, element: contract, via: [], depth: nil})
    %{state | made: Map.put(state.made, at, placed(m, method, level, state))}
  end

  # An effect with one more method that makes it. It has its place where it is
  # found first: no later one has fewer contracts between.
  defp placed(effect, method, level, state) do
    via = if method in effect.via, do: effect.via, else: [method | effect.via]
    effect = %{effect | via: via}

    if effect.depth do
      effect
    else
      at = %{depth: level.depth, through: level.through, later: level.later}
      effect |> Map.merge(at) |> Map.put(:place, place(level, state))
    end
  end

  # A place in the order of the code: that of the contract it lies behind and the
  # number of visits, so that it sorts right behind that contract. As long as the
  # contracts between, of which there are few.
  defp place(level, state), do: level.at ++ [state.visits + state.extra]

  # Whether a method of the map receives a request or a message.
  defp received?(type, contract, access) when type in ["requests", "publishes"] do
    Enum.any?(access.receivers.(contract), fn {_link, steps} ->
      Enum.any?(flat(steps), fn {l, _m, _p} -> l.type != "intercepts" end)
    end)
  end

  defp received?(_type, _contract, _access), do: true

  defp flat(steps),
    do: Enum.flat_map(steps, fn {link, method, p, inner} -> [{link, method, p} | flat(inner)] end)

  # What the search goes on to from an element; `inner` is what stands for
  # `:proceed`.
  defp steps(:contract, n, _inner, level, access, kinds) do
    contract = element(n, access.index)

    if access.ends?.(contract) do
      []
    else
      for {receives, steps} <- access.receivers.(contract),
          at = &received_at(&1, &2, receives, level, access),
          step <- steps |> Ways.numbered(access.index) |> stacked([], kinds, nil, at),
          do: step
    end
  end

  defp steps(:node, n, inner, level, access, kinds) do
    steps = out(n, level, access)

    {steps, level} =
      if level.start, do: {chosen(steps), %{level | start: false}}, else: {steps, level}

    at = fn link, _target -> %{level | home: called(link, level.home)} end
    Enum.flat_map(steps, &if(&1 == :proceed, do: inner, else: stacked([&1], inner, kinds, n, at)))
  end

  # The steps where a chain starts, at which no caller has chosen what a call
  # runs (`Steps.chosen?/1`); from anywhere else, it does not go on there.
  defp chosen(:proceed), do: :proceed

  defp chosen(steps) do
    Enum.map(steps, fn
      :proceed -> :proceed
      {:chosen, {n, happens, use, inner}} -> {n, happens, use, chosen(inner)}
      {n, happens, use, inner} -> {n, happens, use, chosen(inner)}
    end)
  end

  # The number of a link stands for a use of a contract.
  defp called(link, home) when is_integer(link), do: home
  defp called(:reading, {:reading, _} = home), do: home
  defp called(:reading, home), do: {:reading, home}
  defp called(link, home), do: SdmapReach.called(link, home)

  # What code does. The index has it for a chain that is in no application
  # and whose entry does not name the calls of the code.
  defp out(n, %{home: nil}, access), do: Ways.steps(access.index, n)

  defp out(n, %{home: home, named: named}, access) do
    if match?({nil, _link}, home) and
         not SdmapReach.names?(named, Index.id(access.index, n)) do
      Ways.steps(access.index, n)
    else
      Enum.flat_map(access.outgoing.(element(n, access.index), home(home, named)), fn
        :proceed -> [:proceed]
        {_link, steps} -> Ways.numbered(steps, access.index)
      end)
    end
  end

  # The `home` of a level as `SdmapReach` has it.
  defp home({:reading, home}, named), do: {:reading, home(home, named)}
  defp home({application, _link}, named), do: {application, named}
  defp home(application, _named), do: application

  # What intercepts the receiver runs when that does.
  defp received_at(link, _target, receives, level, access) do
    level = %{level | later: level.through && (later(receives) || level.later), start: true}

    case access.behind.(link, level.home) do
      {application, named} -> %{level | home: {application, {link.from, link.to}}, named: named}
      application -> %{level | home: application}
    end
  end

  # Steps as the search has them on its stack; without what is not as sure
  # as `kinds` says, but with what is inside.
  # `inner`: what stands for `:proceed`; `by` is the method that makes them,
  # and `at` gives the level of a step.
  defp stacked(steps, inner, kinds, by, at) do
    Enum.flat_map(steps, fn
      {:chosen, _step} ->
        []

      {target, happens, use, inside} ->
        inside = if inside == :proceed, do: inner, else: stacked(inside, [], kinds, by, at)

        cond do
          happens not in kinds -> inside
          is_tuple(use) and by != nil -> [{:effect, use, target, by, at.(elem(use, 1), target)}]
          is_tuple(use) -> [{:contract, target, inside, at.(elem(use, 1), target)}]
          true -> [{:node, target, inside, at.(use, target)}]
        end
    end)
  end

  @doc """
  When the listener of a `listens` link runs, if not while the sender
  waits (see `t:effect/0`); nil for any other link.
  """
  @spec later(Link.t()) :: String.t() | nil
  def later(%Link{type: "listens", attributes: %{"phase" => phase}}) when is_binary(phase),
    do: phase

  def later(%Link{type: "listens"} = link),
    do: if(SdmapReach.Concurrent.at_once?(link), do: nil, else: "asynchronous")

  def later(_link), do: nil

  @doc """
  The paths from `from` (a method or a contract) to `to` (a method or a
  contract), at most `depth` links long: `[%{handler: item | nil, items:
  path}]`, one for each receiver of a contract `from`, one for a method.
  A path from an element to itself is just its target.
  """
  @spec path(Element.t(), [Element.t()], Index.t(), pos_integer()) :: [map()]
  def path(from, tos, index, depth) do
    if Enum.any?(tos, &(&1.id == from.id)) do
      [%{handler: nil, items: [%{kind: :target, element: from, item: nil}]}]
    else
      away = distances(tos, index, depth)

      targets =
        for to <- tos, id <- [to.id | Index.saving(index, to.id)], into: MapSet.new(), do: id

      ctx = %{targets: targets, away: away, index: index}

      ctx =
        Map.merge(ctx, %{
          memo: %{},
          choosing: %{},
          analyses: %{},
          expansions: 0,
          size: 0,
          all: false
        })

      paths(from, access_once(index), depth, ctx)
    end
  end

  @doc """
  The elements on paths (`path/4`), and the classes of the methods on them,
  that have `diagnostics`: what the map does not know there, by key and id.
  """
  @spec gaps_on([map()], Index.t()) :: [Element.t()]
  def gaps_on(paths, index) do
    on =
      Enum.flat_map(paths, &(List.wrap(&1[:from]) ++ on_way(List.wrap(&1.handler) ++ &1.items)))

    parents = for %{type: "function", parent: id} <- on, id != nil, do: id

    (on ++ Index.elements(index, Enum.uniq(parents)))
    |> Enum.uniq_by(& &1.id)
    |> Enum.filter(&match?(%{attributes: %{"diagnostics" => [_ | _]}}, &1))
    |> Enum.sort_by(&{&1.key, &1.id})
  end

  # The elements of the steps of a path, with those inside them.
  defp on_way(items) do
    Enum.flat_map(items, fn item ->
      ways = Map.get(item, :paths, []) ++ Map.get(item, :branches, [])
      inside = for way <- ways, step <- List.wrap(way[:handler]) ++ way.items, do: step
      lists = for key <- [:item, :effect, :receivers, :items, :body], do: List.wrap(item[key])
      List.wrap(item[:element]) ++ on_way(Enum.concat([inside | lists]))
    end)
  end

  # The steps of a method are asked for again where fewer links are left.
  defp access_once(index) do
    access = Steps.access(Index.brief(index))

    outgoing = fn method, home ->
      Index.memo(index, {:outgoing, method.id, home}, fn -> access.outgoing.(method, home) end)
    end

    %{access | outgoing: outgoing}
  end

  @doc """
  The fewest links from one of `froms` to one of `tos`, or nil if none leads
  there. A path may need a larger depth.
  """
  @spec away([Element.t()], [Element.t()], Index.t()) :: pos_integer() | nil
  def away(froms, tos, index) do
    away = distances(tos, index, nil)
    access = Steps.access(Index.brief(index))

    for(
      from <- froms,
      {id, more} <- started(from, access),
      d = away.(id),
      do: d + more
    )
    |> Enum.min(fn -> nil end)
  end

  # The code a path from an element begins with, and by how many links.
  defp started(from, access) do
    if contract?(from),
      do: for({_link, steps} <- access.receivers.(from), {_, m, _} <- flat(steps), do: {m.id, 1}),
      else: [{from.id, 0}]
  end

  defp distances(tos, index, most), do: Ways.distances(index, places(tos, index), most)

  # The nodes that run the targets or use them, and by how many links.
  defp places(targets, index), do: Enum.flat_map(targets, &places_of(&1, index))

  defp places_of(target, index) do
    if contract?(target),
      do:
        for(
          {m, c} <- Steps.users(target, index),
          n <- Ways.at(index, m.id, c.id),
          do: {n, 1}
        ),
      else: for(n <- Ways.at(index, target.id), do: {n, 0})
  end

  ## Building the tree

  defp paths(start, access, depth, ctx) do
    home = access.home.(start)

    if contract?(start) do
      {items, ctx} = handlers(start, home, access, depth, [{:contract, start.id}], ctx)

      {paths, _ctx} =
        items
        |> Enum.filter(& &1.hit)
        |> Enum.map_reduce(ctx, fn h, ctx ->
          {items, ctx} = through_handler(h, within(@from_here, h), ctx)
          {%{handler: strip(h, @from_here), items: items}, ctx}
        end)

      paths
    else
      {items, ctx} = method_items(start, [], home, access, depth, [start.id], ctx)

      case prune(items, @from_here, ctx) do
        {nil, _ctx} -> []
        {path, _ctx} -> [%{handler: nil, items: path}]
      end
    end
  end

  defp through_handler(h, opts, ctx) do
    if target?(h.element, ctx) and not hit?(h.items),
      do: {[%{kind: :target, element: h.element, item: nil}], ctx},
      else: h.items |> prune(opts, ctx) |> found()
  end

  defp found({nil, ctx}), do: {[], ctx}
  defp found(found), do: found

  # The receivers of a contract, each with its tree and that of the code
  # that intercepts it; `home`: the
  # application the path is in (rule 9), as in the search for effects.
  defp handlers(contract, home, access, left, stack, ctx) do
    if access.ends?.(contract) do
      {[], ctx}
    else
      contract
      |> access.receivers.()
      |> Enum.map_reduce(ctx, fn {_link, steps}, ctx ->
        here = %{method: nil, access: access, home: home, left: left, stack: stack}
        handler(steps, here, ctx)
      end)
    end
  end

  defp handler([{link, method, possible, []}], here, ctx) do
    {items, ctx} = items_now(method, link, [], here, ctx)
    {handler_item(link, method, possible, items, target?(method, ctx)), grow(ctx, 1)}
  end

  # Received through code that intercepts it: the method is a call in
  # there. Where only code before or after it leads to the target, that is
  # what receives the contract on the way.
  defp handler(steps, here, ctx) do
    {items, ctx} = step_items(steps, [], here, ctx)

    apart =
      with %{link: %{type: "intercepts"}} = item <- Enum.find(items, & &1.hit),
           false <- Aspects.goes_on?(item.element),
           do: {item.link, item.element, item.possible},
           else: (_ -> nil)

    steps = flat(steps)

    {link, method, possible} =
      apart || Enum.find(steps, hd(steps), fn {l, _, _} -> l.type != "intercepts" end)

    {handler_item(link, method, possible, items, false), grow(ctx, 1)}
  end

  defp handler_item(link, method, possible, items, hit) do
    hit = hit or hit?(items)
    %{kind: :handler, link: link, element: method, possible: possible, items: items, hit: hit}
  end

  # The items of a method, with `inner`, those of what it intercepts, where
  # it goes on to that.
  defp method_items(method, inner, home, access, left, _stack, ctx) when left <= 0 do
    if access.outgoing.(method, home) in [[], [:proceed]],
      do: {inner, ctx},
      else: {[cut(:depth) | inner], grow(ctx, 1)}
  end

  # The items of a method alone are found once for each place in the tree.
  defp method_items(method, [], home, access, left, stack, ctx) do
    key = spot(method, left, home, stack, ctx)

    case ctx.memo do
      %{^key => {_items, size}} when ctx.size + size > @max_size ->
        {[cut(:size)], grow(ctx, 1)}

      %{^key => {items, size}} ->
        {items, grow(ctx, size)}

      _ ->
        before = ctx.size
        {items, ctx} = bounded(method, [], home, access, left, stack, ctx)
        # Only now is it known whether the method has `choosing` calls.
        key = spot(method, left, home, stack, ctx)
        {items, %{ctx | memo: Map.put(ctx.memo, key, {items, ctx.size - before})}}
    end
  end

  defp method_items(method, inner, home, access, left, stack, ctx),
    do: bounded(method, inner, home, access, left, stack, ctx)

  # Where a method stands in the tree, for those with `choosing` calls also
  # whether the path starts there.
  defp spot(%{id: id}, left, home, stack, ctx),
    do: {id, left, home, is_map_key(ctx.choosing, id) and start?(stack), ctx.all}

  defp bounded(_method, inner, _home, _access, _left, _stack, %{size: size} = ctx)
       when size > @max_size,
       do: {[cut(:size) | inner], ctx}

  defp bounded(_method, inner, _home, _access, _left, _stack, %{expansions: n} = ctx)
       when n >= @max_expansions,
       do: {[cut(:expansions) | inner], ctx}

  defp bounded(method, inner, home, access, left, stack, ctx),
    do: build(method, inner, home, access, left, stack, %{ctx | expansions: ctx.expansions + 1})

  defp cut(reason), do: %{kind: :cut, reason: reason, hit: false}

  defp grow(ctx, n), do: %{ctx | size: ctx.size + n}

  # The items of one method: its effects and calls, placed under the
  # decisions they depend on.
  defp build(method, inner, home, access, left, stack, ctx) do
    {{method, analysis}, ctx} = analysis(method, ctx)

    here = %{
      method: method,
      analysis: analysis,
      access: access,
      home: home,
      left: left,
      stack: stack
    }

    {events, ctx} =
      method
      |> access.outgoing.(home)
      |> Enum.with_index()
      |> Enum.flat_map_reduce(ctx, fn {step, rank}, ctx ->
        events(here, step, inner, rank, ctx)
      end)

    {known, unknown} = Enum.split_with(events, &(&1.dependence != nil))

    unknown_items =
      unknown |> Enum.sort_by(& &1.rank) |> Enum.map(&Map.put(&1.item, :unknown, true))

    {arrange(known, method, analysis) ++ unknown_items, ctx}
  end

  # The steps are read without the control flow, which only what is built needs.
  defp analysis(%{id: id}, ctx) do
    case ctx.analyses do
      %{^id => analysis} ->
        {analysis, ctx}

      analyses ->
        method = Index.element(ctx.index, id)
        analysis = {method, Flow.analyze(method.attributes["control_flow"])}
        {analysis, %{ctx | analyses: Map.put(analyses, id, analysis)}}
    end
  end

  # What a method does along one link, or where it goes on to what it
  # intercepts, with where that happens in the method (`dependence`, `pos`)
  # and its order among the others (`rank`).
  defp events(here, :proceed, inner, rank, ctx) do
    nodes = List.wrap(SdmapReach.Order.proceeds(here.method.attributes))
    {placed(inner, nodes, false, rank, here), ctx}
  end

  defp events(here, {link, steps}, inner, rank, ctx) do
    {nodes, whole?} =
      if link.type == "calls" do
        declared = here.access.element.(link.to)
        {if(declared, do: Flow.calls_to(here.analysis, declared.key), else: []), false}
      else
        use_nodes(link, here)
      end

    {items, ctx} = step_items(steps, inner, here, ctx)
    {placed(items, nodes, whole?, rank, here), ctx}
  end

  defp placed(items, nodes, whole?, rank, here) do
    dependence = if whole?, do: [], else: Flow.dependence(here.analysis, nodes)
    pos = if whole?, do: -1, else: first(nodes)

    for {item, i} <- Enum.with_index(items),
        do: %{dependence: dependence, pos: pos, rank: {rank, i}, item: item}
  end

  # The items of steps at one place; `inner`: those for `:proceed`.
  defp step_items(steps, inner, here, ctx) do
    Enum.flat_map_reduce(steps, ctx, fn {link, target, possible, inside}, ctx ->
      {inside, ctx} =
        if inside == :proceed, do: {inner, ctx}, else: step_items(inside, [], here, ctx)

      if contract?(target),
        do: effect(link, here, target, possible, ctx),
        else: call(here, link, target, possible, inside, ctx)
    end)
  end

  defp call(here, link, target, possible, inside, ctx) do
    hit_self = target?(target, ctx)
    # What the code intercepts runs as surely as outside of it.
    inside = Enum.map(inside, &Map.put(&1, :inside, true))

    chosen? = Steps.chosen?(link)
    ctx = if chosen?, do: put_in(ctx.choosing[link.from], true), else: ctx

    {items, ctx} =
      if chosen? and not start?(here.stack),
        do: {inside, ctx},
        else: items_now(target, link, inside, here, ctx)

    if items == [] and not hit_self do
      {[], ctx}
    else
      item = %{
        kind: :call,
        link: link,
        element: target,
        possible: possible,
        items: items,
        unknown: false,
        hit: hit_self or hit?(items)
      }

      {[item], grow(ctx, 1)}
    end
  end

  # Whether the path comes to the method on top of the `stack` from no method that calls it.
  defp start?([_method]), do: true
  defp start?([_method, below | _]), do: is_tuple(below)

  # Only what may lead to the target is built at once: of the rest, a path
  # shows what comes before the target (`settle/2`).
  defp items_now(target, link, inside, here, ctx) do
    away = if not ctx.all, do: ctx.away.(target.id)

    cond do
      away < here.left or any_hit?(inside) -> items_of(target, link, inside, here, ctx)
      inside == [] and Ways.quiet?(ctx.index, target.id, here.left - 1) -> {[], ctx}
      ctx.all -> items_of(target, link, inside, here, ctx)
      true -> {{:later, &items_of(target, link, inside, here, &1)}, ctx}
    end
  end

  defp items_of(%{id: id} = target, link, inner, here, ctx) do
    # Behind a contract, a link says in which application its receiver is.
    home =
      if here.method,
        do: SdmapReach.called(link, here.home),
        else: here.access.behind.(link, here.home)

    if id in here.stack,
      do: {inner, ctx},
      else: method_items(target, inner, home, here.access, here.left - 1, [id | here.stack], ctx)
  end

  defp effect(link, here, contract, possible, ctx) do
    stack = [{:contract, contract.id} | here.stack]

    {receivers, ctx} =
      cond do
        link.type not in @receiving or here.left <= 1 or hd(stack) in here.stack ->
          {[], ctx}

        ctx.all or leads?(contract, here, ctx) ->
          handlers(contract, here.home, here.access, here.left - 1, stack, ctx)

        true ->
          {{:later, &handlers(contract, here.home, here.access, here.left - 1, stack, &1)}, ctx}
      end

    item = %{
      kind: :effect,
      link: link,
      via: here.method,
      element: contract,
      possible: possible,
      receivers: receivers,
      unknown: false,
      hit: target?(contract, ctx) or hit?(receivers)
    }

    {[item], grow(ctx, 1)}
  end

  defp leads?(contract, here, ctx) do
    not here.access.ends?.(contract) and
      Enum.any?(started(contract, here.access), fn {id, 1} -> ctx.away.(id) < here.left - 1 end)
  end

  # The nodes of a use: the calls that make it. Reading or writing without
  # such belongs to the method as a whole (a repository method and its
  # table), so it happens when the method runs. Where the method goes on to
  # what it intercepts, it uses nothing itself.
  defp use_nodes(%{type: "intercepts", attributes: %{"at" => []}}, _here), do: {[], true}
  defp use_nodes(%{type: "intercepts", attributes: %{"at" => node}}, _here), do: {[node], false}

  defp use_nodes(link, here) do
    at = SdmapReach.Order.proceeds(here.method.attributes)
    nodes = here.analysis |> Flow.uses(link) |> Enum.concat() |> Enum.sort()
    nodes = if nodes == [at], do: nodes, else: nodes -- [at]

    {nodes, nodes == [] and link.type in ["reads", "writes"]}
  end

  defp first([]), do: nil
  defp first([n | _]), do: n

  ## Arranging events under decisions

  defp pos(nil), do: 1_000_000
  defp pos(n), do: n

  defp tail(events), do: Enum.map(events, &%{&1 | dependence: tl(&1.dependence)})

  # `events` are those that depend on `d`.
  defp decision_items(d, events, method, analysis) do
    info = Flow.decision(analysis, d)
    by_guard = Enum.group_by(events, fn %{dependence: [{_, guard} | _]} -> guard end)

    branches =
      for guard <- info.guards do
        items = by_guard |> Map.get(guard, []) |> tail() |> arrange(method, analysis)

        %{guard: guard, items: items, ends: info.ends[guard]}
      end

    fields = %{
      method: method,
      node: d,
      condition: info.condition,
      computed: info.computed,
      line: info.line
    }

    cond do
      Enum.all?(branches, &(&1.items == [])) ->
        []

      info.loop != nil ->
        body = for b <- branches, b.guard in info.loop, item <- b.items, do: item
        exits = for b <- branches, b.guard not in info.loop, item <- b.items, do: item
        loop = Map.merge(fields, %{kind: :loop, stay: info.loop, body: body, hit: any_hit?(body)})
        if body == [], do: exits, else: [loop | exits]

      true ->
        [
          Map.merge(fields, %{
            kind: :decision,
            branches: branches,
            hit: Enum.any?(branches, &any_hit?(&1.items))
          })
        ]
    end
  end

  defp arrange(events, method, analysis) do
    {plain, nested} = Enum.split_with(events, &(&1.dependence == []))

    by_head =
      Enum.group_by(nested, fn
        %{dependence: [{:catch, _} = caught | _]} -> caught
        %{dependence: [{:unless, _, _} = unless | _]} -> unless
        %{dependence: [{d, _} | _]} -> d
      end)

    placed =
      Enum.map(by_head, fn
        {{:catch, exception}, mine} ->
          items = mine |> tail() |> arrange(method, analysis)
          item = %{kind: :catch, exception: exception, items: items, hit: any_hit?(items)}
          {{2_000_000, 0, exception}, item}

        {{:unless, node, exceptions}, mine} ->
          items = mine |> tail() |> arrange(method, analysis)
          item = %{kind: :unless, exceptions: exceptions, items: items, hit: any_hit?(items)}
          {{node, 2, exceptions}, item}

        {d, mine} ->
          {{d, 1, 0}, decision_items(d, mine, method, analysis)}
      end)

    plain
    |> Enum.map(&{{pos(&1.pos), 0, &1.rank}, &1.item})
    |> Enum.concat(placed)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.flat_map(&List.wrap(elem(&1, 1)))
  end

  defp any_hit?(items), do: Enum.any?(items, & &1.hit)

  defp hit?({:later, _build}), do: false
  defp hit?(items), do: any_hit?(items)

  # The items with all that was left for later. Where that is nothing, the call
  # and the decisions round it are nothing either.
  defp settle(items, ctx) do
    Enum.flat_map_reduce(items, ctx, fn item, ctx ->
      {item, ctx} = settled(item, ctx)
      {List.wrap(item), ctx}
    end)
  end

  defp settled(%{kind: :effect, receivers: {:later, build}} = e, ctx) do
    {receivers, ctx} = all(build, ctx)
    {%{e | receivers: receivers}, ctx}
  end

  defp settled(%{kind: :effect} = e, ctx) do
    {receivers, ctx} = settle(e.receivers, ctx)
    {%{e | receivers: receivers}, ctx}
  end

  defp settled(%{kind: :handler, items: {:later, build}} = h, ctx) do
    {items, ctx} = all(build, ctx)
    {%{h | items: items}, ctx}
  end

  defp settled(%{kind: :handler} = h, ctx) do
    {items, ctx} = settle(h.items, ctx)
    {%{h | items: items}, ctx}
  end

  defp settled(%{kind: :call, items: {:later, build}} = c, ctx) do
    {items, ctx} = all(build, ctx)
    {if(items != [], do: %{c | items: items}), ctx}
  end

  defp settled(%{kind: kind} = c, ctx) when kind in [:call, :catch, :unless] do
    {items, ctx} = settle(c.items, ctx)
    {if(items != [], do: %{c | items: items}), ctx}
  end

  defp settled(%{kind: :decision} = d, ctx) do
    {branches, ctx} =
      Enum.map_reduce(d.branches, ctx, fn b, ctx ->
        {items, ctx} = settle(b.items, ctx)
        {%{b | items: items}, ctx}
      end)

    {if(Enum.any?(branches, &(&1.items != [])), do: %{d | branches: branches}), ctx}
  end

  defp settled(%{kind: :loop} = l, ctx) do
    {body, ctx} = settle(l.body, ctx)
    {if(body != [], do: %{l | body: body}), ctx}
  end

  defp settled(item, ctx), do: {item, ctx}

  defp all(build, ctx) do
    {items, built} = build.(%{ctx | all: true})
    settle(items, %{built | all: ctx.all})
  end

  ## Paths

  # The path through `items` to the first item that holds the target, or
  # nil. `own`: the items are of the method the path goes on in, so an
  # early return blocks it; `loop`: inside a loop; `possible`: in code that
  # only may run, `around`: that was so for the code round the call they
  # are in, and is for what it intercepts (`inside`); `among` and `beside`:
  # the same for code whose order is not known (`Aspects.among/1`).
  defp prune(items, opts, ctx) do
    case Enum.split_while(items, &(not &1.hit)) do
      {_, []} ->
        {nil, ctx}

      {before, [hit | _]} ->
        {before, ctx} = settle(before, ctx)
        {rest, ctx} = through(hit, opts, ctx)
        {way(before, opts) ++ rest, ctx}
    end
  end

  # Items on the way: effects and calls as they are (without what they
  # set off elsewhere), decisions with a branch that leaves the way as
  # `must`.
  defp way(items, opts) do
    Enum.flat_map(items, fn
      %{kind: :effect} = e ->
        [strip(e, opts)]

      %{kind: :call} = c ->
        way(c.items, %{within(opts, c) | own: false})

      %{kind: :decision} = d ->
        blocking =
          for b <- d.branches,
              b.ends == :throw or (b.ends == :return and opts.own),
              do: b

        open = d.branches -- blocking

        if blocking != [] and open != [] do
          [
            must(d, Enum.map(open, & &1.guard), blocking, [], opts)
            | way(Enum.flat_map(open, & &1.items), opts)
          ]
        else
          [Map.merge(d, %{optional: true, possible: opts.possible})]
        end

      %{kind: :loop} = l ->
        [%{l | body: way(l.body, %{opts | loop: true})}]

      %{kind: kind} = c when kind in [:catch, :unless] ->
        [%{c | items: way(c.items, opts)}]

      other ->
        [other]
    end)
  end

  defp through(%{kind: kind} = item, opts, ctx) when kind in [:effect, :call] do
    cond do
      target?(item.element, ctx) ->
        {[%{kind: :target, element: item.element, item: strip(item, opts)}], ctx}

      kind == :call ->
        item.items |> prune(%{within(opts, item) | own: true}, ctx) |> found()

      true ->
        {paths, ctx} =
          item.receivers
          |> Enum.filter(& &1.hit)
          |> Enum.map_reduce(ctx, fn h, ctx ->
            opts = %{within(opts, h) | own: true}
            {items, ctx} = through_handler(h, opts, ctx)
            {%{handler: strip(h, opts), items: items}, ctx}
          end)

        {[%{kind: :crossing, effect: strip(item, opts), paths: paths}], ctx}
    end
  end

  defp through(%{kind: :decision} = d, opts, ctx) do
    {hits, exits} = Enum.split_with(d.branches, &any_hit?(&1.items))

    {paths, ctx} =
      Enum.map_reduce(hits, ctx, fn b, ctx ->
        {items, ctx} = b.items |> prune(opts, ctx) |> found()
        {%{guard: b.guard, items: items}, ctx}
      end)

    {exits, ctx} =
      Enum.map_reduce(exits, ctx, fn b, ctx ->
        {items, ctx} = settle(b.items, ctx)
        {%{b | items: items}, ctx}
      end)

    {[must(d, Enum.map(hits, & &1.guard), exits, paths, opts)], ctx}
  end

  defp through(%{kind: :loop} = l, opts, ctx) do
    {body, ctx} = l.body |> prune(%{opts | loop: true}, ctx) |> found()
    {[Map.merge(l, %{body: body, inside: true})], ctx}
  end

  defp through(%{kind: kind} = c, opts, ctx) when kind in [:catch, :unless] do
    {items, ctx} = c.items |> prune(opts, ctx) |> found()
    {[%{c | items: items}], ctx}
  end

  defp must(d, guards, exits, paths, opts) do
    d
    |> Map.drop([:branches])
    |> Map.merge(%{kind: :must, guards: guards, exits: exits, paths: paths, every: opts.loop})
  end

  defp within(opts, item) do
    {around, beside} =
      if Map.get(item, :inside, false),
        do: {opts.around, opts.beside},
        else: {opts.possible, opts.among}

    %{
      opts
      | possible: around or item.possible,
        around: around,
        among: Aspects.among(item.link) || beside,
        beside: beside
    }
  end

  defp strip(%{kind: :effect} = e, opts),
    do: Map.merge(e, %{receivers: [], possible: e.possible or opts.possible, among: opts.among})

  defp strip(%{kind: kind} = c, _opts) when kind in [:call, :handler], do: %{c | items: []}

  defp target?(%Element{id: id}, ctx), do: MapSet.member?(ctx.targets, id)

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil
end
