# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Aspects do
  @moduledoc """
  The cross-cutting behaviour of methods (see the specification's
  "Cross-cutting behaviour"), as the page draws it in activities and
  sequences: code that intercepts a method as steps before and after the method
  and its calls, or round them, anything else as a text there, as
  `SdmapUml.Aspects.placed/2` tells it, the same as in Mermaid sequence diagrams.

  `index/3` has what intercepts each method and the contracts that it offers
  (`SdmapUml.Interceptors`), with what only the page shows.

  A call that leaves code (`requests`, `publishes`) passes what intercepts
  the clients it goes through, then what intercepts its contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`): `leaving/3` gives
  those, the clients' outside.

  Inside them, a call of a method that reads or writes through the life
  of entity objects has the callbacks that run there
  (`SdmapUml.Aspects.callbacks/3`): as steps if the method has no code of its
  own, such as that of a repository that a framework implements; else they run
  somewhere in it, and the call names them.

  What intercepts steps of a method (`scope.nodes`) is at these steps instead,
  outside what intercepts the method that a step calls.

  An interceptor that a framework provides may be intercepted itself, such as
  the validation of a class by its checks: `provided` has that once, by the
  interceptor, and what it intercepts names only the interceptor.
  """

  alias SdmapReach.{Concurrent, Interceptions, Passing, Transaction}
  alias SdmapSdk.Aspect.Index
  alias SdmapUml.{Aspects, Interceptors}

  @typedoc """
  What intercepts methods and contracts, by element id, and for the steps of code
  round a call the `effects` by method and the calls in `reading`
  (`SdmapWebmap.Activity.effects/4`).
  """
  @type t :: %{
          optional(:effects) => %{term() => term()},
          optional(:reading) => %{{String.t(), String.t()} => String.t()},
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]},
          callbacks: %{String.t() => [Aspects.callbacks()]},
          leaving: %{{String.t(), String.t()} => {[entry()], String.t() | nil}},
          intercepted: %{String.t() => {[String.t()], non_neg_integer()}},
          at_steps: SdmapUml.Sequence.at_steps(),
          provided: %{String.t() => [entry()]},
          elements: %{String.t() => SdmapSdk.Element.t()},
          object: (String.t(), String.t() -> Passing.at()),
          access: Interceptions.access(),
          possible: MapSet.t({String.t(), String.t()})
        }

  @typedoc "What runs at a place, in order, and the text there (see `SdmapUml.Aspects`)."
  @type place :: {[Aspects.item() | {:part, entry(), :before | :after, term()}], String.t() | nil}

  @typedoc "One link, as `SdmapUml.Aspects` describes it."
  @type entry :: Aspects.entry()

  # How many of the methods that code intercepts its activity names.
  @shown 8

  @leaving ~w(requests publishes)

  @doc """
  What intercepts each method and contract of the map (`index`, see
  `SdmapUml.Interceptors.new/3`), with what only the page shows.
  """
  @spec index(
          Interceptors.t(),
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()}
        ) :: t()
  def index(index, links, by_id) do
    if index.elements == %{} do
      Map.merge(index, %{leaving: %{}, intercepted: %{}, provided: %{}, possible: MapSet.new()})
    else
      Map.merge(index, %{
        leaving: outgoing(links, by_id, index.access),
        intercepted: intercepted(index.methods, by_id),
        provided: provided(links, by_id, index.access),
        possible: SdmapReach.Returns.possible(links)
      })
    end
  end

  @doc "The index with what `SdmapWebmap.Activity.effects/4` found."
  @spec with_effects(t(), %{by_method: map(), reading: map()}) :: t()
  def with_effects(index, effects),
    do: Map.merge(index, %{effects: effects.by_method, reading: effects.reading})

  # What intercepts each interceptor that a framework provides.
  defp provided(links, by_id, access) do
    for %{type: "intercepts", to: id} <- links,
        SdmapSdk.Aspect.provided?(by_id[id]),
        uniq: true,
        into: %{} do
      {id, for(l <- access.resolve.(id), do: Interceptors.entry(l, by_id, access))}
    end
  end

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
      for {method, entries} when is_map_key(by_id, method) <- methods,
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

  # What each call that leaves code passes, by the ids of the calling method and
  # the contract.
  defp outgoing(links, by_id, access) do
    for %SdmapSdk.Link{type: t} = l <- Enum.sort_by(links, &SdmapSdk.Link.sort_key/1),
        t in @leaving,
        {contract, clients} =
          access |> Index.outgoing(l) |> Enum.split_with(&Map.has_key?(&1.attributes, "side")),
        clients != [] or contract != [],
        reduce: %{} do
      acc ->
        placed = fn links ->
          links |> Enum.map(&Interceptors.entry(&1, by_id, access)) |> Aspects.placed()
        end

        {{outer, text}, {inner, also}} = {placed.(clients), placed.(contract)}
        Map.put_new(acc, {l.from, l.to}, {outer ++ inner, also(text, also)})
    end
  end

  @doc "Two texts at one place as one."
  @spec also(String.t() | nil, String.t() | nil) :: String.t() | nil
  def also(nil, also), do: also
  def also(text, nil), do: text
  def also(text, same) when text == same, do: text
  def also(text, also), do: Aspects.joined([text, also])

  @doc "What stands at the step of an entry: its note and the text of what intercepts it."
  @spec note(entry()) :: String.t() | nil
  def note(%{round: round} = entry),
    do: also(Aspects.note(entry), round |> Aspects.placed() |> elem(1))

  @doc "What runs round a method's whole activity: what intercepts it and the contracts it offers."
  @spec own(t(), String.t()) :: place()
  def own(index, method_id), do: place(index, Interceptors.own(index, method_id), [])

  @doc "What a method does with the transaction of its caller, if the call passes what intercepts it."
  @spec scope(t(), String.t()) :: Transaction.scope()
  def scope(index, method_id), do: index |> Interceptors.own(method_id) |> scope_of(index)

  @doc "What a call (see `call/7`) does with the transaction of its caller."
  @spec scope(t(), SdmapSdk.Element.t(), SdmapSdk.Element.t() | nil, String.t() | nil) ::
          Transaction.scope()
  def scope(index, callee, caller, class),
    do: index |> Interceptors.passed(callee.id, callee.parent, caller, class) |> scope_of(index)

  defp scope_of(entries, index),
    do: entries |> Enum.map(&{&1.link, index.elements[&1.link.from]}) |> Transaction.scope()

  defp place(index, entries, callbacks, outgoing \\ {[], nil}) do
    {steps, also} = Aspects.placed(entries, callbacks)
    {out, text} = outgoing
    {(steps ++ out) |> Aspects.items() |> parts(index), also(also, text)}
  end

  # Code round a place that does something the map knows has a step for what it
  # does before it goes on, and one for what it does after that. Code whose
  # place to go on is not known counts as before it.
  defp parts(items, %{effects: effects} = index) do
    Enum.map(items, fn
      {:round, %{link: %{from: id}} = entry, inner} ->
        split? = is_map_key(effects, {:ahead, id}) or is_map_key(effects, {:behind, id})
        {ahead, behind} = if split?, do: {{:ahead, id}, {:behind, id}}, else: {id, nil}
        before = part(entry, :before, ahead, effects)
        {:round, entry, before ++ parts(inner, index) ++ part(entry, :after, behind, effects)}

      item ->
        item
    end)
  end

  defp parts(items, _index), do: items

  defp part(entry, side, key, effects),
    do: if(effects[key], do: [{:part, entry, side, key}], else: [])

  @doc """
  What runs at a call of `callee` from the method `caller` (nil for
  code outside the map), and whether that lets it run
  (`SdmapSdk.Aspect.Index.runs/1`), or a call before it that may not
  return (`SdmapReach.Returns`). Only what the call passes is there
  (`SdmapReach.Passing.passes/4`): a call on the same object does not pass
  a proxy. With the key of a `class`, the call
  is one on an object of that class. `at_step` is what runs at the step of the
  caller that calls (`at_steps/2`), outside the others, and
  `outgoing` is what the call passes as it leaves code (`leaving/3`).
  """
  @spec call(
          t(),
          String.t(),
          String.t() | nil,
          SdmapSdk.Element.t() | nil,
          String.t() | nil,
          SdmapUml.Sequence.at_step(),
          {[entry()], String.t() | nil}
        ) :: {place(), Index.runs()}
  def call(
        index,
        callee,
        callee_class,
        caller,
        class \\ nil,
        {links, at_step} \\ {[], []},
        outgoing \\ {[], nil}
      ) do
    entries =
      Enum.map(links, &Interceptors.entry(&1, index.elements, index.access)) ++
        Interceptors.passed(index, callee, callee_class, caller, class)

    # Those of a method with code run somewhere in it.
    callbacks =
      at_step ++
        Enum.map(called_back(index, caller, callee), &if(&1.nodes == [], do: &1, else: named(&1)))

    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    may? = runs == :always and caller != nil and {caller.id, callee} in index.possible
    {place(index, entries, callbacks, outgoing), if(may?, do: :possible, else: runs)}
  end

  @doc "Whether callbacks run at the calls of a method: the map does not have its code."
  @spec calls_back?(t(), String.t()) :: boolean()
  def calls_back?(index, id), do: Enum.any?(called_back(index, nil, id), &(&1.nodes == []))

  # Where a transaction only reads, the caller is the lambda that calls.
  defp called_back(index, caller, id) do
    from = caller && index |> Map.get(:reading, %{}) |> Map.get({caller.id, id}, caller.id)
    index |> Map.get(:callbacks, %{}) |> Aspects.at_call(caller && %{caller | id: from}, id)
  end

  # Callbacks as a text.
  defp named(%{before: before, after: later} = callbacks) do
    named = &Enum.map(&1, fn e -> %{e | flow: false} end)
    %{callbacks | before: named.(before), after: named.(later)}
  end

  @doc """
  What runs at a step that calls no method of the map (see `call/7`), and
  whether that lets it run.
  """
  @spec step(t(), SdmapUml.Sequence.at_step(), {[entry()], String.t() | nil}) ::
          {place(), Index.runs()}
  def step(index, {links, callbacks}, outgoing \\ {[], nil}) do
    entries = Enum.map(links, &Interceptors.entry(&1, index.elements, index.access))
    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    {place(index, entries, callbacks, outgoing), runs}
  end

  @doc "What runs at an interceptor that a framework provides, in no fixed order."
  @spec provided(t(), String.t()) :: place()
  def provided(index, id) do
    entries = Enum.map(index.provided[id], &%{&1 | side: :before})
    {items, also} = place(index, entries, [])
    {List.delete(items, :place), also}
  end

  @doc """
  What intercepts the steps of the method `id` and the callbacks that run there,
  by the number of the node in its `control_flow`.
  """
  @spec at_steps(t(), String.t()) :: %{non_neg_integer() => SdmapUml.Sequence.at_step()}
  def at_steps(index, id) do
    links = with(%{nodes: nodes} <- index.at_steps[id], do: nodes) || %{}
    callbacks = index |> called_back(nil, id) |> Aspects.by_node()

    Map.new(Map.keys(links) ++ Map.keys(callbacks), fn node ->
      {node, {Map.get(links, node, []), Map.get(callbacks, node, [])}}
    end)
  end

  @doc "Whether a call (see `call/7`) runs beside its caller."
  @spec async?(t(), String.t(), String.t() | nil, SdmapSdk.Element.t(), map()) :: boolean()
  def async?(index, callee, callee_class, caller, by_id) do
    index
    |> Interceptors.passed(callee, callee_class, caller)
    |> Enum.any?(&Concurrent.async?(by_id[&1.link.from]))
  end

  @doc """
  What a call from the method `method_id` that leaves code to the contract
  `contract_id` passes, the outermost first, and the text there.
  """
  @spec leaving(t(), String.t(), String.t()) :: {[entry()], String.t() | nil}
  def leaving(index, method_id, contract_id),
    do: index |> Map.get(:leaving, %{}) |> Map.get({method_id, contract_id}, {[], nil})
end
