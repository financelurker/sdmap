# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.CommitsTest do
  use ExUnit.Case, async: false

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount
  alias SdmapUml.Commits

  @send "lib.Events#publish()"

  @unit Element.new("unit", "app", "q.C", name: "C")
  @transaction Element.new("function", "app", "aspect transaction",
                 attributes: %{"aspect" => %{"concerns" => ["transaction"]}}
               )

  defp method(name, calls) do
    nodes = for key <- calls, do: %{"kind" => "call", "method" => key, "line" => 1}
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    Element.new("function", "app", "q.C##{name}()",
      name: name,
      parent: @unit.id,
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges, "regions" => []}}
    )
  end

  defp contract(type, concept, tech, address) do
    Element.new(type, "app", SdmapSpec.Contract.key(tech, "ns", address),
      name: address,
      attributes: %{"contract" => SdmapSpec.Contract.attribute(concept, tech, "ns", address)}
    )
  end

  # A listener with a transaction of its own, in which it sends Again to these.
  defp again(_first, nil), do: {[], []}

  defp again(first, listeners) do
    event = contract("channel", "message", "event", "Again")
    hears = for {name, how} <- listeners, do: {method(to_string(name), []), how}
    own = %{"transaction" => %{"propagation" => "requires_new"}}

    {[event | Enum.map(hears, &elem(&1, 0))],
     [
       Link.new("intercepts", @transaction.id, first.id, own),
       Link.new("publishes", first.id, event.id)
       | for({m, how} <- hears, do: Link.new("listens", m.id, event.id, how))
     ]}
  end

  # `go` calls `save` and `done`, and `save` sends the event Saved and calls `log`, with
  # the edges of `opts[:flow]`. Each of `listeners` hears it as its attributes say, and
  # `save` runs in a transaction with `opts[:setting]`, `go` in one with `opts[:outer]`.
  # `opts[:begins]` are the settings of one that begins with `save` as a lambda.
  # The first listener sends to those of `opts[:again]`.
  # What the diagram shows, in order: messages, conditions and what is said of the order.
  defp shown(listeners, opts \\ []) do
    [go, save] = [
      method("go", ["q.C#save()", "q.C#done()"]),
      method("save", [@send, "q.C#log()"])
    ]

    # `go` may hand `save` to a template as a lambda.
    save = if opts[:begins], do: put_in(save.attributes["access"], ["synthetic"]), else: save
    begins = if setting = opts[:begins], do: %{"transaction" => setting}, else: %{}
    save = if flow = opts[:flow], do: put_in(save.attributes["control_flow"], flow), else: save
    [log, done] = for name <- ~w(log done), do: method(name, [])
    request = contract("operation", "call", "http", "GET /a")
    event = contract("channel", "message", "event", "Saved")
    hears = for {name, how} <- listeners, do: {method(to_string(name), []), how}
    {more, sent} = again(hears |> hd() |> elem(0), opts[:again])

    round =
      for {to, setting} <- [{save, opts[:setting]}, {go, opts[:outer]}], setting do
        Link.new("intercepts", @transaction.id, to.id, %{"transaction" => setting})
      end

    links =
      [
        Link.new("exposes", go.id, request.id),
        Link.new("calls", go.id, save.id, Map.put(begins, "order", 0)),
        Link.new("calls", go.id, done.id, %{"order" => 1}),
        Link.new("calls", save.id, log.id, %{"order" => 0}),
        Link.new("publishes", save.id, event.id, %{"nodes" => [opts[:at] || 1]})
      ] ++
        round ++
        sent ++
        for({m, attributes} <- hears, do: Link.new("listens", m.id, event.id, attributes))

    elements = [
      @unit,
      go,
      save,
      log,
      done,
      request,
      event,
      @transaction | more ++ Enum.map(hears, &elem(&1, 0))
    ]

    read(SdmapUml.sequences(elements, links, 5))
  end

  defp read(diagrams) do
    text = Enum.find(diagrams, &(&1.entry.name == "GET /a")).text

    for line <- String.split(text, "\n"),
        [_, shown] <- [
          Regex.run(~r/(?:loop |(?:>>|-\)|opt |of |over (?=\w+: no trans))\w*(?:: )?)(.*)$/, line)
        ],
        not (shown =~ "aspect"),
        do: shown |> String.replace(~r/#4[01];/, "") |> String.trim()
  end

  test "the work for the listeners grows with the calls" do
    count = fn n ->
      link = Link.new("listens", "on", "e", %{"phase" => "after_commit"})
      call = %{method: %{id: "on"}, calls: [], waits: link}

      use = %{
        contract: %{id: "e"},
        calls: [call],
        event: true,
        synchronous: MapSet.new(),
        within: %{}
      }

      sends = for i <- 1..n, do: %{method: %{id: "m#{i}"}, calls: [use], scope: :joins}
      {CallCount.total(SdmapUml.Commits, fn -> Commits.at_the_end(sends, :joins) end), sends}
    end

    [{once, _}, {twice, sends}] = Enum.map([200, 400], count)
    assert length(Commits.at_the_end(sends, :joins)) == 800
    assert twice <= 2 * once
  end

  @at_once %{"synchronous" => true}
  @late %{"phase" => "after_commit", "synchronous" => true}
  @before %{"phase" => "before_commit", "synchronous" => true}

  test "a listener that waits for the transaction stands where that ends" do
    listeners = [a: @late, b: @before, c: @at_once]
    in_place = ["go", "save", "Saved", "c", "b before commit", "a after commit", "log", "done"]

    assert shown(listeners) == in_place

    joined = ["go", "save", "Saved", "c", "log", "b before commit", "a after commit", "done"]
    assert shown(listeners, setting: %{}) == joined
    assert shown(listeners, setting: %{"propagation" => "requires_new"}, outer: %{}) == joined

    outer = ["go", "save", "Saved", "c", "log", "done", "b before commit", "a after commit"]
    assert shown(listeners, outer: %{}) == outer
    assert shown(listeners, setting: %{}, outer: %{}) == outer
    assert shown(listeners, setting: %{"propagation" => "not_supported"}, outer: %{}) == in_place
  end

  test "without a transaction it runs at once or not at all, and the diagram says so" do
    only = &Map.merge(@late, %{"fallback" => &1, "runs" => "possible"})
    at_once = Map.put(@late, "fallback", true)

    # The request comes without one.
    unheard = "no transaction, so it does not run: a"
    assert shown(a: only.(false)) == ["go", "save", "Saved", unheard, "log", "done"]
    assert shown(a: at_once) == ["go", "save", "Saved", "a", "log", "done"]

    # With one, it surely runs at the end.
    for how <- [only.(false), at_once] do
      assert shown([a: how], setting: %{}) ==
               ["go", "save", "Saved", "log", "a after commit", "done"]
    end
  end

  test "a transaction that begins with a lambda ends with it" do
    assert shown([a: @late], begins: %{}) ==
             ["go", "Saved", "log", "a after commit", "done"]

    assert shown([a: @late], begins: %{}, outer: %{}) ==
             ["go", "Saved", "log", "done", "a after commit"]

    assert shown([a: @late], begins: %{"propagation" => "requires_new"}, outer: %{}) ==
             ["go", "Saved", "log", "a after commit", "done"]
  end

  test "a listener with a transaction of its own ends it before others go on" do
    assert shown([a: @late], setting: %{}, again: [c: @late]) ==
             ["go", "save", "Saved", "log", "a after commit", "Again", "c after commit", "done"]

    # There it is the first thing after the message that a listener gets.
    assert ["go", "save", "Saved", "a", "Again", "c after commit", "log", "done"] ==
             shown([a: @at_once], again: [c: @late])
  end

  # `save` with the edges `edges`, where it asks a condition before it sends.
  defp asks(condition, edges) do
    nodes = [
      %{"kind" => "initial"},
      %{"kind" => "decision", "condition" => condition},
      %{"kind" => "call", "method" => @send},
      %{"kind" => "merge"},
      %{"kind" => "call", "method" => "q.C#log()"},
      %{"kind" => "final"}
    ]

    edges =
      for edge <- edges do
        ends = %{"from" => elem(edge, 0), "to" => elem(edge, 1)}
        if tuple_size(edge) == 3, do: Map.put(ends, "guard", elem(edge, 2)), else: ends
      end

    [flow: %{"nodes" => nodes, "edges" => edges, "regions" => []}, at: 2, setting: %{}]
  end

  test "it runs only if the event was sent" do
    edges = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 3}, {3, 4}, {4, 5}]

    assert shown([a: @late], asks("paid", edges)) ==
             ["go", "save", "paid", "Saved", "log", "Saved was sent", "a after commit", "done"]
  end

  test "it runs for each event that was sent" do
    edges = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 1}, {3, 4}, {4, 5}]
    sent = ["while more", "Saved", "log", "for each Saved sent", "a after commit"]
    assert shown([a: @late], asks("more", edges)) == ["go", "save"] ++ sent ++ ["done"]
  end

  test "several listeners at one moment say that their order is open, unless the map has it" do
    open = "listeners in any order"
    assert open in shown(a: @at_once, b: @at_once)
    refute open in shown(a: @at_once, b: @late)
    assert open in shown([a: @late, b: @late], setting: %{})
    refute open in shown(a: @at_once, b: %{"synchronous" => false})

    first = &Map.put(@at_once, "precedence", &1)
    assert ["go", "save", "Saved", "b", "a" | _] = shown(a: first.(2), b: first.(1))
    assert open in shown(a: first.(1), b: first.(1))
  end
end
