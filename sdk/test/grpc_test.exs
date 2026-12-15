# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.GrpcTest do
  use ExUnit.Case, async: true

  alias SdmSdk.{Element, Grpc, Link}

  doctest SdmSdk.Grpc

  # An artifact with class p.Greeter (methods sayHello, chat, helper), a
  # gRPC operation for each of the first two, and their exposes links.
  defp example do
    artifact = Element.new("artifact", "s", "app")
    class = Element.new("class", "s", "p.Greeter", name: "Greeter", parent: artifact.id)
    say = Element.new("method", "s", "p.Greeter#sayHello()V", parent: class.id)
    chat = Element.new("method", "s", "p.Greeter#chat()V", parent: class.id)
    helper = Element.new("method", "s", "p.Greeter#helper()V", parent: class.id)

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
      methods: [say, chat]
    }
  end

  test "one service component per class, representing its exposing methods" do
    e = example()
    {[service], represents} = Grpc.services(e.artifact, e.links, e.by_id, [])

    assert service.key == "grpc p.Greeter"
    assert service.name == "Greeter"
    assert service.parent == e.artifact.id
    assert service.layers == ["grpc"]

    assert service.attributes == %{
             "framework" => "grpc",
             "stereotypes" => ["grpc_service"],
             "grpc" => %{"services" => ["g.Greeter"]}
           }

    assert Enum.sort(Enum.map(represents, & &1.to)) == Enum.sort(Enum.map(e.methods, & &1.id))
    assert Enum.all?(represents, &(&1.type == "represents" and &1.from == service.id))
  end

  test "an existing component is not created again, a represented method not represented twice" do
    e = example()
    {[service], _} = Grpc.services(e.artifact, e.links, e.by_id, [])
    [say | _] = e.methods
    earlier = Link.new("represents", "other", say.id)

    {elements, represents} =
      Grpc.services(e.artifact, e.links, Map.put(e.by_id, service.id, service), [earlier])

    assert elements == []
    refute Enum.any?(represents, &(&1.to == say.id))
    assert length(represents) == 1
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
end
