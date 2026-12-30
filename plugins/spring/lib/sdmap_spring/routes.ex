# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Routes do
  @moduledoc """
  Functional routes of Spring MVC (`org.springframework.web.servlet.function`)
  and Spring WebFlux (`org.springframework.web.reactive.function.server`),
  found in the bytecode of the methods that return a
  `RouterFunction`.

  Two forms are recognized, in the order of the method's bytecode
  (`SdmapJavaArchive.ClassFile`'s `sequence`):

    * `route(GET("/owners"), handler::list)` and `.andRoute(...)`: a
      `RequestPredicates` HTTP method with a constant path, then the
      handler, then `route` or `andRoute`
    * `route().GET("/owners", handler::list)`: a builder's HTTP method
      with a constant path and the handler

  The handler is the method that the method reference or lambda passed
  last before the route names, if the artifact has it; otherwise the
  method that declares the routes. Nested routes (`nest`, `path`), paths
  that are not constants and predicates combined with `and`/`or` are not
  followed: the paths found are taken as they are, so the routes of a method that
  uses one are a guess.
  """

  alias SdmapSpring.Java

  @packages [
    "org.springframework.web.servlet.function.",
    "org.springframework.web.reactive.function.server."
  ]
  @http_methods ~w(GET POST PUT DELETE PATCH HEAD OPTIONS)

  @open ~w(nest path and or negate add)

  @typedoc "A route: HTTP method, path, the handler method, and whether it surely is so."
  @type route :: {String.t(), String.t(), SdmapSdk.Element.t(), boolean()}

  @doc "Whether a method returns a `RouterFunction`, so that its bytecode may declare routes."
  @spec router?(SdmapSdk.Element.t()) :: boolean()
  def router?(method) do
    Map.get(method.attributes, "returns") in Enum.map(@packages, &(&1 <> "RouterFunction"))
  end

  @doc """
  The routes that `method` declares, from the `sequence` of its parsed
  form `parsed` (see `SdmapJavaArchive.ClassFile`).
  """
  @spec routes(Java.t(), SdmapSdk.Element.t(), map()) :: [route()]
  def routes(java, method, parsed) do
    {routes, _state} =
      Enum.flat_map_reduce(parsed.sequence, %{string: nil, predicate: nil, lambda: nil}, fn
        {:string, s}, state ->
          {[], %{state | string: s}}

        {:lambda, ref}, state ->
          {[], %{state | lambda: ref}}

        {:call, ref}, state ->
          call(java, method, ref, state)

        _other, state ->
          {[], state}
      end)

    simple? = not Enum.any?(parsed.sequence, &open?/1)

    for {http, path, {handler, named?}} <- routes,
        uniq: true,
        do: {http, path, handler, simple? and named?}
  end

  defp open?({:call, {owner, name, _}}),
    do: name in @open and String.starts_with?(owner, @packages)

  defp open?(_other), do: false

  defp call(java, method, {owner, name, descriptor}, state) do
    case kind(owner, name, descriptor) do
      :predicate ->
        {[], %{state | predicate: {name, state.string}, lambda: nil}}

      :route when state.predicate != nil ->
        {http, path} = state.predicate
        route = {http, path || "", handler(java, method, state.lambda)}
        {[route], %{state | predicate: nil, lambda: nil}}

      {:builder, with_path?} ->
        path = if with_path?, do: state.string || "", else: ""
        {[{name, path, handler(java, method, state.lambda)}], %{state | lambda: nil}}

      _ ->
        {[], state}
    end
  end

  defp kind(owner, name, descriptor) do
    case Enum.find(@packages, &String.starts_with?(owner, &1)) do
      nil -> nil
      package -> local_kind(String.replace_prefix(owner, package, ""), name, descriptor)
    end
  end

  defp local_kind("RequestPredicates", name, "(Ljava/lang/String;)" <> _)
       when name in @http_methods,
       do: :predicate

  defp local_kind("RouterFunctions", "route", _descriptor), do: :route
  defp local_kind("RouterFunction", "andRoute", _descriptor), do: :route

  defp local_kind("RouterFunctions$Builder", name, descriptor) when name in @http_methods,
    do: {:builder, String.starts_with?(descriptor, "(Ljava/lang/String;")}

  defp local_kind(_class, _name, _descriptor), do: nil

  defp handler(java, method, {owner, name, descriptor}) do
    with %{} = type <- java.types[owner],
         %{} = target <-
           Enum.find(Java.methods(java, type), &(&1.key == "#{owner}##{name}#{descriptor}")) do
      {target, true}
    else
      # The code of a lambda is part of the method that writes it.
      _ -> {method, String.starts_with?(name, "lambda$")}
    end
  end

  defp handler(_java, method, nil), do: {method, false}
end
