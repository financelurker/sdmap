# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.MessagingSetup do
  @moduledoc """
  The Kafka templates and the Kafka and RabbitMQ listener container
  factories an artifact builds, with the interceptors they register, which template a Kafka
  send is made on, and which factory runs a listener.

  **Templates.** A `@Bean` method that returns a `KafkaTemplate` builds a
  template, named by its bean name. Without one, Spring Boot builds the
  template `kafkaTemplate`; it is only taken if the code sends and it has
  interceptors. Its `ProducerInterceptor`s run `before` each send, in
  this order:

    * `KafkaTemplate.setProducerInterceptor` in the `@Bean` method, which
      the template runs before it hands the record to the producer;
    * those of the producer factory, which the producer runs: names put
      into a configuration map under `interceptor.classes`
      (`ProducerConfig.INTERCEPTOR_CLASSES_CONFIG`; class names, comma
      separated, or class constants) in the template's `@Bean` method,
      for a factory it builds itself, or else, for a template whose
      method takes a `ProducerFactory` and for Boot's template, those of
      the injected factory: of the only `@Bean` method that builds one
      (in its configuration map), or else of Boot's, named in
      `spring.kafka.producer.properties.interceptor.classes` (in any
      profile, comma separated, `global`). Of several `@Bean` factories
      none is guessed.

  Its default topic is what the `@Bean` method hands to `setDefaultTopic`.
  A send is made on the template its receiver names
  (`SdmapSpring.Registrations.clients_of/5`); a `KafkaOperations` field
  takes a `KafkaTemplate`.

  **Listener container factories.** A `@Bean` method that returns a
  `ConcurrentKafkaListenerContainerFactory` builds a factory, named by
  its bean name. What it registers runs `before` each listener of the
  factory: `setRecordInterceptor` and `setBatchInterceptor`. Without a
  `@Bean` named `kafkaListenerContainerFactory`, Boot builds it, and
  applies the `RecordInterceptor` bean if there is exactly one: a
  component class that implements it. A listener uses the factory that
  `containerFactory` of its `@KafkaListener` names (on the method, else
  on the class), else `kafkaListenerContainerFactory`. A
  `SimpleRabbitListenerContainerFactory` `@Bean` is a RabbitMQ factory
  the same way: its `setAfterReceivePostProcessors` run `before` each
  `@RabbitListener` it runs (default `rabbitListenerContainerFactory`).
  A `RabbitTemplate` `@Bean` is a RabbitMQ template, whose
  `setBeforePublishPostProcessors` and `addBeforePublishPostProcessors`
  run `before` each send on it.

  Everything is read, never run; the result is sorted.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapJavaFlow.Injection
  alias SdmapSpring.{Beans, Java, Registrations}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @kafka_template "org.springframework.kafka.core.KafkaTemplate"
  @kafka_operations "org.springframework.kafka.core.KafkaOperations"
  @replying_template "org.springframework.kafka.requestreply.ReplyingKafkaTemplate"
  @producer_factory "org.springframework.kafka.core.ProducerFactory"
  @producer_interceptor "org.apache.kafka.clients.producer.ProducerInterceptor"
  @kafka_factory "org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory"
  @record_interceptor "org.springframework.kafka.listener.RecordInterceptor"
  @batch_interceptor "org.springframework.kafka.listener.BatchInterceptor"
  @kafka_listener "org.springframework.kafka.annotation.KafkaListener"
  @property "spring.kafka.producer.properties.interceptor.classes"
  @interceptor_classes "interceptor.classes"
  @map_puts [{"java.util.Map", "put"}, {"java.util.HashMap", "put"}]
  @producer_factories [
    @producer_factory,
    "org.springframework.kafka.core.DefaultKafkaProducerFactory"
  ]

  @kafka_templates [@kafka_template, @replying_template]
  @default_topics for t <- @kafka_templates, do: {t, "setDefaultTopic"}
  @template_registrations for t <- @kafka_templates,
                              into: %{},
                              do: {{t, "setProducerInterceptor"}, "onSend"}
  @factory_registrations %{
    {@kafka_factory, "setRecordInterceptor"} => "intercept",
    {@kafka_factory, "setBatchInterceptor"} => "intercept"
  }
  @rabbit_factory "org.springframework.amqp.rabbit.config.SimpleRabbitListenerContainerFactory"
  @rabbit_template "org.springframework.amqp.rabbit.core.RabbitTemplate"
  @rabbit_template_registrations %{
    {@rabbit_template, "setBeforePublishPostProcessors"} => "postProcessMessage",
    {@rabbit_template, "addBeforePublishPostProcessors"} => "postProcessMessage"
  }
  @rabbit_registrations %{
    {@rabbit_factory, "setAfterReceivePostProcessors"} => "postProcessMessage"
  }
  @interfaces [
    @producer_interceptor,
    @record_interceptor,
    @batch_interceptor,
    "org.springframework.amqp.core.MessagePostProcessor"
  ]
  @default_factory "kafkaListenerContainerFactory"
  # The listener annotation and default factory of each system.
  @listeners %{
    "kafka" => {@kafka_listener, @default_factory},
    "rabbitmq" =>
      {"org.springframework.amqp.rabbit.annotation.RabbitListener",
       "rabbitListenerContainerFactory"}
  }

  @rabbit_operations [
    "org.springframework.amqp.rabbit.core.RabbitOperations",
    "org.springframework.amqp.core.AmqpTemplate"
  ]
  @sends for(
           t <- [@kafka_operations | @kafka_templates],
           name <- ["send", "sendDefault", "sendAndReceive"],
           do: {t, name}
         ) ++
           for(
             t <- [@rabbit_template | @rabbit_operations],
             name <- ["convertAndSend", "send"],
             do: {t, name}
           )

  @typedoc """
  A template or listener container factory: its bean name, class, `@Bean`
  method (`nil` for one that Spring Boot builds), whether it is `@Primary`, interceptors in the
  order they run, and the value of its default `topic`, if the method sets one.
  """
  @type bean :: %{
          bean: String.t(),
          type: String.t(),
          method: SdmapSdk.Element.t() | nil,
          interceptors: [Registrations.interceptor()],
          primary: boolean(),
          topic: SdmapJavaArchive.Addresses.value() | nil
        }

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @doc "The key of a template's setup component, by system (`kafka`, `rabbitmq`) and bean name."
  @spec template_key(String.t(), String.t()) :: String.t()
  def template_key(system, bean), do: "spring #{system} template " <> bean

  @doc "The key of a listener container factory's setup component, by system (`kafka`, `rabbitmq`) and bean name."
  @spec factory_key(String.t(), String.t()) :: String.t()
  def factory_key(system, bean), do: "spring #{system} listener factory " <> bean

  @doc "The key of an interceptor's setup component, by system and id."
  @spec interceptor_key(String.t(), String.t()) :: String.t()
  def interceptor_key(system, id), do: "spring #{system} interceptor " <> id

  @doc """
  The Kafka templates, sorted by bean name, and the interceptors whose
  class could not be read; `sending` says whether the code sends, which
  makes Boot's template count, if it has interceptors, when no `@Bean`
  builds one.
  """
  @spec templates(Java.t(), [SdmapSdk.Element.t()], read(), ConfigValues.t(), boolean()) ::
          {[bean()], [Registrations.unresolved()]}
  def templates(java, classes, read, values, sending) do
    {injected, factory_unresolved} = injected_factory(java, classes, read, values)

    {beans, unresolved} =
      built(java, classes, read, @kafka_templates, @template_registrations, fn m, parsed ->
        {own, missing} = config_interceptors(m, parsed)

        injected =
          if @producer_factory in (m.attributes["parameters"] || []), do: injected, else: []

        {own ++ injected, missing}
      end)

    templates =
      if beans == [] and sending and injected != [],
        do: [boot_bean("kafkaTemplate", @kafka_template, injected)],
        else: beans

    {templates, Enum.sort_by(factory_unresolved ++ unresolved, &{&1.method.key, &1.line})}
  end

  # The interceptors of the producer factory a template gets injected:
  # Boot's, with those of the configuration, unless a @Bean builds one; of
  # several, none is guessed.
  defp injected_factory(java, classes, read, values) do
    case producer_factories(java, classes, read) do
      {[], unresolved} -> {property_interceptors(values), unresolved}
      {[only], unresolved} -> {only, unresolved}
      {_several, unresolved} -> {[], unresolved}
    end
  end

  # The interceptors of the producer factories that @Bean methods build,
  # one list per factory.
  defp producer_factories(java, classes, read) do
    found =
      for class <- classes,
          methods =
            Enum.filter(
              Java.methods(java, class),
              &(Beans.bean_method?(java, &1) and &1.attributes["returns"] in @producer_factories)
            ),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @map_puts)],
          m <- Enum.sort_by(methods, & &1.key),
          do: config_interceptors(m, parsed)

    {Enum.map(found, &elem(&1, 0)), Enum.flat_map(found, &elem(&1, 1))}
  end

  # The producer interceptors that a method puts into a configuration map
  # (`interceptor.classes`, the value of
  # `ProducerConfig.INTERCEPTOR_CLASSES_CONFIG`): class names, comma
  # separated, or class constants; any other value is unresolved.
  defp config_interceptors(method, parsed) do
    signature = Java.signature(method)

    code =
      Enum.find(parsed.methods, %{addresses: []}, &("#{&1.name}#{&1.descriptor}" == signature))

    found =
      for site <- code.addresses,
          registration(site) in @map_puts,
          [[{:text, @interceptor_classes}], value | _] <- [site.arguments] do
        case {value, Enum.at(site.details, 1)} do
          {[{:text, text}], _} -> {:ok, text |> String.split(",") |> Enum.map(&String.trim/1)}
          {_, {:class, class}} -> {:ok, [class]}
          _ -> {:error, %{method: method, line: Java.call_line(method, site)}}
        end
      end

    {for({:ok, names} <- found, name <- names, name != "", do: name)
     |> Enum.map(&Registrations.class_interceptor(&1, "onSend", "before", false)),
     for({:error, u} <- found, do: u)}
  end

  @doc """
  The listener container factories, sorted by bean name, and
  the interceptors whose class could not be read.
  """
  @spec factories(Java.t(), [SdmapSdk.Element.t()], read()) ::
          {[bean()], [Registrations.unresolved()]}
  def factories(java, classes, read) do
    {beans, unresolved} =
      built(java, classes, read, [@kafka_factory], @factory_registrations, &none/2)

    boot =
      case {Enum.any?(beans, &(&1.bean == @default_factory)), record_interceptors(java, classes)} do
        {false, [only]} -> [boot_bean(@default_factory, @kafka_factory, [only])]
        _ -> []
      end

    {Enum.sort_by(beans ++ boot, & &1.bean), unresolved}
  end

  @doc """
  The RabbitMQ templates (`RabbitTemplate` `@Bean` methods) with the
  post processors they run before each send
  (`setBeforePublishPostProcessors`, `addBeforePublishPostProcessors`),
  sorted by bean name, and those whose class could not be read.
  """
  @spec rabbit_templates(Java.t(), [SdmapSdk.Element.t()], read()) ::
          {[bean()], [Registrations.unresolved()]}
  def rabbit_templates(java, classes, read),
    do: built(java, classes, read, [@rabbit_template], @rabbit_template_registrations, &none/2)

  @doc """
  The RabbitMQ listener container factories
  (`SimpleRabbitListenerContainerFactory` `@Bean` methods) with their
  `setAfterReceivePostProcessors`, sorted by bean name, and the post
  processors whose class could not be read.
  """
  @spec rabbit_factories(Java.t(), [SdmapSdk.Element.t()], read()) ::
          {[bean()], [Registrations.unresolved()]}
  def rabbit_factories(java, classes, read),
    do: built(java, classes, read, [@rabbit_factory], @rabbit_registrations, &none/2)

  defp none(_method, _parsed), do: {[], []}

  @doc """
  The bean name of the listener container factory that runs a listener
  method of `system` (`kafka` or `rabbitmq`): the `containerFactory` of
  its listener annotation, on the method, else on the class, else the
  default name.
  """
  @spec factory_of(Java.t(), String.t(), SdmapSdk.Element.t()) :: String.t()
  def factory_of(java, system, method) do
    {listener, default} = @listeners[system]
    class = java.by_id[method.parent]
    annotations = Java.annotations(method) ++ if(class, do: Java.annotations(class), else: [])

    Enum.find_value(annotations, default, fn a ->
      if a["type"] == listener, do: Java.string(a, "containerFactory")
    end)
  end

  @doc """
  The receivers of the Kafka sends of `classes`: a map from `{method id,
  place}` of a call that sends to its receiver.
  """
  @spec send_receivers(Java.t(), [SdmapSdk.Element.t()], read()) :: %{
          {String.t(), pos_integer() | nil} => term()
        }
  def send_receivers(java, classes, read) do
    for class <- classes,
        {:ok, bytes} <- [read.(class)],
        :binary.match(bytes, ["org/springframework/kafka/", "org/springframework/amqp/"]) !=
          :nomatch,
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @sends)],
        methods = Map.new(Java.methods(java, class), &{&1.key, &1}),
        m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- m.addresses,
        registration(site) in @sends,
        into: %{},
        do: {{element.id, Java.call_place(element, site)}, Map.get(site, :receiver)}
  end

  @doc """
  The bean names of the templates that a send of a method of `class` is
  made on, by its receiver.
  """
  @spec templates_of(Java.t(), [bean()], SdmapSdk.Element.t(), term()) :: [String.t()]
  def templates_of(java, templates, class, receiver),
    do: Registrations.clients_of(java, templates, class, receiver, &assignable?/2)

  defp assignable?(@kafka_operations, type) when type in @kafka_templates, do: true
  defp assignable?(@kafka_template, @replying_template), do: true
  defp assignable?(field_type, @rabbit_template), do: field_type in @rabbit_operations
  defp assignable?(_field_type, _bean_type), do: false

  # The beans that @Bean methods returning one of `types` build, each
  # with what it registers, then the interceptors that `more` gives for
  # its method (which run later).
  defp built(java, classes, read, types, registrations, more) do
    found =
      for class <- classes,
          methods =
            Enum.filter(
              Java.methods(java, class),
              &(Beans.bean_method?(java, &1) and &1.attributes["returns"] in types)
            ),
          methods != [],
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <-
            [
              ClassFile.parse(bytes,
                addresses: @default_topics ++ Map.keys(registrations) ++ @map_puts
              )
            ],
          m <- methods do
        {own, unresolved} =
          Registrations.registered(m, parsed, class, registrations, @interfaces, "before")

        {later, missing} = more.(m, parsed)

        type = m.attributes["returns"]

        {%{
           bean: Registrations.bean_name(m),
           type: type,
           method: m,
           primary: Injection.primary?(java, m),
           interceptors: own ++ later,
           topic: default_topic(m, parsed)
         }, unresolved ++ missing}
      end

    {found |> Enum.map(&elem(&1, 0)) |> Enum.sort_by(&{&1.bean, &1.method.id}),
     found |> Enum.flat_map(&elem(&1, 1)) |> Enum.sort_by(&{&1.method.key, &1.line})}
  end

  defp boot_bean(bean, type, interceptors),
    do: %{
      bean: bean,
      type: type,
      method: nil,
      interceptors: interceptors,
      topic: nil,
      primary: false
    }

  # The value of the topic that a method hands to `setDefaultTopic`.
  defp default_topic(method, parsed) do
    signature = Java.signature(method)

    topics =
      for m <- parsed.methods,
          "#{m.name}#{m.descriptor}" == signature,
          site <- m.addresses,
          registration(site) in @default_topics,
          do: hd(site.arguments)

    List.first(topics)
  end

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
