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
      its first argument, followed through the code
      (`SdmapSpring.CodeValues.placed/5`), such as a constant that a caller
      passes or a field with its `@Value` expression; for a field without
      one, the class's only `@Value` expression. Found in the bytecode, so
      heuristic;
    * with a `ProducerRecord`, it sends to the topic of that record, and with
      a `Message` to the topic of its header `kafka_topic`, else to the
      default topic, both followed the same way;
    * `sendDefault` sends to `spring.kafka.template.default-topic`.

  And for RabbitMQ, a call of `convertAndSend` or `send` on a
  `RabbitTemplate` (`RabbitOperations`, `AmqpTemplate`) through the
  default exchange, where the routing key names the queue: with the
  exchange `""` and a constant routing key exactly; with a routing key
  that the code assembles or takes from elsewhere, one alone, or none
  (`spring.rabbitmq.template.routing-key`), by a heuristic, since the
  template's exchange may be configured. Sends to another exchange reach
  queues only through its bindings, which are not read.

  A send belongs to the method that decides the channel, which may be a
  caller. One whose channel the code does not say, such as a request
  parameter, is `:unresolved`.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapSpring.{CodeValues, Java}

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
  @templates [
    "org.springframework.kafka.core.KafkaTemplate",
    "org.springframework.kafka.core.KafkaOperations"
  ]
  @kafka_sends for t <- @templates, name <- ["send", "sendDefault"], do: {t, name}
  @rabbit_sends for t <- [
                      "org.springframework.amqp.rabbit.core.RabbitTemplate",
                      "org.springframework.amqp.rabbit.core.RabbitOperations",
                      "org.springframework.amqp.core.AmqpTemplate"
                    ],
                    name <- ["convertAndSend", "send"],
                    do: {t, name}
  @markers ["org/springframework/kafka/core/Kafka", "org/springframework/amqp/"]

  @string "Ljava/lang/String;"

  @typedoc """
  A sender: messaging system, channel name as written (a `${…}`
  placeholder for the default topic) or `:unresolved`, the method that
  decides it, whether it was found by a heuristic, the source line of its
  call (`nil` for a reply by `@SendTo`, or where the line is not known),
  and as `sent` the id of the method that sends and the line there.
  """
  @type sender :: %{
          system: String.t(),
          channel: String.t() | :unresolved,
          method: SdmapSdk.Element.t(),
          heuristic: boolean(),
          at: SdmapSdk.Link.place(),
          sent: {String.t(), pos_integer() | nil} | nil
        }

  @doc "The Kafka and RabbitMQ senders among `classes`, sorted."
  @spec senders(Java.t(), [SdmapSdk.Element.t()], CodeValues.context()) :: [sender()]
  def senders(java, classes, context) do
    replies =
      for {"kafka", _channel, method} <- listeners(java, classes),
          a <- Java.find(java, Java.annotations(method), @send_to),
          topic <- Java.values(a, "value"),
          is_binary(topic) and topic != "",
          do: %{
            system: "kafka",
            channel: topic,
            method: method,
            heuristic: false,
            at: {nil, nil},
            sent: nil
          }

    calls =
      for class <- classes,
          {:ok, bytes} <- [context.read.(class)],
          :binary.match(bytes, @markers) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @kafka_sends ++ @rabbit_sends)],
          send <- sends(java, class, parsed, context),
          do: send

    (replies ++ calls)
    |> Enum.uniq()
    |> Enum.sort_by(
      &{&1.system, &1.channel, &1.method.key, &1.heuristic, elem(&1.at, 0) || 0, &1.sent}
    )
  end

  defp sends(java, class, parsed, context) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- CodeValues.followed(context, element, m).addresses,
        {system, value, heuristic} <- channel(site),
        sent = Java.call_place(element, site),
        read = &[channel_text(system, java, class, context, &1)],
        {place, at, channel} <- CodeValues.placed(context, element, sent, value, read),
        do: %{
          system: system,
          channel: channel,
          method: place,
          heuristic: heuristic,
          at: at,
          sent: {element.id, sent}
        }
  end

  # The system and the value that names the channel of a send, and whether
  # that is a heuristic.
  defp channel(%{call: {owner, "sendDefault", _}}) when owner in @templates,
    do: [{"kafka", [], true}]

  # A topic, or a record or message, which stands for its topic.
  defp channel(%{call: {owner, _, _}, arguments: [topic | _]}) when owner in @templates,
    do: [{"kafka", topic, true}]

  # Through the default exchange (""), the routing key names the queue:
  # exactly when the call names that exchange; by a heuristic when it uses
  # the template's exchange, which is the default one unless configured.
  # A send to another exchange reaches queues only through its bindings,
  # which are not read.
  defp channel(%{call: {_, _, "(Ljava/lang/String;Ljava/lang/String;" <> _}} = site) do
    case site.arguments do
      [[{:text, ""}], queue | _] -> [{"rabbitmq", queue, not match?([{:text, _}], queue)}]
      _ -> []
    end
  end

  defp channel(%{call: {_, _, "(Ljava/lang/String;" <> _}, arguments: [queue | _]}),
    do: [{"rabbitmq", queue, true}]

  defp channel(%{call: {_, "convertAndSend", "(Ljava/lang/Object;)V"}}),
    do: [{"rabbitmq", [{:text, "${spring.rabbitmq.template.routing-key}"}], true}]

  defp channel(_site), do: []

  # A Kafka message that names no topic goes to the default one.
  defp channel_text("kafka", _java, _class, _context, []),
    do: "${spring.kafka.template.default-topic}"

  defp channel_text(_system, java, class, context, value) do
    text = Addresses.render(value, &CodeValues.field_text(context, &1))

    cond do
      String.replace(text, ~r{\{\}|[/.:_-]}, "") != "" ->
        text

      match?([{:field, {owner, _, @string}}] when owner == class.key, value) ->
        only_value(java, class)

      true ->
        :unresolved
    end
  end

  # What a field without a value of its own most likely holds: the class's
  # only `@Value`.
  defp only_value(java, class) do
    case Java.value_expressions(java, class) do
      [only] -> only
      _ -> :unresolved
    end
  end
end
