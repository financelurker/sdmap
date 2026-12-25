# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Web do
  @moduledoc """
  Spring MVC: controllers, their request mappings, and the HTTP endpoints
  these declare.

  A controller is a class annotated with `@Controller` or `@RestController`
  (directly or through the artifact's own annotations). Each handler method
  annotated with `@RequestMapping`, `@GetMapping`, `@PostMapping`,
  `@PutMapping`, `@DeleteMapping` or `@PatchMapping` declares one endpoint
  per combination of HTTP method and path, combined with the class's
  `@RequestMapping` paths. A mapping without HTTP method matches any; its
  endpoints use the method `ANY`.

  Classes declared as beans in Spring XML under a URL path as name (Spring
  MVC's `BeanNameUrlHandlerMapping`, for example `<bean name="/orders">`)
  declare an endpoint `ANY` for that path, served by their
  `handleRequest` or `handleRequestInternal` methods. All paths are
  prefixed with the servlet path that `web.xml` maps Spring MVC to (see
  `SdmapSpring.War`).

  As in Spring, mappings are inherited: a controller's class-level
  `@RequestMapping` may sit on one of its interfaces or super classes, and
  a handler method's mapping on the method it implements or overrides
  there (for example an interface generated from an OpenAPI description). A
  handler inherited from a super class serves the controller's paths. The
  method itself is the handler: the controller's own, or the nearest
  inherited one that is not abstract. Only types of the artifact are
  followed.
  """

  alias SdmapSpring.{Java, JaxRs}

  @web "org.springframework.web.bind.annotation."
  @controller "org.springframework.stereotype.Controller"
  @rest_controller @web <> "RestController"
  @request_mapping @web <> "RequestMapping"
  @shortcuts %{
    (@web <> "GetMapping") => "GET",
    (@web <> "PostMapping") => "POST",
    (@web <> "PutMapping") => "PUT",
    (@web <> "DeleteMapping") => "DELETE",
    (@web <> "PatchMapping") => "PATCH"
  }
  @response_body @web <> "ResponseBody"

  @typedoc """
  An endpoint: HTTP method, path, media types and the handler methods, with
  the classes of the controllers that each inherited one runs on, by its id.
  """
  @type endpoint :: %{
          http_method: String.t(),
          path: String.t(),
          produces: [String.t()],
          consumes: [String.t()],
          handlers: [SdmapSdk.Element.t()],
          beans: %{String.t() => [String.t()]}
        }

  @doc "Whether the class is a controller."
  @spec controller?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def controller?(java, class) do
    a = Java.annotations(class)
    Java.has?(java, a, @controller) or Java.has?(java, a, @rest_controller)
  end

  @doc """
  Whether the controller's methods return views rather than response
  bodies: it is not a `@RestController` and not annotated `@ResponseBody`.
  """
  @spec view_controller?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def view_controller?(java, class) do
    a = Java.annotations(class)

    Java.has?(java, a, @controller) and not Java.has?(java, a, @rest_controller) and
      not Java.has?(java, a, @response_body)
  end

  @doc "Whether a method returns a response body (`@ResponseBody`)."
  @spec response_body?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def response_body?(java, method), do: Java.has?(java, Java.annotations(method), @response_body)

  @doc """
  The endpoints that the controllers and JAX-RS resources (see
  `SdmapSpring.JaxRs`) among `classes` declare, sorted by path and HTTP method.
  """
  @spec endpoints(Java.t(), [SdmapSdk.Element.t()]) :: [endpoint()]
  def endpoints(java, classes) do
    found =
      for class <- classes,
          controller?(java, class),
          base = class_mapping(java, class),
          {method, annotations} <- handlers(java, class, &mapped?(java, &1)),
          {http, path, produces, consumes} <- method_endpoints(java, annotations, base),
          do: {{http, path}, produces, consumes, {method, class}}

    spring =
      for {{http, path}, produces, consumes, handler} <- found ++ url_handlers(java, classes),
          do: {{http, join(java.prefix, path)}, produces, consumes, handler}

    (spring ++ JaxRs.endpoints(java, classes))
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.map(fn {{http, path}, group} ->
      handlers = Enum.map(group, &elem(&1, 3))

      inherited =
        for {method, class} <- handlers, method.parent != class.id, do: {method.id, class.key}

      %{
        http_method: http,
        path: path,
        produces: group |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
        consumes: group |> Enum.flat_map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort(),
        handlers:
          handlers |> Enum.map(&elem(&1, 0)) |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.key),
        beans:
          inherited |> Enum.uniq() |> Enum.sort() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      }
    end)
    |> Enum.sort_by(&{&1.path, &1.http_method})
  end

  @url_handler_methods ["handleRequest", "handleRequestInternal"]

  # Beans declared in XML whose name is a URL path (Spring MVC's
  # BeanNameUrlHandlerMapping), served by the class's `handleRequest` or
  # `handleRequestInternal` methods, its own or those of its nearest super
  # class in the artifact that has them; the HTTP method is not known.
  defp url_handlers(java, classes) do
    for class <- classes,
        bean <- Map.get(java.xml_beans, class.key, []),
        name <- bean.names,
        String.starts_with?(name, "/"),
        method <- url_handler_methods(java, class),
        do: {{"ANY", name}, [], [], {method, class}}
  end

  defp url_handler_methods(java, class) do
    java
    |> Java.super_classes(class)
    |> Enum.find_value([], fn type ->
      case Enum.filter(Java.methods(java, type), &(Java.method_name(&1) in @url_handler_methods)) do
        [] -> nil
        methods -> methods
      end
    end)
  end

  @doc """
  The handler methods of a class, each with the annotations that map it:
  those of the nearest method with the same signature in the class's
  hierarchy for which `mapped?` holds. The handler itself is the class's
  own method or the nearest inherited one that is not abstract, of a
  super class before a default method of an interface.
  """
  @spec handlers(Java.t(), SdmapSdk.Element.t(), (SdmapSdk.Element.t() -> boolean())) :: [
          {SdmapSdk.Element.t(), [map()]}
        ]
  def handlers(java, class, mapped?) do
    hierarchy = Java.hierarchy(java, class)
    concrete = Enum.uniq(Java.super_classes(java, class) ++ hierarchy)

    signatures =
      for type <- hierarchy,
          m <- Java.methods(java, type),
          candidate?(m),
          uniq: true,
          do: Java.signature(m)

    for signature <- Enum.sort(signatures),
        method = find_method(java, concrete, signature, &("abstract" not in access(&1))),
        method != nil,
        mapped = find_method(java, hierarchy, signature, mapped?),
        mapped != nil,
        do: {method, Java.annotations(mapped)}
  end

  defp candidate?(method) do
    name = Java.method_name(method)
    access = access(method)

    name not in ["<init>", "<clinit>"] and "static" not in access and "bridge" not in access and
      "synthetic" not in access
  end

  defp access(method), do: Map.get(method.attributes, "access", [])

  defp find_method(java, types, signature, keep?) do
    Enum.find_value(types, fn type ->
      Enum.find(Java.methods(java, type), &(Java.signature(&1) == signature and keep?.(&1)))
    end)
  end

  @doc "Whether a method carries a request mapping (`@RequestMapping` or a shortcut)."
  @spec mapped?(Java.t(), SdmapSdk.Element.t()) :: boolean()
  def mapped?(java, method) do
    annotations = Java.annotations(method)

    Enum.any?([@request_mapping | Map.keys(@shortcuts)], &Java.has?(java, annotations, &1))
  end

  @doc """
  The class-level `@RequestMapping` of a class or the nearest type in its
  hierarchy that has one: its paths (`[""]` without one) and media types.
  """
  @spec class_mapping(Java.t(), SdmapSdk.Element.t()) :: %{
          paths: [String.t()],
          produces: [String.t()],
          consumes: [String.t()]
        }
  def class_mapping(java, class) do
    annotations =
      java
      |> Java.hierarchy(class)
      |> Enum.map(&Java.annotations/1)
      |> Enum.find([], &Java.has?(java, &1, @request_mapping))

    case Java.find(java, annotations, @request_mapping) do
      [a | _] ->
        %{paths: paths(a), produces: strings(a, "produces"), consumes: strings(a, "consumes")}

      [] ->
        %{paths: [""], produces: [], consumes: []}
    end
  end

  @doc """
  The HTTP methods, paths and media types that a method's mapping
  `annotations` declare below `base` (see `class_mapping/2`).
  """
  @spec method_endpoints(Java.t(), [map()], map()) :: [
          {String.t(), String.t(), [String.t()], [String.t()]}
        ]
  def method_endpoints(java, annotations, base) do
    mappings =
      Java.find(java, annotations, @request_mapping) |> Enum.map(&{&1, request_methods(&1)})

    shortcuts =
      for {type, http} <- Enum.sort(@shortcuts),
          a <- Java.find(java, annotations, type),
          do: {a, [http]}

    for {a, https} <- mappings ++ shortcuts,
        http <- https,
        base_path <- base.paths,
        path <- paths(a) do
      {http, join(base_path, path), or_default(strings(a, "produces"), base.produces),
       or_default(strings(a, "consumes"), base.consumes)}
    end
  end

  defp request_methods(a) do
    case for(%{"constant" => c} <- Java.values(a, "method"), do: c) do
      [] -> ["ANY"]
      list -> list |> Enum.uniq() |> Enum.sort()
    end
  end

  defp paths(a) do
    case strings(a, "value") ++ strings(a, "path") do
      [] -> [""]
      list -> Enum.uniq(list)
    end
  end

  defp strings(a, name), do: for(v <- Java.values(a, name), is_binary(v), do: v)

  defp or_default([], default), do: default
  defp or_default(list, _default), do: list

  @doc """
  Joins a class-level and a method-level path as Spring does.

      iex> SdmapSpring.Web.join("/owners", "/{id}")
      "/owners/{id}"
      iex> SdmapSpring.Web.join("owners/", "")
      "/owners/"
      iex> SdmapSpring.Web.join("", "")
      "/"
  """
  @spec join(String.t(), String.t()) :: String.t()
  def join(base, path) do
    joined =
      case {base, path} do
        {b, ""} -> b
        {"", p} -> p
        {b, p} -> String.trim_trailing(b, "/") <> "/" <> String.trim_leading(p, "/")
      end

    case joined do
      "/" <> _ -> joined
      other -> "/" <> other
    end
  end
end
