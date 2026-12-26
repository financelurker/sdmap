# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Beans do
  @moduledoc """
  Spring beans: stereotypes, `@Bean` methods, scheduled methods and the
  configuration keys that code reads. What gets injected where is in
  `SdmapSpring.Injection`.

  Only what the bytecode shows is used: annotations, field and parameter
  types. Beans that only exist at runtime (auto-configuration, component
  scanning of other JARs, conditions) are not resolved.
  """

  alias SdmapSpring.Java
  alias SdmapSpringConfig, as: Config

  @stereotypes [
    {"org.springframework.boot.autoconfigure.SpringBootApplication", "application"},
    {"org.springframework.context.annotation.Configuration", "configuration"},
    {"org.springframework.stereotype.Component", "component"},
    {"org.springframework.stereotype.Service", "service"},
    {"org.springframework.stereotype.Repository", "repository"},
    {"org.springframework.stereotype.Controller", "controller"},
    {"org.springframework.web.bind.annotation.RestController", "rest_controller"},
    {"org.springframework.web.bind.annotation.ControllerAdvice", "controller_advice"},
    {"org.springframework.web.bind.annotation.RestControllerAdvice", "controller_advice"},
    {"org.springframework.boot.context.properties.ConfigurationProperties",
     "configuration_properties"}
  ]

  # The stereotypes whose `value` names the bean.
  @naming ~w(org.springframework.context.annotation.Configuration
             org.springframework.stereotype.Component
             org.springframework.stereotype.Service
             org.springframework.stereotype.Repository
             org.springframework.stereotype.Controller
             org.springframework.web.bind.annotation.RestController)
  @value "org.springframework.beans.factory.annotation.Value"
  @bean "org.springframework.context.annotation.Bean"
  @configuration_properties "org.springframework.boot.context.properties.ConfigurationProperties"
  @scheduled "org.springframework.scheduling.annotation.Scheduled"
  @schedules "org.springframework.scheduling.annotation.Schedules"

  @doc """
  The stereotypes of a class, sorted: from Spring's stereotype annotations
  (directly, through the artifact's own annotations, or through Spring's
  composed annotations listed in `SdmapSpring.Java`), `repository`
  for Spring Data repositories (`SdmapSpring.Data.repository?/2`), and
  `xml_bean` for classes declared as beans in Spring XML files (also
  `controller` if a bean's name is a URL path).
  """
  @spec stereotypes(Java.t(), SdmapSdk.Element.t()) :: [String.t()]
  def stereotypes(java, class) do
    annotations = Java.annotations(class)

    from_annotations =
      for {type, name} <- @stereotypes, Java.has?(java, annotations, type), do: name

    data = if SdmapSpring.Data.repository?(java, class), do: ["repository"], else: []

    xml =
      case Map.get(java.xml_beans, class.key, []) do
        [] -> []
        beans -> ["xml_bean" | url_handler(beans)]
      end

    (from_annotations ++ data ++ xml) |> Enum.uniq() |> Enum.sort()
  end

  # A bean whose name is a URL path is a controller of Spring MVC's
  # BeanNameUrlHandlerMapping.
  defp url_handler(beans) do
    if Enum.any?(beans, fn b -> Enum.any?(b.names, &String.starts_with?(&1, "/")) end),
      do: ["controller"],
      else: []
  end

  @doc "Whether a class is a bean through a stereotype annotation."
  @spec component?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def component?(java, class) do
    annotations = Java.annotations(class)

    Enum.any?(@stereotypes, fn {type, name} ->
      name != "configuration_properties" and Java.has?(java, annotations, type)
    end)
  end

  @doc """
  The bean name of a class with a stereotype: the stereotype's `value`,
  else the class name with a lower-case first letter, of a nested class
  with the names of its outer classes: `orderService.Nested`.
  """
  @spec bean_name(Java.t(), SdmapSdk.Element.t()) :: String.t()
  def bean_name(java, class) do
    explicit =
      Java.annotations(class)
      |> Enum.find_value(fn a ->
        if Enum.any?(@naming, &Java.has?(java, [a], &1)), do: Java.string(a, "value")
      end)

    case explicit do
      name when is_binary(name) and name != "" ->
        name

      _ ->
        class.key
        |> String.split(".")
        |> List.last()
        |> String.replace("$", ".")
        |> decapitalize()
    end
  end

  defp decapitalize(<<a, b, _::binary>> = name) when a in ?A..?Z and b in ?A..?Z, do: name
  defp decapitalize(<<a, rest::binary>>) when a in ?A..?Z, do: <<a + 32, rest::binary>>
  defp decapitalize(name), do: name

  defp parameters(method) do
    types =
      Map.get(method.attributes, "generic_parameters") ||
        Map.get(method.attributes, "parameters", [])

    annotations = Map.get(method.attributes, "parameter_annotations", [])

    Enum.zip(
      types,
      annotations ++ List.duplicate([], max(length(types) - length(annotations), 0))
    )
  end

  @doc "Whether a method is a `@Bean` method."
  @spec bean_method?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def bean_method?(java, method), do: Java.has?(java, Java.annotations(method), @bean)

  @doc """
  The classes at or below each class, by its key, each as the list of the
  class and its super classes, with whether it is a bean: `nil` where a
  `@Bean` method that returns a type above it may make one.
  """
  @spec below(Java.t()) :: %{String.t() => [{[SdmapSdk.Element.t()], boolean() | nil}]}
  def below(java) do
    classes = Java.classes(java)

    made =
      for c <- classes, m <- Java.methods(java, c), bean_method?(java, m), into: MapSet.new() do
        m.attributes["returns"]
      end

    chains =
      for class <- classes do
        above = java |> Java.hierarchy(class) |> Enum.map(& &1.key)

        bean? =
          cond do
            stereotypes(java, class) != [] or class.key in made -> true
            is_map_key(java.xml_beans, class.key) -> true
            Enum.any?(above, &(&1 in made)) -> nil
            true -> false
          end

        {Java.super_classes(java, class), bean?}
      end

    for({chain, _} = at <- chains, base <- chain, do: {base.key, at})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The keys of the classes of the beans that a method runs on, sorted, where
  they are not just its own class: the beans at or below its class that
  inherit it (`below` as `below/1` gives it); nil where they are, or where
  the code does not tell.
  """
  @spec running(Java.t(), %{String.t() => list()}, SdmapSdk.Element.t()) :: [String.t()] | nil
  def running(java, below, m) do
    [own, signature] = String.split(m.key, "#", parts: 2)
    declares? = fn c -> Enum.any?(Java.methods(java, c), &(Java.signature(&1) == signature)) end
    access = fn e -> Map.get(e.attributes, "access", []) end

    found =
      for {[class | _] = above, bean?} <- Map.get(below, own, []),
          bean? != false,
          match?(%{key: ^own}, Enum.find(above, declares?)),
          "abstract" not in access.(class),
          do: {class.key, bean?}

    keys = Enum.map(found, &elem(&1, 0))

    if keys not in [[], [own]] and Enum.all?(found, &elem(&1, 1)) and
         "private" not in access.(m) and "static" not in access.(m),
       do: Enum.sort(keys)
  end

  @doc """
  The configuration keys an element reads through `@Value`: on a class,
  its fields; on a method, the method and its parameters.
  """
  @spec value_keys(Java.t(), SdmapSdk.Element.t()) :: [String.t()]
  def value_keys(java, %{type: "unit"} = class) do
    for f <- Map.get(class.attributes, "fields", []),
        key <- value_keys_of(java, Map.get(f, "annotations", [])),
        uniq: true,
        do: key
  end

  def value_keys(java, %{type: "function"} = method) do
    lists = [Java.annotations(method) | Enum.map(parameters(method), &elem(&1, 1))]

    for list <- lists, key <- value_keys_of(java, list), uniq: true, do: key
  end

  defp value_keys_of(java, annotations) do
    for a <- Java.find(java, annotations, @value),
        expression <- Java.values(a, "value"),
        is_binary(expression),
        key <- Config.placeholder_keys(expression),
        do: key
  end

  @doc """
  The prefix of a `@ConfigurationProperties` annotation on the element, or
  `nil`.
  """
  @spec properties_prefix(Java.t(), SdmapSdk.Element.t()) :: String.t() | nil
  def properties_prefix(java, element) do
    case Java.find(java, Java.annotations(element), @configuration_properties) do
      [a | _] -> Java.string(a, "prefix") || Java.string(a, "value")
      [] -> nil
    end
  end

  @doc """
  The keys bound to the fields of a `@ConfigurationProperties` class with
  the given prefix: one per instance field, in kebab case.
  """
  @spec bound_keys(SdmapSdk.Element.t(), String.t()) :: [String.t()]
  def bound_keys(class, prefix) do
    for f <- Map.get(class.attributes, "fields", []),
        "static" not in Map.get(f, "access", []),
        uniq: true,
        do: Config.property_key(prefix, f["name"])
  end

  @doc """
  The `@Scheduled` annotations on a method (also inside `@Schedules`), as
  attribute maps with the keys of the specification (`cron`, `zone`,
  `fixed_delay`, `fixed_rate`, `initial_delay`, `time_unit`).
  """
  @spec schedules(Java.t(), SdmapSdk.Element.t()) :: [map()]
  def schedules(java, method) do
    annotations = Java.annotations(method)

    nested =
      for container <- Java.find(java, annotations, @schedules),
          a <- Java.values(container, "value"),
          is_map(a),
          do: a

    for a <- Java.find(java, annotations, @scheduled) ++ nested, do: schedule(a)
  end

  defp schedule(a) do
    values = Map.get(a, "values", %{})
    pick = fn names -> Enum.find_value(names, &schedule_value(values[&1])) end

    %{
      "cron" => pick.(["cron"]),
      "zone" => pick.(["zone"]),
      "fixed_delay" => pick.(["fixedDelay", "fixedDelayString"]),
      "fixed_rate" => pick.(["fixedRate", "fixedRateString"]),
      "initial_delay" => pick.(["initialDelay", "initialDelayString"]),
      "time_unit" => time_unit(values["timeUnit"])
    }
    |> Enum.reject(fn {_, v} -> is_nil(v) end)
    |> Map.new()
  end

  # Spring's defaults (-1, "") mean "not set".
  defp schedule_value(v) when is_integer(v) and v >= 0, do: v
  defp schedule_value(v) when is_binary(v) and v != "", do: v
  defp schedule_value(_v), do: nil

  defp time_unit(%{"constant" => c}), do: c
  defp time_unit(_value), do: nil
end
