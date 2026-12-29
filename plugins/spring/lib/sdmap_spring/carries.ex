# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Carries do
  @moduledoc """
  The classes that HTTP operations and message channels carry: `carries`
  links from the contract to a class of the map, as the specification
  describes them.

    * A method that `exposes` an HTTP operation, or one without code (of a
      declarative client: `@HttpExchange`, Feign) that `requests` one,
      takes the class of its body (`role: request`): the parameter with
      `@RequestBody`; in a Feign client or a JAX-RS resource, the one
      parameter without an annotation. It gives the class it returns
      (`role: response`).
    * A method that `listens` on a channel takes its message (`role:
      message`): its one parameter without an annotation, or the one with
      `@Payload`. A record or message of the framework
      (`ConsumerRecord<K, V>`, `Message<T>`) stands for its value.
    * A send of Kafka's `KafkaTemplate` or of RabbitMQ's `RabbitTemplate`
      that `publishes` gives its last argument, the class of the object
      that the code passes there for sure (see `SdmapJavaFlow.sites/4`).

  Only classes of the map count; a type parameter, `Object` or a class of
  the platform makes no link. Collections, arrays, `Flux` and streams carry
  many (`many: true`); `Optional`, futures, `Mono`, `ResponseEntity` and
  the like stand for what they hold (`SdmapJavaFlow.Classes.content/2`).
  """

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.Java

  @web "org.springframework.web.bind.annotation."
  @request_body @web <> "RequestBody"
  @payload "org.springframework.messaging.handler.annotation.Payload"
  @feign_client "org.springframework.cloud.openfeign.FeignClient"
  @jax_rs ~w(javax.ws.rs. jakarta.ws.rs.)

  # Types that stand for what they hold, of Spring and of the messaging
  # libraries.
  @holders ~w(org.springframework.http.ResponseEntity org.springframework.http.HttpEntity
              org.springframework.http.RequestEntity
              org.springframework.web.context.request.async.DeferredResult
              org.springframework.messaging.Message
              org.apache.kafka.clients.consumer.ConsumerRecord
              org.apache.kafka.clients.producer.ProducerRecord)

  # Parameters of a listener that are not its message.
  @not_messages ~w(org.springframework.kafka.support.Acknowledgment
                   org.apache.kafka.clients.consumer.Consumer
                   org.springframework.messaging.MessageHeaders
                   com.rabbitmq.client.Channel
                   org.springframework.amqp.core.Message
                   jakarta.jms.Session javax.jms.Session)

  @sends ~w(org.springframework.kafka.core.KafkaTemplate
            org.springframework.kafka.core.KafkaOperations
            org.springframework.amqp.rabbit.core.RabbitTemplate
            org.springframework.amqp.rabbit.core.RabbitOperations
            org.springframework.amqp.core.AmqpTemplate)

  @doc """
  The `carries` links of the operations and channels that `links` realize,
  one for each class with all its roles (`SdmapSpec.Carries.attributes/1`),
  with `by_id` the elements by id (the methods and the contracts) and
  `flow` the context of `SdmapJavaFlow.sites/4`, sorted.
  """
  @spec links(Java.t(), SdmapJavaFlow.context(), [Link.t()], %{String.t() => Element.t()}) ::
          [Link.t()]
  def links(java, flow, links, by_id) do
    for %Link{type: type, from: from, to: to} = link <- links,
        method = by_id[from],
        contract = by_id[to],
        match?(%Element{type: "function"}, method) and contract != nil,
        {type_name, many, role} <- carried(type, java, flow, method, contract, link),
        %Element{type: "unit"} = class <- [java.types[type_name]] do
      {{contract.id, class.id}, {role, many}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {{contract, class}, roles} ->
      Link.new("carries", contract, class, SdmapSpec.Carries.attributes(roles))
    end)
    |> Enum.sort_by(&Link.sort_key/1)
  end

  defp carried("exposes", java, _flow, method, contract, _link) do
    if technology(contract) == "http", do: body(java, method) ++ response(method), else: []
  end

  defp carried("requests", java, _flow, method, contract, _link) do
    if technology(contract) == "http" and "abstract" in (method.attributes["access"] || []),
      do: body(java, method) ++ response(method),
      else: []
  end

  # A channel of application events is named after its class already.
  defp carried("listens", java, _flow, method, %Element{type: "channel"} = channel, _link),
    do: if(technology(channel) == "spring_event", do: [], else: message(java, method))

  defp carried("publishes", _java, flow, method, %Element{type: "channel"} = channel, link),
    do: if(technology(channel) == "spring_event", do: [], else: sent(flow, method, link))

  defp carried(_type, _java, _flow, _method, _contract, _link), do: []

  defp technology(contract), do: get_in(contract.attributes, ["contract", "technology"])

  # The body of a request: the parameter with @RequestBody, or in a Feign
  # client or a JAX-RS resource the one without an annotation.
  defp body(java, method) do
    params = parameters(method)
    annotations = method.attributes["parameter_annotations"] || []
    annotated = fn i -> Enum.at(annotations, i) || [] end

    marked =
      for {type, i} <- Enum.with_index(params),
          Java.has?(java, annotated.(i), @request_body),
          do: type

    plain =
      if marked == [] and implicit_body?(java, method),
        do: for({type, i} <- Enum.with_index(params), annotated.(i) == [], do: type),
        else: []

    case marked ++ plain do
      [type] -> [content(type, "request")]
      _ -> []
    end
  end

  defp implicit_body?(java, method) do
    jax_rs? = Enum.any?(Java.annotations(method), &String.starts_with?(&1["type"], @jax_rs))
    class = java.by_id[method.parent]
    jax_rs? or (class != nil and Java.has?(java, Java.annotations(class), @feign_client))
  end

  defp response(method) do
    case method.attributes["generic_returns"] || method.attributes["returns"] do
      type when is_binary(type) and type != "void" -> [content(type, "response")]
      _ -> []
    end
  end

  # The message of a listener: the parameter with @Payload, or the one
  # without an annotation that is not something else the container gives.
  defp message(java, method) do
    params = parameters(method)
    annotations = method.attributes["parameter_annotations"] || []
    annotated = fn i -> Enum.at(annotations, i) || [] end

    marked =
      for {type, i} <- Enum.with_index(params), Java.has?(java, annotated.(i), @payload), do: type

    plain =
      for {type, i} <- Enum.with_index(params),
          annotated.(i) == [],
          elem(Classes.type_arguments(type), 0) not in @not_messages,
          do: type

    case if(marked == [], do: plain, else: marked) do
      [type] -> [content(type, "message")]
      _ -> []
    end
  end

  # What a send of a template that publishes gives, at the nodes of the
  # link: its last argument, of a class the code passes for sure.
  defp sent(flow, method, link) do
    nodes = get_in(method.attributes, ["control_flow", "nodes"]) || []

    for n <- link.attributes["nodes"] || [],
        %{"kind" => "call", "method" => key, "from" => from} = node <- [Enum.at(nodes, n)],
        is_list(from) and from != [],
        hd(String.split(key, "#")) in @sends,
        site <- SdmapJavaFlow.sites(flow, method, Map.put(node, "at", n), length(from) - 1),
        site.sure and is_binary(site.class),
        uniq: true,
        do: content(site.class, "message")
  end

  defp parameters(method) do
    erased = method.attributes["parameters"] || []
    generic = method.attributes["generic_parameters"] || []

    for {type, i} <- Enum.with_index(erased), do: Enum.at(generic, i) || type
  end

  defp content(type, role) do
    {class, many} = Classes.content(type, @holders)
    {class, many, role}
  end
end
