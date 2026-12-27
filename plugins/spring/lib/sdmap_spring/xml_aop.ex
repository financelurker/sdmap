# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.XmlAop do
  @moduledoc """
  The advice that Spring XML declares, for `SdmapSpring.Aop`:

    * `<aop:config>` with each `<aop:aspect>`: `<aop:before>`,
      `<aop:around>`, `<aop:after-returning>`, `<aop:after-throwing>` and
      `<aop:after>` name a method of the bean `ref`;
    * `<aop:advisor>`: its advice is a bean of a type of Spring's AOP API,
      whose own method is the advice (`MethodInterceptor.invoke` →
      `around`, `MethodBeforeAdvice.before`, `AfterReturningAdvice`,
      `ThrowsAdvice`), or a `<tx:advice>`;
    * `<tx:advice>`: the settings of a transaction by the name of the
      method, as Spring looks them up: the name itself, else the longest
      pattern that fits. A method that none fits has no transaction.

  The pointcut stands in the advice or in an `<aop:pointcut>` that
  `pointcut-ref` names. Advice within `<beans profile="…">` is possible.

  `elements/1` takes the elements from the files that Spring loads
  (`SdmapSpring.War`), `read/3` gives the advice they declare.
  """

  alias SdmapAspectJ.TypePattern
  alias SdmapSdk.{Diagnostic, Element}
  alias SdmapSpring.{Java, Proxied, WebAspects}

  @aop "http://www.springframework.org/schema/aop"
  @tx "http://www.springframework.org/schema/tx"
  @beans ["http://www.springframework.org/schema/beans", ""]
  @phases %{
    "before" => "before",
    "around" => "around",
    "after-returning" => "after_returning",
    "after-throwing" => "after_throwing",
    "after" => "after"
  }
  # The methods of Spring's AOP API: type, name, numbers of arguments, phase.
  @api [
    {"org.aopalliance.intercept.MethodInterceptor", "invoke", [1], "around"},
    {"org.springframework.aop.MethodBeforeAdvice", "before", [3], "before"},
    {"org.springframework.aop.AfterReturningAdvice", "afterReturning", [4], "after_returning"},
    {"org.springframework.aop.ThrowsAdvice", "afterThrowing", [1, 4], "after_throwing"}
  ]

  @typedoc """
  An `<aop:config>`, `<tx:advice>` or `<bean>`, with its file and whether it
  stands within `<beans profile="…">`.
  """
  @type found :: {file :: String.t(), SdmapXml.element(), conditional :: boolean()}

  @typedoc """
  Advice as `SdmapAspectJ.Advice.declared/3` takes it, with its `file` and
  `order`. That of a `<tx:advice>` has no `aspect` and `method`, but
  `transactions`: the settings for the name of a method, or nil.
  """
  @type advice :: %{atom() => term()}

  @doc "The elements about AOP, and the beans, at the top of Spring XML files."
  @spec elements([{String.t(), SdmapXml.element()}]) :: [found()]
  def elements(files),
    do:
      for(
        {file, root} <- files,
        {e, conditional?} <- within(root, false),
        do: {file, e, conditional?}
      )

  defp within(beans, conditional?) do
    conditional? = conditional? or Map.has_key?(beans.attrs, "profile")

    Enum.flat_map(beans.children, fn
      %{ns: @aop, name: "config"} = e -> [{e, conditional?}]
      %{ns: @tx, name: "advice"} = e -> [{e, conditional?}]
      %{ns: ns, name: "bean"} = e when ns in @beans -> [{e, conditional?}]
      %{name: "beans"} = e -> within(e, conditional?)
      _ -> []
    end)
  end

  @doc "Whether there is an `<aop:config>`, which switches the proxies on."
  @spec config?([found()]) :: boolean()
  def config?(found), do: Enum.any?(found, &match?({_, %{name: "config"}, _}, &1))

  @doc "Whether an `<aop:config>` has `proxy-target-class`."
  @spec class_proxies?([found()]) :: boolean()
  def class_proxies?(found),
    do: Enum.any?(found, fn {_, e, _} -> e.attrs["proxy-target-class"] == "true" end)

  @doc """
  The advice of the elements that `java` has, and warnings for what is not
  known: a bean, its method, a pointcut.
  """
  @spec read(Java.t(), Proxied.t()) :: {[advice()], [Diagnostic.t()]}
  def read(%{xml_aop: []}, _proxied), do: {[], []}

  def read(java, proxied) do
    configs = for {_, %{name: "config"}, _} = config <- java.xml_aop, do: config

    context = %{
      java: java,
      beans: beans(java, proxied),
      pointcuts: pointcuts(configs),
      transactions:
        for(
          {_, %{name: "advice", attrs: %{"id" => id}} = e, _} <- java.xml_aop,
          into: %{},
          do: {id, e}
        )
    }

    {advices, problems} =
      configs
      |> Enum.flat_map(&declared(&1, context))
      |> Enum.split_with(&match?(%{expression: _}, &1))

    {advices, Enum.map(problems, &not_linked(&1, java))}
  end

  # The classes of the beans, by name.
  defp beans(java, proxied) do
    named = for %{kind: :class} = b <- proxied.beans, {name, _} <- b.names, do: {name, b.class}
    xml = for {name, key} <- java.xml_ids, class = java.types[key], do: {name, class}
    Map.new(named ++ xml)
  end

  # Those of an aspect are beans too, so any `pointcut-ref` may name them.
  defp pointcuts(configs) do
    for {_, config, _} <- configs,
        place <- [config | SdmapXml.children(config, "aspect")],
        %{attrs: %{"id" => id, "expression" => expression}} <-
          SdmapXml.children(place, "pointcut"),
        into: %{},
        do: {id, expression}
  end

  defp declared({file, config, conditional?}, context) do
    aspects =
      for aspect <- SdmapXml.children(config, "aspect"),
          %{name: name} = e when is_map_key(@phases, name) <- aspect.children,
          advice <- of_aspect(aspect, e, context),
          do: {e, aspect, advice}

    advisors =
      for e <- SdmapXml.children(config, "advisor"),
          advice <- of_advisor(e, context),
          do: {e, e, advice}

    for {e, ordered, advice} <- aspects ++ advisors do
      with %{} <- advice, {:ok, expression} <- expression(e, context) do
        Map.merge(advice, %{
          expression: expression,
          order: integer(ordered.attrs["order"]),
          conditional: conditional?,
          file: file
        })
      else
        {code, why} -> {file, code, why}
      end
    end
  end

  defp expression(%{attrs: %{"pointcut" => expression}}, _context), do: {:ok, expression}

  defp expression(e, context) do
    name = e.attrs["pointcut-ref"]

    with :error <- Map.fetch(context.pointcuts, name),
         do:
           {:unresolved_pointcut,
            "<aop:#{e.name}> names the pointcut #{inspect(name)}, which is no <aop:pointcut>"}
  end

  # The method that Spring takes of several with the name: the one with the
  # fewest parameters.
  defp of_aspect(aspect, e, context) do
    {ref, name} = {aspect.attrs["ref"], e.attrs["method"]}

    with %Element{} = class <- context.beans[ref],
         [_ | _] = methods <- methods(context.java, class, name) do
      [
        %{
          aspect: class,
          method: Enum.min_by(methods, &length(parameters(&1))),
          phase: @phases[e.name],
          returning: e.attrs["returning"],
          arg_names: e.attrs["arg-names"]
        }
      ]
    else
      nil ->
        [unknown_bean(e, ref)]

      [] ->
        [
          {:aspect_not_supported,
           "<aop:#{e.name}> names the method #{inspect(name)}, which #{context.beans[ref].key} does not have"}
        ]
    end
  end

  defp of_advisor(e, %{java: java} = context) do
    ref = e.attrs["advice-ref"]

    case context do
      %{transactions: %{^ref => tx}} -> [transactions(tx)]
      %{beans: %{^ref => class}} -> of_api(java, e, class)
      _ -> [unknown_bean(e, ref)]
    end
  end

  defp of_api(java, e, class) do
    found = for a <- api(java, class), do: Map.merge(a, %{returning: nil, arg_names: nil})

    if found == [],
      do: [
        {:aspect_not_supported,
         "<aop:#{e.name}> has the advice #{class.key}, which is of no type that is read"}
      ],
      else: found
  end

  @doc """
  The methods of a class that are advice by the types of Spring's AOP API,
  each with its `phase` and the class as its `aspect`.
  """
  @spec api(Java.t(), Element.t()) :: [
          %{aspect: Element.t(), method: Element.t(), phase: String.t()}
        ]
  def api(java, class) do
    types = WebAspects.supertypes(java, class)

    for {type, name, arities, phase} <- @api,
        type in types,
        m <- methods(java, class, name),
        length(parameters(m)) in arities,
        do: %{aspect: class, method: m, phase: phase}
  end

  defp not_linked({file, code, why}, java),
    do: warning(java, file, code, why <> "; its advice is not linked")

  defp unknown_bean(e, name),
    do:
      {:aspect_not_supported,
       "<aop:#{e.name}> needs the bean #{inspect(name)}, whose class the map does not hold"}

  defp methods(java, class, name) do
    for c <- Java.hierarchy(java, class),
        m <- Java.methods(java, c),
        Java.method_name(m) == name,
        do: m
  end

  defp parameters(method), do: method.attributes["parameters"] || []

  ## Transactions

  defp transactions(%{attrs: attrs} = advice) do
    case SdmapXml.children(advice, "attributes") do
      [] ->
        {:aspect_not_supported,
         "<tx:advice id=#{inspect(attrs["id"])}> takes its settings from elsewhere"}

      [attributes | _] ->
        by_name =
          for %{attrs: %{"name" => name} = own} <- SdmapXml.children(attributes, "method"),
              into: %{},
              do: {name, settings(own, attrs["transaction-manager"])}

        {exact, patterns} =
          Map.split_with(by_name, fn {name, _} -> not String.contains?(name, "*") end)

        patterns = by_length(patterns)

        %{
          aspect: nil,
          method: nil,
          phase: "around",
          returning: nil,
          arg_names: nil,
          transactions: &transaction(&1, exact, patterns)
        }
    end
  end

  # The longest first; of two of the same length, Spring takes any.
  defp by_length(patterns) do
    patterns
    |> Enum.sort_by(fn {name, _} -> {-byte_size(name), name} end)
    |> Enum.map(fn {name, settings} -> {TypePattern.glob(name), settings} end)
  end

  defp transaction(name, exact, patterns) do
    exact[name] ||
      Enum.find_value(patterns, fn {glob, settings} ->
        if TypePattern.glob?(glob, name), do: settings
      end)
  end

  defp settings(own, manager) do
    for {key, value} <- [
          {"propagation", downcase(own["propagation"])},
          {"isolation", downcase(own["isolation"])},
          {"read_only", if(own["read-only"], do: own["read-only"] == "true")},
          {"timeout", integer(own["timeout"])},
          {"rollback_for", names(own["rollback-for"])},
          {"no_rollback_for", names(own["no-rollback-for"])},
          {"manager", manager}
        ],
        value not in [nil, []],
        into: %{},
        do: {key, value}
  end

  defp downcase(value), do: value && String.downcase(value)

  defp names(value),
    do: (value || "") |> String.split([",", " "], trim: true) |> Enum.uniq() |> Enum.sort()

  @doc "The number that a text says, or nil."
  @spec integer(String.t() | nil) :: integer() | nil
  def integer(value) do
    case Integer.parse(value || "") do
      {n, ""} -> n
      _ -> nil
    end
  end

  @doc "A warning about a Spring XML file of the artifact."
  @spec warning(Java.t(), String.t(), atom(), String.t()) :: Diagnostic.t()
  def warning(java, file, code, why) do
    Diagnostic.warning(code, "#{file}: #{why}", %{
      "source" => java.artifact.source,
      "item" => "artifact",
      "entry" => file
    })
  end
end
