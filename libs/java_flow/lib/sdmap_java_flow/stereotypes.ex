# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Stereotypes do
  @moduledoc """
  The annotations by which Spring finds the classes that it makes beans of,
  also through annotations that carry one: those of the application, and
  the composed ones of Spring listed here.
  """

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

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

  # Where annotations are known that no one composed of those of Spring, or that `@spring_meta`
  # has if one did.
  @known ~w(java. javax. jakarta. lombok. kotlin. org.springframework. org.aspectj. org.hibernate.
            org.jspecify. com.fasterxml. io.swagger.)

  # The stereotypes whose `value` names the bean.
  @naming ~w(org.springframework.context.annotation.Configuration
             org.springframework.stereotype.Component
             org.springframework.stereotype.Service
             org.springframework.stereotype.Repository
             org.springframework.stereotype.Controller
             org.springframework.web.bind.annotation.RestController)

  @configuration %{
    "type" => "org.springframework.context.annotation.Configuration",
    "values" => %{}
  }
  @component %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
  @service %{"type" => "org.springframework.stereotype.Service", "values" => %{}}

  @alias_for "org.springframework.core.annotation.AliasFor"
  @transactional "org.springframework.transaction.annotation.Transactional"
  @event_listener "org.springframework.context.event.EventListener"
  @after_commit "org.springframework.transaction.event.TransactionalEventListener"

  # What Spring Modulith puts on each of its listeners.
  @module_listener [
    %{"type" => "org.springframework.scheduling.annotation.Async", "values" => %{}},
    %{
      "type" => @transactional,
      "values" => %{
        "propagation" => %{
          "constant" => "REQUIRES_NEW",
          "enum" => "org.springframework.transaction.annotation.Propagation"
        }
      }
    },
    %{"type" => @after_commit, "values" => %{}}
  ]

  @spring_meta %{
    "org.springframework.modulith.events.ApplicationModuleListener" => @module_listener,
    @after_commit => [%{"type" => @event_listener, "values" => %{}}],
    "org.springframework.boot.autoconfigure.AutoConfiguration" => [@configuration],
    "org.springframework.boot.SpringBootConfiguration" => [@configuration],
    "org.springframework.boot.test.context.TestConfiguration" => [@configuration],
    "jakarta.inject.Named" => [@component],
    "javax.inject.Named" => [@component],
    "jakarta.annotation.ManagedBean" => [@component],
    "javax.annotation.ManagedBean" => [@component],
    "org.springframework.boot.jackson.JsonComponent" => [@component],
    "org.springframework.boot.jackson.JacksonComponent" => [@component],
    "org.springframework.boot.test.context.TestComponent" => [@component],
    "org.springframework.grpc.server.service.GrpcService" => [@service],
    "net.devh.boot.grpc.server.service.GrpcService" => [@service],
    "org.lognet.springboot.grpc.GRpcService" => [@service]
  }

  # The attributes of those that set one of an annotation they are composed of.
  @spring_aliases %{
    "org.springframework.modulith.events.ApplicationModuleListener" => [
      {"propagation", @transactional, "propagation"},
      {"readOnlyTransaction", @transactional, "readOnly"},
      {"condition", @event_listener, "condition"}
    ],
    @after_commit => [
      {"classes", @event_listener, "classes"},
      {"value", @event_listener, "classes"},
      {"condition", @event_listener, "condition"}
    ]
  }

  @doc """
  The stereotypes that the annotations of a class name, in a fixed order.
  """
  @spec of(Classes.t(), Element.t()) :: [String.t()]
  def of(java, class) do
    annotations = Classes.annotations(class)
    for {type, name} <- @stereotypes, has?(java, annotations, type), do: name
  end

  @doc """
  The bean name of a class with a stereotype: the stereotype's `value`,
  else the class name with a lower-case first letter, of a nested class
  with the names of its outer classes: `orderService.Nested`.
  """
  @spec bean_name(Classes.t(), Element.t()) :: String.t()
  def bean_name(java, class) do
    explicit =
      Classes.annotations(class)
      |> Enum.find_value(fn a ->
        if Enum.any?(@naming, &has?(java, [a], &1)), do: Classes.string(a, "value")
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

  @doc """
  The annotations on `element` whose type is `type`, directly or through
  meta-annotations of the artifact's own annotation classes and of Spring's
  composed annotations. Each has the values of where it stands: on the element,
  on the annotation class or as Spring declares it, and those that an
  annotation composed of it hands on to it with `@AliasFor`.
  """
  @spec find(Classes.t(), [map()], String.t()) :: [map()]
  def find(java, annotations, type), do: find(java, annotations, type, %{}, [])

  # `given` has what the annotations on the way set: `{type, attribute, value}`, the outer ones
  # first, which win.
  defp find(java, annotations, type, seen, given) do
    Enum.flat_map(annotations, fn a ->
      cond do
        a["type"] == type ->
          [with_given(a, given)]

        is_map_key(seen, a["type"]) ->
          []

        meta = composed_of(java, a["type"]) ->
          given = given ++ handed_on(java, with_given(a, given))
          find(java, meta, type, Map.put(seen, a["type"], true), given)

        true ->
          []
      end
    end)
  end

  defp composed_of(java, type) do
    case java.types[type] do
      nil -> @spring_meta[type]
      class -> Classes.annotations(class)
    end
  end

  defp with_given(a, given) do
    case for {type, name, value} <- Enum.reverse(given), type == a["type"], do: {name, value} do
      [] -> a
      values -> Map.put(a, "values", Map.merge(a["values"] || %{}, Map.new(values)))
    end
  end

  defp handed_on(java, a) do
    for {name, type, attribute} <- aliases(java, a["type"]),
        {:ok, value} <- [Map.fetch(a["values"] || %{}, name)],
        do: {type, attribute, value}
  end

  defp aliases(java, type) do
    case java.types[type] do
      nil ->
        Map.get(@spring_aliases, type, [])

      class ->
        for attribute <- Classes.methods(java, class),
            %{"type" => @alias_for} = to <- Classes.annotations(attribute),
            target = get_in(to, ["values", "annotation", "class"]) do
          name = Classes.method_name(attribute)
          {name, target, Classes.string(to, "attribute") || Classes.string(to, "value") || name}
        end
    end
  end

  @doc """
  Whether one of `annotations`, or one that an annotation class of the map has, is of a library
  that the map does not know, so that it may stand for more, such as a transaction.
  """
  @spec unresolved?(Classes.t(), [map()]) :: boolean()
  def unresolved?(java, annotations), do: unresolved?(java, annotations, %{})

  defp unresolved?(java, annotations, seen) do
    Enum.any?(annotations, fn %{"type" => type} ->
      case java.types[type] do
        nil -> not String.starts_with?(type, @known) and not is_map_key(@spring_meta, type)
        _ when is_map_key(seen, type) -> false
        class -> unresolved?(java, Classes.annotations(class), Map.put(seen, type, true))
      end
    end)
  end

  @doc "Whether `annotations` include `type`, directly or as a meta-annotation."
  @spec has?(Classes.t(), [map()], String.t()) :: boolean()
  def has?(java, annotations, type), do: find(java, annotations, type) != []
end
