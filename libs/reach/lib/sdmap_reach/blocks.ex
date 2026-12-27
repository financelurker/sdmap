# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Blocks do
  @moduledoc """
  The control flow of a method as blocks within blocks, for a diagram that
  has no jumps, such as a sequence diagram: what runs one after the other,
  what runs only under a condition, what a loop repeats, and what runs when
  an exception is caught.

  `read/2` puts together the nodes of each loop, and those of each protected
  range of a `try`, from the outside in. What is left has no way back, so
  its parts have an order, and each part a condition: which ways the
  decisions before it have to go (`SdmapReach.Condition`). Parts that need
  the same way of a decision stand in one block. So a `return` in the middle
  needs no jump: what comes after it stands under the condition that the
  method did not return. A loop that is left in its middle has a `:break`
  there.

  Only the nodes asked for are in the blocks; one without any is left out.
  Everything is a pure function of the graph.
  """

  alias SdmapReach.Condition

  @typedoc """
  A block. `:choice` has the ways of a decision that have nodes, each with
  its condition. `:loop` says `:while` its condition is asked: before its
  steps, or `:after` them, so that they run at least once; without a
  condition, only a `:break`, an exception or a `return` ends it. `:try`
  has what runs for each exception caught.
  """
  @type block ::
          {:node, non_neg_integer()}
          | {:choice, [{Condition.t(), [block()]}]}
          | {:loop, :before | :after, Condition.t() | nil, [block()]}
          | {:break, Condition.t()}
          | {:try, [block()], [{String.t(), [block()]}]}

  @doc """
  The blocks with the nodes `shown` of a `control_flow`. `nil` if it cannot
  be told: the flow is missing or truncated, or a loop has several
  beginnings, which no source code in blocks gives.
  """
  @spec read(map() | nil, Enumerable.t(non_neg_integer())) :: [block()] | nil
  def read(%{"nodes" => [_ | _] = nodes, "edges" => edges} = flow, shown)
      when is_list(edges) do
    if flow["truncated"] != true do
      regions =
        for %{"handler" => handler, "nodes" => on} = region <- flow["regions"] || [],
            do: {{:caught, region["exception"] || "any", handler}, MapSet.new(on)}

      graph = %{
        nodes: List.to_tuple(nodes),
        shown: MapSet.new(shown),
        ways: ways(edges, regions),
        open: MapSet.new()
      }

      nodes = reach([0], MapSet.new([0]), graph.ways)
      graph |> part(nodes, 0, regions) |> elem(0) |> Enum.map(&elem(&1, 1)) |> nest()
    end
  catch
    :no_blocks -> nil
  end

  def read(_flow, _shown), do: nil

  # The ways on from each node, each with where it leads. An exception in a
  # protected range is a way of each of its nodes; where a `throw` goes, the
  # edges say.
  defp ways(edges, regions) do
    handlers = Map.new(regions, fn {{_, _, handler} = way, _on} -> {handler, way} end)
    from_all = for %{"from" => from} <- edges, into: MapSet.new(), do: from

    given =
      for %{"from" => from, "to" => to} = edge <- edges,
          do: {from, {edge["guard"] || Map.get(handlers, to, :next), to}}

    thrown = for {from, {{:caught, _, _}, _to}} <- given, into: MapSet.new(), do: from

    caught =
      for {{_, _, handler} = way, on} <- regions,
          i <- on,
          i in from_all and i not in thrown,
          do: {i, {way, handler}}

    Enum.group_by(given ++ caught, &elem(&1, 0), &elem(&1, 1))
  end

  defp reach([], seen, _ways), do: seen

  defp reach([i | rest], seen, ways) do
    new = for {_way, to} <- Map.get(ways, i, []), to not in seen, uniq: true, do: to
    reach(new ++ rest, Enum.into(new, seen), ways)
  end

  ## The parts of a set of nodes with one beginning

  # What the nodes `set` do from `first` on, as `{place, {condition, block,
  # decision}}` in the order they run, and where they lead: `{place, way,
  # target, condition}`. The place is that of the part in the order.
  defp part(graph, set, first, regions) do
    ways = inside(graph, set)
    loops = loops(ways, first, set)
    units = for {n, loop} <- loops, i <- loop, into: %{}, do: {i, {:loop, n}}
    units = Map.merge(Map.new(set, &{&1, &1}), units)
    order = order(ways, units, Map.get(units, first))

    {order, tries} = tries(order, units, ways, regions, set)
    members = members(units, tries)
    unit_of = for {unit, on} <- members, i <- on, into: %{}, do: {i, unit}

    regions = Enum.reject(regions, fn {_way, on} -> MapSet.subset?(set, on) end)
    state = {%{unit_of[first] => true}, [], []}

    {_conditions, blocks, left} =
      order
      |> Enum.with_index()
      |> Enum.reduce(state, fn {unit, place}, {conditions, blocks, left} ->
        condition = Map.get(conditions, unit, false)
        {block, ways} = unit(unit, members[unit], graph, regions)
        decision = {place, unit}
        all = ways |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()
        targets = ways |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

        ways =
          for {way, to} <- ways do
            goes = if match?([_], targets), do: true, else: Condition.goes(decision, [way], all)
            {way, to, Condition.all(condition, goes)}
          end

        {within, out} =
          Enum.split_with(ways, fn {_, to, _} ->
            is_map_key(unit_of, to) and to not in graph.open
          end)

        conditions =
          Enum.reduce(within, conditions, fn {_way, to, condition}, conditions ->
            Map.update(conditions, unit_of[to], condition, &Condition.any(&1, condition))
          end)

        blocks = if block, do: [{place, {condition, block, decision}} | blocks], else: blocks
        left = for({way, to, condition} <- out, do: {place, way, to, condition}) ++ left
        {conditions, blocks, left}
      end)

    {Enum.reverse(blocks), Enum.reverse(left)}
  end

  # The ways between the nodes of a set; a way back to the beginning of a
  # loop around them leaves it.
  defp inside(graph, set) do
    Map.new(set, fn i ->
      {i,
       for(
         {way, to} <- Map.get(graph.ways, i, []),
         to in set,
         to not in graph.open,
         do: {way, to}
       )}
    end)
  end

  # The nodes of each loop by its beginning.
  defp loops(ways, first, set) do
    graph = :digraph.new([:private])

    try do
      Enum.each(set, &:digraph.add_vertex(graph, &1))
      for {i, on} <- ways, {_way, to} <- on, do: :digraph.add_edge(graph, i, to)

      loops =
        for loop <- :digraph_utils.cyclic_strong_components(graph),
            loop = MapSet.new(loop),
            i <- loop,
            into: %{},
            do: {i, loop}

      into =
        for {i, on} <- ways,
            {_way, to} <- on,
            loop = loops[to],
            i not in loop,
            uniq: true,
            do: {to, loop}

      into = if loops[first], do: [{first, loops[first]} | into], else: into
      begins = into |> Enum.uniq() |> Map.new()
      # A loop with two beginnings.
      if map_size(begins) != loops |> Map.values() |> Enum.uniq() |> length(),
        do: throw(:no_blocks)

      begins
    after
      :digraph.delete(graph)
    end
  end

  # The units in an order in which each comes after those that lead to it:
  # of several, the one first in the code.
  defp order(ways, units, first) do
    next =
      for {i, on} <- ways,
          {_way, to} <- on,
          units[i] != units[to],
          uniq: true,
          do: {units[i], units[to]}

    waiting = Enum.frequencies_by(next, &elem(&1, 1))
    next = Enum.group_by(next, &elem(&1, 0), &elem(&1, 1))
    order(:gb_sets.singleton({at(first), first}), next, waiting, [])
  end

  defp order(ready, next, waiting, done) do
    if :gb_sets.is_empty(ready) do
      Enum.reverse(done)
    else
      {{_at, unit}, ready} = :gb_sets.take_smallest(ready)

      {ready, waiting} =
        Enum.reduce(Map.get(next, unit, []), {ready, waiting}, fn to, {ready, waiting} ->
          case waiting[to] do
            1 -> {:gb_sets.add({at(to), to}, ready), waiting}
            n -> {ready, Map.put(waiting, to, n - 1)}
          end
        end)

      order(ready, next, waiting, [unit | done])
    end
  end

  defp at({:loop, n}), do: n
  defp at(n), do: n

  # Puts the units of each outermost protected range together, with what
  # stands between them, such as a `finally` before a `return`. A range that
  # the code enters in several places stays as it is.
  defp tries(order, units, ways, regions, set) do
    places = order |> Enum.with_index() |> Map.new()

    from =
      for {i, on} <- ways,
          {_way, to} <- on,
          units[i] != units[to],
          do: {places[units[to]], places[units[i]]}

    from =
      from
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {to, from} -> {to, Enum.min(from)} end)

    sizes = Enum.frequencies(Map.values(units))

    spans =
      for {{_, _, handler}, on} <- regions,
          on = MapSet.intersection(on, set),
          (MapSet.size(on) > 0 and MapSet.size(on) < MapSet.size(set)) or
            not MapSet.subset?(set, on),
          MapSet.size(on) > 0,
          counts = Enum.frequencies_by(on, &units[&1]),
          Enum.all?(counts, fn {unit, n} -> map_size(counts) > 1 or n == sizes[unit] end),
          {a, b} = counts |> Map.keys() |> Enum.map(&places[&1]) |> Enum.min_max(),
          places[units[handler]] not in a..b,
          Enum.all?(a..b, &(&1 == a or Map.get(from, &1, a) >= a)),
          uniq: true,
          do: {a, b}

    {spans, _end} =
      spans
      |> Enum.sort_by(fn {a, b} -> {a, -b} end)
      |> Enum.reduce({[], -1}, fn {a, b}, {spans, last} ->
        if a > last, do: {[{a, b} | spans], b}, else: {spans, last}
      end)

    whole = length(order) - 1
    spans = Map.new(spans)
    _ = whole
    joined(Enum.with_index(order), spans, [], %{})
  end

  defp joined([], _spans, order, tries), do: {Enum.reverse(order), tries}

  defp joined([{unit, i} | rest], spans, order, tries) do
    case spans do
      %{^i => last} ->
        {more, rest} = Enum.split(rest, last - i)

        joined(
          rest,
          spans,
          [{:try, at(unit)} | order],
          Map.put(tries, {:try, at(unit)}, [unit | Enum.map(more, &elem(&1, 0))])
        )

      _ ->
        joined(rest, spans, [unit | order], tries)
    end
  end

  # The nodes of each unit.
  defp members(units, tries) do
    on = Enum.group_by(units, &elem(&1, 1), &elem(&1, 0))

    Enum.reduce(tries, on, fn {try, units}, on ->
      {nodes, on} = Map.split(on, units)
      Map.put(on, try, nodes |> Map.values() |> List.flatten())
    end)
  end

  ## One unit: its block, and its ways on

  defp unit({:loop, first}, nodes, graph, regions) do
    graph = %{graph | open: MapSet.put(graph.open, first)}
    {blocks, left} = part(graph, MapSet.new(nodes), first, regions)
    {loop(blocks, left, first), left(left, first)}
  end

  defp unit({:try, first}, nodes, graph, regions) do
    {blocks, left} = part(graph, MapSet.new(nodes), first, regions)
    {{:try, blocks |> Enum.map(&elem(&1, 1)) |> nest(), []}, left(left, nil)}
  end

  defp unit(i, _nodes, graph, _regions),
    do: {if(i in graph.shown, do: {:node, i}), Map.get(graph.ways, i, [])}

  # The ways out of a part: one for each target, under the condition within
  # the part, but for the way back to the beginning of a loop.
  defp left(left, first) do
    left
    |> Enum.reject(fn {_, _, to, _} -> to == first end)
    |> Enum.group_by(fn {_, _, to, _} -> to end)
    |> Enum.sort()
    |> Enum.map(fn {to, ways} ->
      caught =
        Enum.find_value(ways, fn {_, way, _, _} -> if match?({:caught, _, _}, way), do: way end)

      condition = Enum.reduce(ways, false, fn {_, _, _, c}, any -> Condition.any(any, c) end)
      {caught || {:left, to, condition}, to}
    end)
  end

  # A loop is left before the first of its steps (`while`), after the last
  # (`do`), or in between (`break`).
  defp loop([], _left, _first), do: nil

  defp loop(blocks, left, first) do
    exits =
      for {at, way, to, c} <- left, to != first, not match?({:caught, _, _}, way), do: {at, c}

    {begin, _} = hd(blocks)
    {last, _} = List.last(blocks)
    {before, rest} = Enum.split_with(exits, fn {at, _c} -> at < begin end)
    {behind, within} = Enum.split_with(rest, fn {at, _c} -> at >= last end)
    stays = stays(before)

    # What a loop does before its first step is asked, it does not show.
    {asked, known, behind} =
      if before == [] and behind != [] and within == [],
        do: {{:after, stays(behind)}, true, []},
        else: {{:before, if(before != [], do: stays)}, stays, behind}

    events =
      Enum.sort_by(blocks ++ for({at, c} <- within ++ behind, do: {at, {:exit, c}}), fn {at, e} ->
        {at, match?({:exit, _}, e)}
      end)

    {body, _known} =
      Enum.flat_map_reduce(events, known, fn
        {_at, {:exit, c}}, known ->
          {[{true, {:break, Condition.given(c, known)}, nil}],
           Condition.all(known, Condition.negate(c))}

        {_at, {c, block, decision}}, known ->
          {[{Condition.given(c, known), block, decision}], known}
      end)

    {_when, _condition} = asked
    {:loop, elem(asked, 0), elem(asked, 1), nest(body)}
  end

  defp stays(exits),
    do:
      exits
      |> Enum.reduce(false, fn {_, c}, any -> Condition.any(any, c) end)
      |> Condition.negate()

  ## Blocks under conditions

  # Steps under conditions, as `{condition, block, decision}`, in blocks.
  defp nest(steps), do: steps |> nest([]) |> Enum.flat_map(&plain/1)

  # A `try` without steps, or with nothing to catch.
  defp plain({:try, blocks, [], _decision}), do: blocks

  defp plain({:try, [], options, _decision}),
    do: [{:choice, for({{_, e, _} = way, blocks} <- options, do: {{:caught, e, way}, blocks})}]

  defp plain({:try, blocks, options, _decision}),
    do: [{:try, blocks, for({{_, e, _}, on} <- options, do: {e, on})}]

  defp plain(block), do: [block]

  defp nest([], done), do: Enum.reverse(done)

  defp nest([{true, {:try, on, []}, decision} | rest], done),
    do: nest(rest, [{:try, on, [], decision} | done])

  defp nest([{true, block, _} | rest], done), do: nest(rest, [block | done])
  defp nest([{false, _, _} | rest], done), do: nest(rest, done)

  defp nest([{{n, _}, _, _} | _] = steps, done) do
    {run, classes, rest} = run(steps, n, [], [])

    case classes do
      [] ->
        single(steps, done)

      _ ->
        ways = for class <- classes, do: under(class, run, n)

        if Enum.any?(ways, fn {_, steps} -> Enum.any?(steps, &match?({{^n, _}, _, _}, &1)) end),
          do: single(steps, done),
          else: nest(rest, choice(ways, n, done))
    end
  end

  defp nest(steps, done), do: single(steps, done)

  # The steps under the same condition as the first.
  defp single([{c, _, _} | _] = steps, done) do
    {same, rest} = Enum.split_while(steps, fn {other, _, _} -> other == c end)
    same = for {_, block, decision} <- same, do: {true, block, decision}
    nest(rest, [{:choice, [{c, nest(same)}]} | done])
  end

  # The steps from the first on that ask decision `n` first, as long as they
  # leave ways of it out; and the ways that steps have in common, together.
  defp run([{{n, ways} = c, _, _} = step | rest] = steps, n, run, classes) do
    on = for {way, c} <- ways, c != false, do: way
    {met, others} = Enum.split_with(classes, fn class -> Enum.any?(class, &(&1 in on)) end)
    class = Enum.uniq(List.flatten(met) ++ on)
    _ = c

    if length(class) == length(ways),
      do: {Enum.reverse(run), classes, steps},
      else: run(rest, n, [step | run], others ++ [class])
  end

  defp run(steps, _n, run, classes), do: {Enum.reverse(run), classes, steps}

  defp under(class, run, n) do
    steps =
      Enum.filter(run, fn {{_, ways}, _, _} ->
        Enum.any?(ways, fn {way, c} -> c != false and way in class end)
      end)

    [{{_, ways}, _, _} | _] = run
    goes = Condition.goes(n, class, Enum.map(ways, &elem(&1, 0)))
    {goes, for({c, block, decision} <- steps, do: {Condition.given(c, goes), block, decision})}
  end

  # What runs for an exception belongs to its `try`.
  defp choice(ways, n, [{:try, on, options, n} | done]) do
    {caught, others} = Enum.split_with(ways, fn {goes, _} -> caught(goes) != nil end)
    options = options ++ for {goes, steps} <- caught, do: {caught(goes), nest(steps)}
    done = [{:try, on, options, n} | done]
    if others == [], do: done, else: choice(others, nil, done)
  end

  defp choice(ways, _n, done) do
    ways = for {goes, steps} <- ways, blocks = nest(steps), blocks != [], do: {goes, blocks}
    if ways == [], do: done, else: [{:choice, ways} | done]
  end

  defp caught({_n, ways}) do
    case for({way, true} <- ways, do: way) do
      [{:caught, _, _} = way] -> way
      _ -> nil
    end
  end
end
