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

  test "listeners stand in the order that the map gives them, those without one behind" do
    event = Element.new("channel", "app", "event E", name: "E")
    on = for name <- ~w(a b c), do: Element.new("function", "app", name)

    links =
      for {m, order} <- Enum.zip(on, [%{}, %{"precedence" => 2}, %{"precedence" => -1}]),
          do: Link.new("listens", m.id, event.id, order)

    found = SdmapReach.offerers(event, SdmapReach.access([event | on], links))
    assert for({_, m, _} <- found, do: m.key) == ~w(c b a)
  end

  test "a write is deferred only where its link says so" do
    write = &Link.new("writes", "a", "b", &1)

    assert SdmapReach.deferred(write.(%{"deferred" => "transaction"})) ==
             "at the end of the transaction"

    assert SdmapReach.deferred(write.(%{})) == nil
  end

  test "only what the called method itself writes may not be stored in a transaction that only reads" do
    [call, write] = for type <- ~w(calls writes), do: Link.new(type, "a", "b", %{})
    marked = put_in(call.attributes["persists"], "possible")

    assert SdmapReach.runs(call) == :always
    assert SdmapReach.runs(marked) == :always
    home = SdmapReach.called(marked, "app")
    assert SdmapReach.application(home) == "app"

    [table, file] =
      for technology <- ~w(sql file),
          do:
            Element.new("dataset", "s", "t",
              attributes: %{"contract" => %{"technology" => technology}}
            )

    assert [^write] = SdmapReach.own([write], home, &{&1, file})
    assert [own] = SdmapReach.own([write], home, &{&1, table})
    assert SdmapReach.runs(own) == :possible
    assert SdmapReach.stored(own) == "in a transaction that only reads or may be rolled back"

    assert [^write] = SdmapReach.own([write], SdmapReach.called(call, home), &{&1, table})
    assert SdmapReach.stored(write) == nil
  end

  test "what offers a contract is possible with heuristic, runs or a condition" do
    {elements, links, call, handler, _legacy} = map()

    offered = fn type, attributes ->
      links =
        for l <- links do
          if l.from == handler.id,
            do: Link.new(type, l.from, l.to, attributes),
            else: l
        end

      found = SdmapReach.offerers(call, SdmapReach.access(elements, links))
      for {l, ^handler, possible} <- found, do: {possible, SdmapReach.unsure?(l)}
    end

    assert offered.("listens", %{"heuristic" => true}) == [{true, true}]
    assert offered.("listens", %{"condition" => "#event.id > 0"}) == [{true, true}]
    assert offered.("listens", %{"runs" => "possible"}) == [{true, true}]
    assert offered.("listens", %{"synchronous" => true}) == [{false, false}]
    assert offered.("exposes", %{"heuristic" => true}) == [{true, true}]
    assert offered.("exposes", %{}) == [{false, false}]
  end

  test "a contract without offering code has no offerers" do
    {elements, _links, call, _handler, _legacy} = map()
    assert SdmapReach.offerers(call, SdmapReach.access(elements, [])) == []
  end

  test "where no code receives it, a message has no listener and a request no provider" do
    said = &SdmapReach.Words.unserved/2
    assert said.("publishes", false) == "no listener in the map"
    assert said.("requests", true) == "possibly no provider in the map"

    assert SdmapReach.Words.unserved("publishes", false, "among the maps") ==
             "no listener among the maps"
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

  # A library that two applications contain calls its own code and
  # requests the operation of the application it runs in (rule 9).
  defp shared do
    [mine, theirs] =
      for s <- ~w(lab worker), do: contract(s, Contract.id("operation", "grpc", s, "a"))

    other = Element.new("function", "lib", "Lib#other()")

    steps = [
      {Link.new("calls", "lib", other.id), other},
      {Link.new("requests", "lib", mine.id), mine},
      {Link.new("requests", "lib", theirs.id), theirs}
    ]

    {steps, mine, theirs}
  end

  test "the applications that share code each have a contract of their own for one use" do
    {steps, mine, theirs} = shared()
    links = Enum.map(steps, &elem(&1, 0))
    element = fn id -> Enum.find([mine, theirs], &(&1.id == id)) end

    assert SdmapReach.homes(Enum.reverse(links), element) == ["lab", "worker"]
    assert SdmapReach.homes(Enum.take(links, 2), element) == []
    assert SdmapReach.home(mine, ["lab", "worker"]) == "lab"
    assert SdmapReach.home(mine, []) == nil
  end

  test "a chain in an application follows shared code to the contract of that application" do
    {[call, own, other] = steps, mine, _theirs} = shared()

    assert SdmapReach.own(steps, "lab", & &1) == [call, own]
    assert SdmapReach.own(steps, "worker", & &1) == [call, other]
    # In no application, or in one without a contract of its own: to all.
    assert SdmapReach.own(steps, nil, & &1) == steps
    assert SdmapReach.own(steps, "third", & &1) == steps
    assert SdmapReach.others(SdmapReach.uses(steps)["lib"], mine) == ["worker"]
    assert SdmapReach.others(SdmapReach.uses([call, own])["lib"], mine) == []
  end

  test "behind a contract a chain is in the application of the contract" do
    {_steps, mine, _theirs} = shared()
    element = fn id -> if id == mine.id, do: mine end
    homes = ["lab", "worker"]
    offer = Link.new("exposes", "m", mine.id)

    assert SdmapReach.behind(offer, nil, element, homes) == "lab"
    assert SdmapReach.behind(%{offer | type: "intercepts"}, "worker", element, homes) == "worker"
    assert SdmapReach.behind(offer, "lab", element, []) == nil
  end
end
