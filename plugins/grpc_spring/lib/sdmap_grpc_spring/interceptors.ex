# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcSpring.Interceptors do
  @moduledoc """
  The interceptors that grpc-spring (`net.devh`) applies, found in the
  annotations of the artifact's own classes and methods:

    * **Global:** classes and bean methods annotated
      `@GrpcGlobalServerInterceptor` (every service) or
      `@GrpcGlobalClientInterceptor` (every client).
    * **Per service:** the classes that `@GrpcService(interceptors = …)`
      names, on a service class or on a `@GrpcService` bean method (for
      the class it returns).
    * **Per client:** the classes that `@GrpcClient(interceptors = …)`
      names, at an injection point or in a `@GrpcClientBean`, for that
      client name.

  The place among the interceptors comes from `@Order` on the
  interceptor's class or method. Interceptors that `interceptorNames`
  names by bean name are not resolved: the bytecode does not tell which
  class a bean name stands for.
  """

  alias SdmapSdk.Element

  @global [
    {"net.devh.boot.grpc.server.interceptor.GrpcGlobalServerInterceptor", "server"},
    {"net.devh.boot.grpc.client.interceptor.GrpcGlobalClientInterceptor", "client"}
  ]
  @service "net.devh.boot.grpc.server.service.GrpcService"
  @client "net.devh.boot.grpc.client.inject.GrpcClient"
  @client_bean "net.devh.boot.grpc.client.inject.GrpcClientBean"
  @client_beans "net.devh.boot.grpc.client.inject.GrpcClientBeans"
  @order "org.springframework.core.annotation.Order"

  @typedoc """
  An interceptor: `id` names it (the class, or the key of the method that
  builds it), `element` is that class or method, `side` is `server` or
  `client`, `order` the value of its `@Order` (if any), and `applies` says
  to what: `:all` (a global interceptor), or the classes of the services
  (`{:services, classes}`) or the client names (`{:clients, names}`) that
  name it.
  """
  @type t :: %{
          id: String.t(),
          name: String.t(),
          element: Element.t(),
          side: String.t(),
          order: integer() | nil,
          applies: :all | {:services | :clients, [String.t()]}
        }

  @doc """
  The interceptors among `classes` (the artifact's own, sorted) with
  their methods (`methods_of`, by class id), sorted by `id`.
  """
  @spec find([Element.t()], %{SdmapSpec.Id.t() => [Element.t()]}) :: [t()]
  def find(classes, methods_of) do
    by_key = Map.new(classes, &{&1.key, &1})
    methods = fn class -> Map.get(methods_of, class.id, []) end

    global =
      for(class <- classes, side <- global_sides(class), do: new(class.key, class, side, :all)) ++
        for class <- classes,
            m <- methods.(class),
            side <- global_sides(m),
            do: new(m.key, m, side, :all)

    (global ++ per_service(classes, methods, by_key) ++ per_client(classes, methods, by_key))
    |> Enum.group_by(& &1.id)
    |> Enum.map(fn {_, [first | _] = same} -> %{first | applies: merge(same)} end)
    |> Enum.sort_by(& &1.id)
  end

  defp merge(same) do
    case Enum.find(same, &(&1.applies == :all)) do
      nil ->
        {scope, _} = hd(same).applies

        {scope,
         for(%{applies: {^scope, list}} <- same, x <- list, uniq: true, do: x) |> Enum.sort()}

      _ ->
        :all
    end
  end

  defp global_sides(element) do
    types = for a <- annotations(element), do: a["type"]
    for {type, side} <- @global, type in types, do: side
  end

  defp per_service(classes, methods, by_key) do
    on_classes = for c <- classes, a <- find_all(c, @service), do: {c.key, a}

    on_methods =
      for c <- classes,
          m <- methods.(c),
          a <- find_all(m, @service),
          returned = m.attributes["returns"],
          is_binary(returned),
          do: {returned, a}

    for {service, a} <- on_classes ++ on_methods,
        %{} = class <- named(a, by_key),
        do: new(class.key, class, "server", {:services, [service]})
  end

  defp per_client(classes, methods, by_key) do
    for c <- classes,
        a <- client_annotations(c, methods.(c)),
        name = a["values"]["value"],
        is_binary(name),
        %{} = class <- named(a, by_key),
        do: new(class.key, class, "client", {:clients, [name]})
  end

  # The `@GrpcClient`s of a class: on its fields, methods and parameters,
  # and inside its `@GrpcClientBean`s.
  defp client_annotations(class, methods) do
    fields = for f <- class.attributes["fields"] || [], a <- f["annotations"] || [], do: a
    on_methods = for m <- methods, a <- annotations(m), do: a

    parameters =
      for m <- methods, list <- m.attributes["parameter_annotations"] || [], a <- list, do: a

    beans =
      for a <- annotations(class),
          bean <- client_beans(a),
          %{"type" => @client} = client <- [bean["values"]["client"]],
          do: client

    for %{"type" => @client} = a <- fields ++ on_methods ++ parameters ++ beans, do: a
  end

  defp client_beans(%{"type" => @client_bean} = a), do: [a]

  defp client_beans(%{"type" => @client_beans, "values" => %{"value" => beans}})
       when is_list(beans),
       do: for(%{"type" => @client_bean} = b <- beans, do: b)

  defp client_beans(_annotation), do: []

  defp named(annotation, by_key) do
    for %{"class" => name} <- List.wrap(annotation["values"]["interceptors"]),
        %{} = class <- [by_key[name]],
        do: class
  end

  defp new(id, element, side, applies) do
    order =
      Enum.find_value(find_all(element, @order), fn a ->
        Enum.find(List.wrap(a["values"]["value"]), &is_integer/1)
      end)

    name =
      if element.type == "function",
        do:
          element.key |> String.split("#", parts: 2) |> List.last() |> String.split("(") |> hd(),
        else: element.name

    %{id: id, name: name, element: element, side: side, order: order, applies: applies}
  end

  defp find_all(element, type), do: for(%{"type" => ^type} = a <- annotations(element), do: a)

  defp annotations(element), do: element.attributes["annotations"] || []
end
