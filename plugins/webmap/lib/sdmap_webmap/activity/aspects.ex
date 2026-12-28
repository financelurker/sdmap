# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Aspects do
  @moduledoc """
  The cross-cutting behaviour of methods (see the specification's
  "Cross-cutting behaviour"), as the page draws it in activities: a frame
  for each piece of code that intercepts a method, around the method's
  whole activity and around each call of it.

  `index/2` gathers, from the map's `intercepts` links, what intercepts
  each method: the links to the method itself and to the elements it is
  in (its class, package, artifact, and the components that represent
  them), as `SdmapSdk.Aspect.Index` resolves them (with a link's `scope`),
  and, for the activity of a method, the links to the contracts
  that it offers (`exposes`, `listens`, `handles`) with `side: "in"`.

  Each frame is `[label, kind, detail]`, from the outside in, as
  `SdmapUml.Aspects` makes it, the same as in Mermaid sequence diagrams.

  A call that leaves code (`requests`, `publishes`) passes what intercepts
  the clients it goes through, then what intercepts its contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`): `leaving/3` gives
  those frames, the clients' outside, for the page to draw round the
  call's effect.

  Inside them, a call of a method that reads or writes through the life
  of entity objects has a frame for the callbacks that run there
  (`SdmapUml.Aspects.callbacks/2`), as `SdmapUml.Aspects.json/1` writes it:
  `[label, "callbacks", events, before, after]`.

  What intercepts steps of a method (`scope.nodes`) has its frames round
  these steps instead, outside those of the method that a step calls.

  An interceptor that a framework provides may be intercepted itself, such as
  the validation of a class by its checks: `provided` has that once, by the
  interceptor, and its frames name only the interceptor.
  """

  alias SdmapReach.{Concurrent, Interceptions, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapUml.Aspects

  @typedoc "What intercepts methods and contracts, by element id."
  @type t :: %{
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]},
          callbacks: %{String.t() => [Aspects.callbacks()]},
          leaving: %{{String.t(), String.t()} => [list()]},
          intercepted: %{String.t() => {[String.t()], non_neg_integer()}},
          at_steps: SdmapUml.Sequence.at_steps(),
          provided: %{String.t() => [entry()]},
          elements: %{String.t() => SdmapSdk.Element.t()},
          object: (String.t(), String.t() -> Passing.at()),
          access: Interceptions.access(),
          possible: MapSet.t({String.t(), String.t()})
        }

  @typedoc "One frame, as `SdmapUml.Aspects` describes a link."
  @type entry :: Aspects.entry()

  # How many of the methods that code intercepts its activity names.
  @shown 8

  @offering ~w(exposes listens handles)
  @leaving ~w(requests publishes)
  @contracts ~w(operation channel dataset trigger)

  @doc """
  What intercepts each method and contract of the map. `object` gives the
  object that a method calls another on (`SdmapReach.Passing.lookup/2`).
  """
  @spec index(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          (String.t(), String.t() -> SdmapReach.Passing.at())
        ) :: t()
  def index(links, by_id, object \\ fn _from, _to -> nil end) do
    intercepts = for %SdmapSdk.Link{type: "intercepts"} = l <- links, do: l

    if intercepts == [] do
      %{
        methods: %{},
        contracts: %{},
        offered: %{},
        callbacks: %{},
        leaving: %{},
        intercepted: %{},
        at_steps: %{},
        provided: %{},
        elements: %{},
        object: object,
        access: %{element: fn _id -> nil end, resolve: fn _id -> [] end},
        possible: MapSet.new()
      }
    else
      intercepts |> build(links, by_id) |> Map.put(:object, object)
    end
  end

  defp build(intercepts, links, by_id) do
    places = Index.new(by_id, links)
    intercepts_to = Enum.group_by(intercepts, & &1.to)

    access = %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts_to, &1, []),
      represented_by: &Map.get(places.represented_by, &1, []),
      resolve: &Index.interceptors(places, &1)
    }

    {to_contracts, to_code} =
      Enum.split_with(intercepts, fn l ->
        match?(%{type: t} when t in @contracts, by_id[l.to])
      end)

    methods =
      for l <- to_code,
          Index.execution?(l),
          entry = entry(l, by_id, access),
          m <- Index.places(places, l),
          reduce: %{},
          do: (acc -> Map.update(acc, m, [entry], &[entry | &1]))

    contracts =
      for l <- to_contracts,
          l.attributes["side"] == "in",
          entry = entry(l, by_id, access),
          reduce: %{},
          do: (acc -> Map.update(acc, l.to, [entry], &[entry | &1]))

    offered =
      for %SdmapSdk.Link{type: t, from: f, to: c} <- links,
          t in @offering,
          Map.has_key?(contracts, c),
          reduce: %{},
          do: (acc -> Map.update(acc, f, [c], &[c | &1]))

    %{
      methods: methods,
      contracts: contracts,
      offered: offered,
      callbacks: Aspects.callbacks(by_id, links),
      leaving: leaving_frames(links, by_id, access),
      intercepted: intercepted(methods, by_id),
      at_steps: SdmapUml.Sequence.at_steps(Map.values(by_id), intercepts_and_calls(links)),
      provided: provided(intercepts, by_id, access),
      elements: by_id,
      access: access,
      possible: SdmapReach.Returns.possible(links)
    }
  end

  # What intercepts each interceptor that a framework provides, without what
  # never runs.
  defp provided(intercepts, by_id, access) do
    for id <- intercepts |> Enum.map(& &1.to) |> Enum.uniq(),
        SdmapSdk.Aspect.provided?(by_id[id]),
        into: %{} do
      entries = for l <- access.resolve.(id), do: entry(l, by_id, access)
      {id, for(f <- Aspects.frames(entries), e <- f.entries, e.runs != :never, do: e)}
    end
  end

  defp intercepts_and_calls(links), do: Enum.filter(links, &(&1.type in ~w(intercepts calls)))

  # The methods that run where code goes on to what it intercepts (its
  # step `proceed`), by the id of that code and of each method that it
  # calls to do so: the first few by their keys, and how many there are.
  defp intercepted(methods, by_id) do
    marked =
      for {id, %{source: source, key: key, attributes: %{"steps" => _} = a}} <- by_id,
          nodes = for(%{"kind" => "proceed", "nodes" => [i | _]} <- a["steps"], do: i),
          nodes != [],
          into: %{},
          do: {{source, key}, {id, called_at(nodes, a["control_flow"]["nodes"])}}

    by_code =
      for {method, entries} <- methods,
          %{link: %{from: code}} <- entries,
          reduce: %{},
          do: (acc -> Map.update(acc, code, [method], &[method | &1]))

    for {code, methods} <- by_code,
        %{source: source, key: key} <- [by_id[code]],
        id <- going_on([key], source, marked, %{}),
        reduce: %{} do
      acc -> Map.update(acc, id, methods, &(methods ++ &1))
    end
    |> Map.new(fn {id, methods} ->
      methods = methods |> Enum.uniq() |> Enum.sort_by(&{by_id[&1].key, &1})
      {id, {Enum.take(methods, @shown), length(methods)}}
    end)
  end

  defp called_at(numbers, nodes) do
    nodes = List.to_tuple(nodes)
    for i <- numbers, %{"method" => key} <- [elem(nodes, i)], do: key
  end

  defp going_on([], _source, _marked, ids), do: Map.keys(ids)

  defp going_on([key | rest], source, marked, ids) do
    case marked[{source, key}] do
      {id, called} ->
        if is_map_key(ids, id),
          do: going_on(rest, source, marked, ids),
          else: going_on(called ++ rest, source, marked, Map.put(ids, id, true))

      nil ->
        going_on(rest, source, marked, ids)
    end
  end

  # The frames of each call that leaves code and passes any, by the ids
  # of the calling method and the contract.
  defp leaving_frames(links, by_id, access) do
    for %SdmapSdk.Link{type: t} = l <- Enum.sort_by(links, &SdmapSdk.Link.sort_key/1),
        t in @leaving,
        {contract, clients} =
          access |> Index.outgoing(l) |> Enum.split_with(&Map.has_key?(&1.attributes, "side")),
        frames =
          frames(Enum.map(clients, &entry(&1, by_id, access))) ++
            frames(Enum.map(contract, &entry(&1, by_id, access))),
        frames != [],
        reduce: %{} do
      acc -> Map.put_new(acc, {l.from, l.to}, frames)
    end
  end

  # A link with what intercepts its code.
  defp entry(link, by_id, access),
    do: link |> Interceptions.nested(access) |> Aspects.entry(by_id)

  @doc """
  The frames of a method's activity, outermost first: what intercepts the
  method and the contracts it offers, as `json` writes each frame, or `[]`.
  """
  @spec own(t(), String.t(), (Aspects.frame() -> list())) :: [list()]
  def own(index, method_id, json \\ & &1.json),
    do: index |> own_entries(method_id) |> frames(json)

  @doc "The ids of the code that those frames stand for, without what never runs."
  @spec own_code(t(), String.t()) :: [String.t()]
  def own_code(index, method_id) do
    {ids, _place} = index |> own_entries(method_id) |> code()
    ids
  end

  # The ids of the code of entries at one place, with that round it, without
  # what never runs, and whether the place itself runs.
  defp code(entries) do
    by_link = Map.new(entries, &{&1.link, &1})
    {runs, place} = by_link |> Map.keys() |> Index.runs()
    {for({link, runs} <- runs, runs != :never, id <- Aspects.ids(by_link[link]), do: id), place}
  end

  defp own_entries(index, method_id) do
    contracts = Map.get(index.offered, method_id, [])

    passed(index, method_id, nil, nil) ++
      Enum.flat_map(contracts, &Map.get(index.contracts, &1, []))
  end

  @doc """
  The frames around a call of `callee` from the method `caller` (nil for
  code outside the map), outermost first, and whether the code they stand for lets it run
  (`SdmapSdk.Aspect.Index.runs/1`), or a call before it that may not
  return (`SdmapReach.Returns`). Only what the call passes is there
  (`SdmapReach.Passing.passes/4`): a call on the same object does not pass
  a proxy. The callbacks of the callee's accesses come last.
  `json` writes each frame but these. With the key of a `class`, the call
  is one on an object of that class. `at_step` are the links that intercept
  the step of the caller that calls (`round/3`): their frames come first.
  """
  @spec call(
          t(),
          String.t(),
          String.t() | nil,
          SdmapSdk.Element.t() | nil,
          (Aspects.frame() -> list()),
          String.t() | nil,
          [SdmapSdk.Link.t()]
        ) :: {[list()], Index.runs()}
  def call(
        index,
        callee,
        callee_class,
        caller,
        json \\ & &1.json,
        class \\ nil,
        at_step \\ []
      ) do
    entries =
      Enum.map(at_step, &entry(&1, index.elements, index.access)) ++
        passed(index, callee, callee_class, caller, class)

    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    may? = runs == :always and caller != nil and {caller.id, callee} in index.possible
    {frames(entries, json) ++ callbacks(index, callee), if(may?, do: :possible, else: runs)}
  end

  @doc """
  The frames round a step that calls no method of the map, from the links
  that intercept it, and whether they let it run.
  """
  @spec step(t(), [SdmapSdk.Link.t()], (Aspects.frame() -> list())) :: {[list()], Index.runs()}
  def step(index, at_step, json) do
    entries = Enum.map(at_step, &entry(&1, index.elements, index.access))
    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    {frames(entries, json), runs}
  end

  @doc """
  What intercepts the steps of the method `id`, by the number of the node
  in its `control_flow`.
  """
  @spec at_steps(t(), String.t()) :: %{non_neg_integer() => [SdmapSdk.Link.t()]}
  def at_steps(index, id),
    do: with(%{nodes: nodes} <- index.at_steps[id], do: nodes) || %{}

  @doc "What intercepts every step of the method `caller` that calls `callee`."
  @spec round(t(), String.t() | nil, String.t()) :: [SdmapSdk.Link.t()]
  def round(index, caller, callee),
    do: with(%{round: round} <- index.at_steps[caller], do: round[callee]) || []

  @doc """
  What the code of a frame does before and after what it frames, each
  entry with the key of its effects there (see
  `SdmapWebmap.Activity.effects/6`), in the order it runs, without what
  never runs. Code round it whose place to go on is not known counts as
  before it.
  """
  @spec sides(Aspects.frame(), map()) :: {[{entry(), term()}], [{entry(), term()}]}
  def sides(%{entries: entries}, effects) do
    {before, later} =
      entries |> Enum.reject(&(&1.runs == :never)) |> Enum.split_with(&Aspects.before?(&1.link))

    before = Enum.map(before, &sides_of(&1, effects))
    later = Enum.map(later, &sides_of(&1, effects))

    {Enum.flat_map(before, &elem(&1, 0)),
     Enum.flat_map(before, &elem(&1, 1)) ++ Enum.flat_map(later, fn {a, b} -> a ++ b end)}
  end

  # What code does up to where it goes on, and behind that, each with what
  # the code round it does.
  defp sides_of(%{link: %{from: id}} = entry, effects) do
    {before, later} = Enum.split_with(entry.round, &Aspects.before?(&1.link))

    before = Enum.map(before, &sides_of(&1, effects))
    first = Enum.flat_map(before, &elem(&1, 0))
    last = before |> Enum.reverse() |> Enum.flat_map(&elem(&1, 1))

    last =
      last ++
        Enum.flat_map(later, fn e ->
          {a, b} = sides_of(e, effects)
          a ++ b
        end)

    if is_map_key(effects, {:ahead, id}) or is_map_key(effects, {:behind, id}),
      do: {first ++ [{entry, {:ahead, id}}], [{entry, {:behind, id}} | last]},
      else: {first ++ [{entry, id} | last], []}
  end

  defp passed(index, callee, callee_class, caller, class \\ nil) do
    at = caller && index.object.(caller.id, callee)
    at = if class, do: Passing.on(at, [class]), else: at
    caller_class = caller && caller.parent

    index.methods
    |> Map.get(callee, [])
    |> Enum.flat_map(fn entry ->
      case Passing.passes(entry.link, at, caller_class, callee_class) do
        :yes -> [entry]
        :maybe -> [Aspects.possible(entry)]
        :no -> []
      end
    end)
  end

  @doc """
  What a call of `callee` runs (see `call/4`), if something intercepts it:
  the ids of the code that intercepts it, and of the callee, without what
  never runs; else `nil`.
  """
  @spec running(t(), String.t(), String.t() | nil, SdmapSdk.Element.t() | nil) ::
          [String.t()] | nil
  def running(index, callee, callee_class, caller) do
    round = if caller, do: round(index, caller.id, callee), else: []
    round = Enum.map(round, &entry(&1, index.elements, index.access))

    case round ++ passed(index, callee, callee_class, caller) do
      [] ->
        nil

      entries ->
        {ids, place} = code(entries)
        if place == :never, do: ids, else: [callee | ids]
    end
  end

  @doc "Whether a call (see `call/4`) runs beside its caller."
  @spec async?(t(), String.t(), String.t() | nil, SdmapSdk.Element.t(), map()) :: boolean()
  def async?(index, callee, callee_class, caller, by_id) do
    index
    |> passed(callee, callee_class, caller)
    |> Enum.any?(&Concurrent.async?(by_id[&1.link.from]))
  end

  @doc "The callback frames round a call of a method, as JSON, or `[]`."
  @spec callbacks(t(), String.t()) :: [list()]
  def callbacks(index, method_id),
    do: index |> Map.get(:callbacks, %{}) |> Map.get(method_id, []) |> Enum.map(&Aspects.json/1)

  @doc """
  The frames round a call from the method `method_id` that leaves code
  to the contract `contract_id`, outermost first, as JSON, or `[]`.
  """
  @spec leaving(t(), String.t(), String.t()) :: [list()]
  def leaving(index, method_id, contract_id),
    do: index |> Map.get(:leaving, %{}) |> Map.get({method_id, contract_id}, [])

  defp frames(entries, json \\ & &1.json), do: entries |> Aspects.frames() |> Enum.map(json)
end
