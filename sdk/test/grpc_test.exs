# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.GrpcTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Grpc, Link}

  doctest SdmapSdk.Grpc

  # An artifact with class p.Greeter (methods sayHello, chat, helper), a
  # gRPC operation for each of the first two, and their exposes links.
  defp example do
    artifact = Element.new("artifact", "s", "app")
    class = Element.new("unit", "s", "p.Greeter", name: "Greeter", parent: artifact.id)
    say = Element.new("function", "s", "p.Greeter#sayHello()V", parent: class.id)
    chat = Element.new("function", "s", "p.Greeter#chat()V", parent: class.id)
    helper = Element.new("function", "s", "p.Greeter#helper()V", parent: class.id)

    op = fn address ->
      Element.new("operation", "s", "grpc - " <> address,
        attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}
      )
    end

    say_op = op.("g.Greeter/SayHello")
    chat_op = op.("g.Greeter/Chat")
    links = [Link.new("exposes", say.id, say_op.id), Link.new("exposes", chat.id, chat_op.id)]
    elements = [artifact, class, say, chat, helper, say_op, chat_op]

    %{
      artifact: artifact,
      by_id: Map.new(elements, &{&1.id, &1}),
      links: links,
      methods: [say, chat],
      class: class
    }
  end

  test "a class is represented by the first component that does so, else by itself" do
    [class, other] = for k <- ["p.Auth", "p.Other"], do: Element.new("unit", "app", k)
    [bean, second] = for k <- ["auth", "again"], do: Element.new("component", "app", k)
    by_id = Map.new([class, other, bean, second], &{&1.id, &1})

    links =
      for {type, from} <- [
            {"represents", other},
            {"calls", second},
            {"represents", bean},
            {"represents", second}
          ],
          do: SdmapSdk.Link.new(type, from.id, class.id)

    represented = Grpc.representatives(by_id, links)
    assert Grpc.representative(class, represented) == bean
    assert Grpc.representative(other, represented) == other
  end

  test "one service component per class, representing the class" do
    e = example()
    {[service], represents} = Grpc.services(e.artifact, e.links, e.by_id, [])

    assert service.key == "grpc p.Greeter"
    assert service.name == "Greeter"
    assert service.parent == e.artifact.id
    assert service.layers == ["grpc"]

    assert service.attributes == %{
             "framework" => "grpc",
             "shown_in" => "gRPC",
             "stereotypes" => ["grpc_service"],
             "grpc" => %{"services" => ["g.Greeter"]}
           }

    assert represents == [Link.new("represents", service.id, e.class.id)]
  end

  test "a service component represents the bean of its class, if there is one" do
    e = example()
    bean = Element.new("component", "s", "p.Greeter", parent: e.artifact.id)
    by_id = Map.put(e.by_id, bean.id, bean)
    bean_link = Link.new("represents", bean.id, e.class.id)

    {[service], represents} = Grpc.services(e.artifact, e.links, by_id, [bean_link])

    assert represents == [Link.new("represents", service.id, bean.id)]
  end

  test "an existing component is not created again, nothing is represented twice" do
    e = example()
    {[service], [link]} = Grpc.services(e.artifact, e.links, e.by_id, [])

    assert Grpc.services(e.artifact, e.links, Map.put(e.by_id, service.id, service), [link]) ==
             {[], []}
  end

  test "links to other technologies are left alone" do
    e = example()

    http =
      Element.new("operation", "s", "http - GET /",
        attributes: %{"contract" => %{"technology" => "http", "address" => "GET /"}}
      )

    [say | _] = e.methods
    by_id = Map.put(e.by_id, http.id, http)

    assert Grpc.services(e.artifact, [Link.new("exposes", say.id, http.id)], by_id, []) ==
             {[], []}
  end

  test "an interceptor's interceptCall runs where the map holds it, else its component" do
    artifact = Element.new("artifact", "s", "app")

    call =
      Element.new(
        "function",
        "s",
        "p.Auth#interceptCall(Lio/grpc/ServerCall;Lio/grpc/Metadata;" <>
          "Lio/grpc/ServerCallHandler;)Lio/grpc/ServerCall$Listener;"
      )

    by_id = %{call.id => call}
    assert Grpc.intercept_call(artifact, "p.Auth", by_id) == call.id
    assert Grpc.intercept_call(artifact, "p.Other", by_id) == nil

    service = Grpc.service_key("p.Greeter")
    from_code = Grpc.intercepts(artifact, "x", "p.Auth", service, from: call.id, global: true)
    assert from_code.from == call.id

    assert from_code.attributes == %{
             "stage" => "transport",
             "mechanism" => "pipeline",
             "phase" => "around",
             "binding" => "global",
             "global" => true
           }

    named = Grpc.intercepts(artifact, "x", "p.Other", service, order: 2)
    assert named.from == SdmapSpec.Id.element_id("component", "s", "x interceptor p.Other")
    assert named.attributes["binding"] == "registration"
    assert named.attributes["order"] == 2
    refute Map.has_key?(named.attributes, "global")
  end
end
