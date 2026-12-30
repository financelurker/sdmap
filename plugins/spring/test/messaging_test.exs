# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.MessagingTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Element
  alias SdmapSpring.Analyzer

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp artifact do
    Element.new("artifact", "app", "artifact",
      attributes: %{"layout" => "plain", "sha256" => String.duplicate("a", 64)}
    )
  end

  defp class(package, name, attrs) do
    Element.new("unit", "app", "org.example." <> name,
      parent: package.id,
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attrs)
    )
  end

  defp method(owner, sig, annotations) do
    Element.new("function", "app", owner.key <> "#" <> sig,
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
    {c, Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})}
  end

  defp links(c, n, type), do: for(l <- c.links, l.type == type, do: {n[l.from], n[l.to]})

  defp roles(c, n) do
    for e <- c.enrichments, r = get_in(e.attributes, ["spring", "roles"]), into: %{} do
      {n[e.element], r}
    end
  end

  test "a listener on a class gives a message to one of several handlers" do
    kafka = "org.springframework.kafka.annotation."
    rabbit = "org.springframework.amqp.rabbit.annotation."

    listener = fn package, name, queue, handlers ->
      class =
        class(package, name, %{
          "annotations" => [
            annotation(rabbit <> "RabbitListener", %{"queues" => [queue]}),
            annotation(kafka <> "KafkaListener", %{"topics" => [queue]})
          ]
        })

      [class | for({sig, annotations} <- handlers, do: method(class, sig, annotations))]
    end

    on_kafka = annotation(kafka <> "KafkaHandler")
    on_rabbit = annotation(rabbit <> "RabbitHandler")

    a = artifact()
    p = Element.new("namespace", "app", "org.example", parent: a.id)

    own = annotation(kafka <> "KafkaListener", %{"topics" => ["own"]})

    {c, n} =
      analyze(
        [a, p] ++
          listener.(p, "Several", "several", [
            {"text(Ljava/lang/String;)V", [on_kafka]},
            {"other(Ljava/lang/Object;)V", [on_kafka]},
            {"alone(Ljava/lang/Object;)V", [on_rabbit]}
          ]) ++
          listener.(p, "Own", "class", [
            {"text(Ljava/lang/String;)V", [on_kafka]},
            {"both(Ljava/lang/Object;)V", [on_kafka, own]}
          ])
      )

    listens =
      for %{type: "listens"} = l <- c.links,
          do: {n[l.from] |> String.split(".") |> List.last(), n[l.to], l.attributes["runs"]}

    assert Enum.sort(listens) == [
             {"Own#both(Ljava/lang/Object;)V", "class", "possible"},
             {"Own#both(Ljava/lang/Object;)V", "own", nil},
             {"Own#text(Ljava/lang/String;)V", "class", "possible"},
             {"Several#alone(Ljava/lang/Object;)V", "several", nil},
             {"Several#other(Ljava/lang/Object;)V", "several", "possible"},
             {"Several#text(Ljava/lang/String;)V", "several", "possible"}
           ]
  end

  test "finds the channels a listener assigns or declares itself" do
    a = artifact()
    p = Element.new("namespace", "app", "org.example", parent: a.id)
    kafka = "org.springframework.kafka.annotation."
    rabbit = "org.springframework.amqp.rabbit.annotation."
    queue = &annotation(rabbit <> "Queue", &1)
    listeners = class(p, "Listeners", %{})
    on = fn sig, type, values -> method(listeners, sig, [annotation(type, values)]) end

    {c, n} =
      analyze([
        a,
        p,
        listeners,
        on.("partitions()V", kafka <> "KafkaListener", %{
          "topicPartitions" => [
            annotation(kafka <> "TopicPartition", %{"topic" => "orders", "partitions" => ["0"]}),
            annotation(kafka <> "TopicPartition", %{"topic" => "returns"})
          ]
        }),
        on.("pattern()V", kafka <> "KafkaListener", %{"topicPattern" => "ord.+|bills"}),
        on.("unread()V", kafka <> "KafkaListener", %{"topicPattern" => "orders-[0-9]+"}),
        on.("declared()V", rabbit <> "RabbitListener", %{
          "queuesToDeclare" => [queue.(%{"value" => "audit"}), queue.(%{"name" => "mail"})]
        }),
        on.("repeated()V", rabbit <> "RabbitListeners", %{
          "value" => [
            annotation(rabbit <> "RabbitListener", %{"queues" => ["a"]}),
            annotation(rabbit <> "RabbitListener", %{"queues" => ["b"]})
          ]
        }),
        on.("bound()V", rabbit <> "RabbitListener", %{
          "bindings" => [
            annotation(rabbit <> "QueueBinding", %{
              "value" => queue.(%{"value" => "bills"}),
              "exchange" => annotation(rabbit <> "Exchange", %{"value" => "shop"}),
              "key" => ["bill.#"]
            }),
            annotation(rabbit <> "QueueBinding", %{
              "value" => queue.(%{}),
              "exchange" => annotation(rabbit <> "Exchange", %{"value" => "news"})
            })
          ]
        })
      ])

    assert Enum.sort(links(c, n, "listens")) ==
             for(
               {m, channel} <- [
                 {"bound", "bills"},
                 {"declared", "audit"},
                 {"declared", "mail"},
                 {"partitions", "orders"},
                 {"partitions", "returns"},
                 {"pattern", "bills"},
                 {"pattern", "ord?*"},
                 {"repeated", "a"},
                 {"repeated", "b"}
               ],
               do: {"org.example.Listeners##{m}()V", channel}
             )

    assert Enum.sort(for d <- c.diagnostics, d.code == :unresolved_channel, do: d.message) == [
             "org.example.Listeners#bound()V: listens to a queue that the broker names, so its channel is not known",
             "org.example.Listeners#unread()V: listens to topics by a regular expression that is not read, so its channel is not known"
           ]
  end

  test "finds the channels of Kafka, RabbitMQ and JMS listeners" do
    a = artifact()
    p = Element.new("namespace", "app", "org.example", parent: a.id)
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
      for e <- c.elements,
          e.type == "channel",
          do: {e.name, Map.delete(e.attributes, "contract"), e.layers}

    assert channels == [
             {"audit", %{"amqp" => %{"queue" => "audit"}}, ["messaging"]},
             {"shipments", %{"jms" => %{"destination" => "shipments"}}, ["messaging"]},
             {"shipments.dlq", %{"jms" => %{"destination" => "shipments.dlq"}}, ["messaging"]},
             {"${topics.returns}", %{"kafka" => %{"topic" => "${topics.returns}"}},
              ["messaging"]},
             {"orders", %{"kafka" => %{"topic" => "orders"}}, ["messaging"]},
             {"orders*", %{"kafka" => %{"topic" => "orders*"}}, ["messaging"]}
           ]

    assert Enum.sort(links(c, n, "listens")) == [
             {"org.example.AuditHandlers#audit(Ljava/lang/String;)V", "audit"},
             {"org.example.OrderListeners#created(Ljava/lang/String;)V", "${topics.returns}"},
             {"org.example.OrderListeners#created(Ljava/lang/String;)V", "orders"},
             {"org.example.OrderListeners#pattern(Ljava/lang/String;)V", "orders*"},
             {"org.example.OrderListeners#shipped(Ljava/lang/String;)V", "shipments"},
             {"org.example.OrderListeners#shipped(Ljava/lang/String;)V", "shipments.dlq"}
           ]

    assert roles(c, n)["org.example.OrderListeners#created(Ljava/lang/String;)V"] == ["listener"]
    refute Map.has_key?(roles(c, n), "org.example.AuditHandlers#helper()V")
  end

  test "finds the remote endpoints that Feign clients request" do
    a = artifact()
    p = Element.new("namespace", "app", "org.example", parent: a.id)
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

    remotes = for e <- c.elements, e.type == "operation", do: {e.key, e.name, e.attributes}

    contract = &SdmapSpec.Contract.attribute("call", "http", "inventory", &1)

    assert remotes == [
             {"http inventory GET /v1/stock/{}", "GET /v1/stock/{id}",
              %{
                "contract" => contract.("GET /v1/stock/{}"),
                "http" => %{
                  "service" => "inventory",
                  "method" => "GET",
                  "path" => "/v1/stock/{id}"
                }
              }},
             {"http inventory POST /v1/stock/{}/reserve", "POST /v1/stock/{id}/reserve",
              %{
                "contract" => contract.("POST /v1/stock/{}/reserve"),
                "http" => %{
                  "service" => "inventory",
                  "method" => "POST",
                  "path" => "/v1/stock/{id}/reserve"
                }
              }}
           ]

    assert Enum.sort(links(c, n, "requests")) == [
             {"org.example.StockApi#get(J)I", "GET /v1/stock/{id}"},
             {"org.example.StockClient#reserve(J)V", "POST /v1/stock/{id}/reserve"}
           ]

    assert roles(c, n)["org.example.StockClient#reserve(J)V"] == ["client"]
    assert for(e <- c.elements, "spring" in e.layers, e.type == "operation", do: e) == []
  end
end
