# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Effects do
  @moduledoc """
  What methods cause outside the application, themselves and by all that they
  run, however far away.

  `leaving/3` finds the links by which code leaves the application, with the
  methods that do so. The reader says which effects each of these links has
  (such as the id of its contract), `numbered/1` gives each of them a place, and
  `reached/4` says which of them every method has:

      own = for {method, link} <- Effects.leaving(links, by_id), do: {method, link.to, link}
      %{own: own, all: all} = Effects.numbered(own)
      Effects.reached(own, links, by_id)

  A method has the effects of the methods it calls, directly or through
  others, also through dispatch, and of the code that runs with it without a
  call of its own (`t:follow/0`). It has an effect for sure where one way
  there only leads through what surely runs: a call that `SdmapReach.runs/1`
  and `SdmapReach.CallTargets.sure/3` say so of, and code that always runs
  there. An effect without such a way is only possible. One with such ways only
  through what the code runs under a condition (`conditional`, see
  `SdmapReach.Surely`) is conditional. And it happens `later`, beside the method, where
  each way that is as sure leads through something that the method, or one that it calls,
  starts and does not wait for (`SdmapReach.Concurrent.waits/1`).

  The calls form a graph that may have cycles: the effects are those of
  its strongly connected components, each computed once, after the
  components it calls (`SdmapReach.CalleesFirst`). That is linear in the
  calls. Sets of effects are `t:SdmapReach.Places.t/0`.
  """

  alias SdmapReach.{
    CalleesFirst,
    CallTargets,
    Concurrent,
    Dispatch,
    Entries,
    Origins,
    Places,
    Surely
  }

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index

  # Realization links by which code leaves the application: it calls,
  # sends, writes, or reads a dataset.
  @leaving ~w(requests publishes writes)

  @typedoc "An effect of a method itself by its place among all, with the link that has it."
  @type own :: {method :: String.t(), effect :: non_neg_integer(), Link.t()}

  @typedoc """
  The key of the effects of a method, or of a part of what it runs:

    * `{method, codes}`: a call of the method that `codes` intercept; they and
      the method itself, each with whether it runs
    * `{:ahead, method}`, `{:behind, method}`: what a method does before and
      after it goes on to what it intercepts
    * `{:own, method}`: a method without its `callbacks`, which `codes` can name
    * `{:reading, method}`: a method that writes, called in a transaction that
      only reads (`SdmapReach.unstored?/1`): its own writes to relational tables
      are only possible
  """
  @type key ::
          String.t()
          | {String.t() | {:reading, String.t()}, [code()]}
          | {:ahead | :behind | :reading, String.t()}
          | {:own, String.t() | {:reading, String.t()}}

  @typedoc "Code by its id, and whether it runs where it stands."
  @type code :: {String.t() | {:own, String.t()}, Index.runs()}

  @typedoc """
  The effects of a method: its direct ones, all of them, and which of these may
  not happen.
  """
  @type found :: {direct :: Places.t(), all :: Places.t(), unsure()}

  @typedoc "Whether an effect happens: always, as the code decides, or only possibly."
  @type happens :: :always | :conditional | :possible

  @doc "The surest of several `t:happens/0` of one effect."
  @spec surest([happens(), ...]) :: happens()
  def surest(several),
    do: Enum.find([:always, :conditional, :possible], &(&1 in several))

  @doc "The places of the effects `all` in order, with whether each happens."
  @spec with_happens(Places.t(), unsure()) :: [{non_neg_integer(), happens()}]
  def with_happens(all, {possible, conditional, _later}) do
    there = &(&1 |> Places.intersection(all) |> Places.to_list())
    marks = Map.new(there.(conditional), &{&1, :conditional})
    marks = for effect <- there.(possible), into: marks, do: {effect, :possible}
    for effect <- Places.to_list(all), do: {effect, Map.get(marks, effect, :always)}
  end

  @typedoc """
  The effects that are only possible, as the map does not tell whether they happen,
  those that the code decides about (conditional), and those of both and of the others
  that happen beside the method.
  """
  @type unsure :: {possible :: Places.t(), conditional :: Places.t(), later :: Places.t()}

  @typedoc """
  What to follow besides the links, each part optional:

    * `implementations`: see `SdmapReach.Dispatch.implementations/2`
    * `reached`: the methods that the places of a call reach (see
      `SdmapReach.Dispatch.reached/2`); of a call that it does not have, all
      the `implementations` count
    * `certain`: those that such a call reaches for sure (see
      `SdmapReach.Dispatch.certain/2`)
    * `conditional`: the links that a method follows only under a condition
      (`SdmapReach.CallTargets.conditional/1`)
    * `intercepted`: the code that a call which something intercepts runs, by the ids of
      the calling and the called method. The effects of the call are then
      under a key of its own
    * `callbacks`: other code that runs with a method, whatever sets the method
      off, each with the method and the link by which it runs: the access of
      the method itself, or the link of an interceptor
    * `steps`: the same for code that runs as if the method called it
    * `sides`: for methods that go on to what they intercept, on which sides of
      that place they follow a link; what runs by an interceptor's link is where
      the method accesses its data (`lifecycle`). Their effects are also apart, by side; a
      method that such a method calls and that goes on for it counts in the
      same way
  """
  @type follow :: %{
          optional(:implementations) => %{String.t() => [Element.t()]},
          optional(:reached) => %{{String.t(), String.t()} => [String.t()]},
          optional(:certain) => %{{String.t(), String.t()} => [String.t()]},
          optional(:conditional) => Surely.links(),
          optional(:intercepted) => (String.t(), String.t() -> [code()] | nil),
          optional(:callbacks) => [{String.t(), Link.t(), code()}],
          optional(:steps) => [{String.t(), Link.t(), code()}],
          optional(:sides) => %{String.t() => (Link.t() -> [:ahead | :behind])}
        }

  @doc """
  The links by which code leaves the application, each with the method that does
  so: those to the contracts it `requests`, `publishes` to or `writes`, and
  to the datasets it `reads`.

  Code that accesses data for some entities alone (`entities`) does so for the
  methods it runs for there: `runs_for` has these for each such code, with
  the entities of their access and whether it runs there; what it does where
  that is not always so has a link that says so (`runs`).
  """
  @spec leaving([Link.t()], %{String.t() => Element.t()}, %{
          String.t() => [{String.t(), [String.t()], Index.runs() | :conditional}]
        }) :: [{String.t(), Link.t()}]
  def leaving(links, by_id, runs_for \\ %{}) do
    for l <- links, leaves?(l, by_id), access <- accessing(l, runs_for), do: access
  end

  @doc "Whether code leaves the application by a link (see `leaving/3`)."
  @spec leaves?(Link.t(), %{String.t() => Element.t()}) :: boolean()
  def leaves?(%{type: type}, _by_id) when type in @leaving, do: true

  def leaves?(%{type: "reads", to: to}, by_id) do
    case by_id[to] do
      %{type: "dataset"} -> true
      nil -> true
      _ -> false
    end
  end

  def leaves?(_link, _by_id), do: false

  defp accessing(%{from: from, attributes: %{"entities" => scoped} = a} = link, runs_for) do
    run = &%{link | attributes: Map.put(a, "runs", Atom.to_string(&1))}

    for {method, entities, runs} <- Map.get(runs_for, from, []),
        Enum.any?(scoped, &(&1 in entities)),
        uniq: true,
        do: {method, if(runs == :always, do: link, else: run.(runs))}
  end

  defp accessing(%{from: from} = link, _runs_for), do: [{from, link}]

  @doc "Effects that are any terms by their places in `all`, which has them sorted."
  @spec numbered([{String.t(), term(), Link.t()}]) :: %{own: [own()], all: tuple()}
  def numbered(effects) do
    all = effects |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
    place = all |> Enum.with_index() |> Map.new()
    %{own: for({from, e, l} <- effects, do: {from, place[e], l}), all: List.to_tuple(all)}
  end

  @doc """
  The effects of the methods: `by_method` has them by the
  `t:key/0` (`t:found/0`); methods without any are left out. `entered`
  holds, for each method that runs for entries alone whose links name what they
  call (`SdmapReach.Entries.by_method/3`), what the methods behind it
  reach for them, and which of that may not happen: of those for which the names may
  change it. The others have what `by_method` says. `reading` has the calls,
  as calling and called method, with what these do under `{:reading, method}`.
  """
  @spec reached([own()], [Link.t()], %{String.t() => Element.t()}, follow()) :: %{
          by_method: %{key() => found()},
          entered: %{String.t() => %{key() => {Places.t(), unsure()}}},
          reading: MapSet.t({String.t(), String.t()})
        }
  def reached(own, links, by_id, follow \\ %{}),
    do: [own] |> reached_each(links, by_id, follow) |> hd()

  @doc """
  `reached/4` of each of several lists of effects, such as those that two
  outputs tell apart in different ways: what runs what is found once for all.
  `reading` is the same in each, with the calls that any of the lists has a
  write for.
  """
  @spec reached_each([[own()]], [Link.t()], %{String.t() => Element.t()}, follow()) :: [
          %{by_method: map(), entered: map(), reading: MapSet.t({String.t(), String.t()})}
        ]
  def reached_each(owns, links, by_id, follow) do
    implementations = Map.get(follow, :implementations, %{})
    sides = sides(links, Map.get(follow, :sides, %{}))
    losable? = &SdmapReach.losable?(&1, by_id[&1.to])
    calls_reading = reading(owns, losable?, links, by_id, follow)
    reading = MapSet.new(calls_reading, &elem(&1, 1))
    read = &if(&1 in reading, do: [{:reading, &1}], else: [])
    at = &(sides.(&1, &2) ++ read.(&1))
    grade = grade(Map.get(follow, :conditional, %{}))
    callbacks = run(Map.get(follow, :callbacks, []), at, losable?, grade)

    beside =
      callbacks ++ run(Map.get(follow, :steps, []), at, losable?, grade) ++ provided(by_id, links)

    waiting = waiting(by_id)

    # Only the calls of methods that may reach one with effects matter.
    calls =
      links
      |> targets(by_id, follow)
      |> leading(beside, owns)
      |> calls(at, reading, grade, Map.get(follow, :sides, %{}))

    waits = waits(calls, waiting, by_id)
    edges = calls |> through(grade) |> Enum.concat(beside)

    with_own = with_own(edges)
    directs = for own <- owns, do: own |> direct(at) |> with_own.()

    # Only the methods that reach one with effects matter.
    callers = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))
    relevant = Origins.leading(Enum.flat_map(directs, &Map.keys/1), callers)
    edges = for {f, t, _} = e <- edges, is_map_key(relevant, f), is_map_key(relevant, t), do: e

    stored = &if(losable?.(&2), do: sides.(&1, &2), else: at.(&1, &2))

    # What surely has the effect, and what has it on every way through the code.
    sure_directs =
      graded(owns, [:always, :conditional], grade, &(&1 |> direct(stored) |> with_own.()))

    always_directs = graded(owns, [:always], grade, &(&1 |> direct(stored) |> with_own.()))

    beside? = &(Concurrent.waits(waiting.(elem(&1, 2))) == false)
    at_once = Enum.map(owns, &Enum.reject(&1, beside?))

    next = next(edges)
    sure_next = next(for {_, _, grade} = e when grade != :possible <- edges, do: e)
    always_next = next(for {_, _, :always} = e <- edges, do: e)
    always = Enum.group_by(callbacks, &elem(&1, 0), &elem(&1, 1))
    serving = Entries.by_method(links, by_id, implementations)
    one = one_named(serving, links, grade, follow)

    now =
      for {grades, direct_at} <- [
            {[:always, :conditional, :possible], at},
            {[:always, :conditional], stored},
            {[:always], stored}
          ],
          do: graded(at_once, grades, grade, &(&1 |> direct(direct_at) |> with_own.()))

    [now, sure_now, always_now] = now

    {ways, later} =
      behind(
        [
          %{kind: nil, next: next, directs: directs, now: now},
          %{kind: :sure, next: sure_next, directs: sure_directs, now: sure_now},
          %{kind: :always, next: always_next, directs: always_directs, now: always_now}
        ],
        waits
      )

    # Where nothing leads to a call that serves entries alone, they change nothing.
    open = Map.take(next, Map.keys(open(Map.values(serving), next, callers)))

    entered =
      for {method, graph} <- serving |> by_way_of(edges) |> Entries.behind(open, always) do
        graph = Map.take(graph, Map.keys(open([serving[method]], graph, callers(graph))))
        {method, entered(graph, one[method], waits, ways)}
      end

    [directs | Enum.map(ways, & &1.found)]
    |> Enum.concat([later])
    |> Enum.zip()
    |> Enum.with_index(fn {direct, found, sure, always, later}, i ->
      %{
        by_method: by_method(direct, found, {sure, always, later}),
        entered: Map.new(entered, fn {method, each} -> {method, Enum.at(each, i)} end),
        reading: calls_reading
      }
    end)
  end

  # The nodes of a graph that lead to one of a method that `named` has calls of.
  defp open(named, graph, callers) do
    named = for calls <- named, {from, _to} <- calls, into: %{}, do: {from, true}
    nodes = if named == %{}, do: [], else: Map.keys(graph)
    at = for node <- nodes, is_map_key(named, called(node)), do: node
    Origins.leading(Map.keys(named) ++ at, callers)
  end

  defp graded(owns, grades, grade, direct) do
    for own <- owns,
        do: own |> Enum.filter(fn {_, _, link} -> grade.(link) in grades end) |> direct.()
  end

  defp by_method(direct, found, unsure) do
    Map.new(found, fn {id, all} ->
      {id, {Places.intersection(direct_of(direct, id), all), all, unsure(all, unsure, id)}}
    end)
  end

  # The `ways` (at all, for sure and always), each a graph with what the nodes do
  # themselves, at all and at once, of each list of effects, with what each node has on it
  # (`found`), and has where everything is waited for (`at_once`); and what the nodes have
  # only `later`.
  defp behind(ways, waits) do
    ways = for way <- ways, do: Map.put(way, :found, closures(way.next, way.directs))
    ids = late(hd(ways), waits)
    with_at_once(ways, ids, waits, for(%{found: found} <- ways, do: {found, ids}))
  end

  # `beyond` has for each of the `ways` what the nodes have that are not in `ids`, and
  # which of those, and of `ids`, have it apart where the caller waits.
  defp with_at_once(ways, ids, waits, beyond) do
    ways =
      for {way, beyond} <- Enum.zip(ways, beyond),
          do: Map.put(way, :at_once, at_once(ids, way, waits, beyond))

    found = Enum.map(ways, & &1.found)

    {ways,
     Enum.zip_with(found ++ Enum.map(ways, & &1.at_once), &later_of(ids, Enum.split(&1, 3)))}
  end

  # A link with whether its method waits for what it starts beside itself there.
  defp waiting(by_id) do
    parallel = by_id |> Map.values() |> Concurrent.all()
    &Concurrent.waiting(&1, get_in(by_id, [&1.to, Access.key(:key)]), parallel[&1.from])
  end

  # The nodes that lead to something that nobody waits for.
  defp late(%{next: next, directs: directs, now: now}, waits) do
    late = for {from, to} <- waits, {_target, false} <- to, is_map_key(next, from), do: from

    late =
      for {all, now} <- Enum.zip(directs, now),
          all != now,
          {id, places} <- all,
          now[id] != places,
          reduce: late,
          do: (late -> [id | late])

    callers = if late == [], do: %{}, else: callers(next)
    Origins.leading(late, callers)
  end

  defp callers(next) do
    for({from, to} <- next, t <- to, do: {t, from})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # What each of the nodes `ids` has only through something that nobody waits for, on the
  # ways that are as sure as it gets: what these have less what those of them have on
  # which everything is waited for.
  defp later_of(ids, {found, at_once}) do
    for {id, true} <- ids,
        have = &Map.get(&1, id, []),
        late = only_late(Enum.map(found, have), Enum.map(at_once, have)),
        late != [],
        into: %{},
        do: {id, late}
  end

  defp only_late([all, sure, always], [now, sure_now, always_now]) do
    always
    |> Places.difference(always_now)
    |> Places.union(sure |> Places.difference(always) |> Places.difference(sure_now))
    |> Places.union(all |> Places.difference(sure) |> Places.difference(now))
  end

  # What the nodes `ids` have on the ways on which everything is waited for; `beyond` has
  # all that the others have. A node whose caller waits for what it starts
  # (`"started"`) counts `apart` as `{:waited, id}`, as in `SdmapReach.Concurrent.along/2`.
  defp at_once(ids, _way, _waits, {beyond, _apart}) when ids == %{}, do: beyond

  defp at_once(ids, %{next: next, directs: directs, now: now}, waits, {beyond, apart}) do
    waited = &if(is_map_key(apart, &1), do: {:waited, &1}, else: &1)

    steps =
      for {id, true} <- ids, waited? <- [false, true], into: %{} do
        marks = Map.get(waits, id, %{})
        to = for to <- Map.get(next, id, []), do: step(to, marks[to], waited?, waited)
        {if(waited?, do: {:waited, id}, else: id), List.flatten(to)}
      end

    of_ids = &for({id, true} <- ids, places = &1[id], do: {&2.(id), places})

    sets =
      for {direct, now, beyond} <- Enum.zip([directs, now, beyond]) do
        beyond
        |> Map.reject(fn {id, _places} -> is_map_key(ids, id) end)
        |> Map.merge(Map.new(of_ids.(direct, waited) ++ of_ids.(now, & &1)))
      end

    closures(steps, sets)
  end

  defp step(_to, false, false, _waited), do: []
  defp step(to, "started", _waited?, waited), do: waited.(to)
  defp step(to, nil, true, waited), do: waited.(to)
  defp step(to, _waits, _waited?, _waited), do: to

  # What the methods behind one that runs for entries alone reach for them, of each of the
  # lists of effects: those of the `graph`, which may reach something else for the entries
  # than at all. What they lead to beyond it reaches the same. `named` are the calls whose
  # target the entries name.
  defp entered(graph, named, waits, ways) do
    ids = Map.new(graph, fn {id, _to} -> {id, true} end)
    beyond = for {_id, to} <- graph, id <- to, not is_map_key(ids, id), uniq: true, do: id
    both = beyond ++ Enum.map(beyond, &{:waited, &1})

    solved =
      for way <- ways do
        next = surely(graph, way, named)
        sets = for {own, far} <- Enum.zip(way.directs, way.found), do: near(own, ids, far, beyond)
        Map.merge(way, %{next: next, found: closures(next, sets)})
      end

    at_once = for way <- ways, do: Enum.map(way.at_once, &Map.take(&1, both))

    apart =
      for id <- beyond, Enum.any?(at_once, &has?(&1, {:waited, id})), into: ids, do: {id, true}

    {[%{found: found}, %{found: sure}, %{found: always}], later} =
      with_at_once(solved, ids, waits, Enum.map(at_once, &{&1, apart}))

    for {found, sure, always, later} <- Enum.zip([found, sure, always, later]) do
      Map.new(ids, fn {id, true} ->
        all = Map.get(found, id, [])
        {id, {all, unsure(all, {sure, always, later}, id)}}
      end)
    end
  end

  defp has?(each, id), do: Enum.any?(each, &is_map_key(&1, id))

  defp near(own, ids, far, beyond),
    do: Map.merge(Map.take(own, Map.keys(ids)), Map.take(far, beyond))

  defp surely(graph, %{kind: nil}, _named), do: graph

  defp surely(graph, %{next: next, kind: kind}, named) do
    Map.new(graph, fn {id, to} ->
      known = MapSet.new(Map.get(next, id, []))

      {id, Enum.filter(to, &(&1 in known or named[{called(id), called(&1)}] in named_as(kind)))}
    end)
  end

  defp named_as(:sure), do: [:always, :conditional]
  defp named_as(:always), do: [:always]

  defp unsure(all, {sure, always, later}, id) do
    sure = Map.get(sure, id, [])

    {Places.difference(all, sure), Places.difference(sure, Map.get(always, id, [])),
     Map.get(later, id, [])}
  end

  # Whether what a link leads to always runs with its method.
  defp grade(conditional) do
    fn link ->
      cond do
        SdmapReach.runs(link) != :always -> :possible
        link.attributes["runs"] == "conditional" -> :conditional
        Surely.conditional?(conditional, link) -> :conditional
        true -> :always
      end
    end
  end

  defp next(edges) do
    edges
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {f, ts} -> {f, ts |> Enum.uniq() |> Enum.sort()} end)
  end

  # For each method that runs for entries alone, the calls whose one target these
  # name (`SdmapReach.CallTargets.sure/3`).
  defp one_named(serving, _links, _grade, _follow) when serving == %{}, do: %{}

  defp one_named(serving, links, grade, follow) do
    reached = Map.get(follow, :reached, %{})

    calls =
      for(
        %{type: "calls", from: f, to: t} = l <- links,
        SdmapReach.runs(l) == :always,
        do: {f, {reached[{f, t}], grade.(l)}}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Map.new(serving, fn {method, named} ->
      one =
        for {from, ids} <- named,
            {reached, grade} <- Map.get(calls, from, []),
            to <- CallTargets.sure(reached, ids, nil),
            do: {{from, to}, grade}

      # Of two such calls, the one that always runs counts, which sorts first.
      {method, one |> Enum.sort(:desc) |> Map.new()}
    end)
  end

  @doc """
  The effects that a chain in an application does not have, for each
  application that shares code with others, of each of several lists of
  effects.

  Code that several applications share is in the map once and has the
  effects of each of them. A chain is in one application (rule 9 of
  following a chain in the specification), so it leaves out the effects on
  the contracts that shared code uses for the others instead
  (`SdmapReach.others/2`), but not those that a contract of its own has too, such
  as a message both carry.
  """
  @spec elsewhere([[own()]], [Link.t()], %{String.t() => Element.t()}) ::
          [%{String.t() => Places.t()}]
  def elsewhere(owns, links, by_id) do
    case SdmapReach.homes(links, &by_id[&1]) do
      [] ->
        Enum.map(owns, fn _own -> %{} end)

      homes ->
        uses = SdmapReach.uses(for l <- links, target = by_id[l.to], do: {l, target})
        Enum.map(owns, &elsewhere(&1, uses, by_id, homes))
    end
  end

  defp elsewhere(own, uses, by_id, homes) do
    {there, here} =
      for {_from, e, l} <- own,
          %Element{source: source} = contract <- [by_id[l.to]],
          source in homes,
          reduce: {%{}, %{}} do
        {there, here} ->
          others = SdmapReach.others(uses[l.from], contract)
          {Enum.reduce(others, there, &placed(&2, &1, e)), placed(here, source, e)}
      end

    Map.new(there, fn {home, effects} ->
      {home, Places.difference(effects, Map.get(here, home, []))}
    end)
  end

  defp placed(by_home, home, e) do
    set = Places.new([e])
    Map.update(by_home, home, set, &Places.union(&1, set))
  end

  # What a call that something intercepts does directly is what the called
  # method does.
  defp direct_of(direct, {id, codes}) when is_list(codes), do: Map.get(direct, id, [])
  defp direct_of(direct, id), do: Map.get(direct, id, [])

  # On which sides of the place where a method goes on to what it
  # intercepts it follows a link, as the keys of its effects there; a
  # callback runs where the method accesses its data.
  defp sides(links, goes_on) do
    accesses =
      for %{from: from, attributes: %{"lifecycle" => _}} = l <- links,
          sides = goes_on[from],
          side <- sides.(l),
          uniq: true,
          do: {from, side}

    accesses = Enum.group_by(accesses, &elem(&1, 0), fn {from, side} -> {side, from} end)

    fn
      from, %{from: from} = link when is_map_key(goes_on, from) ->
        for side <- goes_on[from].(link), do: {side, from}

      from, _link ->
        Map.get(accesses, from, [])
    end
  end

  # What a called method does itself, without what else runs with it.
  defp with_own(edges) do
    own = for {_, {:own, id} = to, _} <- edges, uniq: true, do: {to, id}
    fn direct -> for({to, id} <- own, e = direct[id], into: direct, do: {to, e}) end
  end

  # What each method does itself, also on each side.
  defp direct(own, at) do
    own
    |> Enum.flat_map(fn {from, e, l} -> for key <- [from | at.(from, l)], do: {key, e} end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, effects} -> {key, Places.new(effects)} end)
  end

  # The calls in a transaction that only reads that lead to a method whose writes it may lose.
  defp reading(owns, losable?, links, by_id, follow) do
    writing =
      for own <- owns, {from, _, link} <- own, losable?.(link), into: MapSet.new(), do: from

    for %{type: "calls"} = l <- links,
        SdmapReach.unstored?(l),
        {to, _sure?} <- followed(l, by_id, follow),
        to in writing,
        into: MapSet.new(),
        do: {l.from, to}
  end

  # The methods that each call leads to, each with whether the call surely runs it and
  # what intercepts it there.
  defp targets(links, by_id, follow) do
    intercepted = Map.get(follow, :intercepted, fn _from, _to -> nil end)

    for %{type: "calls"} = l <- links, not SdmapReach.unused?(l) do
      {l,
       for {to, sure?} <- followed(l, by_id, follow) do
         {to, sure?, intercepted.(l.from, method(to)) || []}
       end}
    end
  end

  # The calls of the methods from which calls, and the edges `beside` them, lead to one of
  # the effects, whatever it takes to get there.
  defp leading(calls, beside, owns) do
    called =
      for {l, targets} <- calls,
          {to, _sure?, codes} <- targets,
          id <- [method(to) | Enum.map(codes, &method(elem(&1, 0)))],
          do: {id, l.from}

    callers =
      for({from, to, _grade} <- beside, do: {method(to), method(from)})
      |> Enum.concat(called)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    lead = for(own <- owns, {from, _, _} <- own, do: from) |> Origins.leading(callers)
    Enum.filter(calls, fn {l, _targets} -> is_map_key(lead, l.from) end)
  end

  # The calls on each side they stand on, with whether they run the method (`grade/1`), the
  # link and the code that intercepts them.
  defp calls(calls, at, reading, grade, goes_on) do
    for {%{from: f} = l, targets} <- calls,
        keys = [f | at.(f, l)],
        {to, sure?, codes} <- targets,
        to = if(SdmapReach.unstored?(l) and to in reading, do: {:reading, to}, else: to),
        grade = if(sure?, do: grade.(l), else: :possible),
        key <- keys,
        to = going_on(key, to, goes_on),
        # What intercepts a method does so once, not on each of its sides.
        do: {key, to, grade, l, if(is_binary(called(to)), do: codes, else: [])}
  end

  defp followed(%{from: f, to: t} = link, by_id, follow) do
    reached = Map.get(follow, :reached, %{})[{f, t}]
    sure = CallTargets.sure(reached, nil, Map.get(follow, :certain, %{})[{f, t}])
    runs? = SdmapReach.runs(link) == :always

    # Of a method that a caller has chosen, only what runs round it counts here.
    methods = Enum.map(reached || [], &by_id[&1])
    chosen = for to <- Dispatch.chosen(methods, t), do: {{:only, to}, false}

    for(
      to <- Dispatch.followed_in(link, reached, Map.get(follow, :implementations, %{}), by_id),
      do: {to, runs? and (to in sure or not Dispatch.one_of?(to, link, reached))}
    ) ++ chosen
  end

  # A method that goes on for the code that calls it has its own sides.
  defp going_on({side, _id}, to, goes_on) when is_map_key(goes_on, to), do: {side, to}
  defp going_on(_from, to, _goes_on), do: to

  # What each node says of the steps it makes (`t:SdmapReach.Concurrent.waits/0`), by node
  # and by where the step leads: what the link says, of several links what holds for any,
  # and false for a method that a framework calls in another thread.
  defp waits(passing, waiting, by_id) do
    said =
      for {from, to, _grade, l, codes} <- passing,
          do: {from, node(to, codes), Concurrent.waits(waiting.(l))}

    some = for {from, _to, waits} <- said, waits != nil, into: MapSet.new(), do: from

    async =
      for {_from, to, _grade, _l, [_ | _] = codes} <- passing,
          Enum.any?(codes, fn {id, _runs} -> Concurrent.async?(by_id[id]) end),
          uniq: true,
          into: %{},
          do: {{to, codes}, %{to => false, {:own, to} => false}}

    for({from, to, waits} <- said, from in some, do: {from, {to, waits}})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, to} ->
      {from,
       to
       |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
       |> Map.new(fn {to, each} ->
         {to, Concurrent.soonest(each)}
       end)}
    end)
    |> Map.merge(async)
  end

  # The calls, each that something intercepts by way of a node of its own,
  # shared by the calls that pass the same.
  defp through(passing, grade) do
    running = for {_from, to, _grade, _l, [_ | _] = codes} <- passing, uniq: true, do: {to, codes}

    for({from, to, grade, _l, codes} <- passing, do: {from, node(to, codes), grade}) ++
      for(
        {to, codes} = call <- Enum.sort(running),
        {id, runs} <- codes,
        do: {call, itself(id, to), if(runs == :always, do: :always, else: :possible)}
      ) ++
      whichever(passing, grade)
  end

  defp node(to, []), do: to
  defp node(to, codes), do: {to, codes}

  # What surely intercepts each of the methods that a call may run, runs whichever
  # of them does.
  defp whichever(passing, grade) do
    several = for {_, _, :possible, _, [_ | _]} = call <- passing, do: at_call(call)
    several = MapSet.new(several)

    for(call <- passing, at_call(call) in several, do: call)
    |> Enum.group_by(&at_call/1)
    |> Enum.filter(fn {{_from, link}, _targets} -> SdmapReach.runs(link) == :always end)
    |> Enum.flat_map(fn {{from, link}, targets} ->
      each = targets |> Enum.map(&intercepting/1) |> :ordsets.intersection()
      Enum.map(each, &{from, &1, grade.(link)})
    end)
  end

  defp at_call({from, _to, _grade, link, _codes}), do: {from, link}

  defp intercepting({_from, to, _grade, _link, codes}),
    do: :ordsets.from_list(for {id, :always} <- codes, id not in own(called(to)), do: id)

  defp own(method), do: [method, {:own, method}]

  # What `codes` name at a call that leads `to` the method, as it runs there.
  defp itself(code, to) do
    method = called(to)

    case code do
      ^method -> to
      {:own, ^method} -> {:own, to}
      code -> code
    end
  end

  # The method that a node stands for.
  defp method({to, codes}) when is_list(codes), do: method(to)
  defp method({_kind, id}), do: id
  defp method(id), do: id

  # The method that a call leads to, by way of what intercepts it or not, in any
  # transaction.
  defp called({to, codes}) when is_list(codes), do: called(to)
  defp called({kind, id}) when kind in [:reading, :only], do: id
  defp called(id), do: id

  # A method runs the code at its links as if it called it, that at a write that a
  # transaction which only reads may lose only possibly there.
  defp run(codes, at, losable?, grade) do
    for {from, link, {code, runs}} <- codes,
        key <- [from | at.(from, link)],
        uniq: true,
        do:
          {key, code,
           if(runs == :always and not (reading?(key) and losable?.(link)),
             do: at_link(grade.(link)),
             else: :possible
           )}
  end

  # `runs` has said already whether what the link leads to happens.
  defp at_link(:conditional), do: :conditional
  defp at_link(_grade), do: :always

  defp reading?(key), do: match?({:reading, _}, key)

  # An interceptor of a framework runs what intercepts it, as if it called it.
  defp provided(by_id, links) do
    at =
      for(%{type: "intercepts", to: to} = l <- links, Aspect.provided?(by_id[to]), do: l)
      |> Enum.group_by(& &1.to)

    for {to, links} <- Enum.sort(at),
        {%{from: code}, runs} <- links |> Index.runs() |> elem(0),
        is_map_key(by_id, code),
        do: {to, code, if(runs == :always, do: :always, else: :possible)}
  end

  # The calls of the entries, also by way of the nodes that stand for calls
  # that something intercepts, or in a transaction that only reads.
  defp by_way_of(serving, edges) do
    nodes =
      for {_from, node, _grade} <- edges,
          id = called(node),
          id != node,
          uniq: true,
          do: {id, node}

    nodes = Enum.group_by(nodes, &elem(&1, 0), &elem(&1, 1))
    with_nodes = fn ids -> ids ++ Enum.flat_map(ids, &Map.get(nodes, &1, [])) end

    Map.new(serving, fn {method, calls} ->
      {method, Map.new(calls, fn {from, ids} -> {from, with_nodes.(ids)} end)}
    end)
  end

  # For each map of sets, the union of those of the nodes that each node leads to,
  # itself included. Nodes whose union is empty are left out.
  defp closures(next, several) do
    from = [next | several] |> Enum.flat_map(&Map.keys/1) |> Enum.uniq() |> Enum.sort()
    groups = CalleesFirst.order(from, next)

    for sets <- several do
      for {group, _circle?} <- groups, reduce: %{} do
        found -> together(group, next, sets, found)
      end
    end
  end

  defp together(group, next, sets, found) do
    own = for id <- group, reduce: [], do: (all -> Places.union(all, Map.get(sets, id, [])))

    all =
      for id <- group,
          to <- Map.get(next, id, []),
          reduce: own,
          do: (all -> Places.union(all, Map.get(found, to, [])))

    if all == [], do: found, else: Enum.reduce(group, found, &Map.put(&2, &1, all))
  end
end
