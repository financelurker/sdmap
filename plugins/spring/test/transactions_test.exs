# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSpring.TransactionsTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper

  alias SdmapReach.Returns
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSpring.{Analyzer, EventPhases, Java, Transactions}

  # The links of a type that the analyzer gives for the callbacks app with
  # `persists`, as `Class#method`, or, of calls, both.
  defp unstored(type) do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ contribution.elements, &{&1.id, name(&1.key)})

    for %{type: ^type, attributes: %{"persists" => "possible"}} = l <- contribution.links,
        uniq: true,
        do: if(type == "calls", do: {keys[l.from], keys[l.to]}, else: keys[l.from])
  end

  defp name(key), do: key |> String.split("(") |> hd() |> String.split(".") |> List.last()

  test "a call of what writes may not be stored where it runs in a transaction that only reads" do
    assert Enum.sort(unstored("calls")) == [
             {"OrderKeeper#keep", "OrderRepository#save"},
             {"OrderKeeper#lambda$inTemplate$0", "OrderRepository#save"},
             {"ReadingService#bulk", "OrderRepository#closeAll"},
             {"ReadingService#export", "OrderExport#export"},
             {"ReadingService#save", "OrderRepository#save"}
           ]
  end

  test "a write may not be stored where its method only runs in such transactions" do
    assert unstored("writes") == ["ReadingService#persist"]
  end

  test "a call on a field runs the beans that are injected there" do
    artifact = element("artifact", "artifact", nil, %{})
    class = &element("unit", &1, "artifact", Map.merge(%{"kind" => "class", "access" => []}, &2))
    code = &%{"control_flow" => %{"nodes" => [&1]}}
    save = %{"kind" => "call", "method" => "Store#save()V", "dispatch" => true}
    on = %{"field" => "store", "of" => %{"this" => true}}

    elements = [
      artifact,
      class.("Store", %{"kind" => "interface", "access" => ["abstract", "interface"]}),
      element("function", "Store#save()V", "Store", %{"access" => ["abstract"]}),
      class.("A", %{"interfaces" => ["Store"]}),
      element("function", "A#save()V", "A", code.(%{"kind" => "initial"})),
      class.("B", %{"interfaces" => ["Store"]}),
      element("function", "B#save()V", "B", code.(%{"kind" => "initial"})),
      class.("Use", %{}),
      element("function", "Use#go()V", "Use", code.(Map.put(save, "on", on)))
    ]

    states = fn injected ->
      java = Java.of(Java.base(elements), artifact)
      links = [link("calls", "Use#go()V", "Store#save()V")]
      transactions = Transactions.new(java, links, %{}, %{}, %{"Use#go()V" => :request}, injected)

      for %{key: key} = m <- elements,
          key in ["A#save()V", "B#save()V"],
          do: Transactions.of(transactions, m)
    end

    assert states.(%{{"Use", "store"} => {["A"], true}}) == [[:request], [:none]]
    # Where not all are known, any may be there.
    assert states.(%{{"Use", "store"} => {["A"], false}}) == [[:request], [:request]]
    assert states.(%{}) == [[:request], [:request]]
  end

  # The methods whose writes may not be stored, and how many calls have the mark:
  # `calls` are those between methods, `undoing` those that roll back, `settings` those
  # that are transactional, and `writing` those that write.
  defp marked(
         calls,
         undoing,
         settings,
         writing,
         by \\ "org.springframework.transaction.TransactionStatus"
       ) do
    artifact = element("artifact", "artifact", nil, %{})
    undo = by <> "#setRollbackOnly()V"
    key = &"C#{&1}#m()V"

    called = Enum.group_by(calls, &elem(&1, 0), &key.(elem(&1, 1)))
    undoes = Map.new(undoing, &{&1, [undo]})

    names = Enum.uniq(Enum.flat_map(calls, &Tuple.to_list/1) ++ undoing ++ Map.keys(settings))

    elements =
      for name <- names,
          all = Map.get(called, name, []) ++ Map.get(undoes, name, []),
          nodes = for(m <- all, do: %{"kind" => "call", "method" => m}),
          class = %{"kind" => "class", "access" => []},
          e <- [
            element("unit", "C#{name}", "artifact", class),
            element("function", key.(name), "C#{name}", %{"control_flow" => %{"nodes" => nodes}})
          ],
          do: e

    java = Java.of(Java.base([artifact | elements]), artifact)
    transaction = Aspect.id(artifact, "spring", "transaction")

    aspects =
      for {name, setting} <- settings,
          do: link("intercepts", transaction, key.(name), %{"transaction" => setting})

    links = for {from, to} <- calls, do: link("calls", key.(from), key.(to))
    writes = for name <- writing, do: link("writes", key.(name), "t")
    table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})

    transactions =
      Transactions.new(
        java,
        links,
        Transactions.settings(java, aspects),
        Transactions.in_code(elements)
      )

    {writes, calls} = Transactions.unstored(transactions, writes, links, [table])
    {for(%{attributes: %{"persists" => _}} = w <- writes, do: w.from), length(calls)}
  end

  test "a write may not be stored where the code rolls its transaction back" do
    begins = %{"A" => %{}}
    assert marked([], [], begins, ["A"]) == {[], 0}
    assert marked([], ["A"], begins, ["A"]) == {["CA#m()V"], 0}
    # Also where a method that it calls does so, and in one that it calls.
    calls = [{"A", "Undo"}, {"A", "Store"}]
    assert marked(calls, ["Undo"], begins, ["A", "Store"]) == {["CA#m()V", "CStore#m()V"], 1}
    assert marked(calls, [], begins, ["A", "Store"]) == {[], 0}
    # Without a transaction, there is none to roll back.
    assert marked([], ["A"], %{}, ["A"]) == {[], 0}
  end

  test "Spring, JPA and JTA roll a transaction back" do
    marked = &marked([], ["A"], %{"A" => %{}}, ["A"], &1)

    for class <- ~w(org.springframework.transaction.TransactionExecution
                    org.springframework.transaction.support.AbstractTransactionStatus
                    org.springframework.transaction.support.DefaultTransactionStatus
                    jakarta.persistence.EntityTransaction javax.transaction.UserTransaction
                    jakarta.transaction.TransactionManager jakarta.transaction.Transaction),
        do: assert({class, marked.(class)} == {class, {["CA#m()V"], 0}})

    assert marked.("shop.Transaction") == {[], 0}
  end

  test "a transaction of its own that is rolled back leaves the one round it" do
    calls = [{"A", "Own"}]
    settings = %{"A" => %{}, "Own" => %{"propagation" => "requires_new"}}
    assert marked(calls, ["Own"], settings, ["A", "Own"]) == {["COwn#m()V"], 1}
    assert marked(calls, ["A"], settings, ["A", "Own"]) == {["CA#m()V"], 0}
  end

  @manager "org.springframework.transaction.PlatformTransactionManager"
  @begin @manager <> "#getTransaction()V"
  @commit @manager <> "#commit()V"
  @rollback @manager <> "#rollback()V"
  @template "org.springframework.transaction.support.TransactionTemplate#execute()V"
  @undo "org.springframework.transaction.TransactionStatus#setRollbackOnly()V"
  @synchronizations "org.springframework.transaction.support.TransactionSynchronizationManager"
  @register @synchronizations <> "#registerSynchronization()V"
  @publish "org.springframework.context.ApplicationEventPublisher#publishEvent()V"

  # The `persists` of what methods write and call, where each runs these calls in turn, the
  # last one returns, and `if` goes on or returns at once. `settings` are the methods in a
  # transaction, with `:async`, with an annotation of a library (`:work`), or run by a framework
  # (`:request`, `:outside`), and `events` who publishes to whom, with the listener's phase,
  # `:aside` in a thread of its own or
  # `:contained` with its errors, or `{from, channel}` for one more publisher.
  defp stored(methods, settings \\ [], events \\ []) do
    for %{type: type, attributes: %{"persists" => how}} = l when type != "listens" <-
          marked_links(methods, settings, events),
        into: %{} do
      from = short(l.from)
      {if(type == "calls", do: {from, short(l.to)}, else: from), how}
    end
  end

  # The listeners that may not store what they write for one of the publishers.
  defp losing(methods, settings, events) do
    for %{type: "listens", attributes: %{"persists" => "possible"}} = l <-
          marked_links(methods, settings, events),
        do: short(l.from)
  end

  defp marked_links(methods, settings, events) do
    {_java, _functions, links, events, transactions} = run(methods, settings, events)
    writes = Enum.flat_map(methods, &writes/1)
    table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})
    {writes, marked} = Transactions.unstored(transactions, writes, links ++ events, [table])
    writes ++ marked
  end

  # When each listener with a phase runs, by its name.
  defp heard_in(methods, settings, events, all_known? \\ true) do
    {java, functions, _links, links, transactions} = run(methods, settings, events)
    input = %{elements: functions}

    {settled, unheard} =
      EventPhases.settled(links, input, %{java: java}, [transactions], all_known?)

    never = for %{location: %{"element" => id}} <- unheard, into: %{}, do: {short(id), :never}

    for %{type: "listens", attributes: %{"phase" => _} = a} = l <- settled, into: never do
      {short(l.from), String.to_atom(a["runs"] || "always")}
    end
  end

  defp run(methods, settings, events) do
    artifact = element("artifact", "artifact", nil, %{})
    class = element("unit", "C", "artifact", %{"kind" => "class", "access" => []})

    {works, settings} = Enum.split_with(settings, &(elem(&1, 1) == :work))

    functions =
      for {name, steps} <- methods do
        annotations = for {^name, _} <- works, do: %{"type" => "com.acme.Work"}
        attributes = %{"control_flow" => flow(steps), "annotations" => annotations}
        element("function", "C##{name}()V", "C", attributes)
      end

    java = Java.of(Java.base([artifact, class | functions]), artifact)
    names = Keyword.keys(methods)

    links =
      for {name, steps} <- methods,
          to <- steps |> Enum.map(&called/1) |> Enum.uniq(),
          to in names do
        link("calls", "C##{name}()V", "C##{to}()V")
      end

    {started, settings} = Enum.split_with(settings, &(elem(&1, 1) in [:request, :outside]))
    started = Map.new(started, fn {name, how} -> {"C##{name}()V", how} end)
    aspects = Enum.map(settings, &aspect(artifact, &1))
    events = Enum.flat_map(events, &heard(methods, &1))
    settings = Transactions.settings(java, aspects)
    java = %{java | by_id: Returns.after_events(java.by_id, links ++ events)}

    transactions =
      Transactions.new(java, links ++ events, settings, Transactions.in_code(functions), started)

    {java, functions, links, events, transactions}
  end

  defp writes({name, steps}) do
    nodes = for {step, i} <- Enum.with_index(steps), step in [:save, :entity], do: i
    entity = if :entity in steps, do: %{"lifecycle" => []}, else: %{}

    for [_ | _] <- [nodes],
        do: link("writes", "C##{name}()V", "t", Map.put(entity, "nodes", nodes))
  end

  defp aspect(artifact, {name, :async}),
    do: link("intercepts", Aspect.id(artifact, "spring", "async"), "C##{name}()V")

  defp aspect(artifact, {name, setting}) do
    from = Aspect.id(artifact, "spring", "transaction")
    link("intercepts", from, "C##{name}()V", %{"transaction" => setting})
  end

  # `from` publishes to the listeners of what the method `channel` publishes.
  defp heard(methods, {from, channel}) do
    at = Enum.find_index(methods[from], &(&1 == @publish))
    [link("publishes", "C##{from}()V", channel, %{"nodes" => [at]})]
  end

  defp heard(methods, {from, to, phase}) do
    at = Enum.find_index(methods[from], &(&1 == @publish))

    how =
      case phase do
        :contained -> %{"synchronous" => true, "errors" => "contained"}
        phase when is_binary(phase) -> %{"phase" => phase}
        phase -> %{"synchronous" => phase != :aside}
      end

    [
      link("publishes", "C##{from}()V", from, %{"nodes" => [at]}),
      link("listens", "C##{to}()V", from, how)
    ]
  end

  defp called({how, to}) when how in [:lambda, :of_bean, :register], do: to
  defp called(step), do: step

  defp short(id), do: id |> String.trim_leading("C#") |> String.trim_trailing("()V")

  defp flow(steps) do
    edges =
      for {step, i} <- Enum.with_index(steps),
          to <- if(step == :if, do: [i + 1, length(steps)], else: [i + 1]),
          step != :throw and not match?({:throw, _}, step),
          do: %{"from" => i, "to" => to}

    nodes = for {step, i} <- Enum.with_index(steps), do: step |> call() |> given(i)
    thrown = for {{:throw, _}, i} <- Enum.with_index(steps), do: %{"value" => %{"node" => i}}
    nodes = nodes ++ [%{"kind" => "return"}]

    %{
      "nodes" => nodes,
      "edges" => edges,
      "thrown" => thrown,
      "regions" => [],
      "truncated" => false
    }
  end

  # A template gets the lambda before it.
  defp given(%{"method" => @template} = call, i), do: Map.put(call, "from", [%{"node" => i - 1}])
  defp given(%{"parallel" => true} = call, i), do: Map.put(call, "from", [%{"node" => i - 1}])
  defp given(node, _i), do: node

  defp call({:lambda, name}), do: name |> call() |> Map.put("lambda", true)

  defp call({:of_bean, name}),
    do:
      {:lambda, name} |> call() |> Map.put("on", %{"field" => "bean", "of" => %{"this" => true}})

  defp call({:register, name}),
    do: @register |> call() |> Map.put("handed", ["C##{name}()V"])

  defp call({:propagation, text}),
    do:
      @template
      |> String.replace("#execute()", "#setPropagationBehavior(I)")
      |> call()
      |> Map.put("arguments", [text])

  defp call(:if), do: %{"kind" => "decision"}
  defp call(:throw), do: %{"kind" => "throw"}
  defp call({:run, key}), do: %{"kind" => "call", "method" => key, "parallel" => true}
  defp call({:throw, class}), do: %{"kind" => "create", "class" => class}
  defp call(:entity), do: call(:save)
  defp call(:save), do: %{"kind" => "call", "method" => "Store#save()V"}
  defp call(key) when is_binary(key), do: %{"kind" => "call", "method" => key}
  defp call(name), do: %{"kind" => "call", "method" => "C##{name}()V"}

  @fails {:throw, "java.lang.IllegalStateException"}

  test "a listener with a phase runs for an event if the transaction surely ends so" do
    heard = fn steps, settings, phase, known? ->
      heard_in([a: steps, b: [:save]], settings, [{:a, :b, phase}], known?)["b"]
    end

    required = [a: %{}]
    assert heard.([@publish], required, "after_commit", true) == :always
    assert heard.([@publish, @fails], required, "after_commit", true) == :never
    assert heard.([@publish, @fails], required, "before_commit", true) == :never
    assert heard.([@publish, @fails], required, "after_rollback", true) == :always
    assert heard.([@publish, @fails], required, "after_completion", true) == :always
    # Another event, of an unknown class, may be of this one.
    assert heard.([@publish, @fails], required, "after_commit", false) == :possible

    # It returns on one way, throws something that does not roll back, or an unknown class.
    assert heard.([@publish, :if, @fails], required, "after_commit", true) == :always

    for class <- ["java.io.IOException", "shop.Unknown"] do
      steps = [@publish, {:throw, class}]
      assert heard.(steps, required, "after_commit", true) == :possible
      assert heard.(steps, required, "after_rollback", true) == :possible
    end

    nested = [a: %{"propagation" => "nested"}]
    assert heard.([@publish, @fails], nested, "after_commit", true) == :possible
    # A caller may catch what a method without a transaction of its own throws.
    calls = [c: [:a], a: [@publish, @fails], b: [:save]]
    assert heard_in(calls, [c: %{}], [{:a, :b, "after_commit"}])["b"] == :possible

    # Outside of a transaction whoever calls the method, or only as far as the map tells.
    assert heard.([@publish], [a: :async], "after_commit", true) == :never
    assert heard.([@publish], [], "after_commit", true) == :possible
    assert heard.([@publish], [a: :request], "after_commit", true) == :never
    assert heard.([@publish], [a: :outside], "after_commit", true) == :never

    # An annotation of a library may begin one.
    assert heard.([@publish], [a: :async, a: :work], "after_commit", true) == :possible
    assert heard.([@publish], [a: :request, a: :work], "after_commit", true) == :possible
  end

  test "a listener with a phase says what it does without a transaction if only that decides" do
    told = fn methods, settings ->
      {java, functions, _links, links, transactions} =
        run(methods ++ [b: [:save]], settings, [{:a, :b, "after_commit"}])

      {settled, _} =
        EventPhases.settled(links, %{elements: functions}, %{java: java}, [transactions], true)

      for(%{type: "listens", attributes: a} <- settled, do: Map.take(a, ["fallback", "runs"]))
    end

    both = [a: [@publish], c: [:a], d: [:a]]
    assert told.(both, c: %{}, d: :request) == [%{"fallback" => false, "runs" => "possible"}]
    assert told.([a: [@publish]], a: %{}) == [%{"fallback" => false}]
    # A transaction that may end otherwise decides, too.
    assert told.([a: [@publish, {:throw, "shop.Unknown"}]], a: %{}) == [%{"runs" => "possible"}]
  end

  test "an event from a thread of its own reaches no listener with a phase" do
    run = "java.util.concurrent.ExecutorService#submit(Ljava/lang/Runnable;)V"
    methods = [a: [{:lambda, :b}, {:run, run}], b: [@publish], c: [:save]]
    assert heard_in(methods, [a: %{}], [{:b, :c, "after_commit"}]) == %{"c" => :never}

    # One of a bean begins one there, as its proxy is passed.
    begins = [a: %{}, b: %{}]
    assert heard_in(methods, begins, [{:b, :c, "after_commit"}]) == %{"c" => :possible}
    methods = Keyword.put(methods, :a, [{:of_bean, :b}, {:run, run}])
    assert heard_in(methods, begins, [{:b, :c, "after_commit"}]) == %{"c" => :always}
  end

  test "what a transaction runs while or after it commits publishes too late for that" do
    heard = fn callback, phase, settings ->
      methods = [{:a, [{:register, callback}]}, {callback, [@publish]}, {:c, [:save]}]
      heard_in(methods, settings, [{callback, :c, phase}])["c"]
    end

    for {callback, phases} <- [
          beforeCommit: [:never, :always, :possible, :always],
          afterCommit: [:never, :always, :never, :always],
          afterCompletion: [:never, :never, :never, :never]
        ] do
      phases = Enum.zip(~w(before_commit after_commit after_rollback after_completion), phases)
      for {phase, runs} <- phases, do: assert(heard.(callback, phase, a: %{}) == runs)
    end

    assert heard.(:beforeCommit, "before_commit", a: %{"read_only" => true}) == :possible

    methods = [a: [@publish], b: [@publish], c: [:save]]
    events = [{:a, :b, "before_commit"}, {:b, :c, "before_commit"}]
    assert heard_in(methods, [a: %{}], events) == %{"b" => :always, "c" => :never}

    # JPA no longer stores an entity then. It does before.
    stores = &stored([{:a, [{:register, &1}]}, {&1, [:entity]}], a: %{})
    assert %{"afterCommit" => "possible"} = stores.(:afterCommit)
    assert stores.(:beforeCommit) == %{}
  end

  test "an event that a listener publishes after the commit reaches no listener with a phase" do
    methods = [a: [@publish], b: [@publish], c: [:save]]
    events = [{:a, :b, "after_commit"}, {:b, :c, "after_commit"}]
    assert heard_in(methods, [a: %{}], events) == %{"b" => :always, "c" => :never}
  end

  test "a listener loses what it writes with the transaction of one of the publishers" do
    methods = [a: [@publish, @fails], b: [:save], c: [@publish]]
    settings = [a: %{}, c: %{}]
    # `b` hears both, and keeps what it writes for `c`.
    events = [{:a, :b, :at_once}, {:c, :a}]
    assert stored(methods, settings, events) == %{}
    assert losing(methods, settings, events) == ["b"]
    assert losing(methods, settings, [{:a, :b, :aside}, {:c, :a}]) == []
    assert losing(methods, settings, [{:c, :b, :at_once}]) == []
  end

  test "an exception before the commit rolls back what the publisher wrote" do
    methods = [a: [:save, @publish], b: [@fails]]
    assert stored(methods, [a: %{}], [{:a, :b, "before_commit"}]) == %{"a" => "possible"}
    assert stored(methods, [a: %{}], [{:a, :b, "after_commit"}]) == %{}
  end

  test "each place in a transaction that the code begins itself counts for itself" do
    assert stored(a: [@begin, :save, @commit]) == %{}
    assert stored(a: [@begin, :save, @rollback]) == %{"a" => "possible"}
    # Before it begins and after it ends, a rollback undoes nothing.
    assert stored(a: [:save, @begin, @rollback]) == %{}
    assert stored(a: [@begin, @rollback, :save]) == %{}
    assert stored(a: [@begin, @commit, :save, @begin, @rollback]) == %{}
    # It returns without the end of the transaction.
    assert stored(a: [@begin, :save, :if, @commit]) == %{"a" => "unless_error"}
  end

  test "what a method calls in such a transaction is rolled back with it" do
    write = [b: [:save]]

    assert stored([a: [@begin, :b, @rollback]] ++ write) ==
             %{"b" => "possible", {"a", "b"} => "possible"}

    assert stored([a: [@begin, @commit, :b]] ++ write) == %{}
    # A method that other code calls elsewhere, too, stores what it writes there.
    assert stored([a: [@begin, :b, @rollback], c: [@begin, :b, @commit]] ++ write) ==
             %{{"a", "b"} => "possible", {"c", "b"} => "unless_error"}
  end

  test "the call of what a template runs has the settings of its transaction" do
    begun = fn methods ->
      for %{type: "calls", attributes: %{"transaction" => settings}} = l <-
            marked_links(methods, [], []),
          do: {short(l.from), short(l.to), settings}
    end

    template = [{:lambda, :b}, @template]
    assert begun.(a: template, b: [:save]) == [{"a", "b", %{}}]
    assert begun.(a: [:b], b: [:save]) == []

    set = &[a: [{:propagation, &1} | template], b: [:save]]
    assert begun.(set.("3")) == [{"a", "b", %{"propagation" => "requires_new"}}]
    # What the code does not tell, the link does not say, nor do those of other templates.
    assert begun.(set.(nil)) == []
    assert begun.([c: [{:lambda, :d}, @template], d: []] ++ set.("3")) |> length() == 1
  end

  test "what a template runs is undone by its rollback, or by an exception on the way" do
    template = [a: [{:lambda, :b}, @template]]
    # The template commits only once the lambda has returned.
    assert stored(template ++ [b: [:save]]) == %{"b" => "unless_error"}
    assert %{"b" => "possible"} = stored(template ++ [b: [:save, @undo]])

    assert stored(template ++ [b: [:c], c: [:save]]) == %{{"b", "c"} => "unless_error"}

    # Not what comes after it.
    assert stored([a: [{:lambda, :b}, @template, :save]] ++ [b: []]) == %{}
  end

  test "a rollback in a method that is called undoes what its caller wrote" do
    assert %{"a" => "possible"} = stored(a: [@begin, :save, :undo], undo: [@rollback])
    assert stored(a: [@begin, :save, @commit, :undo], undo: [@rollback]) == %{}
    # It tells that there is a transaction, a mark does not.
    assert stored(a: [:b, @rollback], b: [:save]) == %{
             "b" => "possible",
             {"a", "b"} => "possible"
           }

    assert stored(a: [:b, @undo], b: [:save]) == %{}
    # Code of the map may end with an exception before the commit.
    assert %{"a" => "unless_error"} =
             stored(a: [@begin, :save, :check, @commit], check: [:if, :throw])
  end

  test "a transactional method that always ends with an exception stores nothing" do
    fails = &[a: [:save, {:throw, &1}]]
    runtime = "java.lang.IllegalStateException"
    lost = %{"a" => "possible"}

    assert stored(fails.(runtime), a: %{}) == lost
    assert stored(fails.(runtime)) == %{}
    assert stored([a: [:save, :if, {:throw, runtime}]], a: %{}) == %{}
    # Spring commits where the compiler makes a method declare the exception.
    assert stored(fails.("java.io.IOException"), a: %{}) == %{}
    assert stored(fails.("java.io.IOException"), a: %{"rollback_for" => ["IOException"]}) == lost
    assert stored(fails.(runtime), a: %{"no_rollback_for" => [runtime]}) == %{}
    # One that no class tells may roll back.
    assert stored(fails.("other.Unknown"), a: %{}) == lost
  end

  test "an error that a multicaster contains does not undo what the publisher wrote" do
    begun = [a: [@begin, :save, @publish, @commit], b: [:if, @fails]]
    assert stored(begun, [], [{:a, :b, nil}]) == %{"a" => "unless_error"}
    assert stored(begun, [], [{:a, :b, :contained}]) == %{}

    # A listener that joins the transaction rolls it back all the same.
    joined = [a: [:save, @publish], b: [@fails]]
    assert stored(joined, [a: %{}], [{:a, :b, :contained}]) == %{}
    assert %{"a" => "possible"} = stored(joined, [a: %{}, b: %{}], [{:a, :b, :contained}])
  end

  test "a transaction does not go on in another thread" do
    fails = {:throw, "java.lang.IllegalStateException"}
    methods = [a: [:b, fails], b: [:save]]
    assert %{"b" => "possible"} = stored(methods, a: %{})
    assert stored(methods, a: %{}, b: :async) == %{}
    # One of its own begins there.
    assert %{"b" => "possible"} = stored([a: [:b], b: [:save, @undo]], b: %{}, b: :async)

    run = "java.util.concurrent.ExecutorService#submit(Ljava/lang/Runnable;)V"
    submit = [a: [{:lambda, :b}, {:run, run}, fails], b: [:save]]
    assert stored(submit, a: %{}) == %{}
  end

  test "a listener runs in the transaction of the publisher, or once it has ended" do
    fails = {:throw, "java.lang.IllegalStateException"}
    methods = &[a: [@publish | &1], b: [:save], c: [:entity]]

    assert stored(methods.([fails]), [a: %{}], [{:a, :b, nil}]) == %{"b" => "possible"}
    assert stored(methods.([fails]), [a: %{}, b: :async], [{:a, :b, nil}]) == %{}
    assert stored(methods.([fails]), [a: %{}], [{:a, :b, :aside}]) == %{}
    assert stored(methods.([]), [a: %{}], [{:a, :b, nil}, {:a, :c, nil}]) == %{}

    # JPA stores an entity at the end of a transaction, which is over.
    after_commit = [{:a, :b, "after_commit"}, {:a, :c, "after_commit"}]
    assert stored(methods.([]), [a: %{}], after_commit) == %{"c" => "possible"}
    assert stored(methods.([]), [a: %{}], [{:a, :c, "before_commit"}]) == %{}
    assert stored(methods.([]), [a: %{}, c: :async], after_commit) == %{}

    own = %{"propagation" => "requires_new"}
    assert stored(methods.([]), [a: %{}, c: own], after_commit) == %{}
  end

  test "a listener that rolls back undoes what the publisher wrote" do
    methods = [a: [:save, @publish], b: [@undo]]
    assert stored(methods, [a: %{}], [{:a, :b, nil}]) == %{"a" => "possible"}
    assert stored(methods, [a: %{}], [{:a, :b, "after_commit"}]) == %{}
    assert stored(methods, [a: %{}, b: :async], [{:a, :b, nil}]) == %{}
  end

  test "a listener that always throws undoes what the publisher and its callers wrote" do
    methods = [
      go: [:save, :send],
      send: [:save, @publish],
      on: [{:throw, "java.lang.IllegalStateException"}]
    ]

    event = &[{:send, :on, &1}]
    lost = %{"go" => "possible", "send" => "possible", {"go", "send"} => "possible"}

    assert stored(methods, [go: %{}], event.(nil)) == lost
    assert stored(methods, [go: %{}, send: %{}], event.(nil)) == lost

    assert stored(methods, [send: %{}], event.(nil)) |> Map.delete({"go", "send"}) |> Map.keys() ==
             ["send"]

    assert stored(methods, [go: %{}], event.("after_commit")) == %{}

    assert stored(
             [on: [:save]] |> Keyword.merge(Keyword.delete(methods, :on)),
             [go: %{}],
             event.(nil)
           ) == %{}
  end

  test "the work grows with the publishers and the listeners of an event" do
    calls = fn n ->
      methods = for i <- 1..n, m <- [{:"p#{i}", [@publish]}, {:"l#{i}", [:save]}], do: m
      settings = for i <- 1..n, do: {:"p#{i}", %{}}
      java = published(methods, settings, n)

      SdmapTest.CallCount.total([Transactions, Enum, Map, MapSet, :lists, :maps], java)
    end

    assert calls.(200) / calls.(100) < 2.2
  end

  # Every publisher reaches every listener by one channel.
  defp published(methods, settings, n) do
    artifact = element("artifact", "artifact", nil, %{})
    class = element("unit", "C", "artifact", %{"kind" => "class", "access" => []})

    functions =
      for {name, steps} <- methods,
          do: element("function", "C##{name}()V", "C", %{"control_flow" => flow(steps)})

    java = Java.of(Java.base([artifact, class | functions]), artifact)
    settings = for {name, setting} <- settings, into: %{}, do: {"C##{name}()V", [setting]}

    links =
      for i <- 1..n,
          l <- [
            link("publishes", "C#p#{i}()V", "event", %{"nodes" => [0]}),
            link("listens", "C#l#{i}()V", "event", %{})
          ],
          do: l

    fn -> Transactions.new(java, links, settings, %{}) end
  end

  test "the work grows with the methods that a rollback leads through" do
    calls = fn n ->
      chain = for i <- 1..n, do: {"#{i}", "#{i + 1}"}
      undoing = for i <- 1..n//2, do: "#{i}"

      SdmapTest.CallCount.total([Transactions, Enum, Map, MapSet, :lists, :maps], fn ->
        assert {_, ^n} = marked(chain, undoing, %{"1" => %{}}, for(i <- 1..(n + 1), do: "#{i}"))
      end)
    end

    assert calls.(400) / calls.(200) < 2.2
  end

  test "the work grows with the callers and the implementations of a method" do
    # Every caller may run every implementation; half of them only read.
    calls = fn n ->
      artifact = element("artifact", "artifact", nil, %{})

      class =
        &element("unit", &1, "artifact", Map.merge(%{"kind" => "class", "access" => []}, &2))

      call = %{"kind" => "call", "method" => "Store#save()V", "dispatch" => true}
      flow = %{"control_flow" => %{"nodes" => [call]}}

      elements =
        [
          artifact,
          class.("Store", %{"kind" => "interface", "access" => ["abstract", "interface"]}),
          element("function", "Store#save()V", "Store", %{"access" => ["abstract"]})
        ] ++
          for i <- 1..n,
              e <- [
                class.("Store#{i}", %{"interfaces" => ["Store"]}),
                element("function", "Store#{i}#save()V", "Store#{i}", %{}),
                class.("Use#{i}", %{}),
                element("function", "Use#{i}#go()V", "Use#{i}", flow)
              ],
              do: e

      java = Java.of(Java.base(elements), artifact)
      links = for i <- 1..n, do: link("calls", "Use#{i}#go()V", "Store#save()V")
      writes = for i <- 1..n, do: link("writes", "Store#{i}#save()V", "t")
      table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})

      aspects =
        for i <- 1..n do
          setting = %{"transaction" => %{"read_only" => rem(i, 2) == 0}}

          link(
            "intercepts",
            Aspect.id(artifact, "spring", "transaction"),
            "Use#{i}#go()V",
            setting
          )
        end

      SdmapTest.CallCount.total(
        [Transactions, SdmapJavaFlow.Classes, Enum, Map, MapSet, :lists, :maps],
        fn ->
          transactions =
            Transactions.new(
              java,
              links,
              Transactions.settings(java, aspects),
              Transactions.in_code(elements)
            )

          assert {writes, calls} = Transactions.unstored(transactions, writes, links, [table])
          assert length(calls) == div(n, 2)
          refute Enum.any?(writes, &Map.has_key?(&1.attributes, "persists"))
        end
      )
    end

    assert calls.(400) / calls.(200) < 2.5
  end

  test "what leads to a transaction that writes is found once for all requests" do
    # Each method calls the next one, and requests run all of them.
    calls = fn n ->
      artifact = element("artifact", "artifact", nil, %{})
      class = element("unit", "C", "artifact", %{"kind" => "class", "access" => []})
      key = &"C#m#{&1}()V"
      methods = for i <- 0..n, do: element("function", key.(i), "C", %{})
      java = Java.of(Java.base([artifact, class | methods]), artifact)
      links = for i <- 1..n, do: link("calls", key.(i - 1), key.(i))
      requested = Map.new(1..n, &{key.(&1 - 1), :request})

      aspects = [link("intercepts", Aspect.id(artifact, "spring", "transaction"), key.(n))]

      SdmapTest.CallCount.total([Transactions, SdmapReach.CalleesFirst, Enum, Map, MapSet], fn ->
        transactions =
          Transactions.new(java, links, Transactions.settings(java, aspects), %{}, requested)

        assert Transactions.writing(transactions, hd(methods)) == [key.(1)]
        assert Transactions.of(transactions, List.last(methods)) == [:writes]

        assert Transactions.new(java, links, Transactions.settings(java, aspects), %{}).writing ==
                 MapSet.new()
      end)
    end

    assert calls.(400) / calls.(200) < 2.5
  end

  defp element(type, key, parent, attributes) do
    %Element{
      id: key,
      type: type,
      key: key,
      name: key,
      parent: parent,
      source: "s",
      attributes: attributes
    }
  end

  defp link(type, from, to, attributes \\ %{}),
    do: Link.new(type, from, to, attributes)
end
