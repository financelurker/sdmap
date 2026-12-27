# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.LineageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.CallTargets
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapWebmap.Lineage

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
    for i <- items, do: {i.link, names[i.entry], Enum.map(i.chain, &names[&1])}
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

    refute owners.truncated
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
    access = Map.new(flow.consumed, &{hd(&1.chain), &1.access})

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

  test "stops at the limits and says so" do
    entry = contract("operation", "GET /deep", "http")
    data = contract("dataset", "t", "sql")
    ms = for i <- 0..20, do: method("m#{String.pad_leading("#{i}", 2, "0")}")
    calls = for [a, b] <- Enum.chunk_every(ms, 2, 1, :discard), do: Link.new("calls", a.id, b.id)

    links = [
      Link.new("exposes", hd(ms).id, entry.id),
      Link.new("reads", List.last(ms).id, data.id) | calls
    ]

    flow = flows([entry, data | ms], links)[data.id]
    assert [%{entry: nil}] = flow.consumed
    assert flow.truncated

    # Nothing is left out where no entry lies further up.
    refute flows([data | ms], tl(links))[data.id].truncated

    many = for i <- 0..59, do: contract("operation", "GET /e#{i}", "http")
    callers = for i <- 0..59, do: method("c#{i}")
    target = method("target")

    links =
      [Link.new("reads", target.id, data.id)] ++
        for {e, c} <- Enum.zip(many, callers),
            l <- [Link.new("exposes", c.id, e.id), Link.new("calls", c.id, target.id)],
            do: l

    flow = flows([data, target | many ++ callers], links)[data.id]
    assert length(flow.consumed) == 50
    assert flow.truncated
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
    chain = fn data -> for i <- flows[data.id].produced, do: {i.entry, i.chain} end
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
