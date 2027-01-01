# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Executors do
  @moduledoc """
  The application's own code around what an executor of Spring runs: the
  `execute` of a class of its own, and the `TaskDecorator` that it gives
  an executor of a library (`setTaskDecorator`, or `taskDecorator` of a
  builder) where a `@Bean` method or `AsyncConfigurer.getAsyncExecutor()`
  makes it. `tasks/2` finds what the code hands such an executor itself, and `wrapping/3` where a decorator runs the task.
  """

  alias SdmapJavaArchive.Concurrent
  alias SdmapJavaFlow.{Reaching, Types}
  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, Java, Registrations}

  @decorating ~r/#(setTask|task)Decorator\(/
  @future "java.util.concurrent.CompletableFuture#"
  @running ~r/#(execute|submit\w*|schedule\w*)\(Ljava\/(lang\/Runnable|util\/concurrent\/Callable);/
  @spring "org.springframework.scheduling.concurrent."
  # Each has one thread where the code sets no number.
  @pools ~w(ThreadPoolTaskExecutor ThreadPoolTaskScheduler)
  @decorator "org.springframework.core.task.TaskDecorator"

  @doc """
  The classes or lambdas of the decorators in the executors that the
  `@Bean` methods of `classes` make, by the name of the bean, each with
  whether it is sure; `#{@decorator}` where the code does not tell which.
  """
  @spec decorators(SdmapJavaFlow.context(), [Element.t()]) :: %{
          String.t() => [{String.t(), boolean()}]
        }
  def decorators(flow, classes) do
    for class <- classes,
        m <- Java.methods(flow.java, class),
        Beans.bean_method?(flow.java, m),
        found = decorators_in(flow, m),
        found != [],
        into: %{},
        do: {Registrations.bean_name(m), found}
  end

  @doc """
  The methods and lambdas that the code hands to an executor bean as a task
  (`executor.execute(() -> work())`), each with the names of the beans that the
  executor may be and whether the code runs there for sure.
  """
  @spec tasks(SdmapJavaFlow.context(), [Element.t()]) :: [{Element.t(), [String.t()], boolean()}]
  def tasks(flow, classes) do
    flow = SdmapJavaFlow.with_lambdas(flow)

    for class <- classes,
        fields = fields(flow.java, class),
        m <- Java.methods(flow.java, class),
        {node, at} <- Enum.with_index(nodes(m)),
        {on, n} <- [executor(node)],
        [_ | _] = beans <- [beans(flow.java, fields, m, on)],
        {task, sure?} <- given(flow, m, Map.put(node, "at", at), n),
        uniq: true,
        do: {task, beans, sure? and match?([_], beans)}
  end

  # The executor of a call, and the number of the argument that it runs.
  defp executor(%{"kind" => "call", "method" => @future <> call, "from" => from}) do
    if call =~ ~r/^\w+Async\(.*Ljava\/util\/concurrent\/Executor;\)/,
      do: {List.last(from), length(from) - 2}
  end

  defp executor(%{"kind" => "call", "method" => key, "on" => on}) when is_binary(key),
    do: if(key =~ @running, do: {on, 0})

  defp executor(_node), do: nil

  # The names of the beans that `@Bean` methods make and Spring puts into each field,
  # also over a constructor that stores them.
  defp fields(java, class) do
    injected =
      for %{"name" => name, "injected" => keys} <- class.attributes["fields"] || [],
          bean <- names(java, keys),
          do: {name, bean}

    stored =
      for m <- Java.methods(java, class),
          is_map_key(m.attributes, "injected"),
          %{"kind" => "write", "field" => name, "value" => value} <- nodes(m),
          bean <- beans(java, %{}, m, value),
          do: {name, bean}

    (injected ++ stored) |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp beans(_java, fields, _m, %{"field" => name, "of" => %{"this" => true}}),
    do: Map.get(fields, name, [])

  defp beans(java, _fields, m, %{"parameter" => i}) do
    for %{"parameter" => ^i, "beans" => keys} <- m.attributes["injected"] || [],
        name <- names(java, keys),
        do: name
  end

  defp beans(_java, _fields, _m, _on), do: []

  defp names(java, keys) do
    for key <- keys, %Element{} = m <- [Java.method(java, key)], do: Registrations.bean_name(m)
  end

  # The code that a call gets as a task: what the node names, or what arrives there.
  defp given(%{java: java}, _m, %{"handed" => [_ | _] = keys}, _n) do
    for key <- keys,
        key =~ ~r/#(run\(\)V|call\(\))/,
        %Element{} = m <- [Java.method(java, key)],
        do: {m, match?([_], keys)}
  end

  defp given(flow, m, node, n) do
    for site <- SdmapJavaFlow.sites(flow, m, node, n),
        %Element{} = task <- [site.class && Java.method(flow.java, site.class)],
        do: {task, site.sure}
  end

  defp nodes(method), do: get_in(method.attributes, ["control_flow", "nodes"]) || []

  @typedoc """
  The code that runs around a task: the `method` that a decorator gives back in the
  place of the task, whether it is `sure?` to, whether it runs the task (`proceeds`, as
  of an advice), and whether the decorator has code of its own beside.
  """
  @type wrap :: %{
          method: Element.t(),
          sure?: boolean(),
          proceeds: String.t() | nil,
          beside?: boolean()
        }

  @doc """
  What runs around each task instead of it, by the id of the `decorate` method or lambda
  that gives it back, and the nodes where it runs the task, by its id:

      task -> () -> { log("start"); task.run(); log("end"); }
  """
  @spec wrapping(Java.t(), Types.t(), [Element.t()]) ::
          {%{String.t() => wrap()}, %{String.t() => [non_neg_integer()]}}
  def wrapping(java, types, decorators) do
    found =
      for d <- decorators, {code, n, sure?} <- [given_back(java, d)], do: {d, code, n, sure?}

    asked = for {_, code, n, _} <- found, do: {code, n}
    run? = &(&1 == "java.lang.Runnable#run()V")
    {outcomes, places} = Reaching.parameters(java, types, Enum.uniq(asked), run?)

    wraps =
      for {d, code, n, sure?} <- found, into: %{} do
        outcome = outcomes[{code.id, n}]
        proceeds = if outcome != :always, do: Atom.to_string(outcome)
        own? = Enum.any?(nodes(d), &own_call?(java, &1))
        {d.id, %{method: code, sure?: sure?, proceeds: proceeds, beside?: own?}}
      end

    {wraps, places}
  end

  # The one lambda that a decorator returns, with the number of its parameter for the
  # task, and whether each `return` gives it.
  defp given_back(java, decorator) do
    parameters = decorator.attributes["parameters"] || []
    last = parameters |> Enum.with_index() |> Enum.filter(&match?({"java.lang.Runnable", _}, &1))
    nodes = List.to_tuple(nodes(decorator))
    returned = for %{"kind" => "return", "value" => value} <- nodes(decorator), do: value

    lambdas =
      for %{"node" => i} <- Enum.uniq(returned),
          %{"lambda" => true, "method" => key} = node <- [elem(nodes, i)],
          {_, task} <- Enum.take(last, -1),
          from = Enum.reject(node["from"] || [], &(&1 == %{"this" => true})),
          n = Enum.find_index(from, &(&1 == %{"parameter" => task})),
          %Element{} = code <- [Java.method(java, key)],
          do: {code, n, length(Enum.uniq(returned)) == 1}

    with [one] <- lambdas, do: one
  end

  defp own_call?(java, %{"kind" => "call", "method" => key} = node) when is_binary(key),
    do: not is_map_key(node, "lambda") and Java.method(java, key) != nil

  defp own_call?(_java, _node), do: false

  @doc """
  Whether the executor that a `@Bean` method makes has just one thread, so that it runs its
  tasks one after another, in the order in which it gets them: one of the JDK
  (`SdmapJavaArchive.Concurrent.one_thread?/1`), or one of Spring that the method gives no more
  threads. A pool of Spring adds some beside the first ones only if its queue is full.
  """
  @spec one_thread?(Element.t()) :: boolean()
  def one_thread?(method) do
    nodes = nodes(method)
    made = for %{"kind" => "return", "value" => %{"node" => i}} <- nodes, do: Enum.at(nodes, i)

    case Enum.uniq(made) do
      [%{"kind" => "create", "class" => @spring <> pool}] when pool in @pools -> one_of?(nodes)
      [made] -> Concurrent.one_thread?(made)
      _ -> false
    end
  end

  # Whether the setters leave a pool of Spring with one thread.
  defp one_of?(nodes) do
    sizes =
      for %{"method" => key, "from" => [given]} <- nodes, do: {setter(key), given["constant"]}

    others = for {set, n} <- sizes, set in ~w(setPoolSize setCorePoolSize), n != "1", do: n

    others == [] and
      ({"setMaxPoolSize", "1"} in sizes or not List.keymember?(sizes, "setQueueCapacity", 0))
  end

  defp setter(key), do: key |> to_string() |> String.split(["#", "("]) |> Enum.at(1)

  @doc "What `decorators/2` tells, for the executor that one method makes."
  @spec decorators_in(SdmapJavaFlow.context(), Element.t()) :: [{String.t(), boolean()}]
  def decorators_in(flow, method) do
    for %{"kind" => "call", "method" => key, "from" => [_]} = node <-
          get_in(method.attributes, ["control_flow", "nodes"]) || [],
        key =~ @decorating,
        site <- SdmapJavaFlow.sites(flow, method, node, 0),
        uniq: true,
        do: {site.class || @decorator, site.sure}
  end
end
