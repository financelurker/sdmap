# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Abstract do
  @moduledoc """
  The chain of a view with abstractions: from contract to contract, as
  `SdmapCore.Query.chain/4` describes with the option `abstract`.

  From a contract, the chain goes to the methods that offer it in the map;
  from a method, through all the code it calls (helpers, lambdas, other
  beans, by dispatch) to the contracts that code uses. Those uses are the
  next steps, in the order of the code; the methods in between are not
  steps. Where methods serve an entry in a branch of their own (its link
  names the calls that serve it, attribute `calls`), each method it names
  goes on only through these calls. A method that offers a contract carries the calls
  of its code that reach no contract as `calls` (at most five, then
  `"…"`). Each use carries:

    * `condition`: when it happens, from the `control_flow` of the methods
      on the way (`SdmapReach.Flow`): `:always`, the conditions, or
      `nil` where the map cannot tell. Where a call may run one of several
      methods and the map does not know that it runs this one, `if the call
      goes to` its class is one of them;
    * `after`: the calls of the method that come before it in the code and
      reach no contract themselves (at most five, then `"…"`);
    * `then`: the contract of an earlier use of the same method that runs
      before it on every path and is done by then, if there is one;
    * `while`: the contracts of earlier uses that may still run when it
      does, since the method starts them in parallel and has not waited for
      them yet (`SdmapReach.Concurrent`; at most five, then `"…"`);
    * `path`: the methods on the way to it, from the one that uses it (or
      the code that starts the chain) on, each with the `nodes` where it goes
      on to the next, or uses the contract (`[]` if unknown), and the
      `condition` of these, and the `scope` of the next in the transaction
      (`t:SdmapReach.Transaction.scope/0`). Where only the run decides whether code round a
      call lets it run, or which method it runs, an entry without a `method`
      has that condition;
    * `any_order`: whether nothing says in which order the listeners of an event run
      (`SdmapReach.Transaction.order/1`);
    * `parallel`: whether it may still run when the method goes on from
      there.

  Reading a stored contract is a use too, though the plain chain does not
  follow `reads` (its role is `in`), so that a reader sees what a method
  takes in as well as what it gives out. A stored contract (`data`,
  `configuration`) ends the chain, unless code writes it and a trigger
  stands for data arriving there (`ends?` says whether one does): then the
  chain goes on to the code that handles the trigger. A contract
  that no method of the map offers ends it with `end: "no_provider"`, and
  with `unread: true` if one may be in what was not read of the map.

  The functions passed in give the map: `next` the next steps of an
  element as the plain chain follows them, for a method with the steps
  along its `reads` links, in the order of its code
  (`SdmapReach.Flow.in_order/3`), `ends?` whether the chain ends
  at a contract (`SdmapReach.ends?/2`), `element` an element by id, and
  `owner` the element that shows an element in the view (a bean for the
  methods of its class), and `label` the text that names a method in
  `after` and `calls` (its name, or for example its signature). `sure` gives
  the ids of the methods that a dispatched call surely runs. `number`
  names an element by id in the marks of `leads?`, which tells whether code
  leads to a contract (`SdmapCore.Query.Ways.leads?/3`), so that the control
  flow of code that does not is never read. Everything is sorted by the order of the code,
  then by key and id, so the result does not depend on the order of the
  map.
  """

  alias SdmapCore.Query.{Aspects, Latest, Needs, Steps}
  alias SdmapReach.{Concurrent, EachElement, Flow, MethodRun, Surely, Transaction}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @max_after 5

  @typedoc """
  What the chain needs of the map; see the module documentation. `home`
  is the application the chain is in at its start (rule 9), `next` gives
  the steps for a chain in an application, and `behind` the application
  at the code a link leads to from a contract (`SdmapReach.behind/4`).
  """
  @type map_access(marks) :: %{
          next: (Element.t(), SdmapReach.home() -> [{Link.t(), Element.t(), boolean()}]),
          home: SdmapReach.home(),
          behind: (Link.t(), SdmapReach.home() -> SdmapReach.home()),
          element: (String.t() -> Element.t() | nil),
          owner: (String.t() -> Element.t() | nil),
          label: (Element.t() -> String.t()),
          sure: (Link.t(), SdmapReach.home() -> [String.t()]),
          ends?: (Element.t() -> boolean()),
          unread: boolean(),
          number: (String.t() -> term()),
          leads?: (term(), marks -> {boolean(), marks})
        }

  @doc """
  The steps of the chain from `start`, depth first, at most `max` deep.
  Each step is a `t:SdmapCore.Query.step/0` with the fields `shown` (the
  element that shows the step's element in the view), `condition`,
  `after`, `then`, `while`, `end`, `unread` and `calls` in addition, and `cut`: whether
  the chain goes on there deeper than `max`.
  """
  @spec chain(Element.t(), map_access(map()), pos_integer() | :all) :: [map()]
  def chain(start, access, max) do
    state = {MapSet.new([{access.home, start.id}]), %{}}

    if contract?(start) do
      offerers(start, 1, max, access, state) |> elem(0)
    else
      uses(start, 1, max, access, state) |> elem(0)
    end
  end

  # The methods that offer a contract, each followed by its uses in the
  # application it runs in there (`access.home` below it). `state` has the
  # places expanded so far, and what the methods read so far do (`read/3`).
  defp offerers(contract, depth, max, access, state) do
    contract
    |> offers(access)
    |> Enum.reduce({[], state}, fn {link, method, _dispatch}, {acc, {expanded, known} = state} ->
      above = access
      access = %{access | home: access.behind.(link, access.home)}
      access = Map.put(access, :later, later(access, link))
      at = {access.home, method.id}

      cond do
        MapSet.member?(expanded, at) ->
          {[step(depth, link, contract, method, above, %{seen: true}) | acc], state}

        # Not expanded: a shorter way to it may still show what follows.
        depth == max ->
          {uses, calls, known} = collect(method, access, known)
          step = step(depth, link, contract, method, above, %{cut: uses != [], calls: calls})
          {[step | acc], {expanded, known}}

        true ->
          {below, state, calls} =
            uses(method, depth + 1, max, access, {MapSet.put(expanded, at), known})

          step = step(depth, link, contract, method, above, %{calls: calls})
          {Enum.reverse(below, [step | acc]), state}
      end
    end)
    |> then(fn {acc, state} -> {Enum.reverse(acc), state} end)
  end

  defp offers(contract, access), do: access.next.(contract, access.home) |> Aspects.running()

  # When a step happens, behind those that lead to it (`access.later`).
  defp later(access, link),
    do: Concurrent.behind(Map.get(access, :later, []), Concurrent.later(link))

  # The contracts a method's code uses, each followed by what offers it.
  # Also the method's calls that reach no contract.
  defp uses(method, depth, max, access, {expanded, known}) do
    {collected, calls, known} = collect(method, access, known)

    collected
    |> Enum.reduce({[], {expanded, known}}, fn use, {acc, {expanded, known} = state} ->
      contract = use.contract
      access = %{access | home: SdmapReach.application(access.home)}
      at = {access.home, contract.id}
      seen = MapSet.member?(expanded, at)
      data = stops?(use, contract, access)
      ends = ending(use, seen, data, access)
      cut = depth == max and not seen and ends == nil and offers(contract, access) != []

      step =
        step(depth, use.link, use.via, contract, access, %{
          seen: seen,
          ends: data,
          end: ends,
          unread: unread?(ends, access),
          cut: cut,
          condition: use.condition,
          after: use.after,
          then: use.then,
          while: use.while,
          path: use.path,
          parallel: use.parallel,
          any_order: not seen and ends == nil and any_order?(use, access),
          later: Concurrent.behind(Map.get(access, :later, []), use.later)
        })

      if seen or ends != nil or depth == max do
        {[step | acc], state}
      else
        state = {MapSet.put(expanded, at), known}
        access = Map.put(access, :later, step.later)
        {below, state} = offerers(contract, depth + 1, max, access, state)
        {Enum.reverse(below, [step | acc]), state}
      end
    end)
    |> then(fn {acc, state} -> {Enum.reverse(acc), state, calls} end)
  end

  # A stored contract ends the chain, unless code writes it and a trigger
  # stands for data arriving there (`SdmapReach`).
  defp stops?(use, contract, access) do
    case SdmapSpec.Contract.concept(contract.type) do
      "configuration" -> true
      "data" -> use.link.type != "writes" or access.ends?.(contract)
      _ -> false
    end
  end

  # How the chain ends at a use: at stored data, or at a request or
  # message that no method of the map serves.
  defp ending(_use, _seen, true, _access), do: "data"
  defp ending(_use, true, _data, _access), do: nil

  defp ending(%{link: %Link{type: type}} = use, false, false, access)
       when type in ["requests", "publishes"],
       do: if(access.next.(use.contract, access.home) == [], do: "no_provider")

  defp ending(_use, _seen, _data, _access), do: nil

  # Whether what was not read may go on where the chain ends.
  defp unread?(ends, access), do: ends == "no_provider" and access.unread

  defp any_order?(%{link: %{type: "publishes"}, contract: contract}, access),
    do: Transaction.order(for {l, _, _} <- access.next.(contract, access.home), do: l) == :any

  defp any_order?(_use, _access), do: false

  defp step(depth, link, via, element, access, extra) do
    Map.merge(
      %{
        depth: depth,
        link: link,
        via: via,
        element: element,
        shown: access.owner.(element.id) || element,
        seen: false,
        ends: false,
        dispatch: false,
        condition: nil,
        after: [],
        then: nil,
        while: [],
        path: [],
        parallel: false,
        any_order: false,
        later: later(access, link),
        end: nil,
        unread: false,
        cut: false,
        calls: []
      },
      extra
    )
  end

  ## The uses of one method

  # The contract uses reached from `method`, in the order of its code, with
  # their conditions, the internal calls before them and the use they
  # follow; its calls that reach none; and `known` with what was read.
  defp collect(method, access, known) do
    {%{parallel: parallel} = code, known} = read(method, access, known)
    {items, internal, known} = top(method, code, access, known)
    names = names_before(items, internal, parallel)
    prior = %{done: Latest.new(Flow.size(code.flow)), each: %{}, open: []}

    {uses, _prior, _open} =
      items
      |> Enum.with_index()
      |> Enum.reduce({[], prior, []}, fn {item, i}, {uses, prior, open} ->
        open = Enum.reject(open, &ended?(parallel, &1, item))

        use = %{
          link: item.link,
          via: item.via,
          contract: item.contract,
          condition: item.condition,
          after: Map.get(names, item.pos, []),
          then: followed(prior, item, code),
          while: open |> beside(parallel, item) |> Enum.map(& &1.contract) |> cut(),
          path: item.path,
          parallel: item.open,
          later:
            if(item.open and Concurrent.ends(parallel, item.pos) == nil,
              do: ["asynchronous"],
              else: []
            )
        }

        open = if item.open, do: [item | open], else: open
        {[use | uses], prior(prior, item, i, code), open}
      end)

    calls = internal |> Enum.sort_by(& &1.pos) |> Enum.map(& &1.name) |> cut()
    {Enum.reverse(uses), calls, known}
  end

  # What a chain needs of a method, read once for each application it
  # runs in: its `steps`, how it runs (`SdmapReach.MethodRun`), and where it goes on to what
  # it intercepts (`proceeds`).
  defp read(method, access, known) do
    key = {access.home, method.id}

    case known do
      %{^key => code} ->
        {code, known}

      _ ->
        steps = steps(method, access)
        # Only the steps ask for the rest.
        read = if steps != [], do: method, else: %{method | attributes: %{}}

        code =
          read
          |> MethodRun.read()
          |> Map.merge(%{steps: steps, proceeds: SdmapReach.Order.proceeds(method.attributes)})

        {code, Map.put(known, key, code)}
    end
  end

  # The names of the calls before each place of `items` that are done by
  # then, in the order of the code. Going through the places and the calls
  # together, only the first names can count.
  defp names_before(items, internal, parallel) do
    done =
      for {call, i} <- Enum.with_index(internal),
          not call.accessor,
          at = done(call, parallel),
          do: {at, i, call.name}

    places = for %{pos: pos} when is_integer(pos) <- items, uniq: true, do: pos

    {names, _state} =
      places
      |> Enum.sort()
      |> Enum.map_reduce({Enum.sort(done), []}, fn pos, {done, first} ->
        {now, done} = Enum.split_while(done, fn {at, _i, _name} -> at <= pos end)
        first = Enum.reduce(now, first, &first/2)
        {{pos, first |> Enum.map(&elem(&1, 1)) |> cut()}, {done, first}}
      end)

    Map.new(names)
  end

  # The first node behind a call where what it does is done, if any.
  defp done(%{pos: pos}, _parallel) when not is_integer(pos), do: nil
  defp done(%{pos: pos, open: false}, _parallel), do: pos + 1

  defp done(%{pos: pos}, parallel) do
    with at when at != nil <- Concurrent.ends(parallel, pos), do: max(pos + 1, at)
  end

  defp first({_at, i, name}, first) do
    [{i, name} | first]
    |> Enum.sort()
    |> Enum.uniq_by(&elem(&1, 1))
    |> Enum.take(@max_after + 1)
  end

  # The uses before others: those done when the method goes on, by the
  # nodes that come only after them, or if only elements of a chain get
  # there, by the rounds that they run in, and those that run in parallel.
  defp prior(prior, %{open: true} = item, i, _code),
    do: %{prior | open: [{i, item} | prior.open]}

  defp prior(prior, %{pos: pos} = item, i, code) when is_integer(pos) do
    case {EachElement.rounds(code.each, [pos]), Flow.span(code.flow, pos)} do
      {_rounds, nil} ->
        prior

      {[], {at, last}} ->
        put_in(prior.done, Latest.put(prior.done, at + 1, last, i, item.contract))

      {rounds, _span} ->
        put_in(prior.each[rounds], {i, item.contract})
    end
  end

  defp prior(prior, _item, _i, _code), do: prior

  # The contract of the last use that `item` runs only after.
  defp followed(prior, %{pos: pos} = item, code) when is_integer(pos) do
    done = with {at, _last} <- Flow.span(code.flow, pos), do: Latest.at(prior.done, at)

    rounds = EachElement.rounds(code.each, [pos])
    each = for n <- 1..length(rounds)//1, do: prior.each[Enum.take(rounds, n)]

    [done | each ++ List.wrap(waited(prior.open, item, code))]
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&elem(&1, 0), fn -> {nil, nil} end)
    |> elem(1)
  end

  defp followed(_prior, _item, _code), do: nil

  defp waited([], _item, _code), do: nil

  defp waited(open, item, %{flow: flow, parallel: parallel}) do
    follows = follows(parallel, item)

    Enum.find_value(open, fn {i, %{pos: pos, contract: contract}} ->
      waited? = pos in follows or waited?(flow, Concurrent.ends(parallel, pos), item.pos)
      if waited? and Flow.before?(flow, pos, item.pos), do: {i, contract}
    end)
  end

  # Of the uses that the method has not waited for yet, those that may run
  # when `item` does, in the order of the code.
  defp beside([], _parallel, _item), do: []

  defp beside(open, parallel, item) do
    follows = follows(parallel, item)

    open
    |> Enum.filter(&(beside?(&1, item, parallel) and &1.pos not in follows))
    |> Enum.reject(&(&1.contract == item.contract))
    |> Enum.reverse()
  end

  # Tasks that one node starts and waits for (`invokeAll`) run beside each
  # other.
  defp beside?(%{pos: pos} = a, %{pos: pos} = b, parallel),
    do: a.code != b.code and Concurrent.ends(parallel, pos) == pos

  defp beside?(a, b, _parallel), do: before?(a.pos, b.pos)

  # Whether the method has waited for what `call` started when `item` runs.
  defp ended?(parallel, call, item) do
    case Concurrent.ends(parallel, call.pos) do
      nil -> false
      at -> call.pos != item.pos and is_integer(item.pos) and item.pos >= at
    end
  end

  defp follows(parallel, %{pos: pos}) when is_integer(pos), do: Concurrent.follows(parallel, pos)
  defp follows(_parallel, _item), do: MapSet.new()

  defp waited?(_flow, nil, _b), do: false
  defp waited?(flow, at, b), do: at == b or (at < b and Flow.before?(flow, at, b))

  # The uses reached from the top method, and its calls that reach none
  # (position, name and whether it may still run later), the internal steps.
  defp top(method, code, access, known) do
    walk = &top_step(&1, &2, {method, code}, access)

    {uses, internal, visited, known} =
      Enum.reduce(
        code.steps,
        {[], [], %{access.number.(method.id) => :seen}, Map.put(known, :ways, [])},
        &in_place(&1, &2, walk)
      )

    graph = %{
      ways: known.ways,
      leads?: &(visited[access.number.(&1)] in [:past, :seen]),
      goes_on: &goes_on(&1, known, access),
      runs?: &runs?(&1, &2, known, access)
    }

    uses = uses |> Enum.reverse() |> Needs.in_words(method.id, graph)
    {uses, internal |> Enum.reverse() |> Enum.uniq(), known}
  end

  # Whether a way runs whatever the calls run.
  defp runs?(at, {link, target, place}, known, access) do
    {code, _known} = at |> Needs.id() |> access.element.() |> read(access, known)
    {_key, nodes} = nodes(link, place, target, code, access)
    Aspects.runs(link) == :always and Flow.condition(code.flow, nodes) == :always
  end

  # The ways on from a method that the chain has not gone through because it
  # only leads to what it had come to before.
  defp goes_on(at, known, access) do
    {code, _known} = at |> Needs.id() |> access.element.() |> read(access, known)

    for {before, {place, target, _} = step, later, only} <- code.steps,
        not contract?(target),
        {link, code, _} <- [step | before] ++ later,
        Aspects.runs(link) != :never,
        do: {at, code.id, only, {link, code, place.to}}
  end

  # The steps out of a method, each with the code that intercepts it
  # before or round it, and after it, and for one of several methods what
  # its call depends on (`dispatched/3`), else nil.
  defp steps(method, access) do
    places = method |> access.next.(access.home) |> settled(method) |> Aspects.by_place()

    dispatched =
      places
      |> Enum.filter(fn {_, {_, _, dispatch}, _} -> dispatch end)
      |> Enum.group_by(fn {_, {link, _, _}, _} -> link.to end, &elem(&1, 1))
      |> Enum.flat_map(fn {_to, ways} -> dispatched(ways, method.id, access) end)
      |> Map.new()

    for {before, {link, target, dispatch} = step, later} <- places,
        do: {before, step, later, if(dispatch, do: dispatched[{link.to, target.id}])}
  end

  # What the method runs for the elements of a chain is under that condition (`condition/3`)
  # instead of only possible.
  defp settled(steps, method) do
    keys =
      for {link, target, _} <- steps, link.to == target.id, into: %{}, do: {link.to, target.key}

    links = for {link, _, _} <- steps, do: link

    case EachElement.settled(method.attributes, links, keys) do
      [] ->
        steps

      each ->
        marks = Surely.links(for l <- each, do: {l, :each})
        for {link, target, dispatch} <- steps, do: {Surely.settled(marks, link), target, dispatch}
    end
  end

  # Of a call in the method `by` that may run one of several: for each that it
  # does not surely run, `by`, the method that the call names, the class by the
  # id of the one it runs, and all of these. The map does not know what else a
  # call may run beside one method alone (`:other`).
  defp dispatched([{link, _, _} | _] = ways, by, access) do
    sure = access.sure.(link, access.home)
    may = for {_, target, _} <- ways, target.id not in sure, do: target
    units = Map.new(may, &{&1.id, access.element.(&1.parent) || &1})
    count = units |> Map.values() |> Enum.frequencies_by(& &1.name)
    all = units |> Map.keys() |> MapSet.new()
    all = if sure == [] and match?([_, _ | _], may), do: all, else: MapSet.put(all, :other)

    for {id, unit} <- units do
      name = if count[unit.name] > 1, do: unit.key, else: unit.name
      {{link.to, id}, {:goes_to, by, link.to, {[name], MapSet.new([id]), all}}}
    end
  end

  # Runs `walk` for a step (its link, target, and the id of the place it
  # stands at with whether that runs beside its caller) and the code that intercepts it. What code round the step
  # does where it has gone on to it (`behind`) comes after the step.
  # `state` is a tuple with the uses so far first, the last one first.
  defp in_place({before, {place, target, _}, later, may}, state, walk) do
    {state, tails} =
      Enum.reduce(before, {state, []}, fn {link, code, _}, {state, tails} ->
        done = elem(state, 0)

        state = running(link, code, {place.to, false, may, nil}, put_elem(state, 0, []), walk)
        {tail, first} = Enum.split_with(elem(state, 0), & &1.behind)
        tail = Enum.map(tail, &%{&1 | behind: false})
        # What ran round this code alone ends with it.
        round = &(&1 == code.id and not Aspects.goes_on?(code))
        {ended, tails} = Enum.split_with(tails, fn {of, _tail} -> round.(of) end)
        first = Enum.reduce(ended, first, fn {_of, tail}, first -> tail ++ first end)
        of = with [id, _behind?] <- link.attributes["round"], do: id
        {put_elem(state, 0, first ++ done), [{of, tail} | tails]}
      end)

    walk_running = fn {link, code, _}, state ->
      running(link, code, {place.to, false, may, nil}, state, walk)
    end

    async? = Enum.any?(before, &Concurrent.async?(elem(&1, 1)))
    scope = Transaction.scope(for({link, code, _} <- before, do: {link, code}) ++ [{place, nil}])
    state = running(place, target, {place.to, async?, may, scope}, state, walk)
    state = Enum.reduce(later, state, walk_running)

    Enum.reduce(tails, state, fn {_of, tail}, state ->
      put_elem(state, 0, tail ++ elem(state, 0))
    end)
  end

  # What a step does, if it runs; where only the run decides whether it
  # does, under a condition.
  defp running(link, code, place, state, walk) do
    case Aspects.runs(link) do
      :never ->
        state

      :always ->
        walk.({link, code, place}, state)

      :possible ->
        done = elem(state, 0)
        state = walk.({link, code, place}, put_elem(state, 0, []))
        may = Enum.map(elem(state, 0), &may(&1, may(link)))
        put_elem(state, 0, may ++ done)
    end
  end

  # `direct_use/6` has said it.
  defp may(use, :texts), do: use

  # Not known once more is no other condition.
  defp may(%{path: [_first, %{method: nil, condition: nil} | _]} = use, nil),
    do: %{use | condition: nil}

  defp may(%{path: [first | path]} = use, may) do
    may? = %{method: nil, nodes: [], condition: may}
    # Said once, however many steps on the way may not run.
    new = may && may -- List.wrap(use.condition)
    %{use | condition: combine(new, use.condition), path: [first, may? | path]}
  end

  # When a step runs that what intercepts it may keep from running, or
  # that intercepts another one only on a failure; `nil` if unknown. A called
  # method, too, may not run what it gets, such as a lambda or a query.
  defp may(%Link{type: "intercepts"} = link),
    do: if(Index.on_failure?(link), do: ["if the call fails"])

  defp may(%Link{attributes: %{"handed" => true}}), do: ["if what gets the object calls it"]

  defp may(%Link{attributes: %{"persists" => "possible"}}), do: ["if it is stored"]

  # Whatever keeps the end of a transaction from writing a change.
  defp may(%Link{attributes: %{"deferred" => _}}), do: ["if it is stored"]

  defp may(%Link{attributes: %{"choices" => _}}), do: :texts

  # The words of `MethodRun.use/4`, so that they are said once.
  defp may(%Link{type: "publishes", attributes: %{"phase" => "after_throwing", "runs" => _}}),
    do: ["if it fails"]

  # The analyzer is not sure of the step itself.
  defp may(%Link{attributes: %{"heuristic" => true} = a}) when not is_map_key(a, "runs"),
    do: ["possible"]

  defp may(%Link{}), do: ["if intercepting or called code lets it run"]

  defp top_step({link, target, {place, async?, only, scope}}, state, {method, code}, access) do
    {uses, internal, visited, known} = state

    if contract?(target) do
      {[direct_use(method, [method.id], code, link, target, :always) | uses], internal, visited,
       known}
    else
      {key, nodes} = nodes(link, place, target, code, access)
      pos = first(nodes)
      condition = condition(link, code, nodes)
      at = %{method: method, nodes: nodes, condition: condition, scope: scope}
      inner = combine(condition, way(only))
      # What the method itself calls stands at each of its calls.
      to = {place, target.id}
      access = called(link, access)
      ats = if seen?(target, visited, access), do: [to], else: [to, target.id]
      {below, {visited, known}} = walk(target, ats, inner, access, {visited, known})

      known = %{known | ways: [{method.id, to, only, {link, target, place}} | known.ways]}
      open = async? or Concurrent.starts?(code.parallel, key)

      below =
        for use <- below do
          path = [at | step_way(only) ++ path(target, use)]
          %{use | pos: pos, open: use.open or open, code: target.id, path: path}
        end

      # A call of a gRPC stub makes the request it stands for.
      internal =
        if below == [] and SdmapReach.stub_address(method, target.key, target) == nil,
          do: [internal(target, pos, open, access) | internal],
          else: internal

      {Enum.reverse(below, uses), internal, visited, known}
    end
  end

  defp seen?(method, visited, access),
    do: visited[at(access.home, access.number.(method.id))] == :seen

  defp called(link, access), do: %{access | home: SdmapReach.called(link, access.home)}

  # In a transaction that only reads, what a method writes is another use, and one whose
  # result nobody uses does nothing.
  defp at({kind, _home}, n) when kind in [:reading, :unused], do: {kind, n}
  defp at(_home, n), do: n

  # What a step of one of several methods adds to a condition, and to a path.
  # `Needs.in_words/3` says it once all ways to the code are known.
  defp way(nil), do: :always
  defp way(only), do: [only]

  defp step_way(nil), do: []
  defp step_way(only), do: [%{method: nil, nodes: [], condition: [only]}]

  # The path from a step on. An interceptor that a framework provides has no
  # code of its own to show.
  defp path(target, %{path: [_first | rest] = path}),
    do: if(SdmapSdk.Aspect.provided?(target), do: rest, else: path)

  # Making an object that does nothing else is no step to name before another.
  defp internal(%{attributes: %{"kind" => "constructor"}} = target, pos, open, access)
       when pos != :none,
       do: internal(target, :none, open, access)

  defp internal(target, pos, open, access) do
    accessor = is_map(target.attributes["property"])
    %{pos: pos, name: name(target, access), open: open, accessor: accessor}
  end

  defp direct_use(method, ats, %{flow: flow} = code, link, contract, prefix) do
    calls = Flow.uses(flow, link)
    {nodes, condition} = MethodRun.use(code, link, method, surely?(link))

    %{
      link: link,
      via: method,
      at: ats,
      contract: contract,
      condition: prefix |> combine(condition) |> with_text(texts(link, flow)),
      # One use for each node or line: of its calls, the last has the conditions of
      # those before it.
      path: [%{method: method, nodes: last_calls(calls), condition: condition}],
      pos: first(nodes),
      behind: false,
      open: Concurrent.goes_on?(link),
      code: contract.id
    }
  end

  # When a call takes the text that leads to the contract (`choices` of the link): that
  # of the call that makes it, if it is one under a condition.
  defp texts(%Link{attributes: %{"choices" => choices, "runs" => "possible"}}, flow) do
    with [[node]] <- choices |> Enum.map(& &1["made_at"]) |> Enum.uniq(),
         [_ | _] = condition <- Flow.condition(flow, [node]),
         do: condition,
         else: (_ -> ["with some of its texts"])
  end

  defp texts(_link, _flow), do: []

  defp with_text(condition, []), do: condition
  defp with_text(nil, _texts), do: nil
  defp with_text(condition, texts), do: texts ++ (List.wrap(condition) -- [:always | texts])

  defp last_calls(uses), do: for([_ | _] = calls <- uses, uniq: true, do: List.last(calls))

  defp before?(a, b) when is_integer(a) and is_integer(b), do: a < b
  defp before?(_a, _b), do: false

  defp cut(names) do
    names = Enum.uniq(names)
    if length(names) > @max_after, do: Enum.take(names, @max_after) ++ ["…"], else: names
  end

  # The uses reached from `method` under `prefix`, in the order of the
  # code, each with the position of the call in the top method that leads
  # to it (`pos`), and whether that is behind the place where the code
  # goes on to what it intercepts (`behind`), and whether the method may
  # end before it does (`open`).
  # `visited` has the methods visited, and what was read of them, with the
  # `ways` between them. `ats` names the method there, first for this way, and
  # then, if the chain comes to it for the first time, for any. A method that
  # leads to no contract by way of others than these is not read.
  defp walk(method, ats, prefix, access, {visited, known}) do
    n = access.number.(method.id)

    case access.leads?.(n, visited) do
      {true, visited} ->
        visited = Map.put(visited, at(access.home, n), :seen)
        read_on(method, ats, prefix, access, {visited, known})

      {false, visited} ->
        {[], {visited, known}}
    end
  end

  defp read_on(method, ats, prefix, access, {visited, known}) do
    {code, known} = read(method, access, known)

    # The chain does not start here: another method calls this one.
    walk = fn {link, _target, _place} = step, state ->
      if Steps.chosen?(link),
        do: state,
        else: walk_step(step, state, {method, ats, code, prefix}, access)
    end

    {uses, visited} = Enum.reduce(code.steps, {[], {visited, known}}, &in_place(&1, &2, walk))

    uses =
      Enum.reduce(uses, [], &[%{&1 | behind: &1.behind or behind?(&1.pos, code.proceeds)} | &2])

    {uses, visited}
  end

  defp behind?(pos, proceeds), do: is_integer(pos) and proceeds != nil and pos > proceeds

  defp walk_step(
         {link, target, {place, async?, only, scope}},
         {acc, state},
         {method, ats, code, prefix},
         access
       ) do
    {visited, known} = state
    access = if contract?(target), do: access, else: called(link, access)

    state =
      {visited, %{known | ways: [{hd(ats), target.id, only, {link, target, place}} | known.ways]}}

    cond do
      contract?(target) ->
        use = direct_use(method, ats, code, link, target, prefix)
        {[waited(use, code) | acc], {visited, known}}

      seen?(target, visited, access) ->
        {acc, state}

      true ->
        {key, nodes} = nodes(link, place, target, code, access)
        condition = condition(link, code, nodes)
        at = %{method: method, nodes: nodes, condition: condition, scope: scope}
        inner = prefix |> combine(condition) |> combine(way(only))
        {below, state} = walk(target, [target.id], inner, access, state)
        pos = first(nodes)
        open = async? or Concurrent.starts?(code.parallel, key)
        waited = Concurrent.ends(code.parallel, pos) != nil

        below =
          for use <- below do
            open = (use.open or open) and not waited
            %{use | pos: pos, open: open, path: [at | step_way(only) ++ path(target, use)]}
          end

        {Enum.reverse(below, acc), state}
    end
  end

  # A use that the method itself waits for is done with it.
  defp waited(use, code),
    do: %{use | open: use.open and Concurrent.ends(code.parallel, use.pos) == nil}

  # What an interceptor of a framework runs has no nodes and runs with it.
  defp condition(%Link{attributes: %{"at" => []}}, _code, []), do: :always

  defp condition(link, code, nodes), do: MethodRun.condition(code, nodes, surely?(link))

  defp surely?(link), do: Aspects.runs(link) == :always and not Aspects.conditional?(link)

  # The nodes at which a step is, and the key of the method they call: for
  # code at a step of the method, its node.
  defp nodes(%Link{attributes: %{"at" => node}}, _place, target, _code, _access),
    do: {target.key, List.wrap(node)}

  defp nodes(_link, place, target, code, access) do
    key = key_of(place, target, access)
    {key, Flow.calls_to(code.flow, key)}
  end

  # The key of the method a call node names: the called method, also when
  # the step is a method it may be dispatched to.
  defp key_of(id, target, access) do
    if id == target.id, do: target.key, else: (access.element.(id) || target).key
  end

  defp first([]), do: :none
  defp first([n | _]), do: n

  defp combine(nil, _), do: nil
  defp combine(_, nil), do: nil
  defp combine(:always, c), do: c
  defp combine(p, :always), do: p
  defp combine(p, c), do: p ++ c

  defp name(method, access) do
    label = access.label.(method)

    case access.owner.(method.id) do
      nil -> label
      %Element{id: id} when id == method.id -> label
      owner -> "#{owner.name}.#{label}"
    end
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil
end
