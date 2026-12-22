# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Beans do
  @moduledoc """
  Spring beans: stereotypes, dependency injection, `@Bean` methods,
  scheduled methods and the configuration keys that code reads.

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
  @autowired "org.springframework.beans.factory.annotation.Autowired"
  @inject ["jakarta.inject.Inject", "javax.inject.Inject"]
  @resource ["jakarta.annotation.Resource", "javax.annotation.Resource"]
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
  else the class name with a lower-case first letter.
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
        simple = class.key |> String.split(".") |> List.last() |> String.split("$") |> List.last()
        decapitalize(simple)
    end
  end

  defp decapitalize(<<a, b, _::binary>> = name) when a in ?A..?Z and b in ?A..?Z, do: name
  defp decapitalize(<<a, rest::binary>>) when a in ?A..?Z, do: <<a + 32, rest::binary>>
  defp decapitalize(name), do: name

  @doc """
  The class names a bean gets injected: parameters of its constructor (the
  only one, or those annotated `@Autowired` or `@Inject`), fields and
  methods annotated `@Autowired`, `@Inject` or `@Resource`, and parameters
  of its `@Bean` methods, and the classes of the beans its Spring XML
  definitions refer to. Parameters and fields annotated `@Value` are
  configuration, not beans. Where the generic type is a collection,
  map, `Optional` or provider of beans (`List<Strategy>`,
  `Map<String, Strategy>`, `ObjectProvider<Strategy>`), Spring injects
  beans of its element type: that type counts.
  """
  @spec injected_types(Java.t(), SdmapSdk.Element.t()) :: [String.t()]
  def injected_types(java, class) do
    methods = Java.methods(java, class)
    constructors = Enum.filter(methods, &(Java.method_name(&1) == "<init>"))

    injecting_constructors =
      case constructors do
        [one] -> [one]
        many -> Enum.filter(many, &injection_point?(java, Java.annotations(&1)))
      end

    injecting_methods =
      Enum.filter(methods, fn m ->
        Java.method_name(m) != "<init>" and
          (injection_point?(java, Java.annotations(m)) or
             Java.has?(java, Java.annotations(m), @bean))
      end)

    params =
      for m <- injecting_constructors ++ injecting_methods,
          {type, annotations} <- parameters(m),
          not Java.has?(java, annotations, @value),
          do: type

    fields =
      for f <- Map.get(class.attributes, "fields", []),
          a = Map.get(f, "annotations", []),
          injection_point?(java, a) or Enum.any?(@resource, &Java.has?(java, a, &1)),
          not Java.has?(java, a, @value),
          do: generic_type(f)

    xml =
      for bean <- Map.get(java.xml_beans, class.key, []),
          ref <- bean.refs,
          type = java.xml_ids[ref],
          type != nil,
          do: type

    (Enum.map(params ++ fields, &bean_type/1) ++ xml) |> Enum.uniq() |> Enum.sort()
  end

  @containers ~w(java.util.List java.util.Set java.util.Collection java.util.Map
                 java.util.Optional org.springframework.beans.factory.ObjectProvider
                 javax.inject.Provider jakarta.inject.Provider)

  defp generic_type(field), do: field["generic_type"] || field["type"]

  # The class of the beans that a parameter or field of a (generic) type
  # gets: the element type of a container of beans, else the erased type.
  defp bean_type(type) do
    case String.split(type, "<", parts: 2) do
      [base, args] when base in @containers ->
        args |> String.trim_trailing(">") |> last_argument() |> erased()

      [base | _] ->
        base
    end
  end

  # The last top-level type argument of "A, B<C, D>".
  defp last_argument(args) do
    {parts, current, _depth} =
      args
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<" = c, {parts, current, d} -> {parts, current <> c, d + 1}
        ">" = c, {parts, current, d} -> {parts, current <> c, d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    [current | parts] |> hd() |> String.trim()
  end

  defp erased(type),
    do: type |> String.replace_prefix("? extends ", "") |> String.split("<", parts: 2) |> hd()

  @doc """
  Where a bean gets other beans injected, as fields are recorded (`name`,
  `type`, `annotations`): the parameters of its constructor (the only one,
  or those annotated `@Autowired` or `@Inject`) and the fields annotated
  `@Autowired`, `@Inject` or `@Resource`, without those annotated `@Value`.
  A parameter has a name only if the class file records it.
  """
  @spec injection_points(Java.t(), SdmapSdk.Element.t()) :: [map()]
  def injection_points(java, class) do
    constructors =
      case Enum.filter(Java.methods(java, class), &(Java.method_name(&1) == "<init>")) do
        [one] -> [one]
        many -> Enum.filter(many, &injection_point?(java, Java.annotations(&1)))
      end

    params =
      for m <- constructors,
          names = m.attributes["parameter_names"] || [],
          {{type, annotations}, i} <- Enum.with_index(parameters(m)),
          not Java.has?(java, annotations, @value),
          do: %{"name" => Enum.at(names, i), "type" => type, "annotations" => annotations}

    fields =
      for f <- Map.get(class.attributes, "fields", []),
          a = Map.get(f, "annotations", []),
          injection_point?(java, a) or Enum.any?(@resource, &Java.has?(java, a, &1)),
          not Java.has?(java, a, @value),
          do: f

    params ++ fields
  end

  defp injection_point?(java, annotations),
    do: Enum.any?([@autowired | @inject], &Java.has?(java, annotations, &1))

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
