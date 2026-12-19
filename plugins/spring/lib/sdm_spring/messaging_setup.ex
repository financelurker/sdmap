# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.MessagingSetup do
  @moduledoc """
  The Kafka templates and listener container factories an artifact
  builds, with the interceptors they register, which template a Kafka
  send is made on, and which factory runs a listener.

  **Templates.** A `@Bean` method that returns a `KafkaTemplate` builds a
  template, named by its bean name. Without one, Spring Boot builds the
  template `kafkaTemplate`; it is only taken if the code sends and it has
  interceptors. Its
  `ProducerInterceptor`s run `before` each send:

    * those named in `spring.kafka.producer.properties.interceptor.classes`
      (in any profile, comma separated) apply to Boot's producer factory,
      so to Boot's template and to each `@Bean` template whose method
      takes a `ProducerFactory` (`global`);
    * `KafkaTemplate.setProducerInterceptor` in the `@Bean` method.

  A send is made on the template its receiver names
  (`SdmSpring.Registrations.clients_of/5`); a `KafkaOperations` field
  takes a `KafkaTemplate`.

  **Listener container factories.** A `@Bean` method that returns a
  `ConcurrentKafkaListenerContainerFactory` builds a factory, named by
  its bean name. What it registers runs `before` each listener of the
  factory: `setRecordInterceptor` and `setBatchInterceptor`. Without a
  `@Bean` named `kafkaListenerContainerFactory`, Boot builds it, and
  applies the `RecordInterceptor` bean if there is exactly one: a
  component class that implements it. A listener uses the factory that
  `containerFactory` of its `@KafkaListener` names (on the method, else
  on the class), else `kafkaListenerContainerFactory`.

  Everything is read, never run; the result is sorted.
  """

  alias SdmJavaArchive.ClassFile
  alias SdmSpring.{Beans, Java, Registrations}
  alias SdmSpringConfig.Values, as: ConfigValues

  @kafka_template "org.springframework.kafka.core.KafkaTemplate"
  @kafka_operations "org.springframework.kafka.core.KafkaOperations"
  @producer_factory "org.springframework.kafka.core.ProducerFactory"
  @producer_interceptor "org.apache.kafka.clients.producer.ProducerInterceptor"
  @kafka_factory "org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory"
  @record_interceptor "org.springframework.kafka.listener.RecordInterceptor"
  @batch_interceptor "org.springframework.kafka.listener.BatchInterceptor"
  @kafka_listener "org.springframework.kafka.annotation.KafkaListener"
  @property "spring.kafka.producer.properties.interceptor.classes"

  @template_registrations %{{@kafka_template, "setProducerInterceptor"} => "onSend"}
  @factory_registrations %{
    {@kafka_factory, "setRecordInterceptor"} => "intercept",
    {@kafka_factory, "setBatchInterceptor"} => "intercept"
  }
  @interfaces [@producer_interceptor, @record_interceptor, @batch_interceptor]
  @default_factory "kafkaListenerContainerFactory"

  @sends for t <- [@kafka_template, @kafka_operations],
             name <- ["send", "sendDefault"],
             do: {t, name}

  @typedoc """
  A template or listener container factory: its bean name, class, `@Bean`
  method (`nil` for one that Spring Boot builds) and interceptors in the
  order they run.
  """
  @type bean :: %{
          bean: String.t(),
          type: String.t(),
          method: SdmSdk.Element.t() | nil,
          interceptors: [Registrations.interceptor()]
        }

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @doc "The key of a template's setup component, by its bean name."
  @spec template_key(String.t()) :: String.t()
  def template_key(bean), do: "spring kafka template " <> bean

  @doc "The key of a listener container factory's setup component."
  @spec factory_key(String.t()) :: String.t()
  def factory_key(bean), do: "spring kafka listener factory " <> bean

  @doc "The key of an interceptor's setup component, by its id."
  @spec interceptor_key(String.t()) :: String.t()
  def interceptor_key(id), do: "spring kafka interceptor " <> id

  @doc """
  The Kafka templates, sorted by bean name, and the interceptors whose
  class could not be read; `sending` says whether the code sends, which
  makes Boot's template count, if it has interceptors, when no `@Bean`
  builds one.
  """
  @spec templates(Java.t(), [SdmSdk.Element.t()], read(), map(), boolean()) ::
          {[bean()], [Registrations.unresolved()]}
  def templates(java, classes, read, values, sending) do
    global = property_interceptors(values)

    {beans, unresolved} =
      built(java, classes, read, [@kafka_template], @template_registrations, fn method ->
        if @producer_factory in (method.attributes["parameters"] || []), do: global, else: []
      end)

    templates =
      cond do
        beans != [] -> beans
        sending and global != [] -> [boot_bean("kafkaTemplate", @kafka_template, global)]
        true -> []
      end

    {templates, unresolved}
  end

  @doc """
  The listener container factories, sorted by bean name, and
  the interceptors whose class could not be read.
  """
  @spec factories(Java.t(), [SdmSdk.Element.t()], read()) ::
          {[bean()], [Registrations.unresolved()]}
  def factories(java, classes, read) do
    {beans, unresolved} =
      built(java, classes, read, [@kafka_factory], @factory_registrations, fn _ -> [] end)

    boot =
      case {Enum.any?(beans, &(&1.bean == @default_factory)), record_interceptors(java, classes)} do
        {false, [only]} -> [boot_bean(@default_factory, @kafka_factory, [only])]
        _ -> []
      end

    {Enum.sort_by(beans ++ boot, & &1.bean), unresolved}
  end

  @doc """
  The bean name of the listener container factory that runs a Kafka
  listener method.
  """
  @spec factory_of(Java.t(), SdmSdk.Element.t()) :: String.t()
  def factory_of(java, method) do
    class = java.by_id[method.parent]
    annotations = Java.annotations(method) ++ if(class, do: Java.annotations(class), else: [])

    Enum.find_value(annotations, @default_factory, fn a ->
      if a["type"] == @kafka_listener, do: Java.string(a, "containerFactory")
    end)
  end

  @doc """
  The receivers of the Kafka sends of `classes`: a map from `{method id,
  line}` of a call that sends to its receiver.
  """
  @spec send_receivers(Java.t(), [SdmSdk.Element.t()], read()) :: %{
          {String.t(), pos_integer() | nil} => term()
        }
  def send_receivers(java, classes, read) do
    for class <- classes,
        {:ok, bytes} <- [read.(class)],
        :binary.match(bytes, "org/springframework/kafka/core/Kafka") != :nomatch,
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @sends)],
        methods = Map.new(Java.methods(java, class), &{&1.key, &1}),
        m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- m.addresses,
        registration(site) in @sends,
        into: %{},
        do: {{element.id, Java.call_line(element, site)}, Map.get(site, :receiver)}
  end

  @doc """
  The bean names of the templates that a send of a method of `class` is
  made on, by its receiver.
  """
  @spec templates_of(Java.t(), [bean()], SdmSdk.Element.t(), term()) :: [String.t()]
  def templates_of(java, templates, class, receiver),
    do: Registrations.clients_of(java, templates, class, receiver, &assignable?/2)

  defp assignable?(@kafka_operations, @kafka_template), do: true
  defp assignable?(_field_type, _bean_type), do: false

  # The beans that @Bean methods returning one of `types` build, each
  # with `global.(method) ++` what it registers.
  defp built(java, classes, read, types, registrations, global) do
    found =
      for class <- classes,
          methods =
            Enum.filter(
              Java.methods(java, class),
              &(Beans.bean_method?(java, &1) and &1.attributes["returns"] in types)
            ),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Map.keys(registrations))],
          m <- methods do
        {own, unresolved} =
          Registrations.registered(m, parsed, class, registrations, @interfaces, "before")

        type = m.attributes["returns"]

        {%{
           bean: Registrations.bean_name(m),
           type: type,
           method: m,
           interceptors: global.(m) ++ own
         }, unresolved}
      end

    {found |> Enum.map(&elem(&1, 0)) |> Enum.sort_by(&{&1.bean, &1.method.id}),
     found |> Enum.flat_map(&elem(&1, 1)) |> Enum.sort_by(&{&1.method.key, &1.line})}
  end

  defp boot_bean(bean, type, interceptors),
    do: %{bean: bean, type: type, method: nil, interceptors: interceptors}

  defp property_interceptors(values) do
    for profile <- ConfigValues.profiles(values),
        {:ok, text, _sources} <- [
          ConfigValues.resolve_profile(values, profile, "${#{@property}}")
        ],
        class <- String.split(text, ","),
        class = String.trim(class),
        class != "",
        uniq: true do
      class
    end
    |> Enum.sort()
    |> Enum.map(&Registrations.class_interceptor(&1, "onSend", "before", true))
  end

  # The component classes that implement RecordInterceptor.
  defp record_interceptors(java, classes) do
    for class <- Enum.sort_by(classes, & &1.key),
        Beans.stereotypes(java, class) != [],
        @record_interceptor in (class.attributes["interfaces"] || []),
        do: Registrations.class_interceptor(class.key, "intercept", "before", true)
  end

  defp registration(%{call: {class, name, _}}), do: {class, name}
end
