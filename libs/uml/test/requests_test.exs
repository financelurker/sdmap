# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.RequestsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapSdk.Link
  alias SdmapUml.Requests

  @stub "shop.api.PricingGrpc$PricingBlockingStub"
  @quote "shop.v1.Pricing/GetQuote"

  defp operation(tech, namespace, address) do
    id = SdmapSpec.Contract.id("operation", tech, namespace, address)

    element("operation", id,
      name: address,
      attributes: %{
        "contract" => %{
          "id" => id,
          "technology" => tech,
          "namespace" => namespace,
          "address" => address
        }
      }
    )
  end

  defp call(key, line), do: %{"kind" => "call", "method" => key, "line" => line}

  defp method(key, nodes, attributes \\ %{}) do
    element("function", key,
      attributes: Map.put(attributes, "control_flow", %{"nodes" => nodes, "edges" => []})
    )
  end

  defp placed(placement),
    do: Map.new(placement.calls, fn {i, ls} -> {i, Enum.map(ls, & &1.to)} end)

  test "a call of a stub method makes the requests to its address, in every namespace" do
    a = operation("grpc", "shop", @quote)
    b = operation("grpc", "shop.prod", @quote)
    other = operation("grpc", "shop", "shop.v1.Warehouse/Reserve")
    stub = element("function", @stub <> "#getQuote(Lshop/api/Basket;)Lshop/api/Quote;")
    stub = %{stub | attributes: %{"grpc" => %{"role" => "stub", "address" => @quote}}}

    m =
      method("app.Checkout#run()V", [
        call("shop.api.Basket#newBuilder()Lshop/api/Basket$Builder;", 10),
        call(stub.key, 10),
        call("app.Checkout#log()V", 11)
      ])

    links = for op <- [a, b, other], do: Link.new("requests", m.id, op.id)
    index = Requests.index([a, b, other, stub, m], links)
    placement = Requests.place(m, index)

    assert placed(placement) == %{1 => Enum.sort([a.id, b.id])}
    assert [%Link{to: to}] = placement.unplaced
    assert to == other.id
  end

  test "a stub that is no element is known from the method's gRPC requests" do
    op = operation("grpc", "shop", @quote)

    m =
      method(
        "app.Checkout#run()V",
        [call(@stub <> "#getQuote(Lshop/api/Basket;)Lshop/api/Quote;", 7)],
        %{
          "grpc" => %{"requests" => [%{"address" => @quote, "stub" => @stub}]}
        }
      )

    index = Requests.index([op, m], [Link.new("requests", m.id, op.id)])
    assert placed(Requests.place(m, index)) == %{0 => [op.id]}
  end

  test "by lines: the call outside the standard library, with its fluent chain" do
    op = operation("http", "orders", "POST /orders")
    pkg = element("namespace", "app")

    m =
      method("app.Placer#place()V", [
        Map.put(call("java.lang.String#trim()Ljava/lang/String;", 5), "standard_library", true),
        call("app.Placer#body()Ljava/lang/String;", 5),
        call("org.web.RestClient#post()Lorg/web/RestClient$Spec;", 5),
        call("org.web.RestClient$Spec#uri(Ljava/lang/String;)Lorg/web/RestClient$Spec;", 5),
        call("org.web.RestClient$Spec#retrieve()Lorg/web/RestClient$Response;", 5),
        Map.put(call("java.util.List#of()Ljava/util/List;", 5), "standard_library", true),
        call("org.web.RestClient#post()Lorg/web/RestClient$Spec;", 6)
      ])

    link = Link.new("requests", m.id, op.id, %{"lines" => [5, 6]})
    placement = Requests.place(m, Requests.index([op, m, pkg], [link]))

    assert placed(placement) == %{2 => [op.id], 6 => [op.id]}
    assert placement.joined == %{3 => 2, 4 => 2}
    assert placement.unplaced == []
  end

  test "by nodes: the calls that the link names, whatever else stands on their line" do
    a = operation("spring-events", "app", "app.Shipped")
    b = operation("http", "audit", "POST /events")
    publish = "org.events.Publisher#publishEvent(Ljava/lang/Object;)V"

    m =
      method("app.Pay#pay()V", [
        call("org.lib.Builder#builder()Lorg/lib/Builder;", 9),
        call(publish, 9),
        call(publish, 9),
        call("org.web.RestTemplate#postForObject()Ljava/lang/Object;", 12)
      ])

    links = [
      Link.new("publishes", m.id, a.id, %{"lines" => [9], "nodes" => [1, 2]}),
      Link.new("requests", m.id, b.id, %{"lines" => [9, 12]})
    ]

    placement = Requests.place(m, Requests.index([a, b, m], links))
    assert placed(placement) == %{0 => [b.id], 1 => [a.id], 2 => [a.id], 3 => [b.id]}
    assert {placement.behind, placement.joined, placement.unplaced} == {%{}, %{}, []}
  end

  test "by nodes: the fluent chain round the call joins it, on both sides" do
    op = operation("http", "orders", "POST /orders")
    spec = "org.web.RestClient$Spec#"

    m =
      method("app.Placer#place()V", [
        call("org.web.RestClient#post()Lorg/web/RestClient$Spec;", 5),
        Map.put(call("java.lang.Long#valueOf(J)Ljava/lang/Long;", 5), "standard_library", true),
        call(spec <> "uri(Ljava/lang/String;)Lorg/web/RestClient$Spec;", 5),
        call(spec <> "retrieve()Lorg/web/RestClient$Response;", 5),
        call("org.log.Log#log()V", 5),
        call(spec <> "retrieve()Lorg/web/RestClient$Response;", 6)
      ])

    link = Link.new("requests", m.id, op.id, %{"lines" => [5], "nodes" => [2]})
    placement = Requests.place(m, Requests.index([op, m], [link]))
    assert placed(placement) == %{2 => [op.id]}
    assert placement.joined == %{0 => 2, 3 => 2}
  end

  test "by nodes: a request stands behind the call of a method of the application" do
    event = operation("spring-events", "app", "app.Shipped")
    publish = element("function", "app.Outbox#publish(Ljava/lang/Object;)V")

    m =
      method("app.Pay#pay()V", [
        call("org.lib.Ids#next()Ljava/lang/String;", 9),
        call(publish.key, 9)
      ])

    link = Link.new("publishes", m.id, event.id, %{"lines" => [9], "nodes" => [1]})
    pkg = element("namespace", "app")
    placement = Requests.place(m, Requests.index([event, publish, m, pkg], [link]))
    assert placement == %{Requests.nothing() | behind: %{1 => [link]}}
  end

  test "by nodes: a request stands behind the call that runs a function, once" do
    event = operation("spring-events", "app", "app.Shipped")
    each = "java.util.List#forEach(Ljava/util/function/Consumer;)V"
    publish = "org.events.Publisher#publishEvent(Ljava/lang/Object;)V"

    m =
      method("app.Pay#pay()V", [
        Map.put(call(publish, 9), "lambda", true),
        Map.put(call(each, 9), "from", [%{"node" => 0}])
      ])

    for nodes <- [[0], [1], [0, 1]] do
      link = Link.new("publishes", m.id, event.id, %{"nodes" => nodes})
      placement = Requests.place(m, Requests.index([event, m], [link]))
      assert placement == %{Requests.nothing() | behind: %{1 => [link]}}
    end
  end

  test "two contracts on one line go to the same call; without evidence a link stays unplaced" do
    a = operation("http", "payments", "POST /charges")
    b = operation("http", "audit", "POST /events")
    c = operation("http", "feign", "GET /stock")

    m =
      method("app.Pay#pay()V", [call("org.web.RestTemplate#postForObject()Ljava/lang/Object;", 9)])

    links = [
      Link.new("requests", m.id, a.id, %{"lines" => [9]}),
      Link.new("requests", m.id, b.id, %{"lines" => [9]}),
      Link.new("requests", m.id, c.id)
    ]

    placement = Requests.place(m, Requests.index([a, b, c, m], links))
    assert placed(placement) == %{0 => Enum.sort([a.id, b.id])}
    assert Enum.map(placement.unplaced, & &1.to) == [c.id]
  end

  test "handlers are the code offering the contract, those of other namespaces only possible" do
    client = operation("grpc", "shop", @quote)
    joined = operation("grpc", "legacy", @quote)
    handler = element("function", "srv.PricingEndpoint#getQuote()V", name: "getQuote")
    other = element("function", "old.Pricing#getQuote()V", name: "getQuote")
    m = method("app.Checkout#run()V", [])
    request = Link.new("requests", m.id, client.id)

    links = [
      request,
      Link.new("exposes", handler.id, client.id),
      Link.new("exposes", other.id, joined.id),
      Link.new("matches", client.id, joined.id)
    ]

    index = Requests.index([client, joined, handler, other, m], links)
    assert Requests.handlers([request], index) == [{handler, false, []}, {other, true, []}]
    assert Requests.handlers([request], Requests.index([client, m], [request])) == []
  end

  test "what the framework sends once a method is over is at no call of it" do
    event = operation("spring-events", "app", "app.Shipped")

    m =
      method("app.Pay#pay()V", [
        call("org.lib.Ids#next()V", 9),
        %{"kind" => "return", "line" => 9}
      ])

    sent = &Link.new("publishes", m.id, event.id, Map.put(&1, "phase", "after_returning"))

    [some, all] = links = [sent.(%{"lines" => [9]}), sent.(%{})]

    failed =
      Link.new("publishes", m.id, event.id, %{"phase" => "after_throwing", "runs" => "possible"})

    assert Requests.place(m, Requests.index([event, m], [failed | links])) ==
             %{Requests.nothing() | returned: %{1 => [some]}, ended: [failed, all]}
  end

  test "what the method itself reads and writes is at its call, but not at a copy that never runs" do
    [orders, prices] = for name <- ~w(orders prices), do: element("dataset", "sql #{name}")
    update = "org.lib.Jdbc#update()V"
    nodes = [%{"kind" => "initial"}, call(update, 3), call(update, 4), call(update, 4)]
    m = method("app.Pay#pay()V", nodes)

    flow =
      Map.put(
        m.attributes["control_flow"],
        "edges",
        for({a, b} <- [{0, 1}, {1, 2}], do: %{"from" => a, "to" => b})
      )

    m = put_in(m.attributes["control_flow"], flow)

    writes = Link.new("writes", m.id, orders.id, %{"nodes" => [2, 3]})
    reads = Link.new("reads", m.id, prices.id, %{"lines" => [3]})
    index = Requests.index([orders, prices, m], [writes, reads])
    assert Requests.place(m, index).accesses == %{1 => [reads], 2 => [writes]}
  end

  property "the placement does not depend on the order of elements and links" do
    a = operation("http", "payments", "POST /charges")
    b = operation("grpc", "shop", @quote)

    m =
      method(
        "app.Pay#pay()V",
        [
          call(@stub <> "#getQuote()V", 3),
          call("org.web.RestTemplate#postForObject()Ljava/lang/Object;", 4)
        ],
        %{"grpc" => %{"requests" => [%{"address" => @quote, "stub" => @stub}]}}
      )

    elements = [a, b, m]

    links = [
      Link.new("requests", m.id, a.id, %{"lines" => [4]}),
      Link.new("requests", m.id, b.id)
    ]

    expected = Requests.place(m, Requests.index(elements, links))

    check all(seed <- StreamData.positive_integer()) do
      :rand.seed(:exsss, {seed, seed, seed})
      index = Requests.index(Enum.shuffle(elements), Enum.shuffle(links))
      assert Requests.place(m, index) == expected
    end
  end
end
