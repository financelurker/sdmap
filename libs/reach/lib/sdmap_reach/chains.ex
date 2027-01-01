# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Chains do
  @moduledoc """
  Every step that a chain of the map can make, for searches backwards from
  code to the entries that set it off (`SdmapReach.Origins`): the calls of
  `SdmapReach.CallTargets.steps/4`, and from code that requests, publishes or
  writes a contract on to the code that receives it (`SdmapReach.offerers/2`)
  or intercepts it there.

  Two rules of the specification's "Following a chain" depend on where a
  chain comes from: an entry may name the `calls` that serve it, by method,
  and the code that several applications share uses the contracts of the
  application the chain is in (rule 9). A search that keeps neither in mind
  finds too much, and one that does so for each entry grows with entries
  times methods. So the steps have nodes of their own (`{:in, home, node}`)
  for the methods between such an entry and the last method where it still
  matters which entry it is; from there on, all entries share the same nodes.
  """

  alias SdmapReach.{CallTargets, Interceptions, Origins}
  alias SdmapSdk.{Element, Link}

  @sends ~w(requests publishes writes)

  @typedoc """
  A method by its id, or

    * `{:outer, id, gate}`, `{:only, id}`, `{:start, id}`, `{:at, id, to}` and the
      keys of dispatched calls (see `SdmapReach.CallTargets.steps/4`);
    * `{:contract, id}`, a contract that code sends to;
    * `{:in, home, node}`, a node on the way of the entries of one home;
    * `{:use, method, contract}`, a method where it uses a contract, if that
      depends on the entry.
  """
  @type node_id :: String.t() | tuple()

  @typedoc "An entry, the method that serves it, and what it names (`SdmapReach.named/1`)."
  @type point :: %{
          entry: String.t(),
          method: String.t(),
          calls: SdmapReach.named() | nil
        }

  @typedoc """
  `steps` leads from each node to the next ones, `callers` back (sorted,
  without what no entry leads to);
  `entries` has the entries at each node, each with its method. `calls` are the
  steps without homes, `homes` and `within` the homes by number and by the
  methods with nodes of their own there. What tells whether a step is only
  possible: the `dispatched` calls, the methods that each has `reached` and those it
  reaches for sure (`certain`), and the contracts and code of `possible`.
  """
  @type t :: %__MODULE__{
          steps: %{node_id() => [node_id()]},
          callers: %{node_id() => [node_id()]},
          entries: %{node_id() => [{String.t(), String.t()}]},
          calls: %{node_id() => [node_id()]},
          homes: %{non_neg_integer() => SdmapReach.home()},
          within: %{String.t() => [non_neg_integer()]},
          dispatched: %{node_id() => [{String.t(), node_id()}]},
          reached: %{{String.t(), String.t()} => [String.t()]},
          certain: %{{String.t(), String.t()} => [String.t()]},
          possible: MapSet.t({String.t(), String.t()})
        }

  defstruct steps: %{},
            callers: %{},
            entries: %{},
            calls: %{},
            homes: %{},
            within: %{},
            dispatched: %{},
            reached: %{},
            certain: %{},
            possible: MapSet.new()

  @doc """
  The chains of a map; `targets` is what its calls run, `points` are its
  entries.
  """
  @spec new([Element.t()], [Link.t()], CallTargets.t(), [point()]) :: t()
  def new(elements, links, targets, points) do
    by_id = Map.new(elements, &{&1.id, &1})
    places = Interceptions.places(by_id, links)
    realized = Enum.filter(links, &is_map_key(SdmapSpec.Contract.realization_links(), &1.type))
    homes = SdmapReach.homes(realized, &by_id[&1])

    uses =
      for %Link{from: from, to: to} = l <- realized,
          match?(%Element{type: "function"}, by_id[from]) and is_map_key(by_id, to),
          do: l

    receivers = received(uses, by_id, SdmapReach.access(elements, links), homes, places)

    sent =
      for %Link{type: type, from: from, to: to} <- uses,
          type in @sends and is_map_key(receivers, to),
          uniq: true,
          do: {from, {:contract, to}}

    steps =
      Enum.reduce(sent, CallTargets.steps(targets, links, by_id, places), fn {from, to}, steps ->
        Map.update(steps, from, [to], &[to | &1])
      end)

    entered =
      for %{entry: id} <- points, uniq: true do
        for code <- Map.get(places.entered, id, []), do: %{entry: id, method: code, calls: nil}
      end

    starts =
      for p <- points ++ Enum.concat(entered),
          do: {p.entry, p.method, {SdmapReach.home(by_id[p.entry], homes), p.calls || %{}}}

    foreign = foreign(uses, by_id, homes)

    chains = of(steps, starts, receivers, uses, foreign)
    %{chains | reached: CallTargets.reached(targets), certain: CallTargets.certain(targets)}
  end

  @doc """
  The code that receives each of the contracts `sent`, which code requests or
  publishes to, by the contract's id: the methods that offer it
  (`SdmapReach.offerers/2`), each with that link and whether it is only possible,
  then those that intercept it where it is entered, with the contract entered.
  None for a contract that nothing in the map receives.
  """
  @spec receivers([Element.t()], SdmapReach.access(), Interceptions.places()) ::
          %{String.t() => [{String.t(), Link.t() | Element.t(), possible :: boolean()}]}
  def receivers(sent, access, places) do
    for contract <- sent, {false, contracts} <- [SdmapReach.from(contract, access)], into: %{} do
      offered =
        for {link, %Element{type: "function", id: id}, possible} <-
              SdmapReach.offerers(contract, access),
            do: {id, link, possible}

      entered =
        for c <- contracts, code <- Map.get(places.entered, c.id, []), do: {code, c, false}

      {contract.id, offered ++ entered}
    end
  end

  @doc """
  The chains of calls alone, as `SdmapReach.CallTargets.steps/4` gives them;
  `uses` are the links that `at/4` may be asked for.
  """
  @spec of_calls(%{node_id() => [node_id()]}, [point()], [Link.t()]) :: t()
  def of_calls(steps, points, uses) do
    starts = for p <- points, do: {p.entry, p.method, {nil, p.calls || %{}}}
    of(steps, starts, %{}, uses, %{})
  end

  @doc """
  The node to search from for what sets off a method where it uses a
  contract.
  """
  @spec at(t(), String.t(), String.t()) :: node_id()
  def at(%__MODULE__{within: within}, method, contract),
    do: if(is_map_key(within, method), do: {:use, method, contract}, else: method)

  @doc "Whether a node only stands for what one of the calls of a method may run."
  @spec key?(node_id()) :: boolean()
  def key?({:in, _home, node}), do: key?(node)

  def key?(node),
    do: is_tuple(node) and elem(node, 0) not in [:outer, :only, :start, :contract]

  @doc "The method or contract that a node stands for."
  @spec id(node_id()) :: String.t()
  def id({:in, _home, node}), do: id(node)
  def id({:outer, id, _gate}), do: id
  def id({tag, id}) when tag in [:only, :start, :contract], do: id
  def id(id), do: id

  @doc """
  Whether a chain that is at `from` only may go on to `to`: by a dispatched
  call that may run other methods instead, or to code that may not receive
  the contract.
  """
  @spec possible?(t(), node_id(), node_id()) :: boolean()
  def possible?(_chains, _from, {:only, _id}), do: true
  def possible?(_chains, {:start, _id}, _to), do: true
  def possible?(_chains, {:in, _home, {:start, _id}}, _to), do: true

  def possible?(chains, {:in, home, from}, to) do
    {_application, calls} = chains.homes[home]
    possible?(chains, from, id(to), calls[from])
  end

  def possible?(chains, from, to), do: possible?(chains, from, id(to), nil)

  defp possible?(chains, {:contract, id}, to, _named),
    do: MapSet.member?(chains.possible, {id, to})

  defp possible?(chains, from, to, named) do
    case chains.dispatched do
      %{^from => ways} ->
        runs? = &(to in chains.calls[&1] or {:only, to} in chains.calls[&1])
        ways = for {_declared, key} = way <- ways, runs?.(key), do: way

        ways != [] and to not in chains.calls[from] and
          not Enum.any?(ways, &sure?(chains, from, to, named, &1))

      _ ->
        false
    end
  end

  # Whether a dispatched call surely runs a method (`CallTargets.sure/3`).
  defp sure?(chains, from, to, named, {declared, key}) do
    reached =
      Map.get_lazy(chains.reached, {from, declared}, fn ->
        Enum.filter(chains.calls[key], &is_binary/1)
      end)

    to in CallTargets.sure(reached, named, chains.certain[{from, declared}])
  end

  defp dispatched({tag, _, _}) when tag in [:outer, :at], do: nil
  defp dispatched({tag, _}) when tag in [:only, :start, :contract], do: nil
  defp dispatched(key) when is_tuple(key), do: {elem(key, 0), key}
  defp dispatched(_id), do: nil

  # The code that receives each contract that code sends to, with the home
  # that a chain is in there, and whether it is only possible.
  defp received(uses, by_id, access, homes, places) do
    sent = for %Link{type: type, to: to} <- uses, type in @sends, uniq: true, do: by_id[to]

    for {id, [_ | _] = of} <- receivers(sent, access, places),
        into: %{},
        do: {id, Enum.map(of, &at_home(&1, by_id, homes))}
  end

  defp at_home({id, %Link{} = link, possible}, by_id, homes) do
    case SdmapReach.behind(link, nil, &by_id[&1], homes) do
      {:reading, home} -> {id, with_calls(home), possible}
      home -> {id, with_calls(home), possible}
    end
  end

  defp at_home({id, contract, possible}, _by_id, homes),
    do: {id, {SdmapReach.home(contract, homes), %{}}, possible}

  defp with_calls({_application, _calls} = home), do: home
  defp with_calls(application), do: {application, %{}}

  # By application, and by method, the contracts that the method uses
  # only in other applications (rule 9).
  defp foreign(_uses, _by_id, []), do: %{}

  defp foreign(uses, by_id, homes) do
    uses = Enum.group_by(uses, & &1.from)

    for home <- homes, into: %{} do
      {home,
       for {method, links} <- uses,
           own = SdmapReach.own(links, home, &{&1, by_id[&1.to]}),
           not_own = links -- own,
           not_own != [],
           into: %{} do
         {method, MapSet.new(not_own, & &1.to)}
       end}
    end
  end

  # ---- The nodes of homes ----

  defp of(steps, starts, receivers, uses, foreign) do
    ctx = %{steps: steps, outer: outer(steps), foreign: foreign}
    received = for {_to, of} <- receivers, {method, home, _} <- of, do: {method, home}
    entered = for {_entry, method, home} <- starts, do: {method, home}
    homes = homes(entered ++ received, ctx)
    numbers = Map.new(homes, fn {home, n, nodes} -> {home, {n, nodes}} end)

    enter = fn method, home ->
      {n, nodes} = Map.get(numbers, home, {nil, %{}})
      for node <- starts([method], home, ctx), do: inside(node, n, nodes)
    end

    chains = %__MODULE__{
      calls: steps,
      dispatched: ways(steps),
      homes: Map.new(homes, fn {home, n, _nodes} -> {n, home} end),
      within: within(homes),
      possible: possible(receivers),
      entries: entries(starts, enter)
    }

    received =
      for {to, of} <- receivers, into: %{} do
        {{:contract, to}, Enum.flat_map(of, fn {method, home, _} -> enter.(method, home) end)}
      end

    steps = steps |> Map.merge(received) |> Map.merge(copies(homes))

    steps =
      for {from, to} <- uses(uses, chains, foreign),
          reduce: steps,
          do: (steps -> Map.update(steps, from, [to], &[to | &1]))

    # What no entry leads to is no way to one.
    led = chains.entries |> Map.keys() |> Origins.leading(steps)
    %{chains | steps: steps, callers: callers(Map.take(steps, Map.keys(led)))}
  end

  # The homes that make a difference, each with a number and its nodes.
  defp homes(starts, ctx) do
    homes =
      starts
      |> Enum.uniq()
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.filter(fn {{application, calls}, _methods} ->
        calls != %{} or Map.get(ctx.foreign, application, %{}) != %{}
      end)
      |> Enum.sort()

    ctx = Map.merge(ctx, deciding(homes, ctx))
    for {{home, methods}, n} <- Enum.with_index(homes), do: {home, n, own(home, methods, ctx)}
  end

  # The dispatched calls of each method that makes any, by the method
  # declared and by the key of what they may run.
  defp ways(steps) do
    for {from, to} <- steps,
        not key?(from),
        ways = for({declared, key} <- Enum.map(to, &dispatched/1), do: {declared, key}),
        ways != [],
        into: %{},
        do: {from, ways}
  end

  defp within(homes) do
    for({_home, n, nodes} <- homes, {id, _to} <- nodes, is_binary(id), do: {id, n})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp possible(receivers),
    do: for({to, of} <- receivers, {method, _, true} <- of, into: MapSet.new(), do: {to, method})

  defp entries(starts, enter) do
    for(
      {entry, method, home} <- starts,
      node <- enter.(method, home),
      do: {node, {method, entry}}
    )
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp copies(homes) do
    for {_home, n, nodes} <- homes,
        {id, to} <- nodes,
        into: %{},
        do: {{:in, n, id}, Enum.map(to, &inside(&1, n, nodes))}
  end

  defp inside(node, n, nodes), do: if(is_map_key(nodes, node), do: {:in, n, node}, else: node)

  # The nodes where a chain of a home starts at methods. Where the home names what
  # one calls, that says what its calls run.
  defp starts(methods, {_application, calls}, ctx) do
    for m <- methods,
        start =
          if(not is_map_key(calls, m) and is_map_key(ctx.steps, {:start, m}),
            do: [{:start, m}],
            else: []
          ),
        node <- [m | start] ++ Map.get(ctx.outer, m, []),
        do: node
  end

  # The places where code round methods runs, by the id of the method.
  defp outer(steps) do
    for({:outer, _id, _gate} = node <- Map.keys(steps), do: node)
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 1))
  end

  # The methods where it matters which entry a chain comes from: what
  # leads to one (`before`), and the calls of each (`sets`).
  defp deciding([], _ctx), do: %{before: %{}, sets: %{}}

  defp deciding(homes, ctx) do
    named = for {{_, calls}, _} <- homes, {of, _to} <- calls, uniq: true, do: method(of)
    shared = for {_application, methods} <- ctx.foreign, {id, _} <- methods, uniq: true, do: id
    %{before: Origins.leading(named ++ shared, callers(ctx.steps)), sets: sets(named, ctx.steps)}
  end

  defp method({:uses, id}), do: id
  defp method(id), do: id

  # The nodes that a home has for itself, with what each leads to: those on
  # the way from its `methods` to those where it matters that a chain is in
  # this home.
  defp own({application, calls} = home, methods, ctx) do
    foreign = Map.get(ctx.foreign, application, %{})
    ctx = Map.put(ctx, :methods, methods)
    steps = methods |> starts(home, ctx) |> forward(home, foreign, ctx, %{})

    deciding =
      for {id, _to} <- steps,
          SdmapReach.names?(calls, id) or is_map_key(foreign, id),
          do: id

    Map.take(steps, deciding |> Origins.leading(callers(steps)) |> Map.keys())
  end

  defp forward([], _home, _foreign, _ctx, seen), do: seen

  defp forward([node | rest], home, foreign, ctx, seen) do
    if is_map_key(seen, node) or not is_map_key(ctx.before, node) do
      forward(rest, home, foreign, ctx, seen)
    else
      {_application, calls} = home

      to =
        case calls do
          %{^node => named} -> along(node, named, ctx)
          _ -> Map.get(ctx.steps, node, [])
        end

      to =
        case foreign do
          %{^node => not_own} ->
            Enum.reject(to, &(match?({:contract, _}, &1) and id(&1) in not_own))

          _ ->
            to
        end

      to =
        Enum.filter(
          to,
          &(not match?({:contract, _}, &1) or SdmapReach.uses?(calls, node, id(&1)))
        )

      forward(to ++ rest, home, foreign, ctx, Map.put(seen, node, to))
    end
  end

  # What a method leads to if it makes only the calls of the methods `named`:
  # those and the code round them, past what stands for a dispatched call,
  # which other callers share, and the contracts it sends to.
  defp along(id, named, ctx) do
    {own, shared, contracts} = ctx.sets[id]
    here = &Enum.filter(&1, fn node -> MapSet.member?(own, node) end)
    # Of several that are named, the caller has chosen one, but where the chain starts.
    shared =
      for {set, declared, at} <- shared do
        only = for to <- named, MapSet.member?(set, {:only, to}), do: to
        code = for to <- named, to != declared, MapSet.member?(set, to), do: to
        chosen? = match?([_, _ | _], only ++ code) and id not in ctx.methods
        {set, at, Map.new(only, &{&1, [if(chosen?, do: {:only, &1}, else: &1)]})}
      end

    calls =
      for to <- named, nodes = [to | Map.get(ctx.outer, to, [])] do
        dispatched =
          for {set, at, chosen} <- shared,
              nodes = Map.get(chosen, to, []) ++ Enum.filter(nodes, &MapSet.member?(set, &1)),
              nodes != [],
              do: at ++ nodes

        [here.([{:at, id, to} | nodes]) | dispatched]
      end

    (here.([{:at, id, nil}]) ++ List.flatten(calls) ++ contracts) |> Enum.uniq()
  end

  # What each method leads to: a set of what it calls directly, one for each
  # dispatched call, which its callers share, with the key of the code that
  # intercepts that call in the method, and the contracts it sends to.
  defp sets(ids, steps) do
    dispatched =
      for id <- ids, step <- Map.get(steps, id, []), called?(step), uniq: true, do: step

    sets = Map.new(dispatched, &{&1, MapSet.new(Map.get(steps, &1, []))})

    Map.new(ids, fn id ->
      {shared, own} = steps |> Map.get(id, []) |> Enum.split_with(&called?/1)
      contracts = for {:contract, _} = node <- own, do: node
      own = MapSet.new(own)

      {id, {own, Enum.map(shared, &shared(&1, id, own, sets)), contracts}}
    end)
  end

  defp shared(step, id, own, sets) do
    {declared, _step} = dispatched(step)
    at = {:at, id, declared}
    {sets[step], declared, if(MapSet.member?(own, at), do: [at], else: [])}
  end

  defp called?(step), do: dispatched(step) != nil

  # The steps to where methods with nodes of homes use contracts: of a
  # shared method, only from the homes in whose application it does, and only
  # those named for the entry.
  defp uses(uses, chains, foreign) do
    for %Link{from: method, to: to} <- uses,
        homes = chains.within[method],
        homes != nil,
        from <- [
          method
          | for(n <- homes, uses?(chains.homes[n], method, to, foreign), do: {:in, n, method})
        ],
        uniq: true,
        do: {from, {:use, method, to}}
  end

  defp uses?({application, calls}, method, to, foreign),
    do:
      SdmapReach.uses?(calls, method, to) and
        to not in Map.get(Map.get(foreign, application, %{}), method, [])

  defp callers(steps) do
    for({from, to} <- steps, id <- to, uniq: true, do: {id, from})
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end
end
