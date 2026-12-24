# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReachTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  # A gRPC operation called by a client, served by a handler in another
  # artifact (same contract id), and a second operation joined by
  # `matches`, served by another handler.
  defp map do
    id = Contract.id("operation", "grpc", "shop", "shop.v1.Pricing/GetQuote")
    other = Contract.id("operation", "grpc", "shop", "shop.v1.Pricing/Quote")
    call = contract("client", id)
    served = contract("server", id)
    joined = contract("legacy", other)
    handler = Element.new("function", "server", "PricingEndpoint#getQuote(Basket,StreamObserver)")
    legacy = Element.new("function", "legacy", "LegacyPricing#quote(Basket,StreamObserver)")

    links = [
      Link.new("exposes", handler.id, served.id),
      Link.new("exposes", legacy.id, joined.id),
      Link.new("matches", served.id, joined.id),
      # A contract that offers another is not code.
      Link.new("exposes", joined.id, served.id)
    ]

    {[call, served, joined, handler, legacy], links, call, handler, legacy}
  end

  defp contract(source, id) do
    Element.new("operation", source, id,
      attributes: %{
        "contract" => %{
          "id" => id,
          "technology" => "grpc",
          "namespace" => "shop",
          "address" => "shop.v1.Pricing/GetQuote"
        }
      }
    )
  end

  test "offerers are the handlers of the contract, then those only possible through matches" do
    {elements, links, call, handler, legacy} = map()

    assert [{%Link{type: "exposes"}, ^handler, false}, {_, ^legacy, true}] =
             SdmapReach.offerers(call, SdmapReach.access(elements, links))
  end

  test "a contract without offering code has no offerers" do
    {elements, _links, call, _handler, _legacy} = map()
    assert SdmapReach.offerers(call, SdmapReach.access(elements, [])) == []
  end

  test "access/2 reads the same contracts and matches as an index would" do
    {elements, links, call, _handler, _legacy} = map()
    access = SdmapReach.access(elements, links)
    {false, contracts} = SdmapReach.from(call, access)
    assert length(contracts) == 3
    assert contracts == Enum.sort_by(contracts, & &1.id)
  end

  property "offerers do not depend on the order of elements and links" do
    {elements, links, call, _handler, _legacy} = map()
    expected = SdmapReach.offerers(call, SdmapReach.access(elements, links))

    check all(seed <- StreamData.positive_integer()) do
      :rand.seed(:exsss, {seed, seed, seed})
      access = SdmapReach.access(Enum.shuffle(elements), Enum.shuffle(links))
      assert SdmapReach.offerers(call, access) == expected
    end
  end

  test "a call of a gRPC stub method makes the request of its address" do
    address = "shop.v1.Pricing/GetQuote"
    key = "com.g.PricingStub#getQuote(Lshop/Basket;)Lshop/Quote;"

    stub =
      Element.new("function", "s", key,
        attributes: %{"grpc" => %{"role" => "stub", "address" => address}}
      )

    plain = Element.new("function", "s", "com.x.A#run()V")

    requesting =
      Element.new("function", "s", "com.x.B#run()V",
        attributes: %{
          "grpc" => %{"requests" => [%{"stub" => "com.g.PricingStub", "address" => address}]}
        }
      )

    # By the enrichment of the stub method, or by the caller's requests.
    assert SdmapReach.stub_address(plain, key, stub) == {"grpc", address}
    assert SdmapReach.stub_address(requesting, key, nil) == {"grpc", address}
    assert SdmapReach.stub_address(requesting, "com.g.PricingStub#reserve()V", nil) == nil
    assert SdmapReach.stub_address(plain, key, nil) == nil
  end
end
