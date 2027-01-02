# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.LineageTest.Constants do
  @moduledoc false

  alias SdmapSdk.{Element, Link}

  # drop() { finish(true); } keep() { finish(false); } finish(b) { if (b) remove(); else save(); }
  # where remove() and save() write `tables` tables each.
  def app(tables) do
    named = Map.new(~w(remove save), &{&1, method(&1)})
    operations = Map.new(~w(POST DELETE), &{&1, contract("operation", &1, "http")})

    written =
      for name <- ~w(removed saved), i <- 1..tables, into: %{} do
        {"#{name}#{i}", contract("dataset", "#{name}#{i}", "sql")}
      end

    given = &%{"tests" => %{"parameter" => 0}, &1 => [%{"constant" => "0"}]}

    branches =
      flow([%{"kind" => "decision"}, call("remove", %{}), call("save", %{})], [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2, "guard" => "true", "given" => given.("not_in")},
        %{"from" => 1, "to" => 3, "guard" => "false", "given" => given.("in")},
        %{"from" => 2, "to" => 4},
        %{"from" => 3, "to" => 4}
      ])

    callers =
      for {name, value} <- [{"drop", "1"}, {"keep", "0"}], into: %{} do
        calls = [call("finish", %{"from" => [%{"constant" => value}]})]
        {name, method(name, flow(calls, for(i <- 1..2, do: %{"from" => i - 1, "to" => i})))}
      end

    named =
      named
      |> Map.merge(operations)
      |> Map.merge(written)
      |> Map.merge(callers)
      |> Map.put("finish", method("finish", branches))

    links =
      [
        {"exposes", "drop", "DELETE"},
        {"exposes", "keep", "POST"},
        {"calls", "drop", "finish"},
        {"calls", "keep", "finish"},
        {"calls", "finish", "remove"},
        {"calls", "finish", "save"}
      ] ++
        for {method, name} <- [{"remove", "removed"}, {"save", "saved"}],
            i <- 1..tables,
            do: {"writes", method, "#{name}#{i}"}

    links = for {type, from, to} <- links, do: Link.new(type, named[from].id, named[to].id)
    %{elements: Map.values(named), links: links, named: named}
  end

  defp method(key, flow \\ nil) do
    method = Element.new("function", "s", key, name: key <> "()")
    if flow, do: %{method | attributes: %{"control_flow" => flow}}, else: method
  end

  defp contract(type, key, tech),
    do:
      Element.new(type, "s", key, name: key, attributes: %{"contract" => %{"technology" => tech}})

  defp call(key, more), do: Map.merge(%{"kind" => "call", "method" => key}, more)

  defp flow(nodes, edges),
    do: %{"nodes" => [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}], "edges" => edges}
end

