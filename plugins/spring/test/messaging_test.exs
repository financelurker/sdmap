# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.MessagingTest do
  use ExUnit.Case, async: true

  alias SdmSdk.Analyzer.{Input, SnapshotSource}
  alias SdmSdk.Element
  alias SdmSpring.Analyzer

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp artifact do
    Element.new("artifact", "app", "artifact",
      attributes: %{"layout" => "plain", "sha256" => String.duplicate("a", 64)}
    )
  end

  defp class(package, name, attrs) do
    Element.new("class", "app", "org.example." <> name,
      parent: package.id,
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attrs)
    )
  end

  defp method(owner, sig, annotations) do
    Element.new("method", "app", owner.key <> "#" <> sig,
      parent: owner.id,
      attributes: %{"access" => ["public"], "annotations" => annotations}
    )
  end

  defp analyze(elements) do
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", [{~c"x.txt", "x"}], [:memory])

    input = %Input{
      sources: [
        %SnapshotSource{
          id: "app",
          type: "jar",
          mode: :frozen,
          items: [%{key: "artifact", sha256: "", size: 0, origin: "x", revision: "r"}]
        }
      ],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: %{}
    }

    {:ok, c} = Analyzer.analyze(input)
    {c, Map.new(elements ++ c.elements, &{&1.id, &1.key})}
  end

  defp links(c, n, type), do: for(l <- c.links, l.type == type, do: {n[l.from], n[l.to]})

  defp roles(c, n) do
    for e <- c.enrichments, r = get_in(e.attributes, ["spring", "roles"]), into: %{} do
      {n[e.element], r}
    end
  end

  test "finds the channels of Kafka, RabbitMQ and JMS listeners" do
    a = artifact()
    p = Element.new("package", "app", "org.example", parent: a.id)
    kafka = "org.springframework.kafka.annotation."
    jms = "org.springframework.jms.annotation."
    rabbit = "org.springframework.amqp.rabbit.annotation."

    listeners =
      class(p, "OrderListeners", %{
        "annotations" => [annotation("org.springframework.stereotype.Component")]
      })

    handlers =
      class(p, "AuditHandlers", %{
        "annotations" => [annotation(rabbit <> "RabbitListener", %{"queues" => ["audit"]})]
      })

    elements = [
      a,
      p,
      listeners,
      handlers,
      method(listeners, "created(Ljava/lang/String;)V", [
        annotation(kafka <> "KafkaListener", %{
          "topics" => ["orders", "${topics.returns}"],
          "groupId" => "billing"
        })
      ]),
      method(listeners, "pattern(Ljava/lang/String;)V", [
        annotation(kafka <> "KafkaListener", %{"topicPattern" => "orders.*"})
      ]),
      method(listeners, "shipped(Ljava/lang/String;)V", [
        annotation(jms <> "JmsListeners", %{
          "value" => [
            annotation(jms <> "JmsListener", %{"destination" => "shipments"}),
            annotation(jms <> "JmsListener", %{"destination" => "shipments.dlq"})
          ]
        })
      ]),
      method(handlers, "audit(Ljava/lang/String;)V", [annotation(rabbit <> "RabbitHandler")]),
      method(handlers, "helper()V", [])
    ]

    {c, n} = analyze(elements)

    channels =
      for e <- c.elements, e.type == "message_channel", do: {e.key, e.attributes, e.layers}

    assert channels == [
             {"jms shipments", %{"system" => "jms", "name" => "shipments"}, ["messaging"]},
             {"jms shipments.dlq", %{"system" => "jms", "name" => "shipments.dlq"},
              ["messaging"]},
             {"kafka ${topics.returns}", %{"system" => "kafka", "name" => "${topics.returns}"},
              ["messaging"]},
             {"kafka orders", %{"system" => "kafka", "name" => "orders"}, ["messaging"]},
             {"rabbitmq audit", %{"system" => "rabbitmq", "name" => "audit"}, ["messaging"]}
           ]

    assert Enum.sort(links(c, n, "listens")) == [
             {"org.example.AuditHandlers#audit(Ljava/lang/String;)V", "rabbitmq audit"},
             {"org.example.OrderListeners#created(Ljava/lang/String;)V",
              "kafka ${topics.returns}"},
             {"org.example.OrderListeners#created(Ljava/lang/String;)V", "kafka orders"},
             {"org.example.OrderListeners#shipped(Ljava/lang/String;)V", "jms shipments"},
             {"org.example.OrderListeners#shipped(Ljava/lang/String;)V", "jms shipments.dlq"}
           ]

    assert roles(c, n)["org.example.OrderListeners#created(Ljava/lang/String;)V"] == ["listener"]
    refute Map.has_key?(roles(c, n), "org.example.AuditHandlers#helper()V")
  end

  test "finds the remote endpoints that Feign clients request" do
    a = artifact()
    p = Element.new("package", "app", "org.example", parent: a.id)
    web = "org.springframework.web.bind.annotation."

    api =
      class(p, "StockApi", %{
        "kind" => "interface",
        "annotations" => [annotation(web <> "RequestMapping", %{"value" => ["/stock"]})]
      })

    client =
      class(p, "StockClient", %{
        "kind" => "interface",
        "interfaces" => ["org.example.StockApi"],
        "annotations" => [
          annotation("org.springframework.cloud.openfeign.FeignClient", %{
            "name" => "inventory",
            "path" => "/v1"
          })
        ]
      })

    elements = [
      a,
      p,
      api,
      client,
      method(api, "get(J)I", [annotation(web <> "GetMapping", %{"value" => ["/{id}"]})]),
      method(client, "reserve(J)V", [
        annotation(web <> "PostMapping", %{"value" => ["/{id}/reserve"]})
      ]),
      method(client, "plain()V", [])
    ]

    {c, n} = analyze(elements)

    remotes = for e <- c.elements, e.type == "remote_endpoint", do: {e.key, e.attributes}

    assert remotes == [
             {"inventory GET /v1/stock/{id}",
              %{"service" => "inventory", "http_method" => "GET", "path" => "/v1/stock/{id}"}},
             {"inventory POST /v1/stock/{id}/reserve",
              %{
                "service" => "inventory",
                "http_method" => "POST",
                "path" => "/v1/stock/{id}/reserve"
              }}
           ]

    assert Enum.sort(links(c, n, "requests")) == [
             {"org.example.StockApi#get(J)I", "inventory GET /v1/stock/{id}"},
             {"org.example.StockClient#reserve(J)V", "inventory POST /v1/stock/{id}/reserve"}
           ]

    assert roles(c, n)["org.example.StockClient#reserve(J)V"] == ["client"]
    assert for(e <- c.elements, e.type == "http_endpoint", do: e) == []
  end
end
