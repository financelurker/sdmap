# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.HttpClientSetup do
  @moduledoc """
  The HTTP clients that an artifact's `@Bean` methods build, with the
  interceptors and filters they register, and which client each request
  of `SdmapSpring.HttpClients` is made on.

  A **client** is a `@Bean` method that returns a `RestTemplate`, a
  `RestClient` or a `WebClient`; its bean name is the annotation's `name`
  or `value`, else the method's name. Its **interceptors** are what the
  method registers on the builder, read from the bytecode with
  `SdmapJavaArchive.Addresses`, in the order of the code:
  `RestTemplateBuilder.additionalInterceptors` and `interceptors`,
  `RestTemplate.setInterceptors` and `getInterceptors().add`,
  `RestClient.Builder.requestInterceptor` and `WebClient.Builder.filter`;
  a client built with the `RestTemplateBuilder` bean also runs, after
  those, what the `RestTemplateCustomizer` beans register (global).
  The class of each is that of the object the code creates (`new
  AuthInterceptor()`), or the declared type of the bean method's
  parameter or of the field it passes; a lambda's code is the `@Bean`
  method that writes it (the lambda's own method is synthetic). An
  interceptor whose code cannot be read so is reported (`unresolved`),
  not guessed.

  A **Feign client** (`@FeignClient`, `feign_clients/4`) is a client too,
  named by its interface. Its interceptors (`feign.RequestInterceptor`,
  whose `apply` runs before each request) are, in order: the beans of
  that type, a component class that implements it, and a `@Bean` method
  that returns one, which applies to every Feign client unless its class
  is named in some client's `configuration`, in which case it applies to
  those clients only; then the classes that
  `spring.cloud.openfeign.client.config.default.request-interceptors`
  names (every client), then those of `…config.<service>.…` (comma
  separated, or indexed as in a properties file; a YAML sequence is not
  read).

  A **request** is made on the client its receiver names: for a field
  (also read through a local variable), the bean that the field's
  `@Qualifier` names, else the bean named like the field, else the only
  client bean of the field's type. A request whose receiver is anything
  else (a parameter, a client the class builds itself) names no client.

  Everything is read, never run; the result is sorted.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSpring.{Beans, Java, Registrations}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @rest_template "org.springframework.web.client.RestTemplate"
  @rest_operations "org.springframework.web.client.RestOperations"
  @rest_client "org.springframework.web.client.RestClient"
  @web_client "org.springframework.web.reactive.function.client.WebClient"
  @template_builder "org.springframework.boot.web.client.RestTemplateBuilder"
  @customizer "org.springframework.boot.web.client.RestTemplateCustomizer"

  @types [@rest_template, @rest_client, @web_client]

  # The registrations of interceptors, and the method each interceptor
  # runs (`intercept` of a ClientHttpRequestInterceptor, `filter` of an
  # ExchangeFilterFunction).
  @registrations %{
    {@template_builder, "additionalInterceptors"} => "intercept",
    {@template_builder, "interceptors"} => "intercept",
    {@rest_template, "setInterceptors"} => "intercept",
    {"java.util.List", "add"} => {"intercept", "interceptors"},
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
          method: SdmapSdk.Element.t() | nil,
          interceptors: [interceptor()]
        }

  @typedoc "An interceptor, see `SdmapSpring.Registrations`."
  @type interceptor :: Registrations.interceptor()

  @typedoc "An interceptor whose class the code does not show: where it is registered."
  @type unresolved :: Registrations.unresolved()

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()})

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
  @spec clients(Java.t(), [SdmapSdk.Element.t()], read()) :: {[client()], [unresolved()]}
  def clients(java, classes, read) do
    found =
      for class <- classes,
          methods = client_methods(java, class),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Map.keys(@registrations))],
          m <- methods,
          do: client(m, parsed, class)

    {customizers, missing} = customizers(java, classes, read)

    clients =
      found
      |> Enum.map(&customized(elem(&1, 0), customizers))
      |> Enum.sort_by(&{&1.bean, &1.method.id})

    unresolved = Enum.flat_map(found, &elem(&1, 1)) ++ missing
    {clients, Enum.sort_by(unresolved, &{&1.method.key, &1.line})}
  end

  # RestTemplateBuilder runs the customizer beans when it builds, after
  # the interceptors set on it: on the clients built with the builder bean.
  defp customized(client, customizers) do
    if @template_builder in (client.method.attributes["parameters"] || []),
      do: %{client | interceptors: client.interceptors ++ customizers},
      else: client
  end

  # What the RestTemplateCustomizer beans register, global and by id: in
  # the lambda that a @Bean method returns, or in `customize` of a
  # component class.
  defp customizers(java, classes, read) do
    found =
      for class <- classes,
          beans = customizer_beans(java, class),
          beans != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Map.keys(@registrations))],
          m <- customizer_code(java, class, beans, parsed),
          do: Registrations.registered(m, parsed, class, @registrations, @interfaces, "around")

    interceptors =
      found
      |> Enum.flat_map(&elem(&1, 0))
      |> Enum.map(&%{&1 | global: true})
      |> Enum.sort_by(& &1.id)

    {interceptors, Enum.flat_map(found, &elem(&1, 1))}
  end

  defp customizer_beans(java, class) do
    if Beans.stereotypes(java, class) != [] and
         @customizer in (class.attributes["interfaces"] || []),
       do: [:component],
       else:
         Enum.filter(
           Java.methods(java, class),
           &(Beans.bean_method?(java, &1) and &1.attributes["returns"] == @customizer)
         )
  end

  defp customizer_code(java, class, [:component], _parsed),
    do: Enum.filter(Java.methods(java, class), &(Java.method_name(&1) == "customize"))

  defp customizer_code(java, class, beans, parsed) do
    keys =
      for m <- beans,
          code <- parsed.methods,
          "#{code.name}#{code.descriptor}" == Java.signature(m),
          {{owner, name, descriptor}, {@customizer, _, _}} <- code.lambdas,
          into: MapSet.new(),
          do: "#{owner}##{name}#{descriptor}"

    Enum.filter(Java.methods(java, class), &MapSet.member?(keys, &1.key))
  end

  defp client_methods(java, class) do
    for m <- Java.methods(java, class),
        Beans.bean_method?(java, m),
        m.attributes["returns"] in @types,
        do: m
  end

  defp client(method, parsed, class) do
    {interceptors, unresolved} =
      Registrations.registered(method, parsed, class, @registrations, @interfaces, "around")

    bean = Registrations.bean_name(method)

    client = %{
      bean: bean,
      name: bean,
      type: method.attributes["returns"],
      method: method,
      interceptors: interceptors
    }

    {client, unresolved}
  end

  @doc """
  The Feign clients among `classes`, sorted by interface, each with its
  interceptors: the global ones first, by id, then those of its
  `configuration` classes, in their order, each class's by method; and
  the `@Bean` interceptors whose code could not be read.
  """
  @spec feign_clients(Java.t(), [SdmapSdk.Element.t()], read(), ConfigValues.t()) ::
          {[client()], [unresolved()]}
  def feign_clients(java, classes, read, values) do
    feign =
      for class <- classes,
          [annotation | _] <- [Java.find(java, Java.annotations(class), @feign_client)],
          do:
            {class, service(annotation),
             for(%{"class" => c} <- Java.values(annotation, "configuration"), do: c)}

    if feign == [], do: {[], []}, else: feign_setup(java, classes, read, feign, values)
  end

  defp feign_setup(java, classes, read, feign, values) do
    configured = feign |> Enum.flat_map(&elem(&1, 2)) |> MapSet.new()

    components =
      for class <- classes,
          Beans.stereotypes(java, class) != [],
          @request_interceptor in (class.attributes["interfaces"] || []),
          do: Registrations.class_interceptor(class.key, "apply", "before", true)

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
          interceptors:
            global ++
              own ++
              property_interceptors(values, "default", true) ++
              property_interceptors(values, service, false)
        }
      end

    {clients, unresolved}
  end

  # The interceptors that `spring.cloud.openfeign.client.config.<name>`
  # names in `request-interceptors` (comma separated, or indexed as in a
  # properties file), in any profile, in order.
  defp property_interceptors(_values, nil, _global), do: []

  defp property_interceptors(values, name, global) do
    key = "spring.cloud.openfeign.client.config.#{name}.request-interceptors"

    for profile <- ConfigValues.profiles(values),
        {k, text} <- ConfigValues.effective(values, profile),
        k == key or (String.starts_with?(k, key <> "[") and String.ends_with?(k, "]")),
        class <- String.split(text, ","),
        class = String.trim(class),
        class != "",
        uniq: true,
        do: Registrations.class_interceptor(class, "apply", "before", global)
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
      lambda != nil ->
        {:ok, Registrations.lambda_interceptor(lambda, method, "apply", "before", false)}

      created != nil ->
        {:ok, Registrations.class_interceptor(created, "apply", "before", false)}

      true ->
        {:error, %{method: method, line: nil}}
    end
  end

  defp implements?(java, class, interface) do
    case java.types[class] do
      nil -> false
      element -> interface in (element.attributes["interfaces"] || [])
    end
  end

  @doc """
  The bean names of the clients that a request (`SdmapSpring.HttpClients`)
  of a method of `class` is made on, sorted; `[]` if its receiver names
  none of `clients`.
  """
  @spec clients_of(Java.t(), [client()], SdmapSdk.Element.t(), term()) :: [String.t()]
  def clients_of(java, clients, class, receiver),
    do: Registrations.clients_of(java, clients, class, receiver, &assignable?/2)

  defp assignable?(@rest_operations, @rest_template), do: true
  defp assignable?(_field_type, _client_type), do: false
end
