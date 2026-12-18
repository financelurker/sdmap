# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.QueryAspectsTest do
  use ExUnit.Case, async: true

  alias SdmCore.Query
  alias SdmCore.Query.Index
  alias SdmSdk.{Aspect, Element, Link}
  alias SdmSpec.Contract

  ## POST /orders reaches Controller.handle through a security filter;
  ## handle calls Service.place, which calls Service.check in its own
  ## class. A transaction (an interceptor without code) runs round place;
  ## AuditAspect.audit, which writes audit_log, runs round every public
  ## method of Service, as a proxy. Order.stamp runs when an Order is
  ## stored or changed (a JPA callback).

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp contract(type, technology, namespace, address) do
    el(type, Contract.key(technology, namespace, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, namespace, address)
      }
    )
  end

  defp method(class, name, access \\ ["public"]),
    do:
      el("method", "#{class.key}##{name}()V",
        name: "#{name}()",
        parent: class.id,
        attributes: %{"access" => access}
      )

  def map do
    package = el("package", "o", name: "o")
    class = &el("class", "o." <> &1, name: &1, parent: package.id)

    [controller, service, aspect, filter, order] =
      Enum.map(~w(Controller Service AuditAspect Filter Order), class)

    handle = method(controller, "handle")
    place = method(service, "place")
    check = method(service, "check")
    hidden = method(service, "hidden", ["private"])
    audit = method(aspect, "audit")
    guard = method(filter, "guard")
    stamp = method(order, "stamp")

    tx =
      el("component", "aspect spring transaction",
        name: "Transaction",
        attributes: %{"aspect" => %{"concerns" => ["transaction"]}}
      )

    post = contract("operation", "http", nil, "POST /orders")
    audit_log = contract("dataset", "sql", "app", "audit_log")

    proxied = %{"access_none" => ~w(abstract final private static), "initializers" => false}

    links = [
      Link.new("exposes", handle.id, post.id),
      Link.new("calls", handle.id, place.id, %{"order" => 1}),
      Link.new("calls", place.id, check.id, %{"order" => 1}),
      Link.new("calls", place.id, hidden.id, %{"order" => 2}),
      Link.new("writes", audit.id, audit_log.id),
      Aspect.intercepts(guard.id, post.id,
        phase: "before",
        mechanism: "pipeline",
        side: "in",
        stage: "transport"
      ),
      Aspect.intercepts(tx.id, place.id, phase: "around", mechanism: "proxy", order: 1),
      Aspect.intercepts(audit.id, service.id,
        phase: "after_returning",
        mechanism: "proxy",
        scope: %{"methods" => proxied}
      ),
      Aspect.intercepts(stamp.id, order.id,
        phase: "before",
        mechanism: "callback",
        event: ~w(persist update)
      )
    ]

    elements =
      [package, controller, service, aspect, filter, handle, place, check, hidden, audit, guard] ++
        [order, stamp, tx, post, audit_log]

    %{
      elements: elements,
      links: links,
      handle: handle,
      place: place,
      check: check,
      hidden: hidden,
      audit: audit,
      guard: guard,
      tx: tx,
      service: service
    }
  end

  defp both(m, fun) do
    index = Index.new(m.elements, m.links)

    try do
      a = fun.(m.elements, m.links)
      b = fun.(index, [])
      assert a == b
      a
    after
      Index.delete(index)
    end
  end

  defp labels(steps), do: Enum.map(steps, &{&1.depth, &1.link.type, &1.element.name})

  test "a chain passes the code that intercepts each place, from the outside in" do
    m = map()

    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", []))

    assert labels(page.items) == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {2, "intercepts", "Transaction"},
             {2, "intercepts", "audit()"},
             {3, "writes", "audit_log"},
             {2, "calls", "place()"},
             # A call within Service passes no proxy: nothing round check.
             {3, "calls", "check()"},
             {3, "calls", "hidden()"}
           ]
  end

  test "with abstractions, the chain reaches the contracts of the code that intercepts" do
    m = map()
    owner = fn _ -> nil end
    {:ok, _, page} = both(m, &Query.chain(&1, &2, "POST /orders", abstract: owner))

    assert Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.name}) == [
             {1, "intercepts", "guard()"},
             {1, "exposes", "handle()"},
             {2, "writes", "audit_log"}
           ]
  end

  test "the effects of a method include those of the code that intercepts it" do
    m = map()

    for start <- ["o.Service#place()V", "o.Controller#handle()V"] do
      {:ok, r} = both(m, &Query.impact(&1, &2, start, []))
      assert [%{element: %{name: "audit_log"}, via: [%{name: "audit()"}]}] = r.downstream
    end

    # Called within Service, check passes no proxy; called from outside,
    # the audit runs round it.
    {:ok, r} = both(m, &Query.impact(&1, &2, "o.Service#check()V", []))
    assert [%{element: %{name: "audit_log"}}] = r.downstream
  end

  test "the code that intercepts is set off by the entries of its places" do
    m = map()
    {:ok, r} = both(m, &Query.impact(&1, &2, "o.AuditAspect#audit()V", []))
    assert [%{entry: %{name: "POST /orders"}}] = r.upstream
  end

  test "a path leads through the code that intercepts" do
    m = map()
    {:ok, r} = both(m, &Query.path(&1, &2, "POST /orders", "audit_log", []))
    assert r.paths != []
  end

  test "aspects names what intercepts a place and where code intercepts" do
    m = map()

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.Service#place()V", []))

    assert Enum.map(r.interceptors.items, &{&1.place.name, &1.code.name}) == [
             {"place()", "Transaction"},
             {"place()", "audit()"}
           ]

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.AuditAspect#audit()V", []))
    assert r.interceptors.total == 0
    assert Enum.map(r.places.items, & &1.name) == ["check()", "place()"]

    # A class: each of its methods; the private one has none.
    {:ok, r} = both(m, &Query.aspects(&1, &2, "class:o.Service", limit: 2))
    assert r.interceptors.total == 3
    assert length(r.interceptors.items) == 2

    {:ok, r} = both(m, &Query.aspects(&1, &2, "POST /orders", []))
    assert Enum.map(r.interceptors.items, & &1.code.name) == ["guard()"]

    # A callback stands for the objects of a class, not for its methods.
    {:ok, r} = both(m, &Query.aspects(&1, &2, "class:o.Order", []))

    assert Enum.map(r.interceptors.items, &{&1.place.name, &1.code.name}) == [
             {"Order", "stamp()"}
           ]

    {:ok, r} = both(m, &Query.aspects(&1, &2, "o.Order#stamp()V", []))
    assert r.interceptors.total == 0
    assert Enum.map(r.places.items, & &1.name) == ["Order"]
  end

  test "the order of the elements and links does not change the answers" do
    m = map()

    refs = [
      "POST /orders",
      "o.Service#place()V",
      "o.AuditAspect#audit()V",
      "class:o.Service",
      "class:o.Order"
    ]

    answers = fn elements, links ->
      for ref <- refs,
          do: {Query.chain(elements, links, ref, []), Query.aspects(elements, links, ref, [])}
    end

    expected = answers.(m.elements, m.links)

    for seed <- 1..5 do
      :rand.seed(:exsss, {seed, seed, seed})
      assert answers.(Enum.shuffle(m.elements), Enum.shuffle(m.links)) == expected
    end
  end

  test "an index in files answers as one in memory" do
    m = map()
    dir = Path.join(System.tmp_dir!(), "sdm-aspects-#{System.unique_integer([:positive])}")

    try do
      File.mkdir_p!(dir)
      :ok = Index.write(dir, m.elements, m.links)
      sizes = Map.new(File.ls!(dir), &{&1, File.stat!(Path.join(dir, &1)).size})
      {:ok, files} = Index.open(dir, sizes)
      memory = Index.new(m.elements, m.links)

      for ref <- ["o.Service#place()V", "o.AuditAspect#audit()V", "POST /orders"] do
        assert Query.aspects(files, [], ref, []) == Query.aspects(memory, [], ref, [])
      end

      Index.delete(memory)
      Index.delete(files)
    after
      File.rm_rf!(dir)
    end
  end
end
