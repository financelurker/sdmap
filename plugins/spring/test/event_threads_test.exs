# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventThreadsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{EventThreads, Java}

  @bean "org.springframework.context.annotation.Bean"
  @async "org.springframework.scheduling.annotation.Async"
  @pool "org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor"
  @returned %{"kind" => "return", "value" => %{"node" => 0}}
  @multicaster "org.springframework.context.event.SimpleApplicationEventMulticaster"
  @handler @multicaster <> "#setErrorHandler(Lorg/springframework/util/ErrorHandler;)V"

  # What becomes of a listener, with these methods in the class of the beans.
  defp settled(methods, listener) do
    artifact = element("artifact", "app", nil, %{})
    class = element("unit", "p.Config", "app", %{"kind" => "class", "access" => []})

    beans =
      for {name, attributes} <- methods, do: element("function", name, "p.Config", attributes)

    java = Java.of(Java.base([artifact, class | beans]), artifact)

    method =
      Enum.find(beans, %{parent: "p.Config", attributes: %{}}, &(&1.key == "p.Config#on()V"))

    listener = Map.merge(%{synchronous: true, phase: nil, method: method}, listener)
    [settled] = EventThreads.settled([listener], java)
    Map.take(settled, [:synchronous, :lane, :contained])
  end

  defp element(type, key, parent, attributes),
    do: %Element{
      id: key,
      type: type,
      key: key,
      name: key,
      source: "app",
      parent: parent,
      attributes: attributes
    }

  # A `@Bean` method that makes an object and calls setters on it.
  defp bean(name, type, made, calls) do
    nodes = [made, @returned | calls]
    flow = %{"nodes" => nodes, "edges" => [], "regions" => [], "truncated" => false}
    annotations = [%{"type" => @bean, "values" => %{}}]
    descriptor = "()L#{String.replace(type, ".", "/")};"
    {"p.Config##{name}#{descriptor}", %{"annotations" => annotations, "control_flow" => flow}}
  end

  defp call(method, given), do: %{"kind" => "call", "method" => method, "from" => [given]}
  defp create(class), do: %{"kind" => "create", "class" => class}

  defp spring_pool(name, sizes) do
    calls = for {set, n} <- sizes, do: call("#{@pool}##{set}(I)V", %{"constant" => "#{n}"})
    bean(name, @pool, create(@pool), calls)
  end

  defp async(values),
    do: {"p.Config#on()V", %{"annotations" => [%{"type" => @async, "values" => values}]}}

  test "an executor with one thread is the lane of its listeners" do
    lane = fn beans, values -> settled([async(values) | beans], %{synchronous: false})[:lane] end
    one = %{"value" => "one"}

    assert lane.([spring_pool("one", setCorePoolSize: 1, setMaxPoolSize: 1)], one) == "one"
    # It adds a thread beside the first one only once its queue is full.
    assert lane.([spring_pool("one", [])], one) == "one"
    assert lane.([spring_pool("one", setMaxPoolSize: 4)], one) == "one"
    assert lane.([spring_pool("one", setMaxPoolSize: 4, setQueueCapacity: 0)], one) == nil
    assert lane.([spring_pool("one", setCorePoolSize: 2)], one) == nil
    assert lane.([spring_pool("other", [])], one) == nil

    executors = "java.util.concurrent.Executors#"
    service = "java.util.concurrent.ExecutorService"
    jdk = &[bean("one", service, %{"kind" => "call", "method" => executors <> &1}, [])]
    assert lane.(jdk.("newSingleThreadExecutor()V"), one) == "one"
    assert lane.(jdk.("newCachedThreadPool()V"), one) == nil

    # Without a name, Spring takes the only one of its own executors.
    assert lane.([spring_pool("one", [])], %{}) == "one"
    assert lane.([spring_pool("one", []), spring_pool("two", [])], %{}) == nil
    assert lane.(jdk.("newSingleThreadExecutor()V"), %{}) == nil
  end

  test "errors of a listener end in the handler of the multicaster" do
    # The handler is what the third node makes, with the code `p.Config#handled()V`.
    settled = fn handler, code, listener ->
      calls = [handler, call(@handler, %{"node" => 2})]
      flow = Map.merge(%{"edges" => [], "regions" => [], "truncated" => false}, code)

      settled(
        [
          bean("applicationEventMulticaster", @multicaster, create(@multicaster), calls),
          {"p.Config#handled()V", %{"control_flow" => flow}}
        ],
        listener
      )
    end

    lambda = %{"kind" => "call", "lambda" => true, "method" => "p.Config#handled()V"}
    ends = %{"nodes" => [%{"kind" => "return"}]}
    throws = %{"nodes" => [%{"kind" => "return"}, %{"kind" => "throw"}]}

    assert settled.(lambda, ends, %{}) == %{synchronous: true, contained: true}
    assert settled.(lambda, throws, %{}) == %{synchronous: true, contained: false}

    utils = "org.springframework.scheduling.support.TaskUtils"
    suppress = %{"kind" => "read", "class" => utils, "field" => "LOG_AND_SUPPRESS_ERROR_HANDLER"}
    assert settled.(suppress, ends, %{}).contained
    propagate = %{suppress | "field" => "LOG_AND_PROPAGATE_ERROR_HANDLER"}
    refute settled.(propagate, ends, %{}).contained

    # The transaction calls a listener with a phase, not the multicaster.
    assert settled.(lambda, ends, %{phase: "before_commit"}) == %{synchronous: true}
  end
end