defmodule SdmapWebmap.LineageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.CallTargets
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapWebmap.Lineage
  alias SdmapWebmap.LineageTest.Constants

  defp flows(elements, links),
    do: Lineage.flows(elements, links, CallTargets.find(elements, links))

  defp method(key), do: Element.new("function", "s", key, name: key <> "()")

  defp contract(type, key, tech),
    do:
      Element.new(type, "s", key, name: key, attributes: %{"contract" => %{"technology" => tech}})

  # Two endpoints: POST /owners saves owners (register → save), POST
  # /import reads them (import → check → query) and sends an Invoice with
  # a gRPC call that the map also serves (handle), which answers with a
  # Receipt; a listener reads the audit topic that save publishes to.
  defp world do
    post = contract("operation", "POST /owners", "http")
    import_op = contract("operation", "POST /import", "http")
    charge = contract("operation", "billing/Charge", "grpc")
    owners = contract("dataset", "owners", "sql")
    audit = contract("channel", "audit", "kafka")
    invoice = Element.new("data_type", "s", "grpc Invoice", name: "Invoice")
    receipt = Element.new("data_type", "s", "grpc Receipt", name: "Receipt")

    [register, save, imp, check, query, send, handle, on_audit, orphan] =
      Enum.map(~w(register save import check query send handle onAudit orphan), &method/1)

    elements = [
      post,
      import_op,
      charge,
      owners,
      audit,
      invoice,
      receipt,
      register,
      save,
      imp,
      check,
      query,
      send,
      handle,
      on_audit,
      orphan
    ]

    links = [
      Link.new("exposes", register.id, post.id),
      Link.new("exposes", imp.id, import_op.id),
      Link.new("exposes", handle.id, charge.id),
      Link.new("listens", on_audit.id, audit.id),
      Link.new("calls", register.id, save.id),
      Link.new("calls", imp.id, check.id),
      Link.new("calls", check.id, query.id),
      Link.new("calls", check.id, check.id),
      Link.new("calls", imp.id, send.id),
      Link.new("writes", save.id, owners.id),
      Link.new("writes", orphan.id, owners.id),
      Link.new("publishes", save.id, audit.id),
      Link.new("reads", query.id, owners.id),
      Link.new("requests", send.id, charge.id),
      Link.new("carries", charge.id, invoice.id, %{"role" => "request"}),
      Link.new("carries", charge.id, receipt.id, %{"role" => "response"})
    ]

    ids = Map.new(elements, &{&1.key, &1.id})
    {elements, links, ids}
  end

  defp items(items, ids) do
    names = Map.new(ids, fn {k, v} -> {v, k} end)
    for i <- items, do: {i.link, names[i.entry], for({id, _possible} <- i.chain, do: names[id])}
  end

  test "an entry leads to what the constants that it gives decide" do
    %{elements: elements, links: links, named: named} = Constants.app(1)
    %{"drop" => drop, "keep" => keep, "finish" => finish} = named
    flows = flows(elements, links)

    for {table, entry, caller, called} <- [
          {named["removed1"], named["DELETE"], drop, named["remove"]},
          {named["saved1"], named["POST"], keep, named["save"]}
        ] do
      assert [item] = flows[table.id].produced
      assert {item.entry, item.method} == {entry.id, called.id}
      # The way names the methods, not what they do for a call.
      assert Enum.map(item.chain, &elem(&1, 0)) -- [caller.id, finish.id, called.id] == []
    end
  end

  test "an entry whose link names its calls reaches only through them" do
    [build, clean] = Enum.map(["sdmap build", "sdmap clean"], &contract("operation", &1, "cli"))
    owners = contract("dataset", "owners", "sql")
    [command, store, write, wipe] = Enum.map(~w(command store write wipe), &method/1)

    links = [
      Link.new("exposes", command.id, build.id, %{
        "calls" => %{command.id => [store.id], store.id => [write.id]}
      }),
      Link.new("exposes", store.id, clean.id, %{"calls" => %{store.id => [wipe.id]}}),
      Link.new("calls", command.id, store.id),
      Link.new("calls", store.id, write.id),
      Link.new("calls", store.id, wipe.id),
      Link.new("writes", write.id, owners.id),
      Link.new("writes", wipe.id, owners.id)
    ]

    elements = [build, clean, owners, command, store, write, wipe]
    ids = Map.new(elements, &{&1.key, &1.id})
    flows = flows(elements, links)

    assert items(flows[build.id].consumed, ids) == [{"exposes", "sdmap build", ["command"]}]
    assert items(flows[clean.id].consumed, ids) == [{"exposes", "sdmap clean", ["store"]}]

    assert items(flows[owners.id].produced, ids) == [
             {"writes", "sdmap build", ["command", "store", "write"]},
             {"writes", "sdmap clean", ["store", "wipe"]}
           ]
  end

  test "a dataset is written and read, each by its entries" do
    {elements, links, ids} = world()
    flows = flows(elements, links)
    owners = flows[ids["owners"]]

    assert items(owners.produced, ids) == [
             {"writes", "POST /owners", ["register", "save"]},
             {"writes", nil, ["orphan"]}
           ]

    assert items(owners.consumed, ids) == [
             {"reads", "POST /import", ["import", "check", "query"]}
           ]

    assert owners.limit == nil
  end

  test "a read says whether it reaches the table directly, via joins, or both" do
    owners = contract("dataset", "owners", "sql")
    [direct, joined, both, save] = Enum.map(~w(direct joined both save), &method/1)

    via = [
      %{"entity" => "x.Pet", "path" => "owner"},
      %{"entity" => "x.Visit", "path" => "pet.owner"}
    ]

    links = [
      Link.new("reads", direct.id, owners.id),
      Link.new("reads", joined.id, owners.id, %{"via" => via}),
      Link.new("reads", both.id, owners.id, %{"via" => [hd(via)], "named" => true}),
      Link.new("writes", save.id, owners.id)
    ]

    flow = flows([owners, direct, joined, both, save], links)[owners.id]
    access = Map.new(flow.consumed, &{&1.method, &1.access})

    assert access == %{
             direct.id => %{direct: true, via: []},
             joined.id => %{direct: false, via: ["Pet.owner", "Visit.pet.owner"]},
             both.id => %{direct: true, via: ["Pet.owner"]}
           }

    assert [%{access: nil}] = flow.produced
  end

  test "a channel is published to and listened on" do
    {elements, links, ids} = world()
    audit = flows(elements, links)[ids["audit"]]
    assert items(audit.produced, ids) == [{"publishes", "POST /owners", ["register", "save"]}]
    assert items(audit.consumed, ids) == [{"listens", "audit", ["onAudit"]}]
  end

  test "an operation and its messages: the request goes to the server, the response back" do
    {elements, links, ids} = world()
    flows = flows(elements, links)
    caller = [{"requests", "POST /import", ["import", "send"]}]
    server = [{"exposes", "billing/Charge", ["handle"]}]

    assert items(flows[ids["billing/Charge"]].produced, ids) == caller
    assert items(flows[ids["billing/Charge"]].consumed, ids) == server
    assert items(flows[ids["grpc Invoice"]].produced, ids) == caller
    assert items(flows[ids["grpc Invoice"]].consumed, ids) == server
    assert items(flows[ids["grpc Receipt"]].produced, ids) == server
    assert items(flows[ids["grpc Receipt"]].consumed, ids) == caller
  end

  test "follows calls of a method to those that implement it" do
    {elements, links, ids} = world()
    iface = method("Repo.query")
    query = Enum.find(elements, &(&1.key == "query"))
    coded = %{query | attributes: %{"control_flow" => %{}}}

    links =
      Enum.map(links, fn
        %Link{type: "calls", from: f, to: t} = l ->
          if t == query.id, do: Link.new("calls", f, iface.id, %{"dispatch" => true}), else: l

        l ->
          l
      end)

    links = [Link.new("implements", query.id, iface.id) | links]
    flows = flows([iface, coded | elements -- [query]], links)

    assert items(flows[ids["owners"]].consumed, ids) == [
             {"reads", "POST /import", ["import", "check", "query"]}
           ]
  end

  test "an entry whose shortest chain does not serve it comes by a longer one" do
    [csv, pdf] = Enum.map(["POST /csv", "POST /pdf"], &contract("operation", &1, "http"))
    report = contract("dataset", "report.pdf", "file")
    names = ~w(csv pdf run csvWrite pdfWrite store again)
    [on_csv, on_pdf, run, csv_write, pdf_write, store, again] = ms = Enum.map(names, &method/1)

    links = [
      Link.new("exposes", on_csv.id, csv.id, %{"calls" => %{run.id => [csv_write.id]}}),
      Link.new("exposes", on_pdf.id, pdf.id, %{"calls" => %{run.id => [pdf_write.id]}}),
      Link.new("calls", on_csv.id, run.id),
      Link.new("calls", on_pdf.id, run.id),
      Link.new("calls", run.id, csv_write.id),
      Link.new("calls", run.id, pdf_write.id),
      Link.new("calls", on_csv.id, store.id),
      Link.new("calls", store.id, again.id),
      Link.new("calls", again.id, pdf_write.id),
      Link.new("writes", pdf_write.id, report.id)
    ]

    elements = [csv, pdf, report | ms]
    ids = Map.new(elements, &{&1.key, &1.id})

    assert items(flows(elements, links)[report.id].produced, ids) == [
             {"writes", "POST /csv", ["csv", "store", "again", "pdfWrite"]},
             {"writes", "POST /pdf", ["pdf", "run", "pdfWrite"]}
           ]
  end

  test "an element has all its entries, however far away and many" do
    data = contract("dataset", "t", "sql")
    call = contract("operation", "Library.call()", "java")
    target = method("target")
    many = for i <- 0..59, do: contract("operation", "GET /e#{i}", "http")

    {elements, links} =
      many
      |> Enum.with_index(fn entry, i ->
        # The method of each entry calls the target through i others.
        ms = for j <- 0..i, do: method("m#{i}.#{j}")

        {[entry | ms],
         [
           Link.new("exposes", hd(ms).id, entry.id)
           | for(
               [a, b] <- Enum.chunk_every(ms ++ [target], 2, 1, :discard),
               do: Link.new("calls", a.id, b.id)
             )
         ]}
      end)
      |> Enum.unzip()

    links = [
      Link.new("reads", target.id, data.id),
      Link.new("requests", target.id, call.id) | links
    ]

    flows = flows([data, call, target | Enum.concat(elements)], List.flatten(links))

    assert %{limit: nil, consumed: all} = flows[data.id]
    assert all |> Enum.map(&length(&1.chain)) |> Enum.sort() == Enum.to_list(2..61)
    assert %{limit: nil, produced: ^all} = flows[call.id] |> Map.update!(:produced, &as_reads/1)
  end

  defp as_reads(items),
    do: for(i <- items, do: %{i | link: "reads", access: %{direct: true, via: []}})

  # DELETE /options publishes an event; its listener writes the prices.
  # What a listener with a condition receives is only possible.
  test "a chain goes on from the code that receives an event to the code that sends it" do
    delete = contract("operation", "DELETE /options", "http")
    event = contract("channel", "OptionDeleted", "spring")
    prices = contract("dataset", "prices", "sql")
    [remove, send, on_event, store] = ms = Enum.map(~w(remove send onEvent store), &method/1)
    elements = [delete, event, prices | ms]

    links = fn listens ->
      [
        Link.new("exposes", remove.id, delete.id),
        Link.new("calls", remove.id, send.id),
        Link.new("publishes", send.id, event.id),
        Link.new("listens", on_event.id, event.id, listens),
        Link.new("calls", on_event.id, store.id),
        Link.new("writes", store.id, prices.id)
      ]
    end

    chains = fn links ->
      for i <- flows(elements, links)[prices.id].produced, do: {i.entry, i.chain}
    end

    listener = [{on_event.id, false}, {store.id, false}]
    sender = [{remove.id, false}, {send.id, false}, {event.id, false}]

    assert chains.(links.(%{})) == [{delete.id, sender ++ listener}, {event.id, listener}]

    assert [{_, chain}, {_, ^listener}] = chains.(links.(%{"condition" => "#e.big"}))
    assert chain == sender ++ [{on_event.id, true}, {store.id, false}]
  end

  test "a listener of two events consumes each as itself" do
    [added, removed] = for n <- ~w(Added Removed), do: contract("channel", n, "spring")
    [on_event, send] = ms = Enum.map(~w(onEvent send), &method/1)

    links = [
      Link.new("listens", on_event.id, added.id),
      Link.new("listens", on_event.id, removed.id),
      Link.new("publishes", send.id, added.id)
    ]

    flows = flows([added, removed | ms], links)
    entries = fn e -> for i <- flows[e.id].consumed, do: i.entry end
    assert {entries.(added), entries.(removed)} == {[added.id], [removed.id]}
    assert flows[removed.id].produced == []
  end

  # Two applications contain the class that saves; each has its own table.
  test "an entry reaches the table of its own application in shared code" do
    [shop, admin] =
      for app <- ~w(shop admin) do
        at = &%{&1 | id: "#{app} #{&1.id}", source: app}
        {at.(contract("operation", "POST /save", "http")), at.(contract("dataset", "t", "sql"))}
      end

    address = &put_in(&1.attributes["contract"]["address"], "t")
    [{a, table_a}, {b, table_b}] = for {e, t} <- [shop, admin], do: {e, address.(t)}
    [on_a, on_b, save] = ms = Enum.map(~w(onA onB save), &method/1)

    links = [
      Link.new("exposes", on_a.id, a.id),
      Link.new("exposes", on_b.id, b.id),
      Link.new("calls", on_a.id, save.id),
      Link.new("calls", on_b.id, save.id),
      Link.new("writes", save.id, table_a.id),
      Link.new("writes", save.id, table_b.id)
    ]

    flows = flows([a, b, table_a, table_b | ms], links)
    assert [%{entry: entry}] = flows[table_a.id].produced
    assert entry == a.id
    assert [%{entry: entry}] = flows[table_b.id].produced
    assert entry == b.id
  end

  test "code that intercepts comes from what sets it off" do
    get = contract("operation", "GET /owners", "http")
    [log, requests] = for f <- ~w(audit.log requests.log), do: contract("dataset", f, "file")
    [list, find, audit, filter] = ms = Enum.map(~w(list find audit filter), &method/1)

    links = [
      Link.new("exposes", list.id, get.id),
      Link.new("calls", list.id, find.id),
      Link.new("writes", audit.id, log.id),
      Link.new("writes", filter.id, requests.id),
      Aspect.intercepts(audit.id, find.id, phase: "before", mechanism: "proxy"),
      Aspect.intercepts(filter.id, get.id, phase: "around", mechanism: "pipeline", side: "in")
    ]

    flows = flows([get, log, requests | ms], links)

    chain = fn data ->
      for i <- flows[data.id].produced, do: {i.entry, Enum.map(i.chain, &elem(&1, 0))}
    end

    assert chain.(log) == [{get.id, [list.id, find.id, audit.id]}]
    assert chain.(requests) == [{get.id, [filter.id]}]
  end

  property "the order of the input does not change the result" do
    {elements, links, _ids} = world()
    expected = flows(elements, links)

    check all(
            a <- StreamData.list_of(StreamData.integer(), length: length(elements)),
            b <- StreamData.list_of(StreamData.integer(), length: length(links)),
            max_runs: 30
          ) do
      es = elements |> Enum.zip(a) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      ls = links |> Enum.zip(b) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      assert flows(es, ls) == expected
    end
  end
end

defmodule SdmapWebmap.LineageGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapReach.CallTargets
  alias SdmapWebmap.Lineage
  alias SdmapWebmap.LineageTest.Constants

  # Filling a set is one call, however large it is: each table has one with its own
  # items, but the methods with constants are collected once for all.
  test "a table collects only its own items" do
    [n, twice] =
      for tables <- [20, 40] do
        %{elements: elements, links: links} = Constants.app(tables)
        flows = fn -> Lineage.flows(elements, links, CallTargets.find(elements, links)) end
        {_flows, calls} = SdmapTest.CallCount.by_function([MapSet], flows)
        calls[{MapSet, :new, 1}]
      end

    # 20 more tables for each of the two methods.
    assert twice - n == 40
  end
end
