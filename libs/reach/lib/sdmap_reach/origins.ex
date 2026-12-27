# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Origins do
  @moduledoc """
  From which entries methods are set off, and by which calls: for many
  methods at once, the nearest entries of each.

  One search serves all methods. It goes up in rounds: each method hands
  the entries that it finds first in a round on to the methods that it
  calls, once over each call. An entry that is among the nearest of a
  method is also among the nearest of the caller it comes through, so each
  method needs to keep only as many as an answer may hold, and what
  several methods share is found once. The work grows with the calls, not
  with the methods asked for times their callers.

  An entry may name the calls that serve it (`calls`, by method; see
  "Following a chain" in the specification): then it goes on from such a
  method only through the calls it names. Above such a method, entries that
  name different calls cannot stand in for each other, so each kind is
  kept apart there, up to a bound of its own (`waiting`).
  """

  @typedoc "The id of a method, or a key that leads on (see `SdmapReach.CallTargets.steps/4`)."
  @type node_id :: String.t() | tuple()

  # A node that stands for a method, not for what one of its calls may run.
  defguardp is_method(id) when not is_tuple(id) or elem(id, 0) == :outer

  @typedoc "What each node leads to (see `SdmapReach.CallTargets.steps/4`)."
  @type steps :: %{node_id() => [node_id()]}

  @typedoc "An entry, the method that serves it, and the calls that serve it, if it names them."
  @type entry :: %{
          entry: String.t(),
          method: String.t(),
          calls: %{String.t() => [String.t()]} | nil
        }

  @typedoc """
  How many `entries` an answer holds, how many calls up they may lie
  (`depth`), and how many entries a method keeps that name calls further
  down (`waiting`).
  """
  @type limits :: %{
          entries: pos_integer(),
          depth: non_neg_integer(),
          waiting: pos_integer()
        }

  @typedoc """
  The entries (`found`), nearest first, then by the ids of the methods from
  the one asked for upwards, then by the id of the entry; each with a
  shortest `chain` of calls that serves it, from the entry's method down.
  `cut` says whether an entry is left out.
  """
  @type origins :: %{found: [%{entry: String.t(), chain: [String.t()]}], cut: boolean()}

  @doc "The nearest entries of each of `methods`."
  @spec find([String.t()], steps(), [entry()], limits()) :: %{String.t() => origins()}
  def find(methods, all, entries, limits) do
    callers = callers(all)
    relevant = leading(methods, callers)

    steps =
      for {from, to} <- all, is_map_key(relevant, from), into: %{} do
        {from, Enum.filter(to, &is_map_key(relevant, &1))}
      end

    outer =
      for({:outer, _id, _gate} = node <- Map.keys(steps), do: node) |> Enum.group_by(&elem(&1, 1))

    # An entry calls its method from outside: the code round it runs.
    nodes = &Enum.filter([&1 | Map.get(outer, &1, [])], fn id -> is_map_key(relevant, id) end)
    entries = Enum.filter(entries, &(nodes.(&1.method) != []))
    calls = for %{calls: %{} = calls} = e <- entries, into: %{}, do: {{e.method, e.entry}, calls}
    deciding = for {_entry, named} <- calls, {id, _to} <- named, uniq: true, do: id

    ctx = %{
      steps: steps,
      relevant: relevant,
      # Also of methods that lead to none of those asked for: an entry may
      # name one whose surrounding code does.
      sets: sets(deciding, all),
      # The methods where code round them runs, by their id.
      outer: outer,
      calls: calls,
      # Where it still matters which calls an entry names: what leads to a
      # method where one names some.
      waiting: leading(deciding, callers),
      most: limits.entries + 1,
      most_waiting: limits.waiting
    }

    own =
      for(%{method: id, entry: entry} <- entries, uniq: true, do: {id, entry})
      |> Enum.sort()
      |> Enum.flat_map(fn {id, _} = e -> for node <- nodes.(id), do: {node, e} end)
      |> Enum.group_by(&elem(&1, 0), &{nil, 0, elem(&1, 1)})

    state = own |> Enum.reduce(%{found: %{}, fresh: %{}, full: %{}}, &keep(&1, &2, 0, ctx))
    state = rounds(state, 1, ctx)
    full = leading(Map.keys(state.full), steps)

    Map.new(methods, &{&1, origins(&1, state.found, is_map_key(full, &1), limits)})
  end

  @doc "The nodes `ids` and all that `steps` lead to from them, as the keys of a map."
  @spec leading([node], %{node => [node]}) :: %{node => true} when node: term()
  def leading(ids, steps), do: leading(ids, steps, %{})

  defp leading([], _steps, seen), do: seen

  defp leading([id | rest], steps, seen) do
    if is_map_key(seen, id),
      do: leading(rest, steps, seen),
      else: leading(Map.get(steps, id, []) ++ rest, steps, Map.put(seen, id, true))
  end

  defp callers(steps) do
    for({from, to} <- steps, id <- to, do: {id, from})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # What each method leads to by its calls: a set of what it calls
  # directly, and one for each dispatched call, which its callers share, with
  # the key of the code that intercepts that call in the method.
  defp sets(ids, steps) do
    dispatched =
      for id <- ids, step <- Map.get(steps, id, []), called?(step), uniq: true, do: step

    sets = Map.new(dispatched, &{&1, MapSet.new(Map.get(steps, &1, []))})

    Map.new(ids, fn id ->
      {shared, own} = steps |> Map.get(id, []) |> Enum.split_with(&called?/1)
      own = MapSet.new(own)

      shared =
        for step <- shared,
            at = {:at, id, elem(step, 0)},
            do: {sets[step], if(MapSet.member?(own, at), do: [at], else: [])}

      {id, {own, shared}}
    end)
  end

  defp called?({:at, _id, _to}), do: false
  defp called?(id), do: not is_method(id)

  # ---- The rounds ----

  # `found`: for each node its entries, each with the round, its place
  # among them and the method called through; `fresh`: those of the last
  # round. An entry is the pair of its method and its id. On its way it
  # goes with the caller that hands it on and its place there, which sort
  # it.
  defp rounds(%{fresh: fresh} = state, _round, _ctx) when fresh == %{}, do: state

  defp rounds(%{fresh: fresh} = state, round, ctx) do
    inbox =
      for {id, new} <- fresh, reduce: %{}, do: (acc -> hand_on({id, from(id, new)}, acc, ctx))

    {dispatched, called} = Map.split_with(inbox, fn {id, _} -> not is_method(id) end)

    # A key that leads on is no call further up: it hands on in the same
    # round.
    state = Enum.reduce(dispatched, %{state | fresh: %{}}, &keep(&1, &2, round, ctx))
    called = Enum.reduce(state.fresh, called, &hand_on(&1, &2, ctx))

    state = Enum.reduce(called, %{state | fresh: %{}}, &keep(&1, &2, round, ctx))
    rounds(state, round + 1, ctx)
  end

  defp from(id, new),
    do: new |> Enum.with_index() |> Enum.map(fn {{_, _, entry}, i} -> {id, i, entry} end)

  # An entry that names calls of the caller goes only to those and to the
  # code round them, past what stands for a dispatched call: there, it could
  # take the place of the same entry from another caller, where it names
  # none.
  defp hand_on({id, entries}, inbox, ctx) do
    # Behind a key, an entry has gone on from its caller already.
    {named, free} = Enum.split_with(entries, &(is_method(id) and named(&1, ctx) != nil))
    to = if free == [], do: [], else: Map.get(ctx.steps, id, [])
    inbox = Enum.reduce(to, inbox, &put(&2, &1, free))

    for entry <- named, to <- along(id, named(entry, ctx), ctx), reduce: inbox do
      acc -> put(acc, to, [entry])
    end
  end

  # What a method leads to if it makes only the calls of the methods `named`.
  defp along(id, named, ctx) do
    {own, shared} = ctx.sets[id]
    here = &Enum.filter(&1, fn node -> MapSet.member?(own, node) end)

    calls =
      for to <- named, nodes = [to | Map.get(ctx.outer, to, [])] do
        dispatched =
          for {set, at} <- shared, MapSet.member?(set, to) do
            at ++ Enum.filter(nodes, &MapSet.member?(set, &1))
          end

        [here.([{:at, id, to} | nodes]) | dispatched]
      end

    (here.([{:at, id, nil}]) ++ List.flatten(calls))
    |> Enum.uniq()
    |> Enum.filter(&is_map_key(ctx.relevant, &1))
  end

  defp put(inbox, id, entries), do: Map.update(inbox, id, [entries], &[entries | &1])

  defp named({caller, _place, entry}, ctx) do
    case ctx.calls do
      %{^entry => %{^caller => to}} -> to
      _ -> nil
    end
  end

  # Adds what reaches a node to what it has found: of each kind, as many as
  # an answer needs.
  defp keep({id, lists}, state, round, ctx) do
    known = Map.get(state.found, id, %{entries: %{}, kinds: %{}, waiting: 0})
    entries = sorted(lists)

    {known, new, full?} =
      if is_map_key(ctx.waiting, id),
        do: keep_waiting(entries, known, round, ctx, [], false),
        else: keep_nearest(entries, known, round, ctx, [])

    state = if full?, do: put_in(state.full[id], true), else: state

    if new == [],
      do: state,
      else: %{
        state
        | found: Map.put(state.found, id, known),
          fresh: Map.put(state.fresh, id, Enum.reverse(new))
      }
  end

  # Each list comes from one caller, in order; an entry's own are one.
  defp sorted([{_, _, _} | _] = own), do: own
  defp sorted([entries]), do: entries
  defp sorted(lists), do: lists |> Enum.concat() |> Enum.sort()

  defp keep_nearest([{_, _, entry} = e | rest], %{entries: entries} = known, round, ctx, new)
       when map_size(entries) < ctx.most do
    if is_map_key(entries, entry),
      do: keep_nearest(rest, known, round, ctx, new),
      else: keep_nearest(rest, add(known, e, round), round, ctx, [e | new])
  end

  defp keep_nearest(_entries, known, _round, _ctx, new), do: {known, new, false}

  defp keep_waiting([], known, _round, _ctx, new, full?), do: {known, new, full?}

  defp keep_waiting([{_, _, entry} = e | rest], known, round, ctx, new, full?) do
    kind = ctx.calls[entry]
    count = Map.get(known.kinds, kind, 0)

    cond do
      count >= ctx.most or is_map_key(known.entries, entry) ->
        keep_waiting(rest, known, round, ctx, new, full?)

      kind != nil and known.waiting >= ctx.most_waiting ->
        keep_waiting(rest, known, round, ctx, new, true)

      true ->
        known = add(%{known | kinds: Map.put(known.kinds, kind, count + 1)}, e, round)
        known = if kind, do: %{known | waiting: known.waiting + 1}, else: known
        keep_waiting(rest, known, round, ctx, [e | new], full?)
    end
  end

  defp add(%{entries: entries} = known, {caller, _place, entry}, round),
    do: %{known | entries: Map.put(entries, entry, {round, map_size(entries), caller})}

  # ---- The answers ----

  defp origins(method, found, full?, limits) do
    entries = if known = found[method], do: known.entries, else: %{}

    near =
      for({entry, {round, place, _}} <- entries, round <= limits.depth, do: {place, entry})
      |> Enum.sort()
      |> Enum.take(limits.entries)

    %{
      found:
        for(
          {_, {_, id} = entry} <- near,
          do: %{entry: id, chain: chain(method, entry, found, [])}
        ),
      cut: full? or length(near) < map_size(entries)
    }
  end

  defp chain(method, entry, found, below) do
    case found[method].entries[entry] do
      {_round, _place, nil} -> [name(method) | below]
      {_round, _place, caller} -> chain(caller, entry, found, [name(method) | below])
    end
  end

  defp name({:outer, id, _gate}), do: id
  defp name(id), do: id
end
