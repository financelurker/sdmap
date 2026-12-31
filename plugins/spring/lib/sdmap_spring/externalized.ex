# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Externalized do
  @moduledoc """
  Application events that Spring Modulith sends to a broker, which no code of
  the application does:

      @Externalized("orders.out::\#{id()}")
      record Placed(long id) {}

  Modulith listens to them itself, after the commit and in a thread of its own,
  and sends each to its target: the topic `orders.out` (Kafka), or the exchange
  of that name (RabbitMQ).

  Which events leave and where to follows from:

    * the annotation, that of Modulith or of jMolecules, on the class of the event
      or above it: its text up to `::` is the target. Without one, the target is
      the name of the class below the package of the application;
    * or, instead, from the application's own bean `EventExternalizationConfiguration`,
      as far as its code says so with constants: what it selects (`defaults`,
      `selectByType`, `selectByAnnotation`, `selectByPackage`, `selectAndRoute`,
      `select(annotatedAsExternalized())`) and the target of each (`route`,
      `routeAll`, `routeAllByType` with `RoutingTarget.forTarget("…")`).

  Which broker it is follows from the library of Modulith that the application
  bundles. An event sent through JMS or Spring Messaging is not followed. Nothing leaves with
  `spring.modulith.events.externalization.enabled=false`.

  A target that an expression (`\#{…}`) or the code computes is unknown. Each
  published event class is looked at once.
  """

  alias SdmapJavaArchive.Addresses
  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, CodeValues, Events, Java}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @events "org.springframework.modulith.events."
  @configuration @events <> "EventExternalizationConfiguration"
  @selector @configuration <> "$Selector"
  @target @events <> "RoutingTarget"
  @modulith @events <> "Externalized"
  @jmolecules "org.jmolecules.event.annotation.Externalized"
  @applications ~w(org.springframework.boot.autoconfigure.SpringBootApplication
                   org.springframework.boot.autoconfigure.EnableAutoConfiguration)
  @brokers [
    {"kafka", "spring-modulith-events-kafka"},
    {"rabbitmq", "spring-modulith-events-amqp"}
  ]
  @enabled "spring.modulith.events.externalization.enabled"
  @resubmits ["IncompleteEventPublications#resubmit", "FailedEventPublications#resubmit"]
  @routes ~w(route routeAll routeAllByType routeOptional routeOptionalByType routeMapped)
  @asked for(
           name <- ~w(selectByType selectByAnnotation selectByPackage selectAndRoute),
           do: {@selector, name}
         ) ++ [{@configuration, "defaults"}, {@target, "forTarget"}]

  @typedoc """
  An event that leaves: its class, the system of the broker, the target or
  `:unresolved`, whether it only may leave, and the component that sends it.
  """
  @type t :: %{
          event: String.t(),
          system: String.t(),
          target: String.t() | :unresolved,
          possible: boolean(),
          component: Element.t()
        }

  @doc """
  Those of the published `events` that leave the application, sorted, and what
  the map does not tell: the methods whose configuration does not say what it
  selects, and the classes of the events that leave for a broker that is not known.
  """
  @spec find(Java.t(), [Element.t()], [String.t()], CodeValues.context(), ConfigValues.t()) ::
          {[t()], [Element.t()]}
  def find(java, classes, events, code, values) do
    brokers = for {system, name} <- @brokers, Java.library_version(java, name), do: system
    own = for e <- Enum.sort(events), class = java.types[e], do: class

    if own == [] or disabled?(values) do
      {[], []}
    else
      {rules, undecided} = rules(java, classes, code)
      unsent = for c <- own, brokers == [], Enum.any?(rules, &(leaves(java, c, &1) != [])), do: c

      found =
        for class <- own,
            rule <- rules,
            {target, sure?} <- leaves(java, class, rule),
            system <- brokers,
            uniq: true,
            do: %{
              event: class.key,
              system: system,
              target: target,
              possible: not sure? or length(rules) > 1,
              component: component(java, system, class)
            }

      {found, undecided ++ unsent}
    end
  end

  defp disabled?(values),
    do: Enum.any?(ConfigValues.value(values, @enabled), &(&1.value == "false"))

  # What the beans of the application say, or what Modulith does without one, and
  # the methods of those that do not say what they select.
  defp rules(java, classes, code) do
    packages = packages(java, classes)

    own =
      for class <- classes,
          m <- Java.methods(java, class),
          m.attributes["returns"] == @configuration and Beans.bean_method?(java, m),
          do: {m, configuration(code, m, packages)}

    case own do
      [] -> {[%{select: {:local, packages}, routes: index([])}], []}
      _ -> {Enum.map(own, &elem(&1, 1)), for({m, %{select: :unknown}} <- own, do: m)}
    end
  end

  @doc """
  The calls that have Modulith deliver again what it has stored, each as a
  publisher (`t:SdmapSpring.Events.publisher/0`) of `again/0`: Modulith stores
  each event for each listener that waits for the commit until that has run.
  """
  @spec resubmitted(Java.t(), [Element.t()]) :: [Events.publisher()]
  def resubmitted(java, classes) do
    for class <- classes,
        m <- Java.methods(java, class),
        {%{"kind" => "call", "method" => @events <> call} = node, n} <-
          Enum.with_index((m.attributes["control_flow"] || %{})["nodes"] || []),
        String.starts_with?(call, @resubmits),
        do: %{
          event: again(),
          method: m,
          heuristic: false,
          below: false,
          line: node["line"],
          node: n
        }
  end

  @doc "What stands for the events that Modulith has stored."
  @spec again() :: String.t()
  def again, do: @events <> "IncompleteEventPublications"

  @doc "The key of the component that sends the events of a class to a broker."
  @spec key(String.t(), String.t()) :: String.t()
  def key(system, event), do: "spring #{system} event_externalizer #{event}"

  defp component(java, system, class),
    do:
      Element.new("component", java.artifact.source, key(system, class.key),
        name: "externalize #{class.name}"
      )

  defp packages(java, classes) do
    for c <- classes,
        Enum.any?(@applications, &Java.has?(java, Java.annotations(c), &1)),
        uniq: true,
        do: package(c.key)
  end

  defp package(name), do: name |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")

  ## Whether and where to an event leaves

  # With the target whether it surely leaves; nothing if it stays.
  defp leaves(java, class, rule) do
    case selected(java, class, rule.select) do
      false ->
        []

      true ->
        [{target(java, class, rule), true}]

      # The code decides it: the routes for a type of their own say which it means.
      nil ->
        if(typed(java, class, rule.routes), do: [{target(java, class, rule), false}], else: [])
    end
  end

  defp selected(_java, _class, :unknown), do: nil
  defp selected(_java, _class, :none), do: false
  defp selected(java, class, :annotated), do: annotation(java, class) != nil

  defp selected(java, class, {:local, packages}),
    do: annotation(java, class) != nil and (packages == [] or local(class, packages) != nil)

  defp selected(java, class, {:annotation, type, _member}), do: value(java, class, type) != nil
  defp selected(java, class, {:type, type}), do: type in Events.super_types(java, class.key)
  defp selected(_java, class, {:package, name}), do: String.starts_with?(package(class.key), name)

  defp target(java, class, rule) do
    case typed(java, class, rule.routes) || rule.routes.all do
      {_place, target} -> target
      nil -> annotated_target(java, class, rule.select)
    end
  end

  # The route for the class or one above it that asks first.
  defp typed(java, class, routes) do
    java
    |> Events.super_types(class.key)
    |> Enum.flat_map(&List.wrap(routes.typed[&1]))
    |> Enum.min(fn -> nil end)
  end

  # The routes by their type, each with its place: the last one that the code
  # adds asks first, and one for all replaces those before.
  defp index(routes) do
    {typed, rest} = Enum.split_while(routes, &(elem(&1, 0) != :all))
    placed = for {{type, target}, i} <- Enum.with_index(typed), do: {type, {i, target}}
    %{typed: placed |> Enum.reverse() |> Map.new(), all: List.first(rest)}
  end

  defp annotated_target(java, class, {:annotation, type, member}) when member != nil do
    [annotation | _] = value(java, class, type)
    parsed(Java.string(annotation, member)) || class.key
  end

  defp annotated_target(java, class, select) do
    fallback =
      case select do
        {:local, []} -> :unresolved
        {:local, packages} -> local(class, packages) || class.key
        _ -> class.key
      end

    (annotation(java, class) || "") |> parsed() || fallback
  end

  # The text of the annotation up to `::`, which names the key; nil without one.
  defp parsed(text) do
    case (text || "") |> String.split("::", parts: 2) |> hd() |> String.trim() do
      "" -> nil
      # Modulith evaluates expressions, but does not replace placeholders.
      target -> if(target =~ ~r/[#$]\{/, do: :unresolved, else: target)
    end
  end

  defp local(class, packages) do
    Enum.find_value(packages, fn package ->
      if String.starts_with?(class.key, package <> "."),
        do: String.replace_prefix(class.key, package <> ".", "")
    end)
  end

  # The text of the annotation that makes an event leave, `""` if it names no target.
  defp annotation(java, class) do
    found =
      for type <- [@jmolecules, @modulith], a <- value(java, class, type) || [] do
        Enum.find([Java.string(a, "target"), Java.string(a, "value")], "", &(&1 not in [nil, ""]))
      end

    Enum.find(found, &(&1 != "")) || List.first(found)
  end

  # The annotations of a type on the class or the nearest above it.
  defp value(java, class, type) do
    java
    |> Events.super_types(class.key)
    |> Enum.find_value(fn name ->
      with %{} = c <- java.types[name],
           [_ | _] = found <- Java.find(java, Java.annotations(c), type),
           do: found,
           else: (_ -> nil)
    end)
  end

  ## The application's own configuration

  # What a method returns that builds a configuration: what it selects and the
  # routes, the one that asks first in front.
  defp configuration(code, method, packages) do
    nodes = (method.attributes["control_flow"] || %{})["nodes"] || []

    values = for %{"kind" => "return", "value" => value} <- nodes, do: value
    nodes = List.to_tuple(nodes)

    calls =
      case values do
        [value] -> calls(nodes, value, [])
        _ -> []
      end

    constants = constants(code, Java.methods(code.java, code.java.by_id[method.parent]))
    given = Map.get(constants, method.id, %{})

    rule =
      Enum.reduce(calls, %{select: :unknown, routes: []}, fn {n, name, node}, rule ->
        step(name, rule, %{
          node: node,
          nodes: nodes,
          given: Map.get(given, n, []),
          constants: constants,
          code: code,
          packages: packages
        })
      end)

    %{rule | routes: index(rule.routes)}
  end

  # The calls that lead to a value, each on what the one before returns.
  defp calls(nodes, %{"node" => n}, later) do
    case elem(nodes, n) do
      %{"kind" => "call", "method" => @configuration <> rest} = node ->
        name = rest |> String.split("#") |> List.last() |> String.split("(") |> hd()
        calls(nodes, node["on"], [{n, name, node} | later])

      _ ->
        []
    end
  end

  defp calls(_nodes, nil, later), do: later
  defp calls(_nodes, _value, _later), do: []

  defp step("disabled", rule, _at), do: %{rule | select: :none}

  defp step("defaults", rule, at) do
    packages = for {:array, values} <- at.given, [{:text, text}] <- values, do: text
    %{rule | select: {:local, if(packages == [], do: at.packages, else: packages)}}
  end

  defp step("select", rule, at) do
    case handed(at, 0) do
      %{"method" => @configuration <> "#annotatedAsExternalized" <> _} ->
        %{rule | select: :annotated}

      _ ->
        rule
    end
  end

  defp step("selectByType", rule, at), do: by_class(rule, at, &{:type, &1})
  defp step("selectByAnnotation", rule, at), do: by_class(rule, at, &{:annotation, &1, nil})

  defp step("selectByPackage", rule, at) do
    case at.given do
      [{:class, class}] -> %{rule | select: {:package, package(class)}}
      [[{:text, text}]] -> %{rule | select: {:package, text}}
      _ -> rule
    end
  end

  # `selectAndRoute(Outside.class, Outside::value)`.
  defp step("selectAndRoute", rule, at) do
    case {at.given, handed(at, 1)} do
      {[{:class, class} | _], %{"method" => key, "lambda" => true}} ->
        case String.split(key, ["#", "("]) do
          [^class, member | _] -> %{rule | select: {:annotation, class, member}}
          _ -> %{rule | select: {:annotation, class, nil}, routes: [{:all, target_of(at, 1)}]}
        end

      _ ->
        rule
    end
  end

  defp step(name, rule, at) when name in @routes do
    case {name, at.node["from"]} do
      {"route", [_type, _router]} ->
        %{rule | routes: [{type_of(at, 1), target_of(at, 1)} | rule.routes]}

      {name, [_]} when name in ["routeAll", "routeAllByType"] ->
        %{rule | routes: [{:all, target_of(at, 0)}]}

      _ ->
        %{rule | routes: [{:all, :unresolved}]}
    end
  end

  defp step(_name, rule, _at), do: rule

  defp by_class(rule, %{given: [{:class, class}]}, select), do: %{rule | select: select.(class)}
  defp by_class(rule, _at, _select), do: rule

  # The node of the call or lambda that is an argument.
  defp handed(at, i) do
    case Enum.at(at.node["from"] || [], i) do
      %{"node" => n} -> elem(at.nodes, n)
      _ -> nil
    end
  end

  # The class that a route is for: what its function takes.
  defp type_of(at, i) do
    with %{"lambda" => true, "method" => key} <- handed(at, i),
         %{} = method <- Java.method(at.code.java, key) do
      List.last(method.attributes["parameters"] || [])
    else
      _ -> nil
    end
  end

  # The one constant that the function of a route names as its target.
  defp target_of(at, i) do
    with %{"lambda" => true, "method" => key} <- handed(at, i),
         %{} = method <- Java.method(at.code.java, key),
         [[value]] <- at.constants |> Map.get(method.id, %{}) |> Map.values(),
         text when is_binary(text) <- text(at.code, value) do
      String.trim(text)
    else
      _ -> :unresolved
    end
  end

  defp text(_code, nil), do: nil

  defp text(code, value) do
    text = Addresses.render(value, &CodeValues.field_text(code, &1))
    if text =~ "{}", do: nil, else: text
  end

  # What the calls of interest in the methods of a class are given that is
  # constant, by the method and the node: a class or an array, else a text.
  defp constants(code, methods) do
    by_id = Map.new(methods, &{&1.id, &1})

    for {id, sites} <- CodeValues.sites(code, methods, @asked), into: %{} do
      {id,
       for site <- sites, {_line, node} = Java.call_place(by_id[id], site), into: %{} do
         {node, Enum.zip_with(site.details, site.arguments, &(&1 || &2))}
       end}
    end
  end
end
