# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.JaxRs do
  @moduledoc """
  JAX-RS resources (for example with Jersey or RESTEasy) and the HTTP
  endpoints they declare, for both `javax.ws.rs` and `jakarta.ws.rs`.

  A resource is a concrete class of the artifact with `@Path`, on itself
  or on one of its interfaces or super classes (for example an interface
  generated from an OpenAPI description). Each resource method annotated
  with `@GET`, `@POST`, `@PUT`, `@DELETE`, `@PATCH`, `@HEAD` or `@OPTIONS`
  declares one endpoint, its path the class's `@Path` joined with the
  method's. As in JAX-RS, a method without JAX-RS annotations inherits
  those of the method it implements or overrides. Methods with only a
  `@Path` (sub-resource locators) declare no endpoint, since the resource
  they return is known only at run time. `@Produces` and `@Consumes` of
  the method, or else of the class, give the media types.

  If the artifact's classes carry exactly one `@ApplicationPath` value,
  all paths are prefixed with it. The servlet mapping of a JAX-RS servlet
  in `web.xml` and the Boot property `spring.jersey.application-path` are
  not read.
  """

  alias SdmapSpring.{Java, Web}
  alias SdmapSpringConfig.Http

  @packages ["javax.ws.rs.", "jakarta.ws.rs."]
  @http_methods ~w(GET POST PUT DELETE PATCH HEAD OPTIONS)

  @typedoc "An endpoint as found: HTTP method and path, media types, handler method and its class."
  @type found ::
          {{String.t(), String.t()}, [String.t()], [String.t()],
           {SdmapSdk.Element.t(), SdmapSdk.Element.t()}}

  @doc "Whether `type` is a JAX-RS annotation."
  @spec annotation?(String.t()) :: boolean()
  def annotation?(type), do: String.starts_with?(type, @packages)

  @doc "The endpoints that the JAX-RS resources among `classes` declare."
  @spec endpoints(Java.t(), [SdmapSdk.Element.t()]) :: [found()]
  def endpoints(java, classes) do
    prefix = application_path(java, classes)

    for class <- classes,
        concrete?(class),
        resource = resource_annotations(java, class),
        resource != nil,
        base = path(java, resource),
        {method, annotations} <- Web.handlers(java, class, &http_method?(java, &1)),
        http <- http_methods(java, annotations) do
      path = Http.join(prefix, Http.join(base, path(java, annotations)))

      {{http, path}, media(java, annotations, resource, "Produces"),
       media(java, annotations, resource, "Consumes"), {method, class}}
    end
  end

  defp concrete?(class) do
    Map.get(class.attributes, "kind", "class") == "class" and
      "abstract" not in Map.get(class.attributes, "access", [])
  end

  # The class-level annotations of the nearest type in the hierarchy with
  # `@Path`.
  defp resource_annotations(java, class) do
    java
    |> Java.hierarchy(class)
    |> Enum.map(&Java.annotations/1)
    |> Enum.find(&(find(java, &1, "Path") != []))
  end

  defp http_method?(java, method), do: http_methods(java, Java.annotations(method)) != []

  defp http_methods(java, annotations),
    do: for(http <- @http_methods, find(java, annotations, http) != [], do: http)

  defp path(java, annotations) do
    case find(java, annotations, "Path") do
      [a | _] -> Java.string(a, "value") || ""
      [] -> ""
    end
  end

  defp media(java, annotations, resource, name) do
    case strings(java, annotations, name) do
      [] -> strings(java, resource, name)
      list -> list
    end
  end

  defp strings(java, annotations, name) do
    for a <- find(java, annotations, name),
        v <- Java.values(a, "value"),
        is_binary(v),
        type <- String.split(v, ",", trim: true),
        uniq: true,
        do: String.trim(type)
  end

  defp application_path(java, classes) do
    paths =
      for class <- classes,
          a <- find(java, Java.annotations(class), "ApplicationPath"),
          path = Java.string(a, "value"),
          path != nil,
          uniq: true,
          do: path

    case paths do
      [path] -> path
      _ -> ""
    end
  end

  defp find(java, annotations, name),
    do: Enum.flat_map(@packages, &Java.find(java, annotations, &1 <> name))
end
