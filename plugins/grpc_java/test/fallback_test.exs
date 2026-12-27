# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.FallbackTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapGrpcJava.Fallback
  alias SdmapSdk.{Analyzer.Input, Element, Link}
  alias SdmapSpec.Contract

  @quote "shop.v1.Pricing/GetQuote"
  @reserve "shop.v1.Warehouse/Reserve"

  # A method that calls two gRPC methods on stubs; a framework analyzer
  # linked the reservation in the namespace "shop".
  defp input do
    artifact = Element.new("artifact", "app", "artifact", name: "app 1.0")

    requests = [
      %{
        "address" => @quote,
        "lines" => [21],
        "nodes" => [4],
        "request" => "shop.v1.Basket",
        "response" => "shop.v1.Quote",
        "streaming" => "unary",
        "stub" => "shop.PricingGrpc$PricingBlockingStub"
      },
      %{
        "address" => @reserve,
        "lines" => [24],
        "stub" => "shop.WarehouseGrpc$WarehouseBlockingStub"
      }
    ]

    method =
      Element.new("function", "app", "shop.Refund#refund()V",
        name: "refund()",
        parent: artifact.id,
        attributes: %{"grpc" => %{"requests" => requests}}
      )

    reserve =
      Element.new("operation", "app", Contract.key("grpc", "shop", @reserve),
        name: @reserve,
        parent: artifact.id,
        attributes: %{"contract" => Contract.attribute("call", "grpc", "shop", @reserve)}
      )

    basket = Element.new("data_type", "app", SdmapSdk.Grpc.data_type_key("shop.v1.Basket"))
    plain = Element.new("function", "app", "shop.Other#run()V", name: "run()")

    %Input{
      sources: [],
      read: nil,
      options: %{},
      elements: [artifact, method, reserve, basket, plain],
      links: [Link.new("requests", method.id, reserve.id, %{"heuristic" => true})]
    }
  end

  test "a stub call that no analyzer links requests its gRPC method in the unknown namespace" do
    input = input()
    assert Fallback.applies?(input)
    {:ok, c} = Fallback.analyze(input)
    method = Enum.find(input.elements, &(&1.key == "shop.Refund#refund()V"))

    assert [op] = c.elements
    assert op.key == "grpc - " <> @quote
    assert op.attributes["contract"] == Contract.attribute("call", "grpc", nil, @quote)

    assert op.attributes["grpc"] == %{
             "service" => "shop.v1.Pricing",
             "method" => "GetQuote",
             "streaming" => "unary"
           }

    # Only the quote, which nothing linked; its messages where they are there.
    assert Enum.map(c.links, &{&1.type, &1.from, &1.to, &1.attributes}) ==
             Enum.sort_by(
               [
                 {"requests", method.id, op.id,
                  %{"heuristic" => true, "lines" => [21], "nodes" => [4]}},
                 {"carries", op.id, Enum.find(input.elements, &(&1.type == "data_type")).id,
                  %{"role" => "request"}}
               ],
               fn {type, from, to, _} -> Link.sort_key(Link.new(type, from, to)) end
             )
  end

  test "a call that does not wait for the answer says so" do
    input = input()

    elements =
      for e <- input.elements do
        case e.attributes do
          %{"grpc" => %{"requests" => [quote, other]}} ->
            requests = [Map.put(quote, "synchronous", false), other]
            %{e | attributes: %{"grpc" => %{"requests" => requests}}}

          _ ->
            e
        end
      end

    {:ok, c} = Fallback.analyze(%{input | elements: elements})
    assert [%{"synchronous" => false}] = for(%{type: "requests"} = l <- c.links, do: l.attributes)
  end

  test "nothing to do where every stub call is linked, or no method calls stubs" do
    input = input()
    {:ok, c} = Fallback.analyze(input)
    [op] = c.elements
    linked = %{input | elements: [op | input.elements], links: input.links ++ c.links}
    assert {:ok, %{elements: [], links: []}} = Fallback.analyze(linked)

    none = %{input | elements: Enum.reject(input.elements, &(&1.key == "shop.Refund#refund()V"))}
    refute Fallback.applies?(none)
    assert Fallback.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Fallback.validate_options(%{"x" => 1})
  end

  property "the result does not depend on the order of elements and links" do
    input = input()
    {:ok, expected} = Fallback.analyze(input)

    check all(elements <- StreamData.constant(input.elements) |> StreamData.map(&Enum.shuffle/1)) do
      assert Fallback.analyze(%{input | elements: elements}) == {:ok, expected}
    end
  end
end
