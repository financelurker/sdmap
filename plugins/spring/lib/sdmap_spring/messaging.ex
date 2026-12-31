# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Messaging do
  @moduledoc """
  Message listeners and the channels they listen on.

  | System | Annotation | Channels from |
  |---|---|---|
  | `kafka` | `@KafkaListener` (Spring for Apache Kafka) | `topics`, `topicPartitions`, `topicPattern` |
  | `rabbitmq` | `@RabbitListener` (Spring AMQP) | `queues`, `queuesToDeclare`, `bindings` |
  | `jms` | `@JmsListener` (Spring JMS) | `destination` |

  A listener annotation on a method makes it a listener of each named
  channel. On a class, it makes the class's `@KafkaHandler` or
  `@RabbitHandler` methods listeners. Repeated annotations
  (`@KafkaListeners`, `@RabbitListeners`, `@JmsListeners`) count each.
  Names are returned as written; the analyzer resolves `${…}`
  placeholders, and `topics/1` reads a `topicPattern`. A `@Queue` without a
  name, which the broker then names, is `:unnamed`.

  A `@DltHandler` method listens on the dead letter topic of each listener of
  its class with `@RetryableTopic`: the topic with `dltTopicSuffix`, else
  `-dlt`, unless `dltStrategy` is `NO_DLT`.

  Senders (`senders/5`), for Kafka:

    * a Kafka listener method with `@SendTo("topic")` sends its result to
      that topic;
    * a listener with `@RetryableTopic` sends a record that still fails to that
      dead letter topic (`possible`);
    * a call of `KafkaTemplate.send` (or `KafkaOperations.send`), or of `sendAndReceive` of a
      `ReplyingKafkaTemplate`, sends to
      its first argument, followed through the code
      (`SdmapSpring.CodeValues.placed/3`), such as a constant that a caller
      passes or a field with its `@Value` expression; for a field without
      one, the class's only `@Value` expression, as a guess;
    * with a `ProducerRecord`, it sends to the topic of that record, and with
      a `Message` to the topic of its header `kafka_topic`, else to the
      default topic, both followed the same way;
    * `sendDefault` sends to the default topic: that of the template it is
      called on (`SdmapSpring.MessagingSetup`), else
      `spring.kafka.template.default-topic`.

  And for RabbitMQ, a call of `convertAndSend` or `send` on a
  `RabbitTemplate` (`RabbitOperations`, `AmqpTemplate`) through the
  default exchange, where the routing key names the queue: with the
  exchange `""` surely; with a routing key alone, or none
  (`spring.rabbitmq.template.routing-key`), as a guess (`heuristic`), since the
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
  @retryable @kafka <> "RetryableTopic"
  @dlt_handler @kafka <> "DltHandler"

  # {system, listener annotation, its container, class-level handler}
  @listeners [
    {"kafka", @kafka <> "KafkaListener", @kafka <> "KafkaListeners", @kafka <> "KafkaHandler"},
    {"rabbitmq", @rabbit <> "RabbitListener", @rabbit <> "RabbitListeners",
     @rabbit <> "RabbitHandler"},
    {"jms", @jms <> "JmsListener", @jms <> "JmsListeners", nil}
  ]

  @typedoc """
  A listener: messaging system, channel and the listening method.
  """
  @type listener :: {String.t(), channel(), SdmapSdk.Element.t()}

  @typedoc """
  What a listener says of its channel: the name, the regular expression that
  the names match, or nothing, where the broker gives the name.
  """
  @type channel :: String.t() | {:pattern, String.t()} | :unnamed

  @doc "The listeners among the methods of `classes`, sorted by system, channel and method."
  @spec listeners(Java.t(), [SdmapSdk.Element.t()]) :: [listener()]
  def listeners(java, classes) do
    found =
      for class <- classes,
          {system, type, container, handler} <- @listeners,
          {annotation, method} <- annotated(java, class, type, container, handler),
          channel <- channels(system, annotation),
          do: {system, channel, method}

    dead =
      for {class, listened} <- found |> dead_letters(java) |> Enum.group_by(&elem(&1, 0)),
          m <- Java.methods(java, java.by_id[class]),
          Java.has?(java, Java.annotations(m), @dlt_handler),
          {_class, _method, topic} <- listened,
          do: {"kafka", topic, m}

    found = found ++ dead

    found |> Enum.uniq_by(fn {s, c, m} -> {s, c, m.id} end) |> Enum.sort_by(&sort_key/1)
  end

  # The dead letter topics of the listeners with `@RetryableTopic`: their class,
  # their method and the topic.
  defp dead_letters(listeners, java) do
    for {"kafka", topic, m} when is_binary(topic) <- listeners,
        class = java.by_id[m.parent],
        [retry | _] <- [
          Java.find(java, Java.annotations(m) ++ Java.annotations(class), @retryable)
        ],
        retry["values"]["dltStrategy"] != "NO_DLT",
        do: {class.id, m, topic <> (Java.string(retry, "dltTopicSuffix") || "-dlt")}
  end

  @doc """
  The listeners among those of `listeners/2` that a listener on their class
  chooses from by the type of the message (`@KafkaHandler`, `@RabbitHandler`),
  by system, channel and the id of the method: only one of them runs.
  """
  @spec chosen(Java.t(), [SdmapSdk.Element.t()]) ::
          MapSet.t({String.t(), channel(), String.t()})
  def chosen(java, classes) do
    for class <- classes,
        {system, type, container, handler} <- @listeners,
        handler != nil,
        annotation <- find(java, Java.annotations(class), type, container),
        [_, _ | _] = methods <- [handlers(java, class, handler)],
        channel <- channels(system, annotation),
        m <- methods,
        into: MapSet.new(),
        do: {system, channel, m.id}
  end

  defp handlers(java, class, handler),
    do: for(m <- Java.methods(java, class), Java.has?(java, Java.annotations(m), handler), do: m)

  defp channels("kafka", annotation) do
    partitions = Java.values(annotation, "topicPartitions")

    names(annotation, "topics") ++
      Enum.flat_map(partitions, &names(&1, "topic")) ++
      for(p <- names(annotation, "topicPattern"), do: {:pattern, p})
  end

  defp channels("rabbitmq", annotation) do
    bound = annotation |> Java.values("bindings") |> Enum.flat_map(&Java.values(&1, "value"))
    queues = Java.values(annotation, "queuesToDeclare") ++ bound

    names(annotation, "queues") ++
      for(q <- queues, do: List.first(names(q, "value") ++ names(q, "name"), :unnamed))
  end

  defp channels("jms", annotation), do: names(annotation, "destination")

  defp names(annotation, attribute),
    do: for(n <- Java.values(annotation, attribute), is_binary(n), n != "", do: n)

  @doc """
  The topics that a regular expression of topic names stands for, in the
  syntax of `SdmapSpec.Pattern`: one for each alternative, or none if it has
  parts that the syntax cannot say, such as a class of characters.

      iex> SdmapSpring.Messaging.topics("orders.*|returns\\\\..+")
      ["orders*", "returns.?*"]
      iex> SdmapSpring.Messaging.topics("orders-[0-9]+")
      []
  """
  @spec topics(String.t()) :: [String.t()]
  def topics(regex) do
    found = regex |> String.split("|") |> Enum.map(&topic(&1, ""))
    if nil in found or "" in found, do: [], else: Enum.uniq(found)
  end

  defp topic("", done), do: done
  defp topic(".*" <> rest, done), do: topic(greedy(rest), done <> "*")
  defp topic(".+" <> rest, done), do: topic(greedy(rest), done <> "?*")
  defp topic("." <> rest, done), do: topic(rest, done <> "?")
  defp topic("\\" <> <<c, rest::binary>>, done) when c in ~c".-_", do: topic(rest, done <> <<c>>)

  defp topic(<<c, rest::binary>>, done)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"-_",
       do: topic(rest, done <> <<c>>)

  # A class, a group, or a repetition of what is before it.
  defp topic(_other, _done), do: nil

  # How much a repetition takes first does not change what it matches.
  defp greedy(<<c, rest::binary>>) when c in ~c"?+", do: rest
  defp greedy(rest), do: rest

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
            m <- handlers(java, class, handler),
            do: {a, m}
          )

    on_methods ++ on_class
  end

  defp find(java, annotations, type, container) do
    repeated =
      for c <- Java.find(java, annotations, container),
          %{"type" => ^type} = a <- Java.values(c, "value"),
          do: a

    Java.find(java, annotations, type) ++ repeated
  end

  @send_to "org.springframework.messaging.handler.annotation.SendTo"
  @templates [
    "org.springframework.kafka.core.KafkaTemplate",
    "org.springframework.kafka.core.KafkaOperations",
    "org.springframework.kafka.requestreply.ReplyingKafkaTemplate"
  ]
  @kafka_sends for t <- @templates,
                   name <- ["send", "sendDefault", "sendAndReceive"],
                   do: {t, name}
  @rabbit_sends for t <- [
                      "org.springframework.amqp.rabbit.core.RabbitTemplate",
                      "org.springframework.amqp.rabbit.core.RabbitOperations",
                      "org.springframework.amqp.core.AmqpTemplate"
                    ],
                    name <- ["convertAndSend", "send"],
                    do: {t, name}
  @markers [
    "org/springframework/kafka/core/Kafka",
    "org/springframework/kafka/requestreply/",
    "org/springframework/amqp/"
  ]

  @string "Ljava/lang/String;"

  @typedoc """
  A sender: messaging system, channel name as written (a `${…}`
  placeholder for the default topic) or `:unresolved`, the method that
  decides it, whether it was found by a heuristic, the source line of its
  call (`nil` where the framework sends, or where the line is not known),
  the `phase` of the method after which the framework sends, if it does,
  whether it only may send (`possible`),
  and as `sent` the id of a method that sends it on this template, and the
  place there.
  """
  @type sender :: %{
          system: String.t(),
          channel: String.t() | :unresolved,
          method: SdmapSdk.Element.t(),
          heuristic: boolean(),
          possible: boolean(),
          at: SdmapJavaFlow.Texts.place(),
          phase: String.t() | nil,
          sent: {String.t(), pos_integer() | nil} | nil
        }

  @doc """
  The Kafka and RabbitMQ senders among `classes` and `listeners`, sorted;
  `default` gives the default topic of the template that a class calls, by the
  receiver of the call, or nil.
  """
  @spec senders(
          Java.t(),
          [SdmapSdk.Element.t()],
          [listener()],
          CodeValues.context(),
          (SdmapSdk.Element.t(), term() -> String.t() | nil)
        ) :: [sender()]
  def senders(java, classes, listeners, context, default) do
    replies =
      for {"kafka", _channel, method} <- listeners,
          a <- Java.find(java, Java.annotations(method), @send_to),
          topic <- Java.values(a, "value"),
          is_binary(topic) and topic != "",
          do: %{
            system: "kafka",
            channel: topic,
            method: method,
            heuristic: false,
            possible: false,
            at: {nil, nil},
            phase: "after_returning",
            sent: nil
          }

    failed =
      for {_class, method, topic} <- dead_letters(listeners, java), do: failed(method, topic)

    sends =
      for class <- classes,
          {:ok, bytes} <- [context.read.(class)],
          :binary.match(bytes, @markers) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @kafka_sends ++ @rabbit_sends)],
          send <- sends(java, class, parsed, context),
          do: send

    by_id = Map.new(classes, &{&1.id, &1})
    # Sends of a kind are made on the same template, so one stands for them.
    sent =
      for {kind, {method, at, _}} <- Enum.reverse(sends), into: %{}, do: {kind, {method.id, at}}

    read = fn
      {"kafka", class, _guess, receiver}, [] ->
        topic = default.(by_id[class], receiver) || "${spring.kafka.template.default-topic}"
        [{"kafka", topic, false}]

      {system, class, guess?, _receiver}, value ->
        {channel, guess?} = channel_text(java, by_id[class], context, value, guess?)
        [{system, channel, guess?}]
    end

    calls =
      for {kind, place, at, {system, channel, heuristic}} <-
            CodeValues.placed(context, sends, read),
          do: %{
            system: system,
            channel: channel,
            method: place,
            heuristic: heuristic,
            possible: false,
            at: at,
            phase: nil,
            sent: sent[kind]
          }

    (replies ++ failed ++ calls)
    |> Enum.uniq()
    |> Enum.sort_by(
      &{&1.system, &1.channel, &1.method.key, &1.heuristic, elem(&1.at, 0) || 0, &1.sent}
    )
  end

  @doc "A listener that sends a record to a Kafka topic (or `:unresolved`) when it fails."
  @spec failed(SdmapSdk.Element.t(), String.t() | :unresolved) :: sender()
  def failed(method, topic) do
    %{
      system: "kafka",
      channel: topic,
      method: method,
      heuristic: false,
      possible: true,
      at: {nil, nil},
      phase: "after_throwing",
      sent: nil
    }
  end

  # The sends of a class, by system, class, whether it is a heuristic, and template.
  defp sends(java, class, parsed, context) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        site <- CodeValues.followed(context, element, m).addresses,
        {system, value, heuristic} <- channel(site),
        kind = {system, class.id, heuristic, Map.get(site, :receiver)},
        do: {kind, {element, Java.call_place(element, site), value}}
  end

  # The system and the value that names the channel of a send, and whether
  # that is a heuristic.
  defp channel(%{call: {owner, "sendDefault", _}}) when owner in @templates,
    do: [{"kafka", [], false}]

  # A topic, or a record or message, which stands for its topic.
  defp channel(%{call: {owner, _, _}, arguments: [topic | _]}) when owner in @templates,
    do: [{"kafka", topic, false}]

  # Through the default exchange (""), the routing key names the queue:
  # surely when the call names that exchange; as a guess when it uses
  # the template's exchange, which is the default one unless configured.
  # A send to another exchange reaches queues only through its bindings,
  # which are not read.
  defp channel(%{call: {_, _, "(Ljava/lang/String;Ljava/lang/String;" <> _}} = site) do
    case site.arguments do
      [[{:text, ""}], queue | _] -> [{"rabbitmq", queue, false}]
      _ -> []
    end
  end

  defp channel(%{call: {_, _, "(Ljava/lang/String;" <> _}, arguments: [queue | _]}),
    do: [{"rabbitmq", queue, true}]

  defp channel(%{call: {_, "convertAndSend", "(Ljava/lang/Object;)V"}}),
    do: [{"rabbitmq", [{:text, "${spring.rabbitmq.template.routing-key}"}], true}]

  defp channel(_site), do: []

  defp channel_text(java, class, context, value, guess?) do
    text = Addresses.render(value, &CodeValues.field_text(context, &1))

    cond do
      String.replace(text, ~r{\{\}|[/.:_-]}, "") != "" ->
        {text, guess?}

      match?([{:field, {owner, _, @string}}] when owner == class.key, value) ->
        {only_value(java, class), true}

      true ->
        {:unresolved, guess?}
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
