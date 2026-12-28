# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QuerySharedCodeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  ## Two applications contain one library, which is in the map once (rule
  ## 9). `Lib.place` publishes the event `Placed` of the application it
  ## runs in, `Lib.on` hears it and writes the application's table `log`.
  ## The shop calls `Lib.place` for GET /place and writes `orders` when it
  ## hears the event; the worker writes `jobs`.

  defp contract(source, type, technology, address) do
    Element.new(type, source, Contract.key(technology, source, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, source, address)
      }
    )
  end

  defp method(source, name),
    do: Element.new("function", source, "#{name}()V", name: name)

  defp map do
    get = contract("shop", "operation", "http", "GET /place")
    [event, worker_event] = for s <- ~w(shop worker), do: contract(s, "channel", "bus", "Placed")
    [log, worker_log] = for s <- ~w(shop worker), do: contract(s, "dataset", "sql", "log")
    orders = contract("shop", "dataset", "sql", "orders")
    jobs = contract("worker", "dataset", "sql", "jobs")
    api = method("shop", "Api.place")
    place = method("lib", "Lib.place")
    on = method("lib", "Lib.on")
    shop_on = method("shop", "Shop.on")
    worker_on = method("worker", "Worker.on")

    links = [
      Link.new("exposes", api.id, get.id),
      Link.new("calls", api.id, place.id, %{"order" => 0}),
      Link.new("publishes", place.id, event.id),
      Link.new("publishes", place.id, worker_event.id),
      Link.new("listens", on.id, event.id),
      Link.new("listens", on.id, worker_event.id),
      Link.new("writes", on.id, log.id),
      Link.new("writes", on.id, worker_log.id),
      Link.new("listens", shop_on.id, event.id),
      Link.new("writes", shop_on.id, orders.id),
      Link.new("listens", worker_on.id, worker_event.id),
      Link.new("writes", worker_on.id, jobs.id)
    ]

    contracts = [get, event, worker_event, log, worker_log, orders, jobs]

    {contracts ++ [api, place, on, shop_on, worker_on], links,
     %{log: log, worker_log: worker_log}}
  end

  defp effects(elements, links, ref) do
    {:ok, r} = Query.impact(elements, links, ref, [])
    for e <- r.downstream, do: "#{e.link.type} #{e.element.source} #{e.element.name}"
  end

  defp triggers(elements, links, ref) do
    {:ok, r} = Query.impact(elements, links, ref, [])
    for t <- r.upstream.items, do: "#{t.entry.source} #{t.entry.name}"
  end

  defp chain(elements, links, ref, opts) do
    {:ok, _start, page} = Query.chain(elements, links, ref, opts)
    for s <- page.items, do: {s.depth, s.link.type, s.element.source, s.element.name, s.seen}
  end

  test "an endpoint of one application reaches only what the shared code does there" do
    {elements, links, _} = map()

    assert effects(elements, links, "GET /place") == [
             "publishes shop Placed",
             "writes shop log",
             "writes shop orders"
           ]
  end

  test "the shared code itself has its effects in every application, each behind its event" do
    {elements, links, _} = map()

    assert effects(elements, links, "Lib.place") == [
             "publishes shop Placed",
             "writes shop log",
             "writes shop orders",
             "publishes worker Placed",
             "writes worker log",
             "writes worker jobs"
           ]
  end

  test "what triggers a table of one application is not what the other application receives" do
    {elements, links, %{log: log, worker_log: worker_log}} = map()

    assert triggers(elements, links, log.id) == ["shop Placed", "shop GET /place"]
    assert triggers(elements, links, worker_log.id) == ["worker Placed"]

    assert {:ok, %{paths: [_]}} = Query.path(elements, links, "GET /place", log.id, [])
    assert {:ok, %{paths: []}} = Query.path(elements, links, "GET /place", worker_log.id, [])
  end

  test "the chain follows the shared code in the application it is in" do
    {elements, links, _} = map()

    assert chain(elements, links, "GET /place", []) == [
             {1, "exposes", "shop", "Api.place", false},
             {2, "calls", "lib", "Lib.place", false},
             {3, "publishes", "shop", "Placed", false},
             {4, "listens", "lib", "Lib.on", false},
             {5, "writes", "shop", "log", false},
             {4, "listens", "shop", "Shop.on", false},
             {5, "writes", "shop", "orders", false}
           ]

    # From the shared code, its listener runs in each application.
    assert chain(elements, links, "Lib.place", abstract: fn _ -> nil end) == [
             {1, "publishes", "shop", "Placed", false},
             {2, "listens", "lib", "Lib.on", false},
             {3, "writes", "shop", "log", false},
             {2, "listens", "shop", "Shop.on", false},
             {3, "writes", "shop", "orders", false},
             {1, "publishes", "worker", "Placed", false},
             {2, "listens", "lib", "Lib.on", false},
             {3, "writes", "worker", "log", false},
             {2, "listens", "worker", "Worker.on", false},
             {3, "writes", "worker", "jobs", false}
           ]
  end

  property "the answers do not depend on the order of the map, nor on an index" do
    {elements, links, %{worker_log: worker_log}} = map()
    {:ok, impact} = Query.impact(elements, links, "GET /place", [])
    {:ok, back} = Query.impact(elements, links, worker_log.id, [])
    plain = Query.chain(elements, links, "Lib.place", [])
    abstract = Query.chain(elements, links, "GET /place", abstract: fn _ -> nil end)

    check all(
            es <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            ls <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 20
          ) do
      index = Index.new(es, ls)

      try do
        for map <- [{es, ls}, {index, []}], {e, l} = map do
          assert Query.impact(e, l, "GET /place", []) == {:ok, impact}
          assert Query.impact(e, l, worker_log.id, []) == {:ok, back}
          assert Query.chain(e, l, "Lib.place", []) == plain
          assert Query.chain(e, l, "GET /place", abstract: fn _ -> nil end) == abstract
        end
      after
        Index.delete(index)
      end
    end
  end
end
