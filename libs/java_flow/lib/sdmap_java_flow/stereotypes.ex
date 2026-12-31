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

  @spring_meta %{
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
  composed annotations. Each is returned as found on the element (for a
  meta-annotation: the annotation as declared on the annotation class, or,
  for Spring's own, without values).
  """
  @spec find(Classes.t(), [map()], String.t()) :: [map()]
  def find(java, annotations, type), do: find(java, annotations, type, %{})

  defp find(java, annotations, type, seen) do
    Enum.flat_map(annotations, fn a ->
      cond do
        a["type"] == type ->
          [a]

        Map.has_key?(seen, a["type"]) ->
          []

        class = java.types[a["type"]] ->
          find(java, Classes.annotations(class), type, Map.put(seen, a["type"], true))

        meta = @spring_meta[a["type"]] ->
          find(java, meta, type, Map.put(seen, a["type"], true))

        true ->
          []
      end
    end)
  end

  @doc "Whether `annotations` include `type`, directly or as a meta-annotation."
  @spec has?(Classes.t(), [map()], String.t()) :: boolean()
  def has?(java, annotations, type), do: find(java, annotations, type) != []
end
