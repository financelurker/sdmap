# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Messaging do
  @moduledoc """
  Message listeners and the channels they listen on.

  | System | Annotation | Channels from |
  |---|---|---|
  | `kafka` | `@KafkaListener` (Spring for Apache Kafka) | `topics` |
  | `rabbitmq` | `@RabbitListener` (Spring AMQP) | `queues` |
  | `jms` | `@JmsListener` (Spring JMS) | `destination` |

  A listener annotation on a method makes it a listener of each named
  channel. On a class, it makes the class's `@KafkaHandler` or
  `@RabbitHandler` methods listeners. Repeated annotations
  (`@KafkaListeners`, `@JmsListeners`) count each. Names are returned as
  written; the analyzer resolves `${…}` placeholders. Topic patterns and
  queues declared through `bindings` name no fixed channel and are left
  out.

  Senders (`senders/3`), for Kafka:

    * a Kafka listener method with `@SendTo("topic")` sends its result to
      that topic;
    * a call of `KafkaTemplate.send` (or `KafkaOperations.send`) sends to
      its first argument: a string constant, or a `String` field with its
      `@Value` expression, or else the class's only `@Value` expression,
      such as a constructor parameter `@Value("${topics.orders}") String
      topic` stored in the field; found in the bytecode, so heuristic;
    * `sendDefault` sends to `spring.kafka.template.default-topic`.

  And for RabbitMQ, a call of `convertAndSend` or `send` on a
  `RabbitTemplate` (`RabbitOperations`, `AmqpTemplate`) through the
  default exchange, where the routing key names the queue: with the
  exchange `""` and a constant routing key exactly; with a constant
  routing key alone, or with none
  (`spring.rabbitmq.template.routing-key`), by a heuristic, since the
  template's exchange may be configured. Sends to another exchange reach
  queues only through its bindings, which are not read.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSpring.Java

  @kafka "org.springframework.kafka.annotation."
  @rabbit "org.springframework.amqp.rabbit.annotation."
  @jms "org.springframework.jms.annotation."

  # {system, listener annotation, its container, attribute, class-level handler}
  @listeners [
    {"kafka", @kafka <> "KafkaListener", @kafka <> "KafkaListeners", "topics",
     @kafka <> "KafkaHandler"},
    {"rabbitmq", @rabbit <> "RabbitListener", nil, "queues", @rabbit <> "RabbitHandler"},
    {"jms", @jms <> "JmsListener", @jms <> "JmsListeners", "destination", nil}
  ]

  @typedoc "A listener: messaging system, channel name and the listening method."
  @type listener :: {String.t(), String.t(), SdmapSdk.Element.t()}

  @doc "The listeners among the methods of `classes`, sorted by system, channel and method."
  @spec listeners(Java.t(), [SdmapSdk.Element.t()]) :: [listener()]
  def listeners(java, classes) do
    found =
      for class <- classes,
          {system, type, container, attribute, handler} <- @listeners,
          {annotation, method} <- annotated(java, class, type, container, handler),
          channel <- Java.values(annotation, attribute),
          is_binary(channel),
          channel != "",
          do: {system, channel, method}

    found |> Enum.uniq_by(fn {s, c, m} -> {s, c, m.id} end) |> Enum.sort_by(&sort_key/1)
  end

  defp sort_key({system, channel, method}), do: {system, channel, method.key}

  defp annotated(java, class, type, container, handler) do
    on_methods =
      for m <- Java.methods(java, class),
          a <- find(java, Java.annotations(m), type, container),
          do: {a, m}

    on_class =
      if handler == nil,
        do: [],
        else:
          for(
            a <- find(java, Java.annotations(class), type, container),
            m <- Java.methods(java, class),
            Java.has?(java, Java.annotations(m), handler),
            do: {a, m}
          )

    on_methods ++ on_class
  end

  defp find(java, annotations, type, container) do
    repeated =
      if container == nil,
        do: [],
        else:
          for(
            c <- Java.find(java, annotations, container),
            %{"type" => ^type} = a <- Java.values(c, "value"),
            do: a
          )

    Java.find(java, annotations, type) ++ repeated
  end

  @send_to "org.springframework.messaging.handler.annotation.SendTo"
  @value "org.springframework.beans.factory.annotation.Value"
  @templates [
    "org.springframework.kafka.core.KafkaTemplate",
    "org.springframework.kafka.core.KafkaOperations"
  ]
  @marker "org/springframework/kafka/core/Kafka"
  @rabbit_sends for t <- [
                      "org.springframework.amqp.rabbit.core.RabbitTemplate",
                      "org.springframework.amqp.rabbit.core.RabbitOperations",
                      "org.springframework.amqp.core.AmqpTemplate"
                    ],
                    name <- ["convertAndSend", "send"],
                    do: {t, name}
  @rabbit_marker "org/springframework/amqp/"

  @typedoc """
  A sender: messaging system, channel name as written (a `${…}`
  placeholder for the default topic), the sending method, whether it was
  found by a heuristic, and the source line of the call that sends (`nil`
  for a reply by `@SendTo`, or where the line is not known).
  """
  @type sender ::
          {String.t(), String.t(), SdmapSdk.Element.t(), boolean(), pos_integer() | nil}

  @doc """
  The Kafka and RabbitMQ senders among `classes`, sorted; `read` gives a
  class's class file bytes.
  """
  @spec senders(Java.t(), [SdmapSdk.Element.t()], (SdmapSdk.Element.t() ->
                                                     {:ok, binary()} | {:error, term()})) ::
          [sender()]
  def senders(java, classes, read) do
    replies =
      for {"kafka", _channel, method} <- listeners(java, classes),
          a <- Java.find(java, Java.annotations(method), @send_to),
          topic <- Java.values(a, "value"),
          is_binary(topic) and topic != "",
          do: {"kafka", topic, method, false, nil}

    calls =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, @marker) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes)],
          send <- template_sends(java, class, parsed),
          do: send

    rabbit =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, @rabbit_marker) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @rabbit_sends)],
          send <- rabbit_sends(java, class, parsed),
          do: send

    (replies ++ calls ++ rabbit)
    |> Enum.uniq_by(fn {s, c, m, h, l} -> {s, c, m.id, h, l} end)
    |> Enum.sort_by(fn {s, c, m, h, l} -> {s, c, m.key, h, l || 0} end)
  end

  defp template_sends(java, class, parsed) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})
    targets = for t <- @templates, name <- ["send", "sendDefault"], do: {t, name}

    fallback =
      case Java.value_expressions(java, class) do
        [only] -> only
        _ -> nil
      end

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- ClassFile.call_sites(m, targets),
        topic = send_topic(java, class, site, fallback),
        topic != nil,
        do: {"kafka", topic, element, true, Java.call_line(element, site)}
  end

  defp send_topic(_java, _class, %{call: {_, "sendDefault", _}}, _fallback),
    do: "${spring.kafka.template.default-topic}"

  defp send_topic(_java, _class, %{statement: [{:string, topic} | _]}, _fallback), do: topic

  # A topic held in a field: the field's own `@Value`, or the class's only
  # one (a constructor parameter stored in the field).
  defp send_topic(java, class, %{statement: [{:field, {owner, name, _}} | _]}, fallback) do
    own =
      for f <- Map.get(class.attributes, "fields", []),
          owner == class.key and f["name"] == name,
          a <- Java.find(java, f["annotations"] || [], @value),
          text = Java.string(a, "value"),
          text != nil,
          do: text

    List.first(own) || fallback
  end

  # A parameter or a computed topic is not known.
  defp send_topic(_java, _class, _site, _fallback), do: nil

  defp rabbit_sends(java, class, parsed) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- m.addresses,
        {queue, heuristic} <- [rabbit_queue(site)],
        queue != nil,
        do: {"rabbitmq", queue, element, heuristic, Java.call_line(element, site)}
  end

  # Through the default exchange (""), the routing key names the queue:
  # exactly when the call names that exchange; by a heuristic when it uses
  # the template's exchange, which is the default one unless configured.
  # A send to another exchange reaches queues only through its bindings,
  # which are not read.
  defp rabbit_queue(%{call: {_, _, "(Ljava/lang/String;Ljava/lang/String;" <> _}} = site) do
    case site.arguments do
      [[{:text, ""}], [{:text, queue}] | _] -> {queue, false}
      _ -> {nil, false}
    end
  end

  defp rabbit_queue(%{call: {_, _, "(Ljava/lang/String;" <> _}, arguments: [[{:text, q}] | _]}),
    do: {q, true}

  defp rabbit_queue(%{call: {_, "convertAndSend", "(Ljava/lang/Object;)V"}}),
    do: {"${spring.rabbitmq.template.routing-key}", true}

  defp rabbit_queue(_site), do: {nil, false}
end
