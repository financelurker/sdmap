# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.AcrossTest do
  use ExUnit.Case, async: false

  alias SdmapCore.Across
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  # A contract element of `map` and the code that leaves or reaches it.
  defp contract(map, type, technology, namespace, address, link_type) do
    concept = Contract.concept(type)
    attribute = Contract.attribute(concept, technology, namespace, address)
    id = SdmapSpec.Id.value_id([map, type, technology, namespace, address, link_type])

    element = %Element{
      id: id,
      type: type,
      key: address,
      name: address,
      source: "app",
      attributes: %{"contract" => attribute}
    }

    {element, Link.new(link_type, "code-" <> id, id)}
  end

  defp map(name, services, contracts) do
    {elements, links} = Enum.unzip(contracts)
    {name, services, Across.contracts(elements, links)}
  end

  defp onward(pairs, map, id),
    do: for(o <- Map.get(pairs, {map, id}, []), do: {o.map, o.certain, o.basis})

  test "takes the contracts of calls and messages that code leaves or reaches" do
    {orders, _, contracts} =
      map("orders", %{}, [
        contract("orders", "operation", "http", "payments", "POST /pay", "requests"),
        contract("orders", "channel", "kafka", nil, "orders", "publishes"),
        contract("orders", "dataset", "sql", "app", "orders", "writes")
      ])

    assert orders == "orders"

    assert Enum.map(contracts, &{&1.technology, &1.side}) |> Enum.sort() ==
             [{"http", :out}, {"kafka", :out}]
  end

  test "a request to a named service meets its operation for certain, by the service's own name or by services" do
    request = contract("orders", "operation", "http", "payments", "POST /pay", "requests")

    maps = [
      map("orders", %{}, [request]),
      map("payments", %{"http" => ["payments"]}, [
        contract("payments", "operation", "http", nil, "POST /pay", "exposes")
      ]),
      map("billing", %{}, [
        contract("billing", "operation", "http", "payments", "POST /pay", "exposes")
      ])
    ]

    pairs = Across.pairs(maps)
    from = elem(request, 0).id

    assert onward(pairs, "orders", from) == [
             {"billing", true, "id"},
             {"payments", true, "service"}
           ]

    assert Across.pairs(Enum.reverse(maps)) == pairs
  end

  test "an address without a name meets only possibly, and other names not at all" do
    request = contract("orders", "operation", "http", nil, "GET /items/{}", "requests")
    named = contract("orders", "operation", "http", "stock", "GET /items/{}", "requests")

    maps = [
      map("orders", %{}, [request, named]),
      map("stock", %{}, [contract("stock", "operation", "http", nil, "GET /items/{}", "exposes")]),
      map("shop", %{"http" => ["shop"]}, [
        contract("shop", "operation", "http", nil, "GET /items/*", "exposes")
      ])
    ]

    pairs = Across.pairs(maps)

    assert onward(pairs, "orders", elem(request, 0).id) == [
             {"shop", false, "namespace"},
             {"stock", false, "namespace"}
           ]

    assert onward(pairs, "orders", elem(named, 0).id) == [{"stock", false, "namespace"}]
  end

  test "a message reaches the listeners of every other map; without a cluster only possibly" do
    publish = contract("orders", "channel", "kafka", nil, "orders.created", "publishes")

    maps = [
      map("orders", %{}, [
        publish,
        contract("orders", "channel", "kafka", nil, "orders.created", "listens")
      ]),
      map("shipping", %{}, [
        contract("shipping", "channel", "kafka", nil, "orders.created", "listens")
      ]),
      map("audit", %{}, [contract("audit", "channel", "kafka", nil, "orders.*", "listens")])
    ]

    assert onward(Across.pairs(maps), "orders", elem(publish, 0).id) == [
             {"audit", false, "namespace"},
             {"shipping", false, "namespace"}
           ]
  end

  test "a gRPC call without a target meets the method in every map, possibly" do
    call = contract("orders", "operation", "grpc", nil, "shop.Billing/Charge", "requests")

    maps = [
      map("orders", %{}, [call]),
      map("billing", %{"grpc" => ["billing"]}, [
        contract("billing", "operation", "grpc", nil, "shop.Billing/Charge", "exposes")
      ]),
      map("legacy", %{}, [
        contract("legacy", "operation", "grpc", "legacy", "shop.Billing/Charge", "exposes")
      ])
    ]

    assert onward(Across.pairs(maps), "orders", elem(call, 0).id) == [
             {"billing", false, "namespace"},
             {"legacy", false, "namespace"}
           ]
  end

  test "keeps pairs under the key of their maps" do
    dir = Path.join(System.tmp_dir!(), "across-#{System.unique_integer([:positive])}")
    path = Path.join(dir, "across.bin")
    on_exit(fn -> File.rm_rf!(dir) end)

    request = contract("orders", "operation", "http", "payments", "POST /pay", "requests")
    offer = contract("payments", "operation", "http", "payments", "POST /pay", "exposes")
    pairs = Across.pairs([map("orders", %{}, [request]), map("payments", %{}, [offer])])
    key = Across.key([{"orders", "a", %{}}, {"payments", "b", %{}}])

    assert key == Across.key([{"payments", "b", %{}}, {"orders", "a", %{}}])
    assert :ok = Across.write(path, key, pairs, ["orders"])
    assert Across.read(path, key) == {:ok, pairs, Across.back(pairs), ["orders"]}
    assert Across.read(path, Across.key([{"orders", "c", %{}}])) == :miss
    assert onward(pairs, "orders", elem(request, 0).id) == [{"payments", true, "id"}]
  end

  test "back: where each offered contract is met from, with the name it leaves through" do
    request = contract("orders", "operation", "http", "payments", "POST /pay", "requests")
    offer = contract("payments", "operation", "http", "payments", "POST /pay", "exposes")
    pairs = Across.pairs([map("orders", %{}, [request]), map("payments", %{}, [offer])])
    {offered, _} = offer
    {requesting, _} = request

    assert Across.back(pairs) == %{
             {"payments", offered.id} => [
               %{
                 map: "orders",
                 id: requesting.id,
                 name: requesting.name,
                 technology: "http",
                 certain: true,
                 basis: "id"
               }
             ]
           }
  end

  # n applications in a ring: each requests an operation of the next by
  # its name, offers one under its services, publishes a message the next
  # listens to, and asks a stock by an address without a name.
  defp ring(n) do
    for i <- 1..n do
      name = "m#{i}"
      next = "m#{rem(i, n) + 1}"

      map(name, %{"http" => [name]}, [
        contract(name, "operation", "http", next, "POST /pay/{}", "requests"),
        contract(name, "operation", "http", nil, "POST /pay/{}", "exposes"),
        contract(name, "operation", "http", nil, "GET /stock/#{i}", "requests"),
        contract(name, "operation", "http", nil, "GET /stock/#{rem(i, n) + 1}", "exposes"),
        contract(name, "channel", "kafka", nil, "paid.#{i}", "publishes"),
        contract(name, "channel", "kafka", nil, "paid.#{rem(i + n - 2, n) + 1}", "listens")
      ])
    end
  end

  test "pairs and back grow linearly with the contracts of all maps" do
    {_, _, contracts} = hd(ring(3))
    request = Enum.find(contracts, &(&1.side == :out and &1.namespace == "m2"))
    assert onward(Across.pairs(ring(3)), "m1", request.id) == [{"m2", true, "service"}]

    # N = 6 contracts in each of 200 maps, 2N in 400.
    [small, large] =
      for n <- [200, 400] do
        maps = ring(n)

        SdmapTest.CallCount.total([Across, SdmapCore.Matches], fn ->
          maps |> Across.pairs() |> Across.back()
        end)
      end

    assert large <= 2.5 * small
  end
end
