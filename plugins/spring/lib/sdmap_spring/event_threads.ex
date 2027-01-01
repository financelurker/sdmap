# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventThreads do
  @moduledoc """
  In which thread the listeners of an event run, and where their errors end.

  Spring calls a listener in the thread that publishes, and an error of it reaches the code there
  and keeps the next listeners from running. `@Async` gives a listener a thread of its own, and a
  multicaster that the application makes itself may change both for each listener:

      @Bean ApplicationEventMulticaster applicationEventMulticaster() {
        var multicaster = new SimpleApplicationEventMulticaster();
        multicaster.setTaskExecutor(pool());          // each listener in a thread of the pool
        multicaster.setErrorHandler(e -> log(e));     // no error gets any further
        return multicaster;
      }

  A listener with a phase waits for the transaction in the thread that publishes: the multicaster
  neither sends it aside nor gets its errors.

  An executor with one thread (`SdmapSpring.Executors.one_thread?/1`) runs what it gets one after
  another: it is the `lane` of its listeners. Each listener is looked at once.
  """

  alias SdmapJavaFlow.Undoing
  alias SdmapSpring.{Aspects, Beans, Executors, Java, Registrations}

  @sync_executor "org.springframework.core.task.SyncTaskExecutor"
  @executor ~r/\Aorg\.springframework\..*Task(Executor|Scheduler)\z/
  @configurer "org.springframework.scheduling.annotation.AsyncConfigurer"
  @multicaster "org.springframework.context.event."
  @suppresses "LOG_AND_SUPPRESS_ERROR_HANDLER"

  @doc """
  The listeners with the thread that they run in, the name of the executor that is their
  `lane`, and whether their errors are `contained`, so that they do not reach the publisher.
  """
  @spec settled([listener], Java.t()) :: [listener] when listener: map()
  def settled([], _java), do: []

  def settled(listeners, java) do
    beans = for {_, methods} <- java.methods_of, m <- methods, Beans.bean_method?(java, m), do: m
    lanes = lanes(java, beans)
    multicaster = multicaster(java, beans)
    Enum.map(listeners, &settled(&1, multicaster, {java, lanes}))
  end

  defp settled(%{synchronous: false} = listener, _multicaster, {java, lanes}) do
    class = java.by_id[listener.method.parent]
    Map.put(listener, :lane, lanes[Aspects.executor(java, class, listener.method)])
  end

  defp settled(%{phase: nil} = listener, %{aside?: true}, _lanes),
    do: %{listener | synchronous: false}

  defp settled(%{phase: nil} = listener, multicaster, _lanes),
    do: Map.put(listener, :contained, multicaster.contains?)

  defp settled(listener, _multicaster, _lanes), do: listener

  # The executors with one thread by the names that `@Async` may give, nil for that which
  # Spring takes without one: the only `TaskExecutor`.
  defp lanes(java, beans) do
    made = for m <- beans, type(m) =~ @executor, do: Registrations.bean_name(m)
    lanes = for m <- beans, Executors.one_thread?(m), name = Registrations.bean_name(m), do: name
    lanes = Map.new(lanes, &{&1, &1})

    case made do
      [only] when is_map_key(lanes, only) ->
        if configured?(java), do: lanes, else: Map.put(lanes, nil, only)

      _ ->
        lanes
    end
  end

  # The type that a method returns, as its key says it.
  defp type(%{key: key}),
    do:
      key
      |> String.split(")L")
      |> List.last()
      |> String.trim_trailing(";")
      |> String.replace("/", ".")

  defp configured?(java) do
    Enum.any?(java.types, fn {_, c} -> @configurer in (c.attributes["interfaces"] || []) end)
  end

  # What the multicaster does that the application makes itself.
  defp multicaster(java, beans) do
    nodes =
      for m <- beans,
          Registrations.bean_name(m) == "applicationEventMulticaster",
          nodes = nodes(m),
          %{"method" => @multicaster <> call, "from" => [given]} <- nodes,
          [_, "set" <> set] <- [Regex.run(~r/Multicaster#(\w+)\(/, call)],
          do: {set, given(given, nodes)}

    %{
      aside?: Enum.any?(nodes, &executor?/1),
      contains?:
        Enum.any?(nodes, &match?({"ErrorHandler", _}, &1)) and
          Enum.all?(nodes, &(elem(&1, 0) != "ErrorHandler" or contains?(java, elem(&1, 1))))
    }
  end

  defp given(%{"node" => i}, nodes), do: Enum.at(nodes, i)
  defp given(value, _nodes), do: value

  defp executor?({"TaskExecutor", given}),
    do: given != %{"constant" => "null"} and not match?(%{"class" => @sync_executor}, given)

  defp executor?(_set), do: false

  # Whether an error surely ends in the handler: that of Spring which only writes it to the
  # log, or code of the application that throws nothing itself.
  defp contains?(_java, %{"field" => @suppresses}), do: true
  defp contains?(java, %{"lambda" => true, "method" => key}), do: ends_in?(Java.method(java, key))

  defp contains?(java, %{"kind" => "create", "class" => class}),
    do: ends_in?(Java.method(java, class <> "#handleError(Ljava/lang/Throwable;)V"))

  defp contains?(_java, _given), do: false

  defp ends_in?(%{attributes: %{"control_flow" => %{"truncated" => false} = flow}}),
    do: Undoing.returns?(flow, 0) and not Enum.any?(flow["nodes"], &(&1["kind"] == "throw"))

  defp ends_in?(_method), do: false

  defp nodes(method), do: get_in(method.attributes, ["control_flow", "nodes"]) || []
end
