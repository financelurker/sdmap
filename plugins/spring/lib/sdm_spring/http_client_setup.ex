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
  parameter or of the field it passes; a lambda's code is the `@Bean`
  method that writes it (the lambda's own method is synthetic). An
  interceptor whose code cannot be read so is reported (`unresolved`),
  not guessed.

  A **Feign client** (`@FeignClient`, `feign_clients/3`) is a client too,
  named by its interface. Its interceptors (`feign.RequestInterceptor`,
  whose `apply` runs before each request) are the beans of that type:
  a component class that implements it, and a `@Bean` method that
  returns one, which applies to every Feign client unless its class is
  named in some client's `configuration`, in which case it applies to
  those clients only.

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

  @feign_client "org.springframework.cloud.openfeign.FeignClient"
  @request_interceptor "feign.RequestInterceptor"

  @typedoc """
  A client: its bean name (a Feign client's interface), its name (the
  bean name, a Feign client's service), the class it returns, the
  `@Bean` method (`nil` for a Feign client), and its interceptors in the
  order they run.
  """
  @type client :: %{
          bean: String.t(),
          name: String.t(),
          type: String.t(),
          method: SdmSdk.Element.t() | nil,
          interceptors: [interceptor()]
        }

  @typedoc """
  An interceptor: `id`, which names its setup component (its class, or
  for a lambda the key of its body), its `name`, the key of the method
  whose code runs (`code`: a lambda's `@Bean` method; `nil` to look it up as the method `runs` of
  the class), what its component stands for (`represents`: a class or a
  `@Bean` method, by key), its `phase`, and whether it applies to every
  client of its kind (`global`).
  """
  @type interceptor :: %{
          id: String.t(),
          name: String.t(),
          runs: String.t(),
          code: String.t() | nil,
          represents: String.t() | nil,
          phase: String.t(),
          global: boolean()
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

    code =
      Enum.find(parsed.methods, %{addresses: [], lambdas: []}, fn m ->
        "#{m.name}#{m.descriptor}" == signature
      end)

    sites = code.addresses
    lambdas = for {target, {iface, _, _}} <- code.lambdas, iface in @interfaces, do: target

    {interceptors, unresolved, _lambdas} =
      sites
      |> Enum.filter(&Map.has_key?(@registrations, registration(&1)))
      |> Enum.flat_map(fn site -> Enum.map(arguments(site), &{site, &1}) end)
      |> Enum.reduce({[], [], lambdas}, &registered(&1, &2, method, class))

    client = %{
      bean: bean_name(method),
      name: bean_name(method),
      type: method.attributes["returns"],
      method: method,
      interceptors: Enum.reverse(interceptors)
    }

    {client, Enum.reverse(unresolved)}
  end

  # One registered interceptor: its class, else the next lambda of the
  # method, else unresolved.
  defp registered({site, argument}, {found, missing, lambdas}, method, class) do
    runs = @registrations[registration(site)]

    case {interceptor_class(argument, method, class), lambdas} do
      {nil, [target | rest]} ->
        {[lambda_interceptor(target, method, runs, "around", false) | found], missing, rest}

      {nil, []} ->
        {found, [%{method: method, line: Java.call_line(method, site)} | missing], lambdas}

      {c, _} ->
        {[class_interceptor(c, runs, "around", false) | found], missing, lambdas}
    end
  end

  defp class_interceptor(class, runs, phase, global) do
    %{
      id: class,
      name: class |> String.split(".") |> List.last(),
      runs: runs,
      code: nil,
      represents: class,
      phase: phase,
      global: global
    }
  end

  # A lambda, named by its body: its code is the @Bean method that writes
  # it, since the lambda's own method is synthetic and views leave it out,
  # and its component stands for that method.
  defp lambda_interceptor({class, name, descriptor}, method, runs, phase, global) do
    %{
      id: "#{class}##{name}#{descriptor}",
      name: Java.method_name(method) <> " lambda",
      runs: runs,
      code: method.key,
      represents: method.key,
      phase: phase,
      global: global
    }
  end

  @doc """
  The Feign clients among `classes`, sorted by interface, each with its
  interceptors: the global ones first, by id, then those of its
  `configuration` classes, in their order, each class's by method; and
  the `@Bean` interceptors whose code could not be read.
  """
  @spec feign_clients(Java.t(), [SdmSdk.Element.t()], read()) :: {[client()], [unresolved()]}
  def feign_clients(java, classes, read) do
    feign =
      for class <- classes,
          [annotation | _] <- [Java.find(java, Java.annotations(class), @feign_client)],
          do:
            {class, service(annotation),
             for(%{"class" => c} <- Java.values(annotation, "configuration"), do: c)}

    if feign == [], do: {[], []}, else: feign_setup(java, classes, read, feign)
  end

  defp feign_setup(java, classes, read, feign) do
    configured = feign |> Enum.flat_map(&elem(&1, 2)) |> MapSet.new()

    components =
      for class <- classes,
          Beans.stereotypes(java, class) != [],
          @request_interceptor in (class.attributes["interfaces"] || []),
          do: class_interceptor(class.key, "apply", "before", true)

    {beans, unresolved} = feign_beans(java, classes, read)

    global =
      (components ++ for({c, i} <- beans, not MapSet.member?(configured, c), do: i))
      |> Enum.map(&%{&1 | global: true})
      |> Enum.sort_by(& &1.id)

    clients =
      for {class, service, configuration} <- Enum.sort_by(feign, &elem(&1, 0).key) do
        own = for c <- configuration, {^c, i} <- beans, do: i

        %{
          bean: class.key,
          name: service || class.key,
          type: class.key,
          method: nil,
          interceptors: global ++ own
        }
      end

    {clients, unresolved}
  end

  defp service(annotation) do
    Java.string(annotation, "name") || Java.string(annotation, "value") ||
      Java.string(annotation, "url")
  end

  # The @Bean methods that return a RequestInterceptor, by their class:
  # the class of the object they create, or the lambda they return.
  defp feign_beans(java, classes, read) do
    found =
      for class <- classes,
          methods =
            Enum.filter(
              Java.methods(java, class),
              &(Beans.bean_method?(java, &1) and &1.attributes["returns"] == @request_interceptor)
            ),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes)],
          m <- methods,
          do: {class.key, feign_bean(java, m, parsed)}

    {for({c, {:ok, i}} <- found, do: {c, i}),
     for({_, {:error, u}} <- found, do: u) |> Enum.sort_by(&{&1.method.key, &1.line})}
  end

  defp feign_bean(java, method, parsed) do
    signature = Java.signature(method)
    code = Enum.find(parsed.methods, &("#{&1.name}#{&1.descriptor}" == signature))

    lambda =
      code &&
        Enum.find_value(code.lambdas, fn {target, {iface, _, _}} ->
          if iface == @request_interceptor, do: target
        end)

    created =
      code &&
        Enum.find_value(code.sequence, fn
          {:call, {c, "<init>", _}} ->
            if implements?(java, c, @request_interceptor), do: c

          _ ->
            nil
        end)

    cond do
      lambda != nil -> {:ok, lambda_interceptor(lambda, method, "apply", "before", false)}
      created != nil -> {:ok, class_interceptor(created, "apply", "before", false)}
      true -> {:error, %{method: method, line: nil}}
    end
  end

  defp implements?(java, class, interface) do
    case java.types[class] do
      nil -> false
      element -> interface in (element.attributes["interfaces"] || [])
    end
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
