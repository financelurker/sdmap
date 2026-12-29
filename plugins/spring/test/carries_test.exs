# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CarriesTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Element
  alias SdmapSpring.Analyzer

  @web "org.springframework.web.bind.annotation."
  @order "org.example.Order"

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  defp class(package, name, attrs) do
    Element.new("unit", "app", "org.example." <> name,
      parent: package.id,
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attrs)
    )
  end

  defp method(owner, sig, attrs) do
    Element.new("function", "app", owner.key <> "#" <> sig,
      parent: owner.id,
      attributes: Map.merge(%{"access" => ["public"], "annotations" => []}, attrs)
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
    names = Map.new(elements ++ c.elements, &{&1.id, SdmapSpring.TestHelper.label(&1)})

    for l <- c.links, l.type == "carries", do: {names[l.from], names[l.to], l.attributes}
  end

  test "an operation carries its body and its response, in one link if both are one class, a channel its message" do
    a =
      Element.new("artifact", "app", "artifact",
        attributes: %{"layout" => "plain", "sha256" => String.duplicate("a", 64)}
      )

    p = Element.new("namespace", "app", "org.example", parent: a.id)
    order = class(p, "Order", %{})

    controller =
      class(p, "Orders", %{
        "annotations" => [
          annotation(@web <> "RestController"),
          annotation(@web <> "RequestMapping", %{"value" => ["/orders"]})
        ]
      })

    client =
      class(p, "Shipping", %{
        "kind" => "interface",
        "annotations" => [
          annotation("org.springframework.cloud.openfeign.FeignClient", %{"name" => "shipping"})
        ]
      })

    listener = class(p, "Listener", %{})

    elements = [
      a,
      p,
      order,
      controller,
      client,
      listener,
      # @PostMapping ResponseEntity<List<Order>> place(@RequestBody Order o, int n)
      method(
        controller,
        "place(Lorg/example/Order;I)Lorg/springframework/http/ResponseEntity;",
        %{
          "annotations" => [annotation(@web <> "PostMapping")],
          "parameters" => [@order, "int"],
          "parameter_annotations" => [[annotation(@web <> "RequestBody")], []],
          "returns" => "org.springframework.http.ResponseEntity",
          "generic_returns" =>
            "org.springframework.http.ResponseEntity<java.util.List<#{@order}>>"
        }
      ),
      # @GetMapping("/{id}") void check(@PathVariable long id): neither
      method(controller, "check(J)V", %{
        "annotations" => [annotation(@web <> "GetMapping", %{"value" => ["/{id}"]})],
        "parameters" => ["long"],
        "parameter_annotations" => [[annotation(@web <> "PathVariable")]],
        "returns" => "void"
      }),
      # Feign: @PostMapping("/ship") Object ship(Order o): the body without
      # an annotation, and a response of no class of the map
      method(client, "ship(Lorg/example/Order;)Ljava/lang/Object;", %{
        "access" => ["public", "abstract"],
        "annotations" => [annotation(@web <> "PostMapping", %{"value" => ["/ship"]})],
        "parameters" => [@order],
        "returns" => "java.lang.Object"
      }),
      # @KafkaListener void on(ConsumerRecord<String, Order> r, Acknowledgment ack)
      method(
        listener,
        "on(Lorg/apache/kafka/clients/consumer/ConsumerRecord;Lorg/springframework/kafka/support/Acknowledgment;)V",
        %{
          "annotations" => [
            annotation("org.springframework.kafka.annotation.KafkaListener", %{
              "topics" => ["orders"]
            })
          ],
          "parameters" => [
            "org.apache.kafka.clients.consumer.ConsumerRecord",
            "org.springframework.kafka.support.Acknowledgment"
          ],
          "generic_parameters" => [
            "org.apache.kafka.clients.consumer.ConsumerRecord<java.lang.String, #{@order}>",
            "org.springframework.kafka.support.Acknowledgment"
          ],
          "returns" => "void"
        }
      )
    ]

    assert Enum.sort(analyze(elements)) == [
             {"POST /orders", @order, %{"role" => "both", "many" => "response"}},
             {"POST /ship", @order, %{"role" => "request"}},
             {"orders", @order, %{"role" => "message"}}
           ]
  end
end
