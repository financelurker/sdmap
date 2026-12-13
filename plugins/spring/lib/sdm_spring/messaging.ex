# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Messaging do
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
  (`@KafkaListeners`, `@JmsListeners`) count each. Names are taken as
  written: a `${…}` placeholder stays as text, since configuration values
  are not read. Topic patterns and queues declared through `bindings` name
  no fixed channel and are left out.
  """

  alias SdmSpring.Java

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
  @type listener :: {String.t(), String.t(), SdmSdk.Element.t()}

  @doc "The listeners among the methods of `classes`, sorted by system, channel and method."
  @spec listeners(Java.t(), [SdmSdk.Element.t()]) :: [listener()]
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
end
