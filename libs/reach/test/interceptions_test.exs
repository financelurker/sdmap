# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.InterceptionsTest do
  use ExUnit.Case, async: true

  alias SdmapReach.{CallTargets, Chains, Interceptions, Origins}
  alias SdmapSdk.{Aspect, Element, Link}

  defp class(key), do: Element.new("unit", "s", key, name: key)

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", "#{class.key}##{name}()V",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end

  defp contract(type, key), do: Element.new(type, "s", key, name: key)
  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})

  test "each way to intercept names what sets the code off" do
    [service, order, advices] = Enum.map(~w(x.Service x.Order x.Advices), &class/1)
    place = method(service, "place")

    [proxy, woven, filter, sender, client, stored, removed] =
      codes = for n <- ~w(proxy woven filter sender client stored removed), do: method(advices, n)

    op = contract("operation", "GET /")
    out = contract("operation", "GET /bank")
    orders = contract("dataset", "orders")
    bank = Element.new("component", "s", "client", name: "client")

    links = [
      Aspect.intercepts(proxy.id, place.id, phase: "before", mechanism: "proxy"),
      Aspect.intercepts(woven.id, place.id, phase: "before", mechanism: "weaving"),
      Aspect.intercepts(filter.id, op.id, phase: "before", mechanism: "pipeline", side: "in"),
      Aspect.intercepts(sender.id, out.id, phase: "before", mechanism: "pipeline", side: "out"),
      Aspect.intercepts(client.id, bank.id, phase: "around", mechanism: "pipeline"),
      Aspect.intercepts(stored.id, order.id,
        phase: "before",
        mechanism: "callback",
        event: "persist"
      ),
      Aspect.intercepts(removed.id, order.id,
        phase: "before",
        mechanism: "callback",
        event: "remove"
      ),
      Link.new("maps", order.id, orders.id),
      Link.new("requests", place.id, out.id, %{"clients" => [bank.id]}),
      Link.new("writes", place.id, orders.id, %{
        "lifecycle" => [%{"entity" => order.key, "events" => ["persist"]}]
      })
    ]

    elements = by_id([service, order, advices, place, op, out, orders, bank | codes])
    found = Interceptions.places(elements, links)

    assert [{%Link{attributes: %{"mechanism" => "proxy"}} = gate, _}] =
             Enum.to_list(found.outer[place.id])

    # Nothing removes an order, so nothing sets off `removed`.
    assert found == %{
             outer: %{place.id => %{gate => [proxy.id]}},
             within: %{
               place.id => %{nil => Enum.sort([woven.id, sender.id, client.id, stored.id])}
             },
             entered: %{op.id => [filter.id]}
           }

    assert Interceptions.places(elements, Enum.reverse(links)) == found

    assert Interceptions.places(elements, Enum.reject(links, &(&1.type == "intercepts"))) ==
             %{outer: %{}, within: %{}, entered: %{}}
  end

  # From which of `entries` (`{name, method}` or `{name, method, calls}`) the
  # code `code` is set off, each with the names of the methods of its chain.
  defp origins(code, entries, elements, links) do
    by_id = by_id(elements)
    targets = CallTargets.find(elements, links)

    entries =
      for e <- entries do
        named = if tuple_size(e) == 3, do: elem(e, 2)
        %{entry: elem(e, 0), method: elem(e, 1).id, calls: named}
      end

    %{found: found} = Origins.find(Chains.new(elements, links, targets, entries), code.id, 50)

    for f <- Enum.sort_by(found, &{length(&1.chain), &1.entry}),
        do: {f.entry, for({id, _possible} <- f.chain, do: by_id[id].name)}
  end

  test "a call that does not pass the proxy leads to the method, not to the code round it" do
    [web, service, advice] = classes = Enum.map(~w(x.Web x.Service x.Advice), &class/1)
    [add, all, other] = for n <- ~w(add all other), do: method(web, n)
    [place, every] = for n <- ~w(place every), do: method(service, n)
    audit = method(advice, "audit")

    links = [
      Link.new("calls", add.id, place.id),
      Link.new("calls", all.id, every.id),
      Link.new("calls", every.id, place.id),
      Aspect.intercepts(audit.id, place.id, phase: "before", mechanism: "proxy")
    ]

    elements = classes ++ [add, all, other, place, every, audit]
    entries = [{"add", add}, {"all", all}, {"other", other}, {"place", place}]

    assert origins(audit, entries, elements, links) == [
             {"place", ["place()", "audit()"]},
             {"add", ["add()", "place()", "audit()"]}
           ]
  end

  # Base.run() calls write() on `this`, which A and B override; Web calls it
  # on an object that was handed to it. The advice is a proxy round both.
  test "of a dispatched call, those on `this` pass no proxy" do
    [web, base, a, b, advice] = classes = Enum.map(~w(x.Web x.Base x.A x.B x.Advice), &class/1)
    code = fn nodes -> %{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | nodes]}} end
    write = method(base, "write", %{"access" => ["protected", "abstract"]})
    call = %{"kind" => "call", "method" => write.key, "dispatch" => true}
    run = method(base, "run", code.([Map.put(call, "on", %{"this" => true})]))
    go = method(web, "go", code.([call]))
    writes = for c <- [a, b], do: method(c, "write", code.([]))
    audit = method(advice, "audit")

    links =
      for(w <- writes, do: Link.new("overrides", w.id, write.id)) ++
        for(
          w <- writes,
          do: Aspect.intercepts(audit.id, w.id, phase: "before", mechanism: "proxy")
        ) ++
        for m <- [run, go], do: Link.new("calls", m.id, write.id, %{"dispatch" => true})

    elements = classes ++ [write, run, go, audit | writes]

    assert [{"go", ["go()", "write()", "audit()"]}] =
             origins(audit, [{"run", run}, {"go", go}], elements, links)

    assert [{"go", _}, {"run", _}] =
             hd(writes) |> origins([{"run", run}, {"go", go}], elements, links) |> Enum.sort()
  end

  # send() calls the mail or the letter, by the entry; the code round the call of
  # the mail runs only for the entry that sends one.
  test "an entry that names its calls sets off only the code round these" do
    [service, mail, letter, advice] =
      classes = Enum.map(~w(x.Service x.Mail x.Letter x.Advice), &class/1)

    [mails, prints] = for c <- [mail, letter], do: method(c, "go")
    nodes = for m <- [mails, prints], do: %{"kind" => "call", "method" => m.key}
    flow = %{"nodes" => [%{"kind" => "initial"} | nodes]}
    send = method(service, "send", %{"control_flow" => flow})
    [step, round, whole] = codes = for n <- ~w(step round whole), do: method(advice, n)

    links = [
      Link.new("calls", send.id, mails.id),
      Link.new("calls", send.id, prints.id),
      Aspect.intercepts(step.id, send.id,
        phase: "before",
        mechanism: "weaving",
        scope: %{"nodes" => [1]}
      ),
      Aspect.intercepts(round.id, mails.id, phase: "before", mechanism: "proxy"),
      Aspect.intercepts(whole.id, send.id, phase: "before", mechanism: "weaving")
    ]

    elements = classes ++ [mails, prints, send | codes]

    entries = [
      {"mail", send, %{send.id => [mails.id]}},
      {"letter", send, %{send.id => [prints.id]}}
    ]

    assert origins(step, entries, elements, links) == [{"mail", ["send()", "step()"]}]
    assert origins(round, entries, elements, links) == [{"mail", ["send()", "go()", "round()"]}]

    assert origins(whole, entries, elements, links) == [
             {"letter", ["send()", "whole()"]},
             {"mail", ["send()", "whole()"]}
           ]
  end

  describe "code that intercepts and is intercepted itself" do
    # A handler runs behind each place; `advice` runs before the handler.
    defp advised(handler, advice) do
      classes = [service, handlers, audits] = Enum.map(~w(x.Service x.Handlers x.Audit), &class/1)

      [place, on, audit] = [
        method(service, "place"),
        method(handlers, "on"),
        method(audits, "log")
      ]

      package = Element.new("namespace", "s", "x", name: "x")
      classes = for c <- classes, do: %{c | parent: package.id}
      to = if advice[:wide], do: package.id, else: on.id

      links = [
        Aspect.intercepts(on.id, place.id, handler),
        Aspect.intercepts(audit.id, to, Keyword.delete(advice, :wide))
      ]

      m = %{place: place, on: on, audit: audit, links: links}
      elements = by_id([package, place, on, audit | classes])
      index = Aspect.Index.new(elements, links)
      access = %{element: &elements[&1], resolve: &Aspect.Index.interceptors(index, &1)}
      Map.merge(m, %{by_id: elements, nested: Interceptions.nested(hd(links), access)})
    end

    test "names what runs round it" do
      m =
        advised([phase: "after_throwing", mechanism: "pipeline"],
          phase: "before",
          mechanism: "proxy"
        )

      [handler, advice] = m.links
      assert m.nested == {handler, [{advice, []}]}

      # What sets the handler off sets the advice off, too, though it is no
      # call that passes the proxy.
      found = Interceptions.places(m.by_id, m.links)

      assert found.within == %{
               m.place.id => %{nil => [m.on.id]},
               m.on.id => %{nil => [m.audit.id]}
             }

      assert [{%Link{}, codes}] = Enum.to_list(found.outer[m.on.id])
      assert codes == [m.audit.id]
    end

    test "is only possible behind code that may not go on" do
      proceeds = fn phase ->
        m =
          advised([phase: phase, mechanism: "pipeline"],
            phase: "around",
            mechanism: "proxy",
            proceeds: "never"
          )

        {link, [_advice]} = m.nested
        Map.take(link.attributes, ~w(proceeds))
      end

      assert proceeds.("before") == %{"proceeds" => "possible"}
      assert proceeds.("after") == %{}
    end

    test "passes a proxy where a pipeline runs it, not where a proxy does for its own object" do
      pipeline = [phase: "before", mechanism: "pipeline"]
      proxy = [phase: "before", mechanism: "proxy"]

      rounds = fn handler, advice ->
        handler |> advised(advice) |> Map.fetch!(:nested) |> elem(1) |> length()
      end

      assert rounds.(pipeline, [wide: true] ++ proxy) == 1
      assert rounds.(proxy, proxy) == 1
      # A framework puts no proxy round what its proxies are made of.
      assert rounds.(proxy, [wide: true] ++ proxy) == 0

      # The method of the place's own class runs on the object itself.
      service = class("x.Service")
      [place, recover, audit] = for n <- ~w(place recover audit), do: method(service, n)
      elements = by_id([service, place, recover, %{audit | parent: nil}])
      link = Aspect.intercepts(recover.id, place.id, proxy)
      links = [link, Aspect.intercepts(audit.id, recover.id, proxy)]
      index = Aspect.Index.new(elements, links)
      access = %{element: &elements[&1], resolve: &Aspect.Index.interceptors(index, &1)}
      assert Interceptions.nested(link, access) == {link, []}
    end

    test "counts once in a circle" do
      service = class("x.Service")
      [place, a, b] = for n <- ~w(place a b), do: method(service, n)
      elements = by_id([service, place, a, b])
      woven = [phase: "before", mechanism: "weaving"]
      link = Aspect.intercepts(a.id, place.id, woven)

      [round_a, round_b] = [
        Aspect.intercepts(b.id, a.id, woven),
        Aspect.intercepts(a.id, b.id, woven)
      ]

      index = Aspect.Index.new(elements, [link, round_a, round_b])
      access = %{element: &elements[&1], resolve: &Aspect.Index.interceptors(index, &1)}
      assert Interceptions.nested(link, access) == {link, [{round_a, []}]}
    end
  end

  test "code that intercepts an interceptor of a framework runs where that does" do
    [service, checks] = Enum.map(~w(x.Service x.Checks), &class/1)
    [place, check] = [method(service, "place"), method(checks, "check")]
    [order, address] = for t <- ~w(Order Address), do: provided(t)

    links = [
      Aspect.intercepts(order.id, place.id, phase: "before", mechanism: "pipeline"),
      Aspect.intercepts(address.id, order.id, phase: "before"),
      Aspect.intercepts(check.id, address.id, phase: "before")
    ]

    elements = by_id([service, checks, place, check, order, address])

    assert Interceptions.places(elements, links).within == %{
             place.id => %{nil => [order.id]},
             order.id => %{nil => [address.id]},
             address.id => %{nil => [check.id]}
           }

    # One that nothing intercepts has no code to set off.
    assert Interceptions.places(elements, [hd(links)]).within == %{}
  end

  defp provided(type) do
    Element.new("component", "s", Aspect.key("spring", "validation") <> " " <> type, name: type)
  end
end
