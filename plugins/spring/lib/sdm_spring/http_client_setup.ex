# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.HttpClientSetup do
  @moduledoc """
  The HTTP clients that an artifact's `@Bean` methods build, with the
  interceptors and filters they register, and which client each request
  of `SdmSpring.HttpClients` is made on.

  A **client** is a `@Bean` method that returns a `RestTemplate`, a
  `RestClient` or a `WebClient`; its bean name is the annotation's `name`
  or `value`, else the method's name. Its **interceptors** are what the
  method registers on the builder, read from the bytecode with
  `SdmJavaArchive.Addresses`, in the order of the code:
  `RestTemplateBuilder.additionalInterceptors` and `interceptors`,
  `RestClient.Builder.requestInterceptor` and `WebClient.Builder.filter`.
  The class of each is that of the object the code creates (`new
  AuthInterceptor()`), or the declared type of the bean method's
  parameter or of the field it passes. An interceptor whose class cannot
  be read so, such as a lambda, is reported (`unresolved`), not guessed.

  A **request** is made on the client its receiver names: for a field
  (also read through a local variable), the bean that the field's
  `@Qualifier` names, else the bean named like the field, else the only
  client bean of the field's type. A request whose receiver is anything
  else (a parameter, a client the class builds itself) names no client.

  Everything is read, never run; the result is sorted.
  """

  alias SdmJavaArchive.ClassFile
  alias SdmSpring.{Beans, Java}

  @rest_template "org.springframework.web.client.RestTemplate"
  @rest_operations "org.springframework.web.client.RestOperations"
  @rest_client "org.springframework.web.client.RestClient"
  @web_client "org.springframework.web.reactive.function.client.WebClient"
  @template_builder "org.springframework.boot.web.client.RestTemplateBuilder"
  @qualifier "org.springframework.beans.factory.annotation.Qualifier"
  @bean "org.springframework.context.annotation.Bean"

  @types [@rest_template, @rest_client, @web_client]

  # The registrations of interceptors, and the method each interceptor
  # runs (`intercept` of a ClientHttpRequestInterceptor, `filter` of an
  # ExchangeFilterFunction).
  @registrations %{
    {@template_builder, "additionalInterceptors"} => "intercept",
    {@template_builder, "interceptors"} => "intercept",
    {@rest_client <> "$Builder", "requestInterceptor"} => "intercept",
    {@web_client <> "$Builder", "filter"} => "filter"
  }

  # Interfaces, not classes of an interceptor.
  @interfaces [
    "org.springframework.http.client.ClientHttpRequestInterceptor",
    "org.springframework.web.reactive.function.client.ExchangeFilterFunction"
  ]

  @typedoc """
  A client bean: its name, the class it returns, the `@Bean` method, and
  its interceptors in the order they run: each with its class and the
  name of the method that intercepts (`intercept` or `filter`).
  """
  @type client :: %{
          bean: String.t(),
          type: String.t(),
          method: SdmSdk.Element.t(),
          interceptors: [%{class: String.t(), runs: String.t()}]
        }

  @typedoc "An interceptor whose class the code does not show: where it is registered."
  @type unresolved :: %{method: SdmSdk.Element.t(), line: pos_integer() | nil}

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @doc "The key of a client's setup component, by its bean name."
  @spec client_key(String.t()) :: String.t()
  def client_key(bean), do: "spring http client " <> bean

  @doc "The key of an interceptor's setup component, by its class."
  @spec interceptor_key(String.t()) :: String.t()
  def interceptor_key(class), do: "spring http interceptor " <> class

  @doc """
  The client beans among `classes`, sorted by bean name, and the
  interceptors whose class could not be read.
  """
  @spec clients(Java.t(), [SdmSdk.Element.t()], read()) :: {[client()], [unresolved()]}
  def clients(java, classes, read) do
    found =
      for class <- classes,
          methods = client_methods(java, class),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Map.keys(@registrations))],
          m <- methods,
          do: client(m, parsed, class)

    clients = found |> Enum.map(&elem(&1, 0)) |> Enum.sort_by(&{&1.bean, &1.method.id})
    {clients, found |> Enum.flat_map(&elem(&1, 1)) |> Enum.sort_by(&{&1.method.key, &1.line})}
  end

  defp client_methods(java, class) do
    for m <- Java.methods(java, class),
        Beans.bean_method?(java, m),
        m.attributes["returns"] in @types,
        do: m
  end

  defp client(method, parsed, class) do
    signature = Java.signature(method)

    sites =
      Enum.find_value(parsed.methods, [], fn m ->
        if "#{m.name}#{m.descriptor}" == signature, do: m.addresses
      end)

    {interceptors, unresolved} =
      sites
      |> Enum.filter(&Map.has_key?(@registrations, registration(&1)))
      |> Enum.flat_map(fn site -> Enum.map(arguments(site), &{site, &1}) end)
      |> Enum.reduce({[], []}, fn {site, argument}, {found, missing} ->
        case interceptor_class(argument, method, class) do
          nil -> {found, [%{method: method, line: Java.call_line(method, site)} | missing]}
          c -> {[%{class: c, runs: @registrations[registration(site)]} | found], missing}
        end
      end)

    client = %{
      bean: bean_name(method),
      type: method.attributes["returns"],
      method: method,
      interceptors: Enum.reverse(interceptors)
    }

    {client, Enum.reverse(unresolved)}
  end

  defp registration(%{call: {class, name, _}}), do: {class, name}

  # Each interceptor a registration passes: the elements of an array (the
  # varargs of additionalInterceptors), else the argument itself, each as
  # its value and its detail.
  defp arguments(%{arguments: [value | _], details: [detail | _], elements: [elements | _]}) do
    case {detail, elements} do
      {{:array, values}, list} when is_list(list) -> Enum.zip(values, list)
      _ -> [{value, detail}]
    end
  end

  defp arguments(_site), do: []

  defp interceptor_class({_value, {:object, class}}, _method, _class), do: concrete(class)

  defp interceptor_class({[{:parameter, i}], _detail}, method, _class),
    do: concrete(Enum.at(method.attributes["parameters"] || [], i))

  defp interceptor_class({[{:field, {_owner, _name, descriptor}}], _detail}, _method, _class),
    do: concrete(type_of(descriptor))

  defp interceptor_class(_argument, _method, _class), do: nil

  defp concrete(class) when class in @interfaces, do: nil
  defp concrete(class), do: class

  defp type_of("L" <> rest), do: rest |> String.trim_trailing(";") |> String.replace("/", ".")
  defp type_of(_descriptor), do: nil

  defp bean_name(method) do
    annotations = Java.annotations(method)

    case Enum.find(annotations, &(&1["type"] == @bean)) do
      nil ->
        Java.method_name(method)

      bean ->
        Java.string(bean, "name") || Java.string(bean, "value") || Java.method_name(method)
    end
  end

  @doc """
  The bean names of the clients that a request (`SdmSpring.HttpClients`)
  of a method of `class` is made on, sorted; `[]` if its receiver names
  none of `clients`.
  """
  @spec clients_of(Java.t(), [client()], SdmSdk.Element.t(), term()) :: [String.t()]
  def clients_of(java, clients, class, [{:field, {owner, name, _descriptor}}]) do
    owner_class = java.types[owner] || class

    case java |> Java.fields(owner_class) |> Map.get(name) do
      nil -> []
      field -> field_clients(clients, field)
    end
  end

  def clients_of(_java, _clients, _class, _receiver), do: []

  defp field_clients(clients, field) do
    typed = Enum.filter(clients, &assignable?(field["type"], &1.type))

    qualifier =
      Enum.find_value(field["annotations"] || [], fn a ->
        if a["type"] == @qualifier, do: Java.string(a, "value")
      end)

    named = fn name -> for c <- typed, c.bean == name, do: c.bean end

    cond do
      qualifier != nil -> named.(qualifier)
      named.(field["name"]) != [] -> named.(field["name"])
      length(typed) == 1 -> Enum.map(typed, & &1.bean)
      true -> []
    end
  end

  defp assignable?(type, type), do: true
  defp assignable?(@rest_operations, @rest_template), do: true
  defp assignable?(_field_type, _client_type), do: false
end
