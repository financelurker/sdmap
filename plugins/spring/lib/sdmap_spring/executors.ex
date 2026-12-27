# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Executors do
  @moduledoc """
  The application's own code around what an executor of Spring runs: the
  `execute` of a class of its own, and the `TaskDecorator` that it gives
  an executor of a library (`setTaskDecorator`, or `taskDecorator` of a
  builder) where a `@Bean` method or `AsyncConfigurer.getAsyncExecutor()`
  makes it.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, Java, Registrations}

  @decorating ~r/#(setTask|task)Decorator\(/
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

  @doc "The same for the executor that one method makes."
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
