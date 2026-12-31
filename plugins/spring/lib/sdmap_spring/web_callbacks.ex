# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.WebCallbacks do
  @moduledoc """
  The beans that a servlet container or Spring MVC calls round every request
  because they implement one of its interfaces: `intercepts` links with
  `binding: global` from their methods to the endpoints or controllers.

  One table says what is called when: an interface, its method, the `phase`
  and what it is for. A new interface is a new line there. The beans are the
  classes that implement it and the lambdas of `@Bean` methods
  (`SdmapSpring.AnnotationCode`).

    * `ServletRequestListener`: `requestInitialized` before and
      `requestDestroyed` after each endpoint, outside of all filters.
    * `HttpSessionListener`: `sessionCreated` before each endpoint, only
      possible, since not every request makes a session.
    * `Filter`: a lambda (classes are in `SdmapSpring.WebAspects`), `around`
      each endpoint.
    * `HandlerExceptionResolver`: `resolveException` after an error of a
      controller. It surely runs only if its `@Order` puts it before the
      resolvers of Spring MVC (below 0) and it is the only one there: another
      one may have handled the error before.

  The container calls the listeners in Spring Boot, which registers such beans,
  and with `@WebListener`. A reactive application has none.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{AnnotationCode, Java, WebAspects}

  @resolver "org.springframework.web.servlet.HandlerExceptionResolver"
  @abstract_resolver "org.springframework.web.servlet.handler.AbstractHandlerExceptionResolver"
  @resolving ~w(resolveException doResolveException)
  @order "org.springframework.core.annotation.Order"
  @web_listeners ~w(jakarta.servlet.annotation.WebListener javax.servlet.annotation.WebListener)

  # Before any order that a filter may have.
  @outermost -2_147_483_649

  # The interface, below `jakarta.` or `javax.`, and what is called: the method, the
  # number of its arguments, when, its order, and whether it only may be.
  @servlet [
    {"servlet.ServletRequestListener",
     [
       {"requestInitialized", 1, "before", @outermost, false},
       {"requestDestroyed", 1, "after", @outermost, false}
     ]},
    {"servlet.http.HttpSessionListener", [{"sessionCreated", 1, "before", nil, true}]},
    {"servlet.Filter", [{"doFilter", 3, "around", nil, false}]}
  ]

  @servlet for platform <- ["jakarta.", "javax."],
               {interface, methods} <- @servlet,
               do: {platform <> interface, methods}

  @doc "The interfaces of the beans, each with the types that show that a class implements it."
  @spec interfaces() :: %{String.t() => [String.t()]}
  def interfaces do
    @servlet
    |> Map.new(fn {interface, _methods} -> {interface, [interface]} end)
    |> Map.put(@resolver, [@resolver, @abstract_resolver])
  end

  @doc "The methods that get the exception of a handler, and may leave it to others."
  @spec resolving() :: [String.t()]
  def resolving, do: @resolving

  @doc """
  The links round the endpoints that are `served` and the `controllers` that Spring
  MVC calls, among the beans of `called`. `classes` are those of the artifact.
  """
  @spec links(AnnotationCode.context(), Java.t(), [Element.t()], [WebAspects.served()], [
          Element.t()
        ]) :: [Link.t()]
  def links(called, java, classes, served, controllers) do
    boot? = WebAspects.boot?(java, classes)

    requests =
      for {interface, methods} <- if(WebAspects.reactive?(java), do: [], else: @servlet),
          {key, sure?} <- AnnotationCode.every(called, interface),
          not (is_map_key(java.types, key) and String.ends_with?(interface, ".Filter")),
          boot? or annotated?(java, java.types[key]),
          {name, arity, phase, order, possible} <- methods do
        what = {:class, key, name, arity}
        %{what: what, phase: phase, order: order, possible: possible or not sure?}
      end

    round(called, for(s <- served, do: s.operation), requests, stage: "transport", side: "in") ++
      round(called, controllers, resolving(called, java),
        stage: "handling",
        settings: %{"error_handling" => %{"exceptions" => ["java.lang.Exception"]}}
      )
  end

  defp annotated?(_java, nil), do: false

  defp annotated?(java, class),
    do: Enum.any?(@web_listeners, &Java.has?(java, Java.annotations(class), &1))

  defp round(_called, _elements, [], _opts), do: []

  defp round(called, elements, requests, opts) do
    opts = [mechanism: "pipeline", binding: "global"] ++ opts

    for element <- elements,
        {links, _missing} = AnnotationCode.links(called, element, requests, opts),
        link <- links,
        do: link
  end

  defp resolving(called, java) do
    found =
      for {key, sure?} <- AnnotationCode.every(called, @resolver),
          do: {key, order(java, java.types[key]), sure?}

    first = for {key, order, true} <- found, order < 0, do: key

    for {key, order, _sure?} <- found,
        name <- @resolving do
      %{
        what: {:class, key, name, 4},
        phase: "after_throwing",
        order: order,
        possible: first != [key]
      }
    end
  end

  defp order(_java, nil), do: 2_147_483_647

  defp order(java, class) do
    with [a | _] <- Java.find(java, Java.annotations(class), @order),
         [n | _] when is_integer(n) <- Java.values(a, "value") do
      n
    else
      _ -> 2_147_483_647
    end
  end
end
