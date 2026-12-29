# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Effects do
  @moduledoc """
  What methods cause outside the application, themselves and by all that they
  run, however far away.

  `leaving/3` finds the links by which code leaves the application, with the
  methods that do so. The reader says which effects each of these links has
  (the id of its contract, a number, any term), and `reached/4` gives
  those of every method:

      own = for {method, link} <- Effects.leaving(links, by_id), do: {method, link.to, link}
      Effects.reached(own, links, by_id)

  A method has the effects of the methods it calls, directly or through
  others, also through dispatch, and of the code that runs with it without a
  call of its own (`t:follow/0`).

  The calls form a graph that may have cycles: the effects are those of
  its strongly connected components, each computed once, after the
  components it calls (`SdmapReach.CalleesFirst`). That is linear in the
  calls. A set is a sorted list, so that it takes as much room as it has
  members, however many there are in all.
  """

  alias SdmapReach.{CalleesFirst, Dispatch, Entries, Origins}
  alias SdmapSdk.{Aspect, Element, Link}

  # Realization links by which code leaves the application: it calls,
  # sends, writes, or reads a dataset.
  @leaving ~w(requests publishes writes)

  @typedoc "An effect of a method itself, with the link that has it."
  @type own :: {method :: String.t(), effect :: term(), Link.t()}

  @typedoc """
  The key of the effects of a method, or of a part of what it runs:

    * `{method, codes}`: a call of the method that `codes` intercept
    * `{:ahead, method}`, `{:behind, method}`: what a method does before and
      after it goes on to what it intercepts
  """
  @type key :: String.t() | {String.t(), [String.t()]} | {:ahead | :behind, String.t()}

  @typedoc """
  What to follow besides the links, each part optional:

    * `implementations`: see `SdmapReach.Dispatch.implementations/2`
    * `reached`: the methods that the places of a call reach (see
      `SdmapReach.Dispatch.reached/2`); of a call that it does not have, all
      the `implementations` count
    * `intercepted`: the ids of the code that intercepts a call, by those of
      the calling and the called method. The effects of the call are then
      under a key of its own
    * `callbacks`: other code that runs with a method, whatever sets the method
      off, each with the method and the link by which it runs: one of the
      method itself, or that of an interceptor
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
          optional(:intercepted) => (String.t(), String.t() -> [String.t()] | nil),
          optional(:callbacks) => [{String.t(), Link.t(), code :: String.t()}],
          optional(:steps) => [{String.t(), Link.t(), code :: String.t()}],
          optional(:sides) => %{String.t() => (Link.t() -> [:ahead | :behind])}
        }

  @doc """
  The links by which code leaves the application, each with the method that does
  so: those to the contracts it `requests`, `publishes` to or `writes`, and
  to the datasets it `reads`.

  Code that accesses data for some entities alone (`entities`) does so for the
  methods it runs for there: `runs_for` has these for each such code, with
  the entities of their access.
  """
  @spec leaving([Link.t()], %{String.t() => Element.t()}, %{
          String.t() => [{String.t(), [String.t()]}]
        }) :: [{String.t(), Link.t()}]
  def leaving(links, by_id, runs_for \\ %{}) do
    for l <- links, leaves?(l, by_id), from <- accessing(l, runs_for), do: {from, l}
  end

  defp leaves?(%{type: type}, _by_id) when type in @leaving, do: true

  defp leaves?(%{type: "reads", to: to}, by_id) do
    case by_id[to] do
      %{type: "dataset"} -> true
      nil -> true
      _ -> false
    end
  end

  defp leaves?(_link, _by_id), do: false

  defp accessing(%{from: from, attributes: %{"entities" => scoped}}, runs_for) do
    for {method, entities} <- Map.get(runs_for, from, []),
        Enum.any?(scoped, &(&1 in entities)),
        uniq: true,
        do: method
  end

  defp accessing(%{from: from}, _runs_for), do: [from]

  @doc """
  The effects of the methods, each sorted: `by_method` has the direct ones and
  all of them, by the `t:key/0`; methods without any are left out. `entered`
  holds, for each method that runs for entries alone whose links name what they
  call (`SdmapReach.Entries.by_method/3`), what each method behind it
  reaches for them.
  """
  @spec reached([own()], [Link.t()], %{String.t() => Element.t()}, follow()) :: %{
          by_method: %{key() => {direct :: [term()], all :: [term(), ...]}},
          entered: %{String.t() => %{key() => [term()]}}
        }
  def reached(own, links, by_id, follow \\ %{})

  def reached([], _links, _by_id, _follow), do: %{by_method: %{}, entered: %{}}

  def reached(own, links, by_id, follow) do
    implementations = Map.get(follow, :implementations, %{})
    goes_on = Map.get(follow, :sides, %{})
    at = sides(links, goes_on)
    direct = direct(own, at)
    callbacks = run(Map.get(follow, :callbacks, []), at)

    edges =
      links
      |> calls(by_id, implementations, Map.get(follow, :reached, %{}), at, goes_on)
      |> through(Map.get(follow, :intercepted, fn _from, _to -> nil end))
      |> Enum.concat(callbacks)
      |> Enum.concat(run(Map.get(follow, :steps, []), at))
      |> Enum.concat(provided(by_id, links))

    # Only the methods that reach one with effects matter.
    callers = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))
    relevant = Origins.leading(Map.keys(direct), callers)

    next =
      for({f, t} <- edges, is_map_key(relevant, f) and is_map_key(relevant, t), do: {f, t})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {f, ts} -> {f, ts |> Enum.uniq() |> Enum.sort()} end)

    always = Enum.group_by(callbacks, &elem(&1, 0), &elem(&1, 1))
    serving = links |> Entries.by_method(by_id, implementations) |> by_way_of(edges)

    entered =
      for {method, graph} <- Entries.behind(serving, next, always), into: %{} do
        found = closure(graph, Map.take(direct, Map.keys(graph)))
        {method, Map.new(graph, fn {id, _to} -> {id, Map.get(found, id, [])} end)}
      end

    by_method =
      Map.new(closure(next, direct), fn {id, all} ->
        {id, {:ordsets.intersection(direct_of(direct, id), all), all}}
      end)

    %{by_method: by_method, entered: entered}
  end

  @doc """
  The effects that a chain in an application does not have, for each
  application that shares code with others.

  Code that several applications share is in the map once and has the
  effects of each of them. A chain is in one application (rule 9 of
  following a chain in the specification), so it leaves out the effects on
  the contracts that shared code uses for the others instead
  (`SdmapReach.others/2`), but not those that a contract of its own has too, such
  as a message both carry.
  """
  @spec elsewhere([own()], [Link.t()], %{String.t() => Element.t()}) ::
          %{String.t() => MapSet.t()}
  def elsewhere(own, links, by_id) do
    case SdmapReach.homes(links, &by_id[&1]) do
      [] -> %{}
      homes -> elsewhere(own, links, by_id, homes)
    end
  end

  defp elsewhere(own, links, by_id, homes) do
    steps =
      for(l <- links, target = by_id[l.to], do: {l, target})
      |> Enum.group_by(fn {l, _target} -> l.from end)

    {there, here} =
      for {_from, e, l} <- own,
          %Element{source: source} = contract <- [by_id[l.to]],
          source in homes,
          reduce: {%{}, %{}} do
        {there, here} ->
          others = SdmapReach.others(steps[l.from], contract)
          {Enum.reduce(others, there, &placed(&2, &1, e)), placed(here, source, e)}
      end

    Map.new(there, fn {home, effects} ->
      {home, MapSet.difference(MapSet.new(effects), here |> Map.get(home, []) |> MapSet.new())}
    end)
  end

  defp placed(by_home, home, e), do: Map.update(by_home, home, [e], &[e | &1])

  # What a call that something intercepts does directly is what the called
  # method does.
  defp direct_of(direct, {id, running}) when is_list(running), do: Map.get(direct, id, [])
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

  # What each method does itself, also on each side.
  defp direct(own, at) do
    own
    |> Enum.flat_map(fn {from, e, l} -> for key <- [from | at.(from, l)], do: {key, e} end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, effects} -> {key, :ordsets.from_list(effects)} end)
  end

  # The methods each call leads to, on each side it stands on.
  defp calls(links, by_id, implementations, reached, at, goes_on) do
    for %{type: "calls", from: f, to: t} = l <- links,
        to <- Dispatch.followed_in(l, reached[{f, t}], implementations, by_id),
        key <- [f | at.(f, l)],
        do: {key, going_on(key, to, goes_on)}
  end

  # A method that goes on for the code that calls it has its own sides.
  defp going_on({side, _id}, to, goes_on) when is_map_key(goes_on, to), do: {side, to}
  defp going_on(_from, to, _goes_on), do: to

  # The calls, each that something intercepts by way of a node of its own,
  # shared by the calls that pass the same.
  defp through(calls, intercepted) do
    passing =
      for {from, to} <- calls,
          do: {from, to, if(is_binary(to), do: intercepted.(caller(from), to))}

    running = for {_from, to, [_ | _] = ids} <- passing, uniq: true, do: {to, ids}

    for({from, to, ids} <- passing, do: {from, if(ids in [nil, []], do: to, else: {to, ids})}) ++
      for({_to, ids} = call <- Enum.sort(running), id <- ids, do: {call, id})
  end

  defp caller({_side, id}), do: id
  defp caller(id), do: id

  # A method runs the code at its links as if it called it.
  defp run(codes, at) do
    for {from, link, code} <- codes, key <- [from | at.(from, link)], uniq: true, do: {key, code}
  end

  # An interceptor of a framework runs what intercepts it, as if it called it.
  defp provided(by_id, links) do
    for %{type: "intercepts", from: code, to: to} <- links,
        Aspect.provided?(by_id[to]),
        is_map_key(by_id, code),
        uniq: true,
        do: {to, code}
  end

  # The calls of the entries, also by way of the nodes that stand for calls
  # that something intercepts.
  defp by_way_of(serving, edges) do
    nodes =
      for {_from, {id, running} = node} when is_list(running) <- edges, uniq: true, do: {id, node}

    nodes = Enum.group_by(nodes, &elem(&1, 0), &elem(&1, 1))
    with_nodes = fn ids -> ids ++ Enum.flat_map(ids, &Map.get(nodes, &1, [])) end

    Map.new(serving, fn {method, calls} ->
      {method, Map.new(calls, fn {from, ids} -> {from, with_nodes.(ids)} end)}
    end)
  end

  # The union of the sets of the nodes that each node leads to, itself
  # included. Nodes whose union is empty are left out.
  defp closure(next, sets) do
    from = Enum.sort(Map.keys(Map.merge(next, sets)))

    for {group, _circle?} <- CalleesFirst.order(from, next), reduce: %{} do
      found -> together(group, next, sets, found)
    end
  end

  defp together(group, next, sets, found) do
    lead = for id <- group, to <- Map.get(next, id, []), do: Map.get(found, to, [])

    case :ordsets.union(Enum.map(group, &Map.get(sets, &1, [])) ++ lead) do
      [] -> found
      set -> Enum.reduce(group, found, &Map.put(&2, &1, set))
    end
  end
end
