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
  the same way of a decision stand in one block. A `return` in the middle
  needs no jump: what comes after it stands under the condition that the
  method did not return. Where that would nest too deep, and in a loop, an
  `:end` says where the method ends, and what comes after it has no more
  condition. A loop that is left in its middle has a `:leave` there.

  Only the nodes asked for are in the blocks; one without any is left out.
  `SdmapReach.Words` puts the conditions in words.
  Everything is a pure function of the graph.
  """

  alias SdmapReach.{Condition, EachElement}
  alias SdmapSdk.Element

  # How many decisions a condition may have before the returns ahead of it
  # are shown as breaks instead.
  @nested 3

  @typedoc """
  A block. `:choice` has the ways of a decision that have nodes, each with
  its condition. `:loop` says `:while` its condition is asked: before its
  steps, or `:after` them, so that they run at least once; without a
  condition, only a `:leave`, an `:end` or an exception ends it. `:try`
  has what runs for the exceptions that each `catch` names; its steps may
  stop at any of them then. `:end` says that the method ends there, by a
  `:return` or a `:throw`, or that it goes on where a `:try` around it
  catches what it throws (`:fail`). The last two stand only behind steps:
  that any step may fail goes without saying. `:each` has what runs for the elements of a
  chain (`SdmapReach.EachElement`).
  """
  @type block ::
          {:node, non_neg_integer()}
          | {:choice, [{Condition.t(), [block()]}]}
          | {:loop, :before | :after, Condition.t() | nil, [block()]}
          | :leave
          | {:end, :return | :throw | :fail}
          | {:try, [block()], [{[String.t()], [block()]}]}
          | {:each, map() | :present | :kept | :absent, [block()]}

  @typedoc "A method that is read for the blocks of several lists of its nodes (`code/2`)."
  @opaque code :: %{flow: map(), each: EachElement.t() | nil, shown: MapSet.t(), part: map()}

  @doc """
  Reads a method for `of/2`, which then gives the blocks with any of the nodes `shown`
  without going through the rest of the method again. `nil` if its blocks cannot be told
  (see `read/2`).
  """
  @spec code(Element.t(), Enumerable.t(non_neg_integer())) :: code() | nil
  def code(%Element{attributes: attributes}, shown) do
    flow = attributes["control_flow"]
    shown = MapSet.new(shown)

    with %{} = part <- whole(flow, shown),
         do: %{flow: flow, each: EachElement.read(attributes), shown: shown, part: part}
  end

  @doc """
  The blocks with the nodes `shown` of a method, as `read/2` gives them, and round what its
  chains run what says for which elements they do.
  """
  @spec of(Element.t() | code(), Enumerable.t(non_neg_integer())) :: [block()] | nil
  def of(%Element{} = method, shown) do
    code = code(method, shown)
    code && of(code, shown)
  end

  def of(%{part: part, each: each} = code, shown) do
    # Where the conditions got too large, which ones there are depends on what is shown.
    blocks =
      if part.nested? or MapSet.equal?(code.shown, MapSet.new(shown)),
        do: blocks(part, shown),
        else: read(code.flow, shown)

    if each, do: for_each(blocks, each), else: blocks
  end

  defp for_each(blocks, each) do
    blocks
    |> Enum.map(&with_steps(&1, fn on -> for_each(on, each) end))
    |> Enum.chunk_by(fn
      {:node, i} -> each.chains[i]
      _block -> nil
    end)
    |> Enum.flat_map(fn
      [{:node, i} | _] = nodes when is_map_key(each.chains, i) -> in_rounds(nodes, each)
      blocks -> blocks
    end)
  end

  # What else the nodes of a chain do, such as the calls that make its arguments, happens
  # before its first element comes.
  defp in_rounds(nodes, each) do
    {lambdas, first} = Enum.split_with(nodes, fn {:node, i} -> is_map_key(each.rounds, i) end)
    first ++ nested(for {:node, i} = node <- lambdas, do: {each.rounds[i], node})
  end

  defp nested(nodes) do
    nodes
    |> Enum.chunk_by(fn {rounds, _node} -> List.first(rounds) end)
    |> Enum.flat_map(fn
      [{[], _node} | _] = nodes ->
        for {[], node} <- nodes, do: node

      [{[{_id, what} | _], _node} | _] = nodes ->
        [{:each, what, nested(for {[_ | rounds], node} <- nodes, do: {rounds, node})}]
    end)
  end

  defp with_steps({:choice, ways}, on),
    do: {:choice, for({way, steps} <- ways, do: {way, on.(steps)})}

  defp with_steps({:loop, place, condition, steps}, on), do: {:loop, place, condition, on.(steps)}

  defp with_steps({:try, steps, options}, on),
    do: {:try, on.(steps), for({names, steps} <- options, do: {names, on.(steps)})}

  defp with_steps(block, _on), do: block

  @doc """
  The blocks with the nodes `shown` of a `control_flow`. `nil` if it cannot
  be told: the flow is missing or truncated, or a loop has several
  beginnings, which no source code in blocks gives.
  """
  @spec read(map() | nil, Enumerable.t(non_neg_integer())) :: [block()] | nil
  def read(flow, shown) do
    part = whole(flow, MapSet.new(shown))
    part && blocks(part, shown)
  end

  defp blocks(part, shown) do
    nodes = for i <- shown, is_map_key(part.at, i), uniq: true, do: i
    part |> drawn(nodes) |> Enum.map(&elem(&1, 1)) |> nest() |> to_end()
  end

  defp whole(%{"nodes" => [_ | _] = nodes, "edges" => edges} = flow, shown)
       when is_list(edges) do
    if flow["truncated"] != true do
      regions = regions(flow["regions"] || [])
      ends = ends(nodes, edges)

      graph = %{
        nodes: List.to_tuple(nodes),
        shown: shown,
        ways: ways(nodes, edges, regions, ends),
        ends: ends,
        open: []
      }

      nodes = reach([0], MapSet.new([0]), graph.ways)
      {part, _left} = part(graph, nodes, 0, regions, :nested)
      part
    end
  catch
    :no_blocks -> nil
  end

  defp whole(_flow, _shown), do: nil

  @doc "The nodes that stand in blocks, in their order; one may stand at several places."
  @spec nodes([block()]) :: [non_neg_integer()]
  def nodes(blocks) do
    Enum.flat_map(blocks, fn
      {:node, i} -> [i]
      {:choice, ways} -> Enum.flat_map(ways, fn {_, on} -> nodes(on) end)
      {:loop, _, _, on} -> nodes(on)
      {:each, _, on} -> nodes(on)
      {:try, on, options} -> nodes(on) ++ Enum.flat_map(options, fn {_, on} -> nodes(on) end)
      _end -> []
    end)
  end

  @doc "The nodes of `nodes/1` that may run again and again: those in a loop, or run for several elements."
  @spec repeated([block()]) :: [non_neg_integer()]
  def repeated(blocks) do
    Enum.flat_map(blocks, fn
      {:loop, _, _, on} -> nodes(on)
      {:each, %{}, on} -> nodes(on)
      {:each, _, on} -> repeated(on)
      {:choice, ways} -> Enum.flat_map(ways, fn {_, on} -> repeated(on) end)
      {:try, on, options} -> Enum.flat_map([{[], on} | options], fn {_, on} -> repeated(on) end)
      _node -> []
    end)
  end

  # The protected ranges, each with the way to its handler. A handler of
  # several exceptions has a range for each.
  defp regions(regions) do
    caught = Enum.group_by(regions, & &1["handler"], &(&1["exception"] || "any"))
    caught = Map.new(caught, fn {to, names} -> {to, {:caught, Enum.uniq(names), to}} end)
    for %{"handler" => to, "nodes" => on} <- regions, do: {caught[to], MapSet.new(on)}
  end

  # The ways on from each node, each with where it leads. An exception in a
  # protected range is a way of each of its nodes; where a `throw` goes, the
  # edges say. A node that `ends` the method has no other. The edges of a
  # call that only throws are ways of the range already.
  defp ways(nodes, edges, regions, ends) do
    handlers = Map.new(regions, fn {{_, _, handler} = way, _on} -> {handler, way} end)
    throws = for {%{"kind" => "throw"}, i} <- Enum.with_index(nodes), into: MapSet.new(), do: i

    given =
      for %{"from" => from, "to" => to} = edge <- edges,
          edge["guard"] != "exception",
          not is_map_key(ends, from) do
        next = if from in throws, do: Map.get(handlers, to, :next), else: :next
        {from, {edge["guard"] || next, to}}
      end

    caught =
      for {{_, _, handler} = way, on} <- regions,
          i <- on,
          i not in throws,
          do: {i, {way, handler}}

    Enum.group_by(given ++ caught, &elem(&1, 0), &elem(&1, 1))
  end

  # The nodes from which the method goes on nowhere else than to its end: to
  # the final node, or with an exception, also one of what a call does.
  defp ends(nodes, edges) do
    out = Enum.group_by(edges, & &1["from"], &{&1["to"], &1["guard"]})
    finals = for {%{"kind" => "final"}, i} <- Enum.with_index(nodes), do: {i, nil}

    for {%{"kind" => kind}, i} <- Enum.with_index(nodes),
        on = Map.get(out, i, []),
        on -- finals == [],
        into: %{},
        do: {i, if(kind == "throw" or (kind != "final" and on == []), do: :throw, else: :return)}
  end

  defp reach([], seen, _ways), do: seen

  defp reach([i | rest], seen, ways) do
    new = for {_way, to} <- Map.get(ways, i, []), to not in seen, uniq: true, do: to
    reach(new ++ rest, Enum.into(new, seen), ways)
  end

  ## The parts of a set of nodes with one beginning

  # What the nodes `set` do from `first` on, and where they lead: `{place, way, target,
  # condition}`. The place is that of a unit in the order in which they run. `steps` has
  # for each place its unit, with its condition and the way the method ends there, `at` the
  # place of each node, and `always` the places with something to show without any node.
  #
  # What comes after the end of the method has the condition that it went on
  # there, if `ends` is `:nested`, and as long as no condition gets too
  # large. Else it has none for that.
  defp part(graph, set, first, regions, ends) do
    {steps, unit_of, members} = units(graph, set, first, regions)
    {steps, left, nested?} = under_conditions(steps, unit_of, first, graph, ends)
    ends? = &(&1.ended == :return or shows?(&1.unit, &2))

    part = %{
      steps: Map.new(steps, &{&1.place, &1}),
      at: for(%{place: place} <- steps, i <- members[place], into: %{}, do: {i, place}),
      always: for(s <- steps, s.ended != nil or shows?(s.unit, []), do: s.place),
      shows?: Enum.any?(steps, &ends?.(&1, graph.shown)),
      alone?: Enum.any?(steps, &ends?.(&1, [])),
      nested?: nested? and Enum.all?(steps, &nested?(&1.unit))
    }

    {part, left}
  end

  # The units of a part in the order in which they run, each with its place, its ways and how
  # the method ends there; the unit of each node; and the nodes at each place.
  defp units(graph, set, first, regions) do
    ways = inside(graph, set)
    loops = loops(ways, first, set)
    units = for {n, loop} <- loops, i <- loop, into: %{}, do: {i, {:loop, n}}
    units = Map.merge(Map.new(set, &{&1, &1}), units)
    order = order(ways, units, Map.get(units, first))

    {order, tries} = tries(order, units, ways, regions, set)
    members = members(units, tries)
    unit_of = for {unit, on} <- members, i <- on, into: %{}, do: {i, unit}
    regions = regions |> Enum.reject(&MapSet.subset?(set, elem(&1, 1))) |> within(unit_of)

    steps =
      for {unit, place} <- Enum.with_index(order) do
        {of_unit, ways} = unit(unit, members[unit], graph, Map.get(regions, unit, []))
        {{place, unit}, of_unit, ways, ended(graph.ends[unit], ways)}
      end

    {steps, unit_of,
     for({{place, unit}, _, _, _} <- steps, into: %{}, do: {place, members[unit]})}
  end

  # The steps with their conditions, where they lead, and whether what comes after the end of
  # the method has the condition that it went on there.
  defp under_conditions(given, unit_of, first, graph, ends) do
    begin = %{unit_of[first] => [true]}
    within = fn to -> if to not in graph.open, do: unit_of[to] end
    {steps, left} = conditions(given, begin, within, ends)
    large? = &((&1.ended != nil or shows?(&1.unit, graph.shown)) and large?(&1.condition))

    if ends == :nested and Enum.any?(steps, large?) do
      {steps, left} = conditions(given, begin, within, :left)
      {steps, left, false}
    else
      {steps, left, true}
    end
  end

  # Whether there is a block for a unit, with all nodes `shown` of the method or with none.
  # What a loop does before it fails does not count.
  defp shows?({:loop, part, _left, _first}, []), do: part.alone?
  defp shows?({:loop, part, _left, _first}, _shown), do: part.shows?
  defp shows?({:try, _part, _caught, _call}, _shown), do: true
  defp shows?(i, shown), do: i in shown

  defp nested?({:loop, part, _left, _first}), do: part.nested?
  defp nested?({:try, part, _caught, _call}), do: part.nested?
  defp nested?(_node), do: true

  # The steps of a part with what shows of its `nodes`, as `{place, {condition, block,
  # decision}}` in the order they run.
  defp drawn(part, nodes) do
    nodes = Enum.group_by(nodes, &part.at[&1])

    for place <- Enum.sort(Enum.uniq(part.always ++ Map.keys(nodes))),
        %{condition: condition} = step <- [part.steps[place]],
        {block, decision} <- [
          {block(step.unit, Map.get(nodes, place, [])), step.decision},
          {step.ended && {:end, step.ended}, nil}
        ],
        block != nil,
        do: {place, {condition, block, decision}}
  end

  # Where all ways on are those of an exception that a `try` around the part
  # catches, the part ends.
  defp ended(nil, []), do: :fail
  defp ended(:throw, [_ | _]), do: nil
  defp ended(ended, _ways), do: ended

  defp large?(c), do: c == :unknown or Condition.size(c) > @nested

  # The regions with nodes in each unit.
  defp within(regions, unit_of) do
    regions =
      for {_way, on} = region <- regions,
          i <- on,
          unit = unit_of[i],
          uniq: true,
          do: {unit, region}

    Enum.group_by(regions, &elem(&1, 0), &elem(&1, 1))
  end

  # The conditions of the ways into a unit wait until it is its turn. `gone`
  # has where the method ended before, by the first decision asked for that.
  defp conditions(steps, begin, within, ends) do
    {_waiting, _gone, done, left} =
      Enum.reduce(steps, {begin, %{}, [], []}, fn {decision, of_unit, ways, ended}, state ->
        {waiting, gone, done, left} = state
        {place, unit} = decision
        {into, waiting} = Map.pop(waiting, unit, [])
        condition = into |> Enum.reduce(false, &Condition.any/2) |> went_on(gone)

        done = [
          %{
            place: place,
            unit: of_unit,
            condition: condition,
            decision: decision,
            ended: ended
          }
          | done
        ]

        {inner, out} =
          ways |> under(condition, decision) |> Enum.split_with(fn {_, to, _} -> within.(to) end)

        gone =
          if ended in [:throw, :fail] or (ended && ends == :left),
            do: gone(gone, condition),
            else: gone

        waiting =
          Enum.reduce(inner, waiting, fn {_way, to, condition}, waiting ->
            Map.update(waiting, within.(to), [condition], &[condition | &1])
          end)

        left = for({way, to, c} <- out, do: {place, way, to, c}) ++ left
        {waiting, gone, done, left}
      end)

    {Enum.reverse(done), Enum.reverse(left)}
  end

  # The ways on from a unit that runs under a condition, each with its own.
  defp under(ways, condition, decision) do
    all = ways |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() |> List.to_tuple()
    one? = match?([_], ways |> Enum.map(&elem(&1, 1)) |> Enum.uniq())

    for {way, to} <- ways do
      goes = one? or Condition.goes(decision, [way], all)
      {way, to, Condition.all(condition, goes)}
    end
  end

  defp gone(gone, {n, _, _, _} = condition),
    do: Map.update(gone, n, condition, &Condition.any(&1, condition))

  defp gone(gone, _condition), do: gone

  # What is left to ask where the method did not end before.
  defp went_on({n, _, _, _} = condition, gone) when is_map_key(gone, n) do
    case Condition.without(condition, gone[n]) do
      {^n, _, _, _} = condition -> condition
      condition -> went_on(condition, gone)
    end
  end

  defp went_on(condition, _gone), do: condition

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

      with_ends(begins, ways)
    after
      :digraph.delete(graph)
    end
  end

  # Each loop with the code in its middle that ends the method: what only the
  # loop leads to, stands before its last node, and leads nowhere else.
  defp with_ends(loops, _ways) when loops == %{}, do: loops

  defp with_ends(loops, ways) do
    from = for {i, on} <- ways, {_way, to} <- on, do: {to, i}
    from = Enum.group_by(from, &elem(&1, 0), &elem(&1, 1))
    ends = Map.new(loops, fn {first, loop} -> {first, ending(loop, ways, from)} end)

    within = for {_first, ending} <- ends, i <- ending, into: MapSet.new(), do: i

    # A loop in such code is found there.
    for {first, loop} <- loops,
        first not in within,
        into: %{},
        do: {first, MapSet.union(loop, ends[first])}
  end

  defp ending(loop, ways, from) do
    last = Enum.max(loop)
    on = fn i -> for {_way, to} <- Map.get(ways, i, []), do: to end
    within = fn nodes -> Enum.filter(nodes, &(&1 < last and &1 not in loop)) end
    found = flood(loop, MapSet.new(), &within.(on.(&1)))

    out =
      Enum.filter(found, fn i ->
        Enum.any?(on.(i), &(&1 not in found)) or
          Enum.any?(from[i], &(&1 not in found and &1 not in loop))
      end)

    joined = fn i -> Enum.filter(on.(i) ++ from[i], &(&1 in found)) end
    MapSet.difference(found, flood(out, MapSet.new(out), joined))
  end

  defp flood(nodes, seen, next) do
    new = for i <- nodes, to <- next.(i), to not in seen, uniq: true, do: to
    if new == [], do: seen, else: flood(new, MapSet.union(seen, MapSet.new(new)), next)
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

      {ready, waiting} = Enum.reduce(Map.get(next, unit, []), {ready, waiting}, &came/2)
      order(ready, next, waiting, [unit | done])
    end
  end

  defp came(to, {ready, waiting}) do
    case waiting[to] do
      1 -> {:gb_sets.add({at(to), to}, ready), waiting}
      n -> {ready, Map.put(waiting, to, n - 1)}
    end
  end

  defp at({:loop, n}), do: n
  defp at({:try, n, _ways}), do: n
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
      for {{_, _, handler} = way, on} <- regions,
          on = MapSet.intersection(on, set),
          MapSet.size(on) > 0,
          counts = Enum.frequencies_by(on, &units[&1]),
          # What lies within a loop is found there.
          map_size(counts) > 1 or Enum.all?(counts, fn {unit, n} -> n == sizes[unit] end),
          {a, b} = counts |> Map.keys() |> Enum.map(&places[&1]) |> Enum.min_max(),
          places[units[handler]] not in a..b//1,
          Enum.all?(a..b, &(&1 == a or Map.get(from, &1, a) >= a)),
          do: {{a, b}, way}

    spans = Enum.group_by(spans, &elem(&1, 0), &elem(&1, 1))

    {outer, _end} =
      spans
      |> Enum.sort_by(fn {{a, b}, _ways} -> {a, -b} end)
      |> Enum.reduce({%{}, -1}, fn {{a, b}, ways}, {outer, last} ->
        if a > last, do: {Map.put(outer, a, {b, ways}), b}, else: {outer, last}
      end)

    joined(Enum.with_index(order), outer, [], %{})
  end

  defp joined([], _spans, order, tries), do: {Enum.reverse(order), tries}

  defp joined([{unit, i} | rest], spans, order, tries) do
    case spans do
      %{^i => {last, ways}} ->
        {more, rest} = Enum.split(rest, last - i)
        try = {:try, at(unit), ways}

        units = [unit | Enum.map(more, &elem(&1, 0))]
        joined(rest, spans, [try | order], Map.put(tries, try, units))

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

  ## One unit: what `block/2` makes its block of, and its ways on

  defp unit({:loop, first}, nodes, graph, regions) do
    graph = %{graph | open: [first | graph.open]}
    {part, left} = part(graph, MapSet.new(nodes), first, regions, :left)
    {{:loop, part, left, first}, left(left, first)}
  end

  # The ways to its handlers leave the `try` as a whole.
  defp unit({:try, first, caught}, nodes, graph, regions) do
    regions = Enum.reject(regions, fn {way, _on} -> way in caught end)
    caught = Enum.uniq(caught)

    ways =
      Map.new(nodes, fn i ->
        {i, for({way, _} = on <- Map.get(graph.ways, i, []), way not in caught, do: on)}
      end)

    ends =
      for {i, how} <- Map.take(graph.ends, nodes),
          how != :throw or not is_map_key(graph.ways, i),
          into: %{},
          do: {i, how}

    {part, left} =
      part(%{graph | ways: ways, ends: ends}, MapSet.new(nodes), first, regions, :nested)

    left = left(left, nil) ++ for {_, _, handler} = way <- caught, do: {way, handler}
    {{:try, part, caught, first_call(nodes, graph)}, left}
  end

  defp unit(i, _nodes, graph, _regions), do: {i, Map.get(graph.ways, i, [])}

  defp first_call(nodes, graph) do
    nodes
    |> Enum.filter(&(elem(graph.nodes, &1)["kind"] in ["call", "create"]))
    |> Enum.min(fn -> nil end)
  end

  # The block of a unit with its nodes `shown`; `nil` without any.
  defp block({:loop, part, left, first}, shown), do: part |> drawn(shown) |> loop(left, first)

  # If the first call in a `try` shows, it runs in any case.
  defp block({:try, part, caught, call}, shown) do
    blocks = part |> drawn(shown) |> Enum.map(&elem(&1, 1)) |> nest()
    {:try, blocks, caught, call in shown}
  end

  defp block(_node, []), do: nil
  defp block(i, _shown), do: {:node, i}

  # The ways out of a part: one for each target, under the condition within
  # the part, but for the way back to the beginning of a loop.
  defp left(left, first) do
    left
    |> Enum.reject(fn {_, _, to, _} -> to == first end)
    |> Enum.group_by(fn {_, _, to, _} -> to end)
    |> Enum.sort()
    |> Enum.map(fn {to, ways} ->
      caught = ways |> Enum.map(&elem(&1, 1)) |> Enum.find(&match?({:caught, _, _}, &1))
      condition = Enum.reduce(ways, false, fn {_, _, _, c}, any -> Condition.any(any, c) end)
      {caught || {:left, to, condition}, to}
    end)
  end

  # A loop is left before the first of its steps (`while`), after the last
  # (`do`), or in between (`:leave`).
  defp loop(blocks, left, first) do
    if Enum.all?(blocks, &match?({_, {_, {:end, how}, _}} when how != :return, &1)),
      do: nil,
      else: repeated(blocks, left, first)
  end

  defp repeated(blocks, left, first) do
    exits =
      for {at, way, to, c} <- left, to != first, not match?({:caught, _, _}, way), do: {at, c}

    {begin, _} = hd(blocks)
    {last, _} = List.last(blocks)
    {before, rest} = Enum.split_with(exits, fn {at, _c} -> at < begin end)
    {behind, within} = Enum.split_with(rest, fn {at, _c} -> at >= last end)
    out = Enum.reduce(before, false, fn {_, c}, any -> Condition.any(any, c) end)
    done = Enum.reduce(behind, false, fn {_, c}, any -> Condition.any(any, c) end)

    # What a loop does before its first step is asked, it does not show.
    {place, stays, behind} =
      cond do
        before != [] -> {:before, Condition.negate(out), behind}
        behind != [] and within == [] -> {:after, Condition.negate(done), []}
        true -> {:before, nil, behind}
      end

    events =
      Enum.sort_by(blocks ++ for({at, c} <- within ++ behind, do: {at, {:exit, c}}), fn {at, e} ->
        {at, match?({:exit, _}, e)}
      end)

    {body, _gone} =
      Enum.map_reduce(events, out, fn
        {_at, {:exit, c}}, gone ->
          {{Condition.without(c, gone), :leave, nil}, Condition.any(gone, c)}

        {_at, {c, block, decision}}, gone ->
          {{Condition.without(c, gone), block, decision}, gone}
      end)

    {:loop, place, stays, nest(body)}
  end

  ## Blocks under conditions

  # Steps under conditions, as `{condition, block, decision}`, in blocks.
  defp nest(steps), do: steps |> nest([]) |> Enum.flat_map(&plain/1)

  # What ends with the method anyway needs no `:end`.
  defp to_end(blocks) do
    case List.pop_at(blocks, -1) do
      {{:end, _}, rest} ->
        to_end(rest)

      {{:choice, ways}, rest} ->
        rest ++ choice(for {c, on} <- ways, do: {c, to_end(on)})

      {{:try, on, options}, rest} ->
        options = for {names, on} <- options, do: {names, to_end(on)}
        rest ++ tried(to_end(on), options, false)

      _ ->
        blocks
    end
  end

  defp silent?([]), do: true
  defp silent?([{:end, how}]), do: how != :return
  defp silent?(_blocks), do: false

  defp choice(ways) do
    ways = Enum.reject(ways, fn {_, on} -> silent?(on) end)
    if ways == [], do: [], else: [{:choice, ways}]
  end

  defp plain({:try, blocks, options, runs?, _decision}) do
    tried(blocks, for({{_, exceptions, _}, on} <- options, do: {exceptions, on}), runs?)
  end

  defp plain(block), do: [block]

  # A `try` without steps, or whose `catch` does nothing that shows: it
  # throws again, or there is only one step, which runs in any case.
  defp tried(blocks, options, runs?) do
    options = Enum.reject(options, &match?({_, [{:end, how}]} when how != :return, &1))
    silent? = Enum.all?(options, &match?({_, []}, &1))

    if silent? and
         (options == [] or match?([], blocks) or (runs? and match?([{:node, _}], blocks))),
       do: blocks,
       else: [{:try, blocks, options}]
  end

  defp nest([], done), do: Enum.reverse(done)

  defp nest([{true, {:try, on, caught, runs?}, decision} | rest], done),
    do: nest(rest, [{:try, on, Enum.map(caught, &{&1, []}), runs?, decision} | done])

  defp nest([{true, block, _} | rest], done), do: nest(rest, [block | done])
  defp nest([{false, _, _} | rest], done), do: nest(rest, done)

  defp nest([{{n, _, _, _}, _, _} | _] = steps, done) do
    {run, roots, rest} = run(steps, n, [], %{}, nil)
    on = roots |> Map.keys() |> Enum.group_by(&elem(root(roots, &1), 0))
    class = fn {{_, _, _, ways}, _, _} -> roots |> root(first(ways)) |> elem(0) end
    classes = Enum.group_by(run, class)

    ways =
      for root <- run |> Enum.map(class) |> Enum.uniq(),
          do: picked(elem(hd(run), 0), Enum.sort(on[root]), classes[root])

    asks? = fn {_, steps} -> Enum.any?(steps, &match?({{^n, _, _, _}, _, _}, &1)) end

    if ways == [] or Enum.any?(ways, asks?),
      do: single(steps, done),
      else: nest(rest, choice(ways, n, done))
  end

  defp nest(steps, done), do: single(steps, done)

  # The steps under the same condition as the first.
  defp single([{c, _, _} | _] = steps, done) do
    {same, rest} = same(steps, c)
    same = for {_, block, decision} <- same, do: {true, block, decision}
    nest(rest, choice([{c, nest(same)}]) ++ done)
  end

  defp same([step | rest], :unknown), do: {[step], rest}
  defp same(steps, c), do: Enum.split_while(steps, fn {other, _, _} -> other == c end)

  # The steps from the first on that ask decision `n` first, as long as they
  # leave ways of it out; and `roots`, which joins the ways that steps have in
  # common: each way has another one of the same class, or for the root how
  # many ways the class has.
  defp run([{{n, all, _, ways} = c, _, _} = step | rest] = steps, n, run, roots, last) do
    joined = if c == last, do: roots, else: ways |> Map.keys() |> join(roots)
    {_root, count} = root(joined, first(ways))

    if count == tuple_size(all),
      do: {Enum.reverse(run), roots, steps},
      else: run(rest, n, [step | run], joined, c)
  end

  defp run(steps, _n, run, roots, _last), do: {Enum.reverse(run), roots, steps}

  defp join([way | ways], roots) do
    Enum.reduce(ways, Map.put_new(roots, way, 1), fn other, roots ->
      roots = Map.put_new(roots, other, 1)

      case Enum.sort_by([root(roots, way), root(roots, other)], &elem(&1, 1)) do
        [same, same] -> roots
        [{a, m}, {b, n}] -> %{roots | a => {:in, b}, b => m + n}
      end
    end)
  end

  defp root(roots, way) do
    case roots[way] do
      {:in, other} -> root(roots, other)
      count -> {way, count}
    end
  end

  defp first(ways), do: ways |> Map.keys() |> hd()

  # The steps of a class, with the ways it has.
  defp picked({n, all, _, _}, on, steps) do
    count = length(on)

    {steps, _last} =
      Enum.map_reduce(steps, nil, fn {c, block, decision}, last ->
        # Steps under one condition ask once.
        {_, left} =
          last = if match?({^c, _}, last), do: last, else: {c, Condition.within(c, count)}

        {{left, block, decision}, last}
      end)

    {Condition.goes(n, on, all), steps}
  end

  # What runs for an exception belongs to its `try`.
  defp choice(ways, n, [{:try, on, options, runs?, n} | done]) do
    own = Enum.map(options, &elem(&1, 0))
    {caught, others} = Enum.split_with(ways, fn {goes, _} -> caught_way(goes) in own end)
    steps = for {goes, steps} <- caught, into: %{}, do: {caught_way(goes), nest(steps)}
    options = for {way, on} <- options, do: {way, on ++ Map.get(steps, way, [])}
    done = [{:try, on, options, runs?, n} | done]
    if others == [], do: done, else: choice(others, nil, done)
  end

  defp choice(ways, _n, done) do
    choice(for {goes, steps} <- ways, do: {goes, nest(steps)}) ++ done
  end

  defp caught_way({_n, _all, _size, ways}) do
    case Map.to_list(ways) do
      [{{:caught, _, _} = way, true}] -> way
      _ -> nil
    end
  end
end
