# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Transactions do
  @moduledoc """
  In which transactions the methods run: in one that writes (`:writes`), in one
  that only reads (`:reads`, `@Transactional(readOnly = true)`), in one that
  writes but that its code may roll back (`:undone`, `setRollbackOnly()`), or outside of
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

  The same holds where the code rolls its transaction back without an exception:

      @Transactional
      void check(Order o) { orders.save(o); if (bad(o)) status().setRollbackOnly(); }

  The method that calls `setRollbackOnly`, and each that leads to it in the same
  transaction, may do so.

  In a transaction that a method begins or rolls back itself, each place counts for itself
  (`SdmapJavaFlow.Undoing`). Where only an exception undoes a write, it has `persists: unless_error`:

      begin(); orders.save(o); if (bad(o)) throw new Bad(); commit();
  """

  alias SdmapJavaFlow.{Classes, Undoing}
  alias SdmapReach.{CalleesFirst, Origins}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.Java

  @templates ~r/^org\.springframework\.transaction\.support\.Transaction(Template|Operations)#/
  @read_only ~r/^org\.springframework\.transaction\.support\.\w+#setReadOnly\(/

  # The states in which a write may be lost.
  @lossy [:reads, :undone]
  # The propagations that leave the transaction of the caller.
  @apart ~w(requires_new not_supported never)

  @enforce_keys [:settings, :calls, :states, :callers, :writing, :undone, :begun, :own]
  defstruct @enforce_keys

  @typedoc """
  By the ids of the methods: the `settings` of the transactional ones, what
  they call, and the `states` that they run in. For a request outside of a
  transaction, `callers` has by each method and call what leads to it, and
  `writing` the methods and the calls that lead to a transaction that writes.
  `undone` are the methods that may mark the transaction they run in to be rolled back.
  `begun` are those that begin one in their code.
  Of the methods with a transaction of their own, `own` has where it is open, and by
  called method the states that this runs in, `:outer` for that of the caller, and whether
  an exception may undo what it writes.
  """
  @type t :: %__MODULE__{
          settings: settings(),
          calls: %{String.t() => %{String.t() => call()}},
          states: %{(String.t() | call()) => [state()]},
          callers: %{(String.t() | call()) => [String.t() | call()]},
          writing: MapSet.t(String.t() | call()),
          undone: %{String.t() => true},
          begun: MapSet.t(String.t()),
          own: %{
            String.t() => {Undoing.places(), %{String.t() => {[state() | :outer], boolean()}}}
          }
        }

  @type settings :: %{String.t() => [map()]}
  @type state :: :writes | :undone | :reads | :none | :request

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
  `settings` those of the transactional methods (`settings/2`), `in_code` what
  methods do themselves (`in_code/1`), `requested` the ids of the methods that
  requests run with `:request`, `injected` the beans in the fields
  (`SdmapJavaFlow.Injection.in_fields/2`). What the callers of a
  method, and theirs, hand down to it is passed on once for each of the five
  states, so this is linear in the calls and in what the called methods may run.
  """
  @spec new(Java.t(), [Link.t()], settings(), in_code(), MapSet.t(), Classes.in_fields()) :: t()
  def new(java, links, settings, in_code, requested \\ MapSet.new(), injected \\ %{}) do
    methods = for {_, methods} <- java.methods_of, m <- methods, into: %{}, do: {m.id, m}

    calls =
      for %{type: "calls", from: from, to: to} <- links,
          is_map_key(methods, from) and is_map_key(methods, to),
          do: {from, to}

    calls = calls(calls, methods, java, injected)
    run = for {_, called} <- calls, {_, call} <- called, uniq: true, do: call
    called = for {run, _how} <- run, id <- run, into: MapSet.new(), do: id

    undone = undone(in_code, :marks, calls, settings)
    rolled = undone(in_code, :undoes, calls, settings)
    own = own(methods, calls, in_code, {undone, rolled})
    ways = {calls, undone, own}

    start =
      for {id, _method} <- methods,
          outside = if(id in requested, do: :request, else: :none),
          state <- alone(settings[id], id in called, begins?(in_code, id), outside),
          do: {id, undo(state, is_map_key(undone, id))}

    states = spread(Enum.sort(start), ways, settings, %{})
    {callers, writing} = requests(states, ways, settings)

    %__MODULE__{
      settings: settings,
      calls: calls,
      states: states,
      callers: callers,
      writing: writing,
      undone: undone,
      begun: for({id, _} <- in_code, begins?(in_code, id), into: MapSet.new(), do: id),
      own: own
    }
  end

  # What the methods do that begin a transaction, that lead to code which rolls one back
  # that others began, or that a template runs in one.
  defp own(methods, calls, in_code, {undone, rolled}) do
    begun = for {id, _} <- in_code, begins?(in_code, id), do: id

    for id <- Enum.uniq(begun ++ Map.keys(rolled) ++ in_templates(calls)),
        %{"nodes" => nodes} = flow <- [methods[id] && methods[id].attributes["control_flow"]],
        into: %{} do
      nodes = Enum.with_index(nodes)
      at = Enum.group_by(nodes, &elem(&1, 0)["method"], &elem(&1, 1))
      called = for {to, {run, _}} <- calls[id] || %{}, do: {to, at[methods[to].key] || [], run}
      # One that others began may only read.
      open = if begins?(in_code, id), do: :writes, else: :outer
      {id, places(flow, called, in_code[id] || %{}, open, &step(&1, methods, undone, rolled))}
    end
  end

  defp in_templates(calls),
    do: for({_, called} <- calls, {_, {run, {:template, _}}} <- called, id <- run, do: id)

  defp places(flow, called, in_code, open, step) do
    steps =
      for {_to, nodes, run} <- called, step = step.(run), i <- nodes, into: %{}, do: {i, step}

    places = Undoing.places(flow, Map.merge(steps, in_code))
    {places, for({to, nodes, _} <- called, into: %{}, do: {to, at(nodes, places, steps, open)})}
  end

  # The states in which code runs that is called at these nodes, and whether an exception, also
  # one of its own, may undo what it writes.
  defp at(nodes, places, steps, open) do
    undone? = &(places[&1] == :unless_error or (is_map_key(places, &1) and is_map_key(steps, &1)))
    {nodes |> Enum.map(&state(places[&1], open)) |> Enum.uniq(), Enum.any?(nodes, undone?)}
  end

  # What the methods that a call may run do with the transaction round it.
  defp step(run, methods, undone, rolled) do
    cond do
      Enum.any?(run, &is_map_key(rolled, &1)) -> :undoes
      Enum.any?(run, &is_map_key(undone, &1)) -> :marks
      Enum.any?(run, &is_map_key(methods[&1].attributes, "control_flow")) -> :throws
      true -> nil
    end
  end

  defp state(nil, _open), do: :outer
  defp state(:undone, _open), do: :undone
  defp state(_place, open), do: open

  # The states in which a method calls another one, by those that it runs in.
  defp calling(own, from, to, states) do
    case own do
      %{^from => {_places, %{^to => {[_ | _] = found, _}}}} ->
        Enum.flat_map(found, &if(&1 == :outer, do: states, else: [&1]))

      _ ->
        states
    end
  end

  defp requests(states, calls, settings) do
    steps =
      for {at, in_} <- states, :request in in_, do: {at, next(at, :request, calls, settings)}

    callers =
      for {at, next} <- steps,
          {to, :request} <- next,
          reduce: %{},
          do: (callers -> Map.update(callers, to, [at], &[at | &1]))

    begin = for {at, next} <- steps, Enum.any?(next, &(elem(&1, 1) in [:writes, :undone])), do: at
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

  @doc "The states that the node `i` of a method runs in (see `of/2`)."
  @spec at(t(), Element.t(), non_neg_integer()) :: [state()]
  def at(transactions, method, i) do
    {places, _} = Map.get(transactions.own, method.id, {%{}, %{}})
    open = if method.id in transactions.begun, do: :writes, else: :outer

    case state(places[i], open) do
      :outer -> of(transactions, method)
      state -> [state]
    end
  end

  @doc "Whether a method never runs in the transaction of its caller."
  @spec own?(t(), Element.t()) :: boolean()
  def own?(transactions, method) do
    Enum.any?(
      Map.get(transactions.settings, method.id, []),
      &(&1["propagation"] in @apart)
    )
  end

  @doc """
  The `writes` links and, of the `links` of the map, the calls of methods that
  write to relational tables (`SdmapReach.losable?/2`, among `elements`), where
  they get `persists: possible`: the first if the method only runs in
  transactions that only read or may be rolled back, the others if a method that
  they may run may do so there. Those that only an exception undoes get `unless_error`.
  """
  @spec unstored(t(), [Link.t()], [Link.t()], [Element.t()]) :: {[Link.t()], [Link.t()]}
  def unstored(transactions, writes, links, elements) do
    datasets = for %{type: "dataset"} = e <- elements, into: %{}, do: {e.id, e}
    losable? = &SdmapReach.losable?(&1, datasets[&1.to])
    writing = for link <- writes, losable?.(link), into: MapSet.new(), do: link.from

    written =
      for link <- writes,
          do: if(losable?.(link), do: Undoing.put(link, written(transactions, link)), else: link)

    {written, calls(transactions, writing, links)}
  end

  defp calls(transactions, writing, links) do
    reading =
      for {from, called} <- transactions.calls,
          states = transactions.states[from],
          {to, call} <- called,
          states = calling(transactions.own, from, to, states || []),
          uniq: true,
          do: {call, states}

    reading =
      for {{run, how}, states} = one <- reading,
          Enum.any?(run, &(&1 in writing and loses?(transactions, &1, how, states))),
          into: MapSet.new(),
          do: one

    marked =
      for %{type: "calls", from: from, to: to} = link <- links,
          call = transactions.calls |> Map.get(from, %{}) |> Map.get(to),
          states = Map.get(transactions.states, from, []),
          persists = called(transactions.own, {from, to}, {call, states}, reading),
          do: Undoing.put(link, persists)

    Enum.sort_by(marked, &Link.sort_key/1)
  end

  defp called(own, {from, to}, {call, states}, reading) do
    cond do
      {call, calling(own, from, to, states)} in reading -> "possible"
      match?(%{^from => {_, %{^to => {_, true}}}}, own) -> "unless_error"
      true -> nil
    end
  end

  defp written(%{states: states, own: own}, %{from: from} = link) do
    {places, _} = Map.get(own, from, {%{}, %{}})

    if Map.get(states, from, [:none]) -- @lossy == [],
      do: "possible",
      else: Undoing.persists(places, link.attributes["nodes"])
  end

  # Whether a method called so from one of some states may lose what it writes.
  defp loses?(%{settings: settings, undone: undone}, id, how, states) do
    states
    |> Enum.flat_map(&handed(how, settings[id], &1))
    |> Enum.any?(&(undo(&1, is_map_key(undone, id)) in @lossy))
  end

  # The state of a method where what it begins may be rolled back by its code. A
  # transaction of the caller is so already.
  defp undo(:writes, true), do: :undone
  defp undo(state, _undone?), do: state

  # The methods that may mark, or roll back, the transaction which they run in: those that
  # do it themselves, and those that call one which has none of its own.
  defp undone(in_code, step, calls, settings) do
    marks =
      for {id, steps} <- in_code, step in Map.values(steps), not begins?(in_code, id), do: id

    callers =
      for {from, called} <- calls,
          marks != [],
          not begins?(in_code, from),
          {_, {run, how}} <- called,
          to <- run,
          how != :proxy or not Enum.any?(settings[to] || [], &(&1["propagation"] in @apart)),
          reduce: %{},
          do: (callers -> Map.update(callers, to, [from], &[from | &1]))

    Origins.leading(marks, callers)
  end

  defp begins?(in_code, id), do: :begins in Map.values(Map.get(in_code, id, %{}))

  # The state of a method that something outside of the map calls. One that is
  # transactional may always be called from there.
  defp alone([_ | _] = settings, _called?, _begins?, outside),
    do: handed(:proxy, settings, outside)

  defp alone(nil, called?, begins?, outside) do
    cond do
      begins? -> [:writes, outside]
      called? and outside == :none -> []
      true -> [outside]
    end
  end

  @typedoc "What methods do with a transaction themselves, by their ids and nodes."
  @type in_code :: %{String.t() => %{non_neg_integer() => Undoing.step()}}

  @doc "What the elements of a map do so: found once, not for each artifact."
  @spec in_code([Element.t()]) :: in_code()
  def in_code(elements) do
    for %{id: id, attributes: %{"control_flow" => flow}} <- elements,
        steps = Undoing.steps(flow),
        steps != %{},
        into: %{},
        do: {id, steps}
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

  defp next({run, how}, state, {_calls, undone, _own}, settings) do
    for to <- run,
        state <- handed(how, settings[to], state),
        do: {to, undo(state, is_map_key(undone, to))}
  end

  defp next(id, state, {calls, _undone, own}, _settings) do
    for {to, call} <- Map.get(calls, id, %{}),
        state <- calling(own, id, to, [state]),
        do: {call, state}
  end

  defp handed({:template, states}, _settings, _state), do: states

  defp handed(:unknown, _settings, outer) when outer in [:writes, :undone, :request],
    do: [outer, :none]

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
