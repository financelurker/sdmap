# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Concurrent do
  @moduledoc """
  What a method starts beside itself, and where it waits for that: the
  attributes `parallel` and `waits_for` of the specification.

  Of `Future<Order> f = pool.submit(λ); a(); f.get();` the node of `submit`
  starts code that runs in parallel, and the node of `get` waits for it.
  The method itself waits in `pool.invokeAll(tasks)`. A callback of a
  future (`f.thenAccept(λ)`) runs in parallel too, once the future is done.
  The futures of Guava, which gRPC gives, count like those of the JDK.

  What the code started goes with the future or thread that stands for it:
  through variables, collections, streams and `CompletableFuture.allOf`.
  One that goes elsewhere (a field, another method) is not waited for as
  far as the method tells.

  An executor that runs its tasks in the calling thread (`Runnable::run`, or
  a class of the source that does so) starts nothing. Any other counts as
  one that does.

  A method of the source that starts what it gets, itself or through others
  (`void later(Runnable r) { pool.execute(r); }`), starts it for its caller:
  the node of `later(λ)` runs the lambda in parallel. So does the stub that
  gRPC generates with the observer of an asynchronous call.

  A chain of Reactor runs in the thread that subscribes to it, unless an operator names
  another one: `subscribeOn` for all of the chain, `publishOn` and what waits for a time for
  what comes behind it. The node of `subscribe()` or `block()` then starts these lambdas.
  """

  alias SdmapJavaArchive.{Descriptor, Hierarchy, Passed, Publishers}

  @concurrent "java.util.concurrent."
  @guava "com.google.common.util.concurrent."
  @executor ~r/(Executor|ExecutorService|CompletionService|ForkJoinPool|TaskScheduler)$/
  @in_place ~r/(Sync|Direct|Immediate)\w*$/
  @task_starts ~w(execute schedule scheduleAtFixedRate scheduleWithFixedDelay submit
                  submitCompletable submitListenable)
  @future ~w(CompletableFuture CompletionStage)
  @future_type ~r/^(java|com\.google\.common)\.util\.concurrent\.(\w*Future|FutureTask|CompletionStage)$/
  @grpc_calls "io.grpc.stub.ClientCalls"
  @fork_join ~w(ForkJoinTask RecursiveAction RecursiveTask CountedCompleter)
  @reacts ~r/^(then|handle|whenComplete|exceptionally|runAfterBoth|acceptEither|applyToEither|runAfterEither|addListener|addCallback|transform|catching)/
  @reactor "reactor.core."
  # Operators behind which a chain of Reactor goes on in another thread.
  @moves ~w(delay delayElement delayElements delaySequence interval publishOn timer)
  @none MapSet.new()
  @adders ~w(add addAll addFirst addLast offer put putIfAbsent push set)
  @collected ~w(asList copyOf of singleton singletonList)
  # What the key of a call that may start something holds, unless it is of an
  # own class: its class, its name or the type it returns.
  @starting [
              @concurrent,
              ")Ljava/util/concurrent/",
              @guava,
              ")Lcom/google/common/util/",
              @grpc_calls,
              @reactor,
              "Executor",
              "TaskScheduler",
              "arallel"
            ] ++
              ["java.lang.Thread#", "java.util.Timer#"]
  @keepers ["java.lang.Thread", @concurrent <> "FutureTask"]

  @typedoc """
  What is known of the source: the library class that each class extends (or
  `nil`), the methods that run a task they get themselves, those that wait
  for a future they get, and those that start what they get, with the
  numbers of these parameters; those `giving` a future; `starting` finds the calls that may start
  something.
  """
  @type t :: %{
          bases: %{String.t() => String.t() | nil},
          in_place: MapSet.t(String.t()),
          waiting: MapSet.t(String.t()),
          beside: %{String.t() => [non_neg_integer()]},
          giving: [String.t()],
          starting: :binary.cp()
        }

  @typedoc "The same without `starting`, which cannot be kept from one build to the next."
  @type kept :: %{
          bases: %{String.t() => String.t() | nil},
          in_place: MapSet.t(String.t()),
          waiting: MapSet.t(String.t()),
          beside: %{String.t() => [non_neg_integer()]},
          giving: [String.t()]
        }

  @doc """
  What `mark/2` needs to know of `classes`, with the parameters that their
  methods pass on (see `SdmapJavaArchive.Passed.passing/1`).
  """
  @spec read([map()], Hierarchy.t(), [{Passed.parameter(), Passed.parameter()}]) :: t()
  def read(classes, hierarchy, passing) do
    known = %{
      bases: Map.new(classes, &{&1.name, Hierarchy.base(hierarchy, &1.name)}),
      in_place: MapSet.new(),
      waiting: MapSet.new(),
      beside: %{},
      giving: giving(classes),
      starting: :binary.compile_pattern(@starting)
    }

    known = called(classes, known)
    %{known | beside: beside(classes, known, passing)}
  end

  defp giving(classes) do
    for class <- classes,
        method <- class.methods,
        gives_future?(method.descriptor),
        do: own(class, method)
  end

  defp gives_future?(descriptor) do
    [_, returns] = String.split(descriptor, ")", parts: 2)

    case Descriptor.method("()" <> returns) do
      {:ok, {_, type}} -> future_type?(type)
      :error -> false
    end
  end

  defp called(classes, known) do
    for class <- classes,
        method <- class.methods,
        %{"on" => %{"parameter" => _}, "method" => key} when is_binary(key) <-
          (method.control_flow || %{})["nodes"] || [],
        reduce: known do
      known ->
        own = own(class, method)

        cond do
          key == "java.lang.Runnable#run()V" ->
            %{known | in_place: MapSet.put(known.in_place, own)}

          may_start?(%{"method" => key}, known) and role(key, known) == :waits ->
            %{known | waiting: MapSet.put(known.waiting, own)}

          true ->
            known
        end
    end
  end

  defp own(class, method), do: "#{class.name}##{method.name}#{method.descriptor}"

  # The parameters that a method starts, and those that it passes to a method
  # that does. What arrives as a plain object may be anything.
  defp beside(classes, known, passing) do
    started =
      for class <- classes,
          %{control_flow: %{"nodes" => nodes}} = method <- class.methods,
          Enum.any?(nodes, &may_start?(&1, known)),
          %{"parameter" => n} <- walked(nodes, known).started,
          {:ok, {types, _}} = Descriptor.method(method.descriptor),
          Enum.at(types, n) != "java.lang.Object",
          do: {own(class, method), n}

    started |> Passed.on(passing) |> by_method()
  end

  defp by_method(parameters),
    do: parameters |> Enum.sort() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

  @doc "What `merge/3` needs of what a source knows."
  @spec kept(t()) :: kept()
  def kept(known), do: Map.delete(known, :starting)

  @doc """
  What several sources know together, each read with its own classes only: over
  the hierarchy of all classes and the parameters that their methods pass on.
  """
  @spec merge([kept(), ...], Hierarchy.t(), [{Passed.parameter(), Passed.parameter()}]) :: t()
  def merge(all, hierarchy, passing) do
    names = for known <- all, {class, _base} <- known.bases, uniq: true, do: class
    started = for known <- all, {key, at} <- known.beside, n <- at, uniq: true, do: {key, n}

    %{
      bases: Map.new(names, &{&1, Hierarchy.base(hierarchy, &1)}),
      in_place: Enum.reduce(all, @none, &MapSet.union(&1.in_place, &2)),
      waiting: Enum.reduce(all, @none, &MapSet.union(&1.waiting, &2)),
      beside: by_method(Passed.on(started, passing)),
      giving: Enum.flat_map(all, & &1.giving),
      starting: :binary.compile_pattern(@starting)
    }
  end

  @doc """
  The classes and methods of which `all` sources know that a method that uses them
  may start something beside itself or get a future, and `one` of them does not.
  """
  @spec more(t(), kept()) :: MapSet.t(String.t())
  def more(all, one) do
    classes =
      for {class, base} <- all.bases,
          is_binary(base) and one.bases[class] != base,
          :binary.match(base <> "#", all.starting) != :nomatch,
          do: class

    runs = for key <- all.in_place, key not in one.in_place, do: class(key)
    methods = for {key, at} <- all.beside, one.beside[key] != at, do: key
    MapSet.new(classes ++ runs ++ methods ++ (all.giving -- one.giving))
  end

  @doc "Marks a control flow anew if it uses something of `more`."
  @spec again(map(), t(), MapSet.t(String.t())) :: map()
  def again(%{"nodes" => nodes} = flow, known, more) do
    if Enum.any?(nodes, &uses?(&1, more)),
      do: mark(%{flow | "nodes" => Enum.map(nodes, &unmarked/1)}, known),
      else: flow
  end

  defp uses?(%{"method" => key}, more) when is_binary(key), do: key in more or class(key) in more
  defp uses?(_node, _more), do: false

  defp class(key), do: key |> :binary.split("#") |> hd()

  defp unmarked(%{"runs" => at} = node) when is_integer(at),
    do: node |> Map.delete("runs") |> unmarked()

  defp unmarked(node), do: Map.drop(node, ["parallel", "waits_for"])

  @doc "The control flow of a method with both attributes on its nodes."
  @spec mark(map() | nil, t()) :: map() | nil
  def mark(%{"nodes" => nodes} = flow, known),
    do: if(Enum.any?(nodes, &may_start?(&1, known)), do: mark(flow, nodes, known), else: flow)

  def mark(flow, _known), do: flow

  defp may_start?(%{"method" => key}, known) when is_binary(key) do
    :binary.match(key, known.starting) != :nomatch or
      known.bases[class(key)] != nil or is_map_key(known.beside, key)
  end

  defp may_start?(_node, _known), do: false

  defp mark(flow, nodes, known) do
    marks = walked(nodes, known).marks

    if marks == %{},
      do: flow,
      else: %{
        flow
        | "nodes" =>
            for({node, i} <- Enum.with_index(nodes), do: Map.merge(node, Map.get(marks, i, %{})))
      }
  end

  defp walked(nodes, known) do
    state = %{
      nodes: List.to_tuple(nodes),
      known: known,
      tasks: %{},
      given: %{},
      captured: %{},
      code: %{},
      streams: MapSet.new(),
      chains: %{},
      waited: MapSet.new(),
      started: MapSet.new(),
      marks: %{}
    }

    nodes |> Enum.with_index() |> Enum.reduce(state, &step/2)
  end

  # `tasks` has the nodes that started what a value stands for, `given` those
  # that started what an executor got, `captured` those whose code captured
  # a value, `code` the lambdas that a collection, thread or task keeps,
  # `streams` the parallel streams, `chains` the lambdas of each publisher that run in the
  # thread that subscribes and those that do not, with whether further ones do, `started`
  # the parameters that run beside the method.
  defp step({%{"lambda" => true} = node, i}, state), do: other(node, i, state)

  defp step({%{"kind" => kind, "method" => key} = node, i}, state)
       when kind in ["call", "create"] and is_binary(key) do
    cond do
      Publishers.publisher?(key) -> published(node, i, state)
      starts?(node, state) -> does(:starts, node, i, keep(node, i, state))
      true -> key |> role(state.known) |> does(node, i, keep(node, i, state))
    end
  end

  defp step(_node, state), do: state

  # Whether the method of the source that is called starts code it gets here.
  defp starts?(%{"method" => key} = node, %{known: %{beside: beside}} = state) do
    from = List.wrap(node["from"])
    beside |> Map.get(key, []) |> Enum.any?(&(from |> Enum.at(&1) |> code?(state)))
  end

  defp code?(%{"this" => true}, _state), do: true

  defp code?(%{"node" => i} = value, state),
    do: lambda?(value, state) or match?(%{"kind" => "create"}, elem(state.nodes, i))

  defp code?(_value, _state), do: false

  defp does(:starts, node, i, state),
    do: if(in_place?(node, state), do: state, else: started(node, i, state))

  defp does(:starts_and_waits, node, i, state),
    do: state |> parallel(i) |> waits(i, one(i)) |> runs(node, i)

  defp does(:callback, node, i, state), do: callback(node, i, state)

  defp does(:waits, node, i, state),
    do:
      state
      |> waits(i, tasks([node["on"] | List.wrap(node["from"])], state))
      |> emptied(node["on"])

  # An executor waits for all it got, a latch for those who may count it down.
  defp does(:drains, node, i, state), do: waits(state, i, kept_in(state.given, node["on"]))
  defp does(:counts, node, i, state), do: waits(state, i, kept_in(state.captured, node["on"]))
  defp does(:takes, node, i, state), do: put(state, i, kept_in(state.given, node["on"]))
  defp does(:passes, node, i, state), do: passed(node, i, state)
  defp does(nil, node, i, state), do: other(node, i, state)

  defp kept_in(map, value), do: Map.get(map, value, @none)

  @doc """
  Whether a node of a `control_flow` runs the code that it gets in a thread of its own. A
  callback of a future may run in the calling thread, if the future is done, and what a
  parallel stream gets does so in part. For a lambda, the node is the one where it `runs`.

      iex> key = "java.util.concurrent.CompletableFuture#runAsync(Ljava/lang/Runnable;)V"
      iex> SdmapJavaArchive.Concurrent.apart?(%{"method" => key, "parallel" => true})
      true
      iex> SdmapJavaArchive.Concurrent.apart?(%{"method" => "java.util.List#forEach()V"})
      false
  """
  @spec apart?(map()) :: boolean()
  def apart?(%{"parallel" => true, "method" => key}) when is_binary(key),
    do: role(key, %{bases: %{}}) in [:starts, :starts_and_waits] or Publishers.publisher?(key)

  def apart?(_node), do: false

  @doc """
  Whether a node makes an executor with just one thread, which runs its tasks one after
  another, in the order in which it gets them.

      iex> single = "java.util.concurrent.Executors#newSingleThreadExecutor()Ljava/util/concurrent/ExecutorService;"
      iex> SdmapJavaArchive.Concurrent.one_thread?(%{"method" => single})
      true
      iex> fixed = "java.util.concurrent.Executors#newFixedThreadPool(I)Ljava/util/concurrent/ExecutorService;"
      iex> for n <- ~w(1 2), do: SdmapJavaArchive.Concurrent.one_thread?(%{"method" => fixed, "from" => [%{"constant" => n}]})
      [true, false]
  """
  @spec one_thread?(map()) :: boolean()
  def one_thread?(%{"method" => "java.util.concurrent.Executors#new" <> made} = node) do
    made =~ ~r/\ASingleThread(Scheduled)?Executor\(/ or
      (made =~ ~r/\A(Fixed|Scheduled)ThreadPool\(/ and
         match?([%{"constant" => "1"} | _], node["from"]))
  end

  def one_thread?(_node), do: false

  @doc """
  Whether a call of the method surely runs the task that it gets as argument `n`: an
  executor or a scheduler does, also one of a library.

      iex> key = "org.springframework.core.task.TaskExecutor#execute(Ljava/lang/Runnable;)V"
      iex> SdmapJavaArchive.Concurrent.runs?(key, 0)
      true
      iex> SdmapJavaArchive.Concurrent.runs?("com.shop.Jobs#keep(Ljava/lang/Runnable;)V", 0)
      false
  """
  @spec runs?(String.t(), non_neg_integer()) :: boolean()
  def runs?(key, n) do
    [class, name] = key |> String.split(["#", "("]) |> Enum.take(2)

    (role_in(class, name) == :starts or (class =~ @executor and name in @task_starts)) and
      key |> parameters() |> Enum.at(n) |> task?()
  end

  defp task?(type), do: type in ["java.lang.Runnable", @concurrent <> "Callable"]

  defp parameters(key) do
    [_, descriptor] = String.split(key, "(", parts: 2)
    {:ok, {types, _returns}} = Descriptor.method("(" <> descriptor)
    types
  end

  # What a call does, by the class of the JDK that declares its method.
  defp role(key, known) do
    [class, name] = key |> String.split(["#", "("]) |> Enum.take(2)

    known.bases |> Map.get(class, class) |> role_in(name)
  end

  defp role_in(nil, _name), do: nil
  defp role_in("java.lang.Thread" <> _, name), do: thread(name)
  defp role_in("java.util.Timer", "schedule" <> _), do: :starts
  defp role_in(@grpc_calls, "async" <> _), do: :starts
  defp role_in(@reactor <> "scheduler.Scheduler" <> _, "schedule" <> _), do: :starts

  defp role_in(@concurrent <> "SubmissionPublisher", name) when name in ~w(consume subscribe),
    do: :starts

  defp role_in(@guava <> "Futures", "get" <> _), do: :waits
  defp role_in(@guava <> "Futures", name), do: future(name)
  defp role_in("java.util.concurrent.CountDownLatch", "await"), do: :counts
  defp role_in(@concurrent <> type, name) when type in @future, do: future(name)
  defp role_in(@concurrent <> type, name) when type in @fork_join, do: fork_join(name)

  defp role_in(class, name),
    do: executor(class, name) || if(future_type?(class), do: future(name)) || holder(class)

  defp thread(name) when name in ~w(start startVirtualThread), do: :starts
  defp thread("join"), do: :waits
  defp thread(_name), do: nil

  defp future(name) when name in ~w(completeAsync runAsync supplyAsync), do: :starts
  defp future(name) when name in ~w(get join), do: :waits
  # Done with the first of several, which one is not known.
  defp future("anyOf"), do: nil
  defp future(name), do: if(name =~ @reacts, do: :callback, else: :passes)

  defp fork_join("fork"), do: :starts
  defp fork_join("invokeAll"), do: :starts_and_waits
  defp fork_join(name) when name in ~w(get join), do: :waits
  defp fork_join(_name), do: nil

  defp executor(class, name) do
    if class =~ @executor and not (class =~ @in_place) do
      cond do
        name in @task_starts -> :starts
        name in ~w(invokeAll invokeAny) -> :starts_and_waits
        name in ~w(awaitTermination close) -> :drains
        name in ~w(poll take) -> :takes
        true -> nil
      end
    end
  end

  defp holder("java.util." <> _), do: :passes
  defp holder(_class), do: nil

  defp future_type?(type), do: type =~ @future_type

  defp started(node, i, state) do
    given = List.wrap(node["from"])

    state = %{state | given: add(state.given, node["on"], one(i))}
    state = state |> parallel(i) |> put(i, one(i)) |> runs(node, i)

    [node["on"] | given]
    |> Enum.flat_map(&held(&1, state, 3))
    |> Enum.reduce(state, fn value, state ->
      state = %{state | tasks: Map.put(state.tasks, value, one(i))}

      case value do
        %{"node" => n} ->
          state |> wrapped(elem(state.nodes, n)) |> then(&captured(elem(state.nodes, n), i, &1))

        %{"parameter" => _} ->
          %{state | started: MapSet.put(state.started, value)}
      end
    end)
  end

  # `new Thread(() -> { …; task.run(); })`: what is started runs the task that it captured.
  defp wrapped(state, %{"lambda" => true, "method" => key} = node) do
    tasks = for %{"parameter" => _} = value <- List.wrap(node["from"]), do: value

    if key in state.known.in_place,
      do: %{state | started: Enum.into(tasks, state.started)},
      else: state
  end

  defp wrapped(state, _node), do: state

  # What a call of a `Mono` or `Flux` does with the lambdas of the chain up to it.
  defp published(%{"method" => key} = node, i, state) do
    [_class, name] = key |> String.split(["#", "("]) |> Enum.take(2)
    {lambdas, others} = node["from"] |> List.wrap() |> Enum.split_with(&lambda?(&1, state))
    own = MapSet.new(lambdas, & &1["node"])
    {here, apart, moved?} = chained([node["on"] | others], state)

    chain =
      cond do
        name == "subscribeOn" and not in_place?(node, state) ->
          {@none, MapSet.union(here, apart), true}

        name in @moves ->
          {MapSet.union(here, own), apart, moved? or not in_place?(node, state)}

        moved? ->
          {here, MapSet.union(apart, own), true}

        true ->
          {MapSet.union(here, own), apart, false}
      end

    fetched(name, chain, i, put_in(state.chains[%{"node" => i}], chain))
  end

  defp chained(values, state) do
    chains = for value <- values, chain = state.chains[value], do: chain

    Enum.reduce(chains, {@none, @none, false}, fn {here, apart, moved?}, {all, others, any?} ->
      {MapSet.union(here, all), MapSet.union(apart, others), moved? or any?}
    end)
  end

  defp fetched("subscribe", {_here, apart, true}, i, state),
    do: apart |> placed(i, state) |> parallel(i) |> put(i, one(i))

  defp fetched("block" <> _, {_here, apart, true}, i, state),
    do: apart |> placed(i, state) |> parallel(i) |> waits(i, one(i))

  defp fetched(_name, _chain, _i, state), do: state

  # Lambdas run at the node `i`, if that is not the one which gets them.
  defp placed(lambdas, i, state) do
    own = elem(state.nodes, i)["from"] |> List.wrap()

    for n <- lambdas, %{"node" => n} not in own, reduce: state do
      state -> marked(state, n, "runs", i)
    end
  end

  # The lambdas that node `i` starts run there, not where the method puts
  # them into a collection, thread or task.
  defp runs(state, node, i) do
    [node["on"] | List.wrap(node["from"])]
    |> Enum.flat_map(&Map.get(state.code, &1, []))
    |> Enum.reduce(state, fn n, state ->
      state = captured(elem(state.nodes, n), i, state)
      if state.marks[n], do: state, else: marked(state, n, "runs", i)
    end)
  end

  defp keep(%{"method" => key} = node, i, state) do
    [class, name] = key |> String.split(["#", "("]) |> Enum.take(2)
    from = List.wrap(node["from"])

    cond do
      class in @keepers or (name in @collected and holder(class) != nil) ->
        kept(state, %{"node" => i}, from)

      name in @adders and is_map(node["on"]) and holder(class) != nil ->
        kept(state, node["on"], from)

      true ->
        state
    end
  end

  defp kept(state, value, from) do
    lambdas =
      Enum.reduce(from, Map.get(state.code, value, @none), fn part, code ->
        if lambda?(part, state),
          do: MapSet.put(code, part["node"]),
          else: merge(Map.get(state.code, part, @none), code)
      end)

    if lambdas == @none, do: state, else: put_in(state.code[value], lambdas)
  end

  defp captured(node, i, state) do
    captured = for %{} = value <- List.wrap(node["from"]), uniq: true, do: value
    %{state | captured: Enum.reduce(captured, state.captured, &add(&2, &1, one(i)))}
  end

  # A value, and what a thread or task that it is was made of.
  defp held(%{"node" => i} = value, state, depth) when depth > 0 do
    case elem(state.nodes, i) do
      %{"kind" => "create", "class" => class, "from" => from} when class in @keepers ->
        [value | Enum.flat_map(List.wrap(from), &held(&1, state, depth - 1))]

      _ ->
        [value]
    end
  end

  defp held(%{"parameter" => _} = value, _state, _depth), do: [value]
  defp held(_value, _state, _depth), do: []

  # The code runs when the futures are done, in the thread that completes
  # them; at once if they are.
  defp callback(node, i, state) do
    given = for value <- List.wrap(node["from"]), not lambda?(value, state), do: value
    futures = tasks([node["on"] | given], state)
    async? = node["method"] |> String.split("(") |> hd() |> String.ends_with?("Async")

    cond do
      in_place?(node, state) ->
        put(state, i, futures)

      futures != @none ->
        state |> parallel(i) |> marked(i, "waits_for", Enum.sort(futures)) |> put(i, one(i))

      async? ->
        state |> parallel(i) |> put(i, one(i))

      true ->
        state
    end
  end

  # Collections, streams and futures of futures.
  defp passed(%{"method" => key, "on" => on} = node, i, state) do
    from = List.wrap(node["from"])
    [_class, name] = key |> String.split(["#", "("]) |> Enum.take(2)
    {functions, values} = Enum.split_with(from, &lambda?(&1, state))

    given = Enum.reduce(functions, tasks(values, state), &given_by(&1, &2, i, state))
    state = if name in @adders and given != @none, do: hold(state, on, given), else: state
    all = tasks([on], state)
    several? = parallel_stream?(name, on, state)

    state =
      if several?, do: update_in(state.streams, &MapSet.put(&1, %{"node" => i})), else: state

    cond do
      Enum.any?(functions, &waiting?(elem(state.nodes, &1["node"]), state)) ->
        waits(state, i, all)

      several? and functions != [] ->
        state |> parallel(i) |> waits(i, one(i)) |> put(i, merge(all, given))

      true ->
        put(state, i, merge(all, given))
    end
  end

  defp passed(node, i, state), do: put(state, i, tasks(List.wrap(node["from"]), state))

  # What a function gives, it started where it runs.
  defp given_by(%{"node" => n} = function, given, i, state) do
    if is_map_key(state.tasks, function),
      do: MapSet.put(given, elem(state.nodes, n)["runs"] || i),
      else: given
  end

  defp parallel_stream?(name, _on, _state) when name in ~w(parallel parallelStream), do: true
  defp parallel_stream?(name, on, state), do: name != "sequential" and on in state.streams

  # Other code that gives a future may go on beside the method.
  defp other(%{"kind" => "call", "method" => key}, i, state) when is_binary(key) do
    if is_map_key(state.known.bases, class(key)) and gives_future?(key),
      do: put(state, i, one(i)),
      else: state
  end

  defp other(_node, _i, state), do: state

  defp lambda?(%{"node" => i}, state), do: match?(%{"lambda" => true}, elem(state.nodes, i))
  defp lambda?(_value, _state), do: false

  defp waiting?(%{"method" => key}, state) when is_binary(key),
    do: MapSet.member?(state.known.waiting, key) or role(key, state.known) == :waits

  defp waiting?(_node, _state), do: false

  # Whether the executor of the call runs its tasks in the calling thread.
  defp in_place?(%{"method" => key} = node, state) do
    given =
      for {type, value} <- Enum.zip(parameters(key), List.wrap(node["from"])),
          is_binary(type) and (type =~ @executor or type == @reactor <> "scheduler.Scheduler"),
          do: value

    Enum.any?([node["on"] | given], &runs_itself?(&1, state))
  end

  defp runs_itself?(%{"node" => i}, state) do
    case elem(state.nodes, i) do
      %{"lambda" => true, "method" => key} ->
        key == "java.lang.Runnable#run()V" or key in state.known.in_place

      %{"method" => @reactor <> "scheduler.Schedulers#immediate(" <> _} ->
        true

      %{"kind" => "create", "class" => class} ->
        (class <> "#execute(Ljava/lang/Runnable;)V") in state.known.in_place

      _ ->
        false
    end
  end

  defp runs_itself?(_value, _state), do: false

  # Many tasks that an earlier node waited for are not named again.
  defp waits(state, i, tasks) do
    new = if MapSet.size(tasks) == 1, do: tasks, else: MapSet.difference(tasks, state.waited)

    case Enum.sort(new) do
      [] -> state
      new -> %{state | waited: Enum.into(new, state.waited)} |> marked(i, "waits_for", new)
    end
  end

  # What a value held of many tasks, once a node has waited for them, so that
  # each further wait on it takes one step.
  defp emptied(state, value) do
    if MapSet.size(Map.get(state.tasks, value, @none)) > 1,
      do: %{state | tasks: Map.delete(state.tasks, value)},
      else: state
  end

  defp parallel(state, i), do: marked(state, i, "parallel", true)

  defp marked(state, i, name, value) do
    mark = state.marks |> Map.get(i, %{}) |> Map.put(name, value)
    %{state | marks: Map.put(state.marks, i, mark)}
  end

  defp put(state, _i, tasks) when tasks == @none, do: state
  defp put(state, i, tasks), do: %{state | tasks: Map.put(state.tasks, %{"node" => i}, tasks)}

  defp hold(state, %{} = value, tasks), do: %{state | tasks: add(state.tasks, value, tasks)}
  defp hold(state, _value, _tasks), do: state

  defp add(map, nil, _tasks), do: map
  defp add(map, value, tasks), do: Map.update(map, value, tasks, &merge(&1, tasks))

  defp tasks(values, state) do
    values
    |> Enum.flat_map(fn
      %{"one_of" => values} -> values
      %{"computed" => values} when is_list(values) -> values
      value -> [value]
    end)
    |> Enum.reduce(@none, &merge(Map.get(state.tasks, &1, @none), &2))
  end

  # The smaller set goes into the larger one, so that filling a list stays linear.
  defp merge(a, b) do
    if MapSet.size(a) > MapSet.size(b), do: Enum.into(b, a), else: Enum.into(a, b)
  end

  defp one(i), do: MapSet.new([i])
end
