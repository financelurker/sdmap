# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.HttpTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Http, Link}

  test "the namespaces of the http operations that code exposes, by source" do
    op = fn source, technology, address, namespace ->
      contract = %{"technology" => technology, "address" => address}
      contract = if namespace, do: Map.put(contract, "namespace", namespace), else: contract
      Element.new("operation", source, address, attributes: %{"contract" => contract})
    end

    exposed = [
      op.("a", "http", "GET /1", "shop"),
      op.("a", "http", "GET /2", nil),
      op.("a", "http", "GET /3", "shop"),
      op.("a", "grpc", "g.Greeter/Greet", "rpc"),
      op.("b", "http", "GET /1", "admin")
    ]

    called = op.("b", "http", "GET /9", "elsewhere")
    links = for e <- exposed, do: Link.new("exposes", "code", e.id)

    assert Http.namespaces(%{elements: [called | exposed], links: links}) ==
             %{"a" => [nil, "shop"], "b" => ["admin"]}
  end
end
