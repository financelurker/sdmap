# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Transactions do
  @moduledoc """
  In which transactions the methods run: in one that writes (`:writes`), in one
  that only reads (`:reads`, `@Transactional(readOnly = true)`), or outside of
  one (`:none`), in an HTTP request for which JPA keeps the loaded objects until
  its end (`:request`, Spring Boot's `spring.jpa.open-in-view`).

  A method runs in one if it is transactional and its proxy is passed, or if its
  callers run in one, so several of these may hold. A transaction round
  another one decides; `REQUIRES_NEW` begins its own. If a method has several
  settings, such as those of an annotation and of XML, each may be the one that
  counts.

  JPA does not store what code saves in a transaction that only reads, and
  a database may refuse other writes there. `unstored/3` marks these writes with
  `persists: possible`:

      @Transactional(readOnly = true)
      void pay(Order o) { orders.save(o); }

  Here `save` runs, but its write may be lost. As others may call `save` in a
  transaction that writes, the call has the mark, not the write.
  """

  alias SdmapJavaFlow.Classes
  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Aspect, ControlFlow, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.Java

  @begins ~r/^(jakarta|javax)\.persistence\.EntityTransaction#begin|TransactionManager#getTransaction\(/
  @templates ~r/^org\.springframework\.transaction\.support\.Transaction(Template|Operations)#/
  @read_only ~r/^org\.springframework\.transaction\.support\.\w+#setReadOnly\(/

  @enforce_keys [:settings, :calls, :states, :callers, :writing]
  defstruct @enforce_keys

  @typedoc """
  By the ids of the methods: the `settings` of the transactional ones, what
  they call, and the `states` that they run in. For a request outside of a
  transaction, `callers` has by each method and call what leads to it, and
  `writing` the methods and the calls that lead to a transaction that writes.
  """
  @type t :: %__MODULE__{
          settings: settings(),
          calls: %{String.t() => %{String.t() => call()}},
          states: %{(String.t() | call()) => [state()]},
          callers: %{(String.t() | call()) => [String.t() | call()]},
          writing: MapSet.t(String.t() | call())
        }

  @type settings :: %{String.t() => [map()]}
  @type state :: :writes | :reads | :none | :request

  # The methods that a call may run, by the class of the object, and how. Many
  # calls share one, so that the work does not grow with calls times methods.
  @type call :: {[String.t()], how()}

  # How a method is called: through its proxy, past it (`:inside`), as a
  # lambda that a `TransactionTemplate` runs in one of some states, or as one that
  # is run at an unknown time.
  @type how :: :proxy | :inside | {:template, [state()]} | :unknown

  @doc """
  The settings of the transactional methods of an artifact by their ids, from the
  links of `SdmapSpring.Aspects`: one to a class stands for its methods.
  """
  @spec settings(Java.t(), [Link.t()]) :: settings()
  def settings(java, aspects) do
    from = Aspect.id(java.artifact, "spring", "transaction")
    index = Index.new(java.by_id, [])

    for %Link{type: "intercepts", from: ^from} = link <- aspects,
        id <- Index.places(index, link),
        reduce: %{} do
      settings ->
        one = link.attributes["transaction"] || %{}
        Map.update(settings, id, [one], &Enum.uniq([one | &1]))
    end
  end

  @doc """
  The transactions of the methods. `links` are those of the map so far,
  `settings` those of the transactional methods (`settings/2`), `requested` the
  ids of the methods that requests run with `:request`, `injected` the beans in
  the fields (`SdmapSpring.Injection.in_fields/2`). What the callers of a
  method, and theirs, hand down to it is passed on once for each of the four
  states, so this is linear in the calls and in what the called methods may run.
  """
  @spec new(Java.t(), [Link.t()], settings(), MapSet.t(String.t()), Classes.in_fields()) :: t()
  def new(java, links, settings, requested \\ MapSet.new(), injected \\ %{}) do
    methods = for {_, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}

    calls =
      for %{type: "calls", from: from, to: to} <- links,
          is_map_key(methods, from) and is_map_key(methods, to),
          do: {from, to}

    calls = calls(calls, methods, java, injected)
    run = for {_, called} <- calls, {_, call} <- called, uniq: true, do: call
    called = for {run, _how} <- run, id <- run, into: MapSet.new(), do: id

    start =
      for {id, method} <- methods,
          outside = if(id in requested, do: :request, else: :none),
          state <- alone(settings[id], id in called, method, outside),
          do: {id, state}

    states = spread(Enum.sort(start), calls, settings, %{})
    {callers, writing} = requests(states, calls, settings)

    %__MODULE__{
      settings: settings,
      calls: calls,
      states: states,
      callers: callers,
      writing: writing
    }
  end

  defp requests(states, calls, settings) do
    steps =
      for {at, in_} <- states, :request in in_, do: {at, next(at, :request, calls, settings)}

    callers =
      for {at, next} <- steps,
          {to, :request} <- next,
          reduce: %{},
          do: (callers -> Map.update(callers, to, [at], &[at | &1]))

    begin = for {at, next} <- steps, List.keymember?(next, :writes, 1), do: at
    groups = CalleesFirst.order(begin, callers)
    {callers, for({group, _} <- groups, at <- group, into: MapSet.new(), do: at)}
  end

  @doc """
  The ids of the methods that a method calls so that, in a request outside of a
  transaction, one that writes begins.
  """
  @spec writing(t(), Element.t()) :: [String.t()]
  def writing(transactions, method) do
    for {to, call} <- Map.get(transactions.calls, method.id, %{}),
        call in transactions.writing,
        do: to
  end

  @doc "The states that a method runs in; none if only methods that never run call it."
  @spec of(t(), Element.t()) :: [state()]
  def of(transactions, method), do: Map.get(transactions.states, method.id, [])

  @doc "Whether a method never runs in the transaction of its caller."
  @spec own?(t(), Element.t()) :: boolean()
  def own?(transactions, method) do
    Enum.any?(
      Map.get(transactions.settings, method.id, []),
      &(&1["propagation"] in ~w(requires_new not_supported never))
    )
  end

  @doc """
  The `writes` links and, of the `links` of the map, the calls of methods that
  write to relational tables (`SdmapReach.losable?/2`, among `elements`), where
  they get `persists: possible`: the first if the method only runs in
  transactions that only read, the others if a method that they may run may do
  so there.
  """
  @spec unstored(t(), [Link.t()], [Link.t()], [Element.t()]) :: {[Link.t()], [Link.t()]}
  def unstored(transactions, writes, links, elements) do
    datasets = for %{type: "dataset"} = e <- elements, into: %{}, do: {e.id, e}
    losable? = &SdmapReach.losable?(&1, datasets[&1.to])
    writing = for link <- writes, losable?.(link), into: MapSet.new(), do: link.from

    reading =
      for {from, called} <- transactions.calls,
          states = transactions.states[from],
          {_to, call} <- called,
          uniq: true,
          do: {call, states}

    reading =
      for {{run, how}, states} = one <- reading,
          Enum.any?(
            run,
            &(&1 in writing and :reads in ran(how, transactions.settings[&1], states))
          ),
          into: MapSet.new(),
          do: one

    calls =
      for %{type: "calls", from: from, to: to} = link <- links,
          call = transactions.calls |> Map.get(from, %{}) |> Map.get(to),
          {call, Map.get(transactions.states, from)} in reading,
          do: possible(link)

    lost? = &(losable?.(&1) and transactions.states[&1.from] == [:reads])
    calls = Enum.sort_by(calls, &Link.sort_key/1)
    {Enum.map(writes, &if(lost?.(&1), do: possible(&1), else: &1)), calls}
  end

  defp ran(how, settings, states), do: Enum.flat_map(states, &handed(how, settings, &1))

  defp possible(link), do: %{link | attributes: Map.put(link.attributes, "persists", "possible")}

  # The state of a method that something outside of the map calls. One that is
  # transactional may always be called from there.
  defp alone([_ | _] = settings, _called?, _method, outside),
    do: handed(:proxy, settings, outside)

  defp alone(nil, called?, method, outside) do
    cond do
      begins?(method) -> [:writes, outside]
      called? and outside == :none -> []
      true -> [outside]
    end
  end

  defp begins?(method) do
    Enum.any?(
      ControlFlow.nodes(method.attributes["control_flow"]),
      &(is_binary(&1["method"]) and &1["method"] =~ @begins)
    )
  end

  # What a call of a transactional method makes of the caller's state.
  defp within(%{"propagation" => p}, outer) when p in ~w(not_supported never),
    do: [if(outer == :request, do: outer, else: :none)]

  defp within(%{"propagation" => "supports"}, outer), do: [outer]

  defp within(%{"propagation" => "requires_new"} = s, _outer),
    do: within(Map.delete(s, "propagation"), :none)

  defp within(%{"read_only" => true}, outer) when outer in [:none, :request], do: [:reads]
  defp within(_settings, outer) when outer in [:none, :request], do: [:writes]
  defp within(_settings, outer), do: [outer]

  defp spread([], _calls, _settings, found), do: found

  defp spread([{id, state} | rest], calls, settings, found) do
    known = Map.get(found, id, [])

    if state in known do
      spread(rest, calls, settings, found)
    else
      next = next(id, state, calls, settings)
      spread(next ++ rest, calls, settings, Map.put(found, id, [state | known]))
    end
  end

  defp next({run, how}, state, _calls, settings),
    do: for(to <- run, state <- handed(how, settings[to], state), do: {to, state})

  defp next(id, state, calls, _settings),
    do: for({_to, call} <- Map.get(calls, id, %{}), do: {call, state})

  defp handed({:template, states}, _settings, _state), do: states
  defp handed(:unknown, _settings, outer) when outer in [:writes, :request], do: [outer, :none]
  defp handed(:proxy, [_ | _] = settings, state), do: Enum.flat_map(settings, &within(&1, state))
  defp handed(_how, _settings, state), do: [state]

  # The calls of each method: the called one, with what runs and how: past its proxy
  # (`:inside`), through it, as a lambda that a `TransactionTemplate` runs, or
  # one that is run at an unknown time.
  defp calls(calls, methods, java, injected) do
    by_method = Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1))
    on = &receivers(&3[methods[&1].key], methods[&2], methods[&1], java, injected)

    sites =
      for {from, called} <- by_method, into: %{} do
        nodes = Map.get(methods[from].attributes["control_flow"] || %{}, "nodes", [])
        by_key = nodes |> Enum.with_index() |> Enum.group_by(fn {n, _} -> n["method"] end)

        {from,
         {for(to <- called, do: {to, by_key[methods[to].key], on.(to, from, by_key)}),
          users(nodes), template(by_key)}}
      end

    on = for {_, {called, _, _}} <- sites, {to, _, on} <- called, uniq: true, do: {to, on}
    concrete = Classes.concrete(java, :all)
    copies = methods |> Map.values() |> Enum.group_by(& &1.key)
    found = &run(java, {concrete, copies}, methods[&1], &2)
    run = Map.new(on, fn {to, on} = key -> {key, found.(to, on)} end)

    Map.new(sites, fn {from, {called, users, template}} ->
      {from,
       Map.new(called, fn {to, at, on} ->
         {to, {run[{to, on}], how(at, users, template)}}
       end)}
    end)
  end

  defp users(nodes) do
    for %{"kind" => "call", "from" => values} = n <- Enum.reverse(nodes),
        %{"node" => at} <- values,
        into: %{},
        do: {at, n}
  end

  # Which template the code sets to read only is not looked at.
  defp template(by_key) do
    reads? = Enum.any?(Map.keys(by_key), &(is_binary(&1) and &1 =~ @read_only))
    {:template, if(reads?, do: [:writes, :reads], else: [:writes])}
  end

  # The classes that the called objects are of, nil for that of the method,
  # or `[]` where the call runs the named method alone. An object in a field is a
  # bean that is injected there, if these are known.
  defp receivers(nil, _caller, _called, _java, _injected), do: []

  defp receivers(at, caller, called, java, injected) do
    [[owner, _], [_, signature]] =
      for m <- [caller, called], do: String.split(m.key, "#", parts: 2)

    receivers =
      for {%{"dispatch" => true} = n, _} <- at, uniq: true do
        with %{"field" => field, "of" => %{"this" => true}} <- n["on"],
             {classes, true} <-
               Classes.objects(java, owner, {:field, field}, signature, injected, :all) do
          classes
        else
          _ -> [n["receiver"]]
        end
      end

    receivers |> Enum.concat() |> Enum.uniq() |> Enum.sort()
  end

  # A method without code in the classes below, such as one of a repository, is
  # the one that runs. Of a class that several JARs have, any copy may.
  defp run(java, {concrete, copies}, method, on) do
    [owner, signature] = String.split(method.key, "#", parts: 2)

    found =
      for class <- on,
          below <- Map.get(concrete, class || owner, []),
          found = Classes.runs(java, below, signature, :all),
          copy <- copies[found.key],
          copy.attributes == found.attributes,
          uniq: true,
          do: copy.id

    if found == [], do: [method.id], else: Enum.sort(found)
  end

  defp how(nil, _users, _template), do: :proxy

  defp how([{%{"lambda" => true} = node, at} | _], users, template),
    do: lambda(node, users[at] || %{}, template)

  defp how(nodes, _users, _template),
    do:
      if(Enum.all?(nodes, fn {n, _} -> n["on"] == %{"this" => true} end),
        do: :inside,
        else: :proxy
      )

  defp lambda(node, user, template) do
    cond do
      (user["method"] || "") =~ @templates -> template
      node["kept"] || user["parallel"] -> :unknown
      true -> :inside
    end
  end
end
