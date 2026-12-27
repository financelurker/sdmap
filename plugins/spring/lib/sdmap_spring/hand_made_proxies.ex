# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.HandMadeProxies do
  @moduledoc """
  The advice that an application puts round a bean itself, without a
  pointcut that Spring looks up, for `SdmapSpring.Advisors`:

    * a `BeanNameAutoProxyCreator` gives the beans with the names
      `beanNames` the interceptors and advisors `interceptorNames`: the same
      as with the pointcut `bean(…)`;
    * a `ProxyFactoryBean`, and a `ProxyFactory` whose `getProxy()` a `@Bean`
      method returns, wrap one object (`setTarget`, `setTargetName`, the
      constructor's) with `interceptorNames`, `addAdvice` and `addAdvisor`.
      Only that bean is advised, so another bean of the class, which goes
      without the proxy, makes the advice possible instead of sure.

  Several interceptors run in the order they are given, whatever order an
  advisor among them has.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.BuiltObjects

  @framework "org.springframework.aop.framework."
  @by_name @framework <> "autoproxy.BeanNameAutoProxyCreator"
  @factory @framework <> "ProxyFactory"
  @factory_bean @framework <> "ProxyFactoryBean"
  @proxies [@factory <> "#getProxy(", @factory_bean <> "#getObject("]

  @doc "The methods that are given names of beans, the kind of proxy or a place."
  @spec setters() :: [String.t()]
  def setters,
    do:
      ~w(setBeanNames setInterceptorNames setTargetName setProxyTargetClass addAdvice addAdvisor)

  @doc "Whether a class is one that makes proxies for beans it is told."
  @spec type?(String.t() | nil) :: boolean()
  def type?(class), do: class in [@by_name, @factory_bean]

  @doc "Whether a `@Bean` method returns such a class, or makes a proxy itself."
  @spec makes?(Element.t()) :: boolean()
  def makes?(method) do
    type?(method.attributes["returns"]) or
      Enum.any?(get_in(method.attributes, ["control_flow", "nodes"]) || [], fn node ->
        is_binary(node["method"]) and String.starts_with?(node["method"], @proxies)
      end)
  end

  @doc """
  The advice of a bean called `name` that is, or makes, a proxy: the
  `object` as `SdmapSpring.BuiltObjects` has it. `advised` gives the advice
  that an interceptor or advisor is, with its pointcut. The advice gets the
  kind of `proxy`, and for a single object the key of its class (`object`).
  With what is not known, as the end of a sentence about the bean, and the
  names of the beans that are the interceptors.
  """
  @spec read(
          BuiltObjects.context(),
          String.t() | nil,
          BuiltObjects.object(),
          (BuiltObjects.object() -> [map()])
        ) :: {[map()], [String.t()], [String.t()]}
  def read(ctx, _name, {:built, @by_name, calls}, advised) do
    case BuiltObjects.texts(calls, ["setBeanNames"]) do
      [_ | _] = names ->
        only = fn
          :all -> {:beans, names}
          pointcut -> {:and, {:beans, names}, pointcut}
        end

        chain(ctx, calls, advised, &Map.update!(&1, :pointcut, only))

      _ ->
        {[], ["makes proxies for beans whose names are not known"], []}
    end
  end

  def read(ctx, name, object, advised) do
    case factory(object) do
      nil -> {[], ["is a proxy that the code computes"], []}
      calls -> round(ctx, name, calls, advised)
    end
  end

  @doc "The class of the single object that a bean, as `read/4` takes it, is a proxy for."
  @spec object(BuiltObjects.context(), BuiltObjects.object()) :: Element.t() | nil
  def object(ctx, object) do
    calls = factory(object)

    with [_ | _] <- calls,
         {:built, key, _} <- BuiltObjects.object(ctx, target(calls)),
         do: ctx.java.types[key],
         else: (_ -> nil)
  end

  # What is called on the factory of a proxy for one object.
  defp factory({:built, @factory_bean, calls}), do: calls

  defp factory({:result, _, {:built, class, calls}}) when class in [@factory, @factory_bean],
    do: calls

  defp factory(_object), do: nil

  # The proxy round one object.
  defp round(ctx, name, calls, advised) do
    case object(ctx, {:built, @factory_bean, calls}) do
      nil ->
        {[], ["is a proxy for an object that is not known"], []}

      class ->
        target = target(calls)
        possible? = not BuiltObjects.inline?(target) or elsewhere?(ctx, class, name, target)

        chain(ctx, calls, advised, fn advice ->
          Map.merge(advice, %{object: class.key, conditional: advice.conditional or possible?})
        end)
    end
  end

  defp target(calls) do
    case BuiltObjects.last(calls, ["setTargetName"]) do
      {:text, name} -> {:ref, name}
      nil -> BuiltObjects.last(calls, ["setTarget"]) || constructed(calls)
      _ -> :unknown
    end
  end

  # `new ProxyFactory(target)`; classes are the interfaces of the proxy.
  defp constructed(calls) do
    case for({"<init>", [one]} <- calls, do: one) do
      [one] -> one
      _ -> :unknown
    end
  end

  # Whether another bean is of the class, too. A bean within a `<property>`
  # has only the name that Spring gives it.
  defp elsewhere?(ctx, class, name, target) do
    own = if match?({:xml, _}, target), do: [name, class.key <> "#0"], else: [name]
    Enum.any?(ctx.names[class.key] || [], &(&1 not in own))
  end

  # The advice of all interceptors, in order, each completed by `complete`.
  defp chain(ctx, calls, advised, complete) do
    case interceptors(calls) do
      nil ->
        {[], ["has interceptors whose names are not known"], []}

      interceptors ->
        advices = Enum.map(interceptors, &(ctx |> BuiltObjects.object(&1) |> advised.()))
        proxy = if BuiltObjects.true?(calls, "setProxyTargetClass"), do: :class, else: :jdk
        several? = length(interceptors) > 1

        read =
          for {advices, n} <- Enum.with_index(advices, 1), advice <- advices do
            complete.(Map.merge(advice, %{proxy: proxy, order: if(several?, do: n)}))
          end

        problems =
          if [] in advices,
            do: ["has an interceptor that is not known; it is not linked"],
            else: []

        {read, problems, for({:ref, name} <- interceptors, do: name)}
    end
  end

  defp interceptors(calls) do
    given =
      for {name, args} <- calls, name in ~w(addAdvice addAdvisor), do: {args, List.last(args)}

    # `addAdvice(0, advice)` puts it at that place.
    added =
      Enum.reduce(given, [], fn
        {[{:int, at}, _], advice}, added -> List.insert_at(added, at, advice)
        {_, advice}, added -> List.insert_at(added, -1, advice)
      end)

    if Enum.any?(calls, &match?({"setInterceptorNames", _}, &1)) do
      names = BuiltObjects.texts(calls, ["setInterceptorNames"])
      names && Enum.map(names, &{:ref, &1}) ++ added
    else
      added
    end
  end
end
