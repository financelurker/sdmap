# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Transactions do
  @moduledoc """
  In which transactions the methods run: in one that writes (`:writes`), in one
  that only reads (`:reads`, `@Transactional(readOnly = true)`), in one that
  writes but that its code may roll back (`:undone`, `setRollbackOnly()`), or outside of
  one (`:none`), once one has ended, as Spring calls the listeners of the events in it
  (`:over`), in an HTTP request for which JPA keeps the loaded objects until
  its end (`:request`, Spring Boot's `spring.jpa.open-in-view`).

  A method runs in one if it is transactional and its proxy is passed, or if its
  callers run in one, so several of these may hold. A transaction round
  another one decides; `REQUIRES_NEW` begins its own. If a method has several
  settings, such as those of an annotation and of XML, each may be the one that
  counts.

  A transaction belongs to its thread: what runs in one of its own (`@Async`, a new thread,
  an executor) starts without. What publishes an event calls its `synchronous` listeners in its thread.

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
  transaction, may do so. So does a transactional method that always ends with an exception
  for which Spring rolls back (`rollbackFor`, `noRollbackFor`). In a listener that runs after
  the commit, JPA does not store what code saves outside of a transaction of its own.

  In a transaction that a method begins or rolls back itself, each place counts for itself
  (`SdmapJavaFlow.Undoing`). Where only an exception undoes a write, it has `persists: unless_error`:

      begin(); orders.save(o); if (bad(o)) throw new Bad(); commit();
  """

  alias SdmapJavaArchive.{Concurrent, Exceptions}
  alias SdmapJavaFlow.{Classes, Undoing}
  alias SdmapReach.{CalleesFirst, Origins}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.Java

  @templates ~r/^org\.springframework\.transaction\.support\.Transaction(Template|Operations)#/
  @unchecked ~w(java.lang.RuntimeException java.lang.Error)
  @read_only ~r/^org\.springframework\.transaction\.support\.\w+#setReadOnly\(/

  # The states in which any write may be lost.
  @lossy [:reads, :undone]
  # Where the callback of a transaction runs that has ended, there is none to join.
  @ended ~w(after_commit after_rollback after_completion)
  # The propagations that leave the transaction of the caller.
  @apart ~w(requires_new not_supported never)
  # A method that runs in a thread of its own, where no transaction goes on.
  @own_thread %{"thread" => "own"}

  @enforce_keys [:settings, :calls, :states, :callers, :writing, :undone, :begun, :own, :failed]
  defstruct @enforce_keys

  @typedoc """
  By the ids of the methods: the `settings` of the transactional ones, what
  they call, and the `states` that they run in. For a request outside of a
  transaction, `callers` has by each method and call what leads to it, and
  `writing` the methods and the calls that lead to a transaction that writes.
  `undone` are the methods that may mark the transaction they run in to be rolled back.
  `begun` are those that begin one in their code.
  `failed` are those whose own exceptions all roll the transaction round them back.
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
          failed: MapSet.t(String.t()),
          own: %{
            String.t() => {Undoing.places(), %{String.t() => {[state() | :outer], boolean()}}}
          }
        }

  @type settings :: %{String.t() => [map()]}
  @type state :: :writes | :undone | :reads | :over | :none | :request

  # The methods that a call may run, by the class of the object, and how. Many
  # calls share one, so that the work does not grow with calls times methods.
  @type call :: {[String.t()], how()}

  # How a method is called: through its proxy, past it (`:inside`), as a
  # lambda that a `TransactionTemplate` runs in one of some states, as one that runs in
  # a thread of its own (`:apart`), as a listener that is called once the transaction has
  # ended (`:after`), or as one that is run at an unknown time.
  @type how :: :proxy | :inside | {:template, [state()]} | :apart | :after | :unknown

  @doc """
  The settings of the transactional methods of an artifact by their ids, from the
  links of `SdmapSpring.Aspects`: one to a class stands for its methods.
  """
  @spec settings(Java.t(), [Link.t()]) :: settings()
  def settings(java, aspects) do
    index = Index.new(java.by_id, [])

    round = fn concern ->
      from = Aspect.id(java.artifact, "spring", concern)

      for %Link{type: "intercepts", from: ^from} = link <- aspects,
          id <- Index.places(index, link),
          do: {id, link.attributes["transaction"] || %{}}
    end

    settings = Enum.group_by(round.("transaction"), &elem(&1, 0), &elem(&1, 1))
    settings = Map.new(settings, fn {id, all} -> {id, Enum.uniq(all)} end)

    for {id, _} <- round.("async"), reduce: settings do
      settings ->
        all = Map.get(settings, id, [%{"propagation" => "never"}])
        Map.put(settings, id, Enum.map(all, &Map.merge(&1, @own_thread)))
    end
  end

  @doc """
  The transactions of the methods. `links` are those of the map so far, with those of the
  methods that publish and hear events (`publishes` and `listens` to the same channel),
  `settings` those of the transactional methods (`settings/2`), `in_code` what
  methods do themselves (`in_code/1`), `requested` the ids of the methods that
  requests run with `:request`, `injected` the beans in the fields
  (`SdmapJavaFlow.Injection.in_fields/2`). What the callers of a
  method, and theirs, hand down to it is passed on once for each of the six
  states, so this is linear in the calls and in what the called methods may run.
  """
  @spec new(Java.t(), [Link.t()], settings(), in_code(), MapSet.t(), Classes.in_fields()) :: t()
  def new(java, links, settings, in_code, requested \\ MapSet.new(), injected \\ %{}) do
    # Those of `by_id` tell where a method goes on after its events.
    methods =
      for {_, methods} <- java.methods_of,
          m <- methods,
          into: %{},
          do: {m.id, Map.get(java.by_id, m.id, m)}

    calls =
      for %{type: "calls", from: from, to: to} <- links,
          is_map_key(methods, from) and is_map_key(methods, to),
          do: {from, to}

    {events, publishing} = events(links, methods)
    calls = calls |> calls(methods, java, injected) |> Map.merge(events, &both/3)
    run = for {_, called} <- calls, {_, call} <- called, uniq: true, do: call
    called = for {run, _how} <- run, id <- run, into: MapSet.new(), do: id

    around = around(methods, settings, calls, links)
    failing = failing(around, java)
    undone = undone(in_code, :marks, calls, settings, failing)
    rolled = undone(in_code, :undoes, calls, settings)
    own = own(methods, {calls, publishing}, in_code, {undone, rolled})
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
      failed: failed(around, java),
      own: own
    }
  end

  # Spring calls the listeners of an event where it is published. The channel stands between
  # them like a method, so that this does not grow with publishers times listeners. Also the
  # nodes that publish.
  defp events(links, methods) do
    by_type = &for(%{type: ^&1, from: from} = l <- links, is_map_key(methods, from), do: l)
    {publishes, listens} = {by_type.("publishes"), by_type.("listens")}
    heard = MapSet.new(listens, & &1.to)
    publishes = Enum.filter(publishes, &(&1.to in heard))
    published = MapSet.new(publishes, & &1.to)

    calls =
      for(l <- publishes, do: {l.from, {l.to, {[l.to], :inside}}}) ++
        for l <- listens, l.to in published, do: {l.to, {l.from, {[l.from], heard(l.attributes)}}}

    calls = calls |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Map.new(&with_map/1)
    {calls, Map.new(publishes, &{{&1.from, &1.to}, &1.attributes["nodes"] || []})}
  end

  # How a listener is called: in the transaction, once it has ended, or in another thread.
  defp heard(%{"phase" => phase}) when phase in @ended, do: :after
  defp heard(%{"phase" => _phase}), do: :proxy
  defp heard(%{"synchronous" => false}), do: :apart
  defp heard(_listens), do: :proxy

  defp with_map({from, called}), do: {from, Map.new(called)}
  defp both(_from, calls, events), do: Map.merge(calls, events)

  # What the methods do that begin a transaction, that lead to code which rolls one back
  # that others began, or that a template runs in one.
  defp own(methods, {calls, publishing}, in_code, {undone, rolled}) do
    begun = for {id, _} <- in_code, begins?(in_code, id), do: id

    for id <- Enum.uniq(begun ++ Map.keys(rolled) ++ in_templates(calls)),
        %{"nodes" => nodes} = flow <- [methods[id] && methods[id].attributes["control_flow"]],
        into: %{} do
      at = nodes |> Enum.with_index() |> Enum.group_by(&elem(&1, 0)["method"], &elem(&1, 1))
      nodes = &(publishing[{id, &1}] || at[methods[&1].key] || [])
      called = called(calls[id], nodes)
      # One that others began may only read.
      open = if begins?(in_code, id), do: :writes, else: :outer
      {id, places(flow, called, in_code[id] || %{}, open, &step(&1, methods, undone, rolled))}
    end
  end

  defp called(nil, _nodes), do: []
  defp called(calls, nodes), do: for({to, {run, _}} <- calls, do: {to, nodes.(to), run})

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
      Enum.any?(run, &throws?(methods[&1])) -> :throws
      true -> nil
    end
  end

  # A channel has no method. Its listeners may throw.
  defp throws?(method), do: method == nil or is_map_key(method.attributes, "control_flow")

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
  The ids of the methods that a method calls, and of the channels that it publishes on, so that, in a request outside of a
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

  @doc """
  Whether the transaction round a method is surely rolled back once the method was at the
  node `i`: it cannot return any more, and what it throws is known to roll back.
  """
  @spec fails?(t(), Element.t(), non_neg_integer()) :: boolean()
  def fails?(transactions, method, i) do
    method.id in transactions.failed and
      not Undoing.returns?(method.attributes["control_flow"], i)
  end

  @doc """
  Whether a method that runs in no transaction does so whoever calls it: in a thread of its
  own, or because it leaves that of its caller.
  """
  @spec outside?(t(), Element.t()) :: boolean()
  def outside?(transactions, method) do
    case transactions.settings[method.id] do
      nil -> false
      all -> Enum.all?(all, &(&1["propagation"] in ~w(not_supported never)))
    end
  end

  @doc "Whether a method never runs in the transaction of its caller."
  @spec own?(t(), Element.t()) :: boolean()
  def own?(transactions, method) do
    transactions.settings |> Map.get(method.id, []) |> Enum.any?(&apart?/1)
  end

  defp apart?(%{"thread" => "own"}), do: true
  defp apart?(setting), do: setting["propagation"] in @apart

  @doc """
  The `writes` links and, of the `links` of the map, the calls, and listeners, of methods that
  write to relational tables (`SdmapReach.losable?/2`, among `elements`), where
  they get `persists: possible`: the first if the method only runs in
  transactions that only read or may be rolled back, the others if a method that
  they may run may do so there. Those that only an exception undoes get `unless_error`.
  """
  @spec unstored(t(), [Link.t()], [Link.t()], [Element.t()]) :: {[Link.t()], [Link.t()]}
  def unstored(transactions, writes, links, elements) do
    datasets = for %{type: "dataset"} = e <- elements, into: %{}, do: {e.id, e}
    losable? = &SdmapReach.losable?(&1, datasets[&1.to])
    writing = for l <- writes, losable?.(l), uniq: true, do: {l.from, lossy(l)}
    writing = Enum.group_by(writing, &elem(&1, 0), &elem(&1, 1))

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
          Enum.any?(run, &loses?(transactions, &1, how, {states, writing[&1]})),
          into: MapSet.new(),
          do: one

    # A channel calls its listeners.
    marked =
      for %{type: type} = link when type in ["calls", "listens"] <- links,
          {from, to} = if(type == "calls", do: {link.from, link.to}, else: {link.to, link.from}),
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

    if Map.get(states, from, [:none]) -- lossy(link) == [],
      do: "possible",
      else: Undoing.persists(places, link.attributes["nodes"])
  end

  # The states in which a write may be lost. JPA stores an entity at the end of a transaction,
  # so not after it. Other writes are stored there, as the connection is still open.
  defp lossy(%{attributes: %{"lifecycle" => _}}), do: [:over | @lossy]
  defp lossy(_link), do: @lossy

  # Whether a method called so from one of some states may lose what it writes, by the states
  # in which each of its writes may be lost.
  defp loses?(_transactions, _id, _how, {_states, nil}), do: false

  defp loses?(%{settings: settings, undone: undone}, id, how, {states, lossy}) do
    states
    |> Enum.flat_map(&handed(how, settings[id], &1))
    |> Enum.any?(fn state ->
      Enum.any?(lossy, &(undo(state, is_map_key(undone, id)) in &1))
    end)
  end

  # The state of a method where what it begins may be rolled back by its code. A
  # transaction of the caller is so already.
  defp undo(:writes, true), do: :undone
  defp undo(state, _undone?), do: state

  # The methods that may mark, or roll back, the transaction which they run in: those that
  # do it themselves, and those that call one which has none of its own.
  defp undone(in_code, step, calls, settings, failing \\ []) do
    marks =
      for {id, steps} <- in_code, step in Map.values(steps), not begins?(in_code, id), do: id

    marks = failing ++ marks

    callers =
      for {from, called} <- calls,
          marks != [],
          not begins?(in_code, from),
          {_, {run, how}} <- called,
          to <- run,
          how not in [:apart, :after],
          how != :proxy or not Enum.any?(settings[to] || [], &apart?/1),
          reduce: %{},
          do: (callers -> Map.update(callers, to, [from], &[from | &1]))

    Origins.leading(marks, callers)
  end

  # The methods round which Spring begins a transaction, or joins one, and that always end with
  # an exception which rolls it back.
  defp failing(around, java) do
    for {id, all, flow} <- around,
        not Undoing.returns?(flow, 0),
        thrown = thrown(flow, java),
        Enum.any?(all, &rolls_back?(&1, thrown)),
        do: id
  end

  # The methods round which Spring begins a transaction, or joins one, and that throw only
  # exceptions which are known to roll it back. One that is nested only undoes its own part.
  defp failed(around, java) do
    for {id, all, flow} <- around,
        [_ | _] = thrown <- [thrown(flow, java)],
        length(thrown) >= Enum.count(flow["nodes"], &(&1["kind"] == "throw")),
        Enum.all?(all, &surely_rolls_back?(&1, thrown)),
        into: MapSet.new(),
        do: id
  end

  defp surely_rolls_back?(setting, thrown) do
    setting["propagation"] != "nested" and
      Enum.all?(thrown, &(known?(setting, &1) and rolls_back?(setting, [&1])))
  end

  # Whether the map tells of the classes of an exception if it rolls back.
  defp known?(setting, classes) do
    Enum.any?(classes, &(&1 in @unchecked)) or
      Enum.any?(setting["rollback_for"] || [], &named?(&1, classes))
  end

  # The methods with a transaction round them, with its settings and what they do. An
  # exception of a listener that is called before the commit prevents it.
  defp around(methods, settings, calls, links) do
    before =
      for %{type: "listens", attributes: %{"phase" => "before_commit"}} = l <- links, do: l.from

    others = Map.new(in_templates(calls) ++ before, &{&1, [%{}]})

    for {id, all} <- Map.merge(others, settings),
        %{"truncated" => false} = flow <- [methods[id] && methods[id].attributes["control_flow"]],
        do: {id, all, flow}
  end

  # The classes of what a flow throws, each with those above it, or `[]` if not known.
  defp thrown(flow, java) do
    nodes = List.to_tuple(flow["nodes"])

    for %{"value" => value} <- flow["thrown"] || [] do
      with %{"node" => i} <- value,
           %{"kind" => "create", "class" => class} <- elem(nodes, i),
           do: Exceptions.lineage(class, &(java.types[&1] && java.types[&1].attributes["super"])),
           else: (_ -> [])
    end
  end

  # An exception that the compiler makes a method declare does not roll back, unless the
  # setting names it. One that is not known may.
  defp rolls_back?(_setting, []), do: true

  defp rolls_back?(setting, thrown) do
    names? = fn classes, key -> Enum.any?(setting[key] || [], &named?(&1, classes)) end

    Enum.any?(thrown, fn classes ->
      cond do
        classes == [] -> true
        names?.(classes, "no_rollback_for") -> false
        names?.(classes, "rollback_for") -> true
        true -> Enum.any?(classes, &(&1 in @unchecked)) or "java.lang.Exception" not in classes
      end
    end)
  end

  # Spring takes a name also as a part of the name of a class.
  defp named?(name, classes), do: Enum.any?(classes, &String.contains?(&1, name))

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
  defp within(%{"thread" => "own"} = setting, _outer),
    do: setting |> Map.delete("thread") |> within(:none)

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

  defp handed(:apart, _settings, _outer), do: [:none]

  defp handed(:after, settings, outer) when outer not in [:none, :request],
    do: handed(:proxy, settings, :over)

  defp handed(:after, settings, outer), do: handed(:proxy, settings, outer)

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

  # The calls that get a value, and of a lambda that runs at another node, that one.
  defp users(nodes) do
    all = List.to_tuple(nodes)

    users =
      for %{"kind" => "call", "from" => values} = n <- Enum.reverse(nodes),
          %{"node" => at} <- values,
          into: %{},
          do: {at, n}

    for {%{"lambda" => true, "runs" => at}, i} when is_integer(at) <- Enum.with_index(nodes),
        into: users,
        do: {i, elem(all, at)}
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
      Concurrent.apart?(user) -> :apart
      node["kept"] || user["parallel"] -> :unknown
      true -> :inside
    end
  end
end
