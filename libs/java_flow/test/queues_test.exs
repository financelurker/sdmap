# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.QueuesTest do
  # Counts function calls, so nothing else may run. What the Java compiler makes
  # of the kinds of queues is tested where the analyzer `java_queue` is.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Queues
  alias SdmapSdk.{Element, Link}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @queue "java.util.concurrent.BlockingQueue"
  @make %{"kind" => "create", "class" => "java.util.concurrent.LinkedBlockingQueue"}

  defp method(key, nodes, parameters \\ []) do
    Element.new("function", "app", key,
      name: key,
      attributes: %{"parameters" => parameters, "control_flow" => %{"nodes" => nodes}}
    )
  end

  defp put(on),
    do: %{
      "kind" => "call",
      "method" => "#{@queue}#put(Ljava/lang/Object;)V",
      "on" => on,
      "from" => [nil]
    }

  defp take(on),
    do: %{"kind" => "call", "method" => "#{@queue}#take()Ljava/lang/Object;", "on" => on}

  defp call(key, from), do: %{"kind" => "call", "method" => key, "from" => from}
  defp return(value), do: %{"kind" => "return", "value" => value}

  defp names(methods, links \\ []) do
    keys = Map.new(methods, &{&1.id, &1.key})
    uses = &for(u <- &1, do: {keys[u.method], u.nodes, u.sure})
    for q <- Queues.find(methods, links).queues, do: {q.name, uses.(q.puts), uses.(q.takes)}
  end

  test "a queue is followed through a method and what may run for it" do
    port = method("p.Port#next()V", [])
    use = method("p.Use#run()V", [call(port.key, []), call("p.Use#work()V", [%{"node" => 0}])])
    one = method("p.One#next()V", [take(%{"static" => "p.Q#q"}), return(%{"node" => 0})])
    two = method("p.Two#next()V", [return(%{"constant" => "null"})])
    fill = method("p.Fill#fill()V", [put(%{"static" => "p.Q#q"})])
    implements = &Link.new("implements", &1.id, port.id)

    # The static field that no method of the map writes stands for the queue.
    assert names([port, use, one, fill], [implements.(one)]) == [
             {"p.Q#q", [{fill.key, [0], true}], [{use.key, [0], true}]}
           ]

    # With another implementation, the object may not come from the queue.
    assert names([port, use, one, two, fill], [implements.(one), implements.(two)]) == [
             {"p.Q#q", [{fill.key, [0], true}], [{use.key, [0], false}]}
           ]
  end

  test "a step that never runs leaves the later ones their number" do
    nodes = [%{"kind" => "initial"}, return(nil), call("p.A#queue()L", []), take(%{"node" => 2})]
    edges = for {from, to} <- [{0, 2}, {2, 3}], do: %{"from" => from, "to" => to}
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => []}
    empty = put_in(method("p.A#empty()V", []).attributes["control_flow"], flow)
    queue = method("p.A#queue()L", [return(%{"static" => "p.A#q"})])
    fill = method("p.A#fill()V", [put(%{"static" => "p.A#q"})])

    assert names([empty, queue, fill]) == [
             {"p.A#q", [{fill.key, [0], true}], [{empty.key, [3], true}]}
           ]
  end

  test "a queue without a field is named after the method that makes it" do
    q = %{"node" => 0}
    start = method("p.A#start()V", [@make, call("p.A#fill(L)V", [q]), call("p.A#empty(L)V", [q])])
    fill = method("p.A#fill(L)V", [put(%{"parameter" => 0})], ["q"])
    empty = method("p.A#empty(L)V", [take(%{"parameter" => 0})], ["q"])

    assert names([start, fill, empty]) == [
             {"p.A#start", [{fill.key, [0], true}], [{empty.key, [0], true}]}
           ]
  end

  test "a queue that gets back what was taken is a pool, one that a step hands on to is none" do
    give = "p.Step#give(L)V"
    step = method(give, [], ["o"])

    # Each step takes from its queue and hands the object on to some step.
    steps =
      for c <- ["A", "B"] do
        own = %{"static" => "p.#{c}#q"}

        [
          method("p.#{c}#give(L)V", [%{put(own) | "from" => [%{"parameter" => 0}]}], ["o"]),
          method("p.#{c}#run()V", [take(own), call(give, [%{"node" => 0}])])
        ]
      end

    links = for [give, _] <- steps, do: Link.new("implements", give.id, step.id)

    assert [{"p.A#q", [{"p.A#give(L)V", _, _}], _}, {"p.B#q", _, _}] =
             names([step | List.flatten(steps)], links)

    # Of a pool, the only one that gives back got the object from it.
    [[back, borrow], _] = steps
    lone = %{"kind" => "call", "method" => back.key, "from" => [%{"node" => 0}]}
    [taken, _] = borrow.attributes["control_flow"]["nodes"]
    assert names([back, method(borrow.key, [taken, lone])]) == []
  end

  # n classes with a queue each, whose method hands it to an interface that each
  # of them implements, too.
  defp program(n) do
    port = method("p.Port#fill(L)V", [], ["q"])

    classes =
      for i <- 1..n do
        field = %{"field" => "q", "of" => %{"this" => true}}

        write = %{
          "kind" => "write",
          "class" => "p.C#{i}",
          "field" => "q",
          "value" => %{"node" => 0}
        }

        [
          method("p.C#{i}#<init>()V", [@make, write]),
          method("p.C#{i}#give()V", [call(port.key, [field]), put(field)]),
          method("p.C#{i}#take()V", [take(field)]),
          method("p.C#{i}#fill(L)V", [put(%{"parameter" => 0})], ["q"])
        ]
      end

    links = for [_, _, _, fill] <- classes, do: Link.new("implements", fill.id, port.id)
    {[port | List.flatten(classes)], links}
  end

  test "the work grows with the code, also where all queues meet in one call" do
    count = fn n ->
      {methods, links} = program(n)

      SdmapTest.CallCount.total([Queues, Enum, Map, List], fn ->
        assert %{queues: queues, open: open} = Queues.find(methods, links)
        assert {length(queues), length(open)} == {n, n}
      end)
    end

    assert count.(400) < 2.1 * count.(200)
  end

  @client %{package: "c.", made: ~r/^c\.New$/, on: ~r/^c\.Client#/, takes: ~r/#poll\(/}

  defp on(name, on), do: %{"kind" => "call", "method" => "c.Client##{name}()L", "on" => on}

  # What the clients are used for: the methods with their nodes and whether surely.
  defp clients(methods) do
    keys = Map.new(methods, &{&1.id, &1.key})
    uses = &for(u <- &1, do: {keys[u.method], u.nodes, u.sure})

    for c <- Queues.clients(methods, [], @client), do: {uses.(c.calls), uses.(c.takes)}
  end

  test "a client is followed from where it is made, or from the field that holds it" do
    field = %{"field" => "c", "of" => %{"this" => true}}
    make = %{"kind" => "create", "class" => "c.New"}
    write = %{"kind" => "write", "class" => "p.A", "field" => "c", "value" => %{"node" => 0}}
    init = method("p.A#<init>()V", [make, write])
    run = method("p.A#run()V", [on("subscribe", field), call("p.A#next()L", [])])
    next = method("p.A#next()L", [on("poll", field), return(%{"node" => 0})])
    made = [{[{run.key, [0], true}], [{run.key, [1], true}]}]

    assert clients([init, run, next]) == made
    # Something else makes it, or a call of code that is not there gives it.
    assert clients([run, next]) == made
    given = [call("f.Factory#create()L", []), Map.put(write, "value", %{"node" => 0})]
    assert clients([method("p.A#<init>()V", given), run, next]) == made
  end

  test "the work for sinks grows with the code" do
    sinks = "reactor.core.publisher.Sinks"
    flux = "reactor.core.publisher.Flux"
    of = &%{"field" => &1, "of" => %{"this" => true}}
    on = &%{"kind" => "call", "method" => &1, "on" => &2}

    count = fn n ->
      methods =
        for i <- 1..n do
          make =
            call(
              "#{sinks}$MulticastSpec#onBackpressureBuffer()L#{String.replace(sinks, ".", "/")}$Many;",
              []
            )

          write = %{
            "kind" => "write",
            "class" => "p.C#{i}",
            "field" => "s",
            "value" => %{"node" => 0}
          }

          function = %{"kind" => "call", "lambda" => true, "method" => "p.C#{i}#next()V"}

          [
            method("p.C#{i}#<init>()V", [make, write]),
            method("p.C#{i}#give()V", [on.("#{sinks}$Many#tryEmitNext(L)L", of.("s"))]),
            method("p.C#{i}#take()V", [
              on.("#{sinks}$Many#asFlux()L", of.("s")),
              function,
              Map.put(on.("#{flux}#subscribe(L)L", %{"node" => 0}), "from", [%{"node" => 1}])
            ])
          ]
        end

      methods = List.flatten(methods)

      SdmapTest.CallCount.total([Queues, Enum, Map, List], fn ->
        found = Queues.sinks(methods, [])
        assert length(found) == n
        assert Enum.all?(found, &match?(%{puts: [_], takes: [%{each: true, sure: true}]}, &1))
      end)
    end

    assert count.(400) < 2.1 * count.(200)
  end

  test "the work for clients grows with the code" do
    count = fn n ->
      methods =
        for i <- 1..n, field = %{"field" => "c", "of" => %{"this" => true}} do
          method("p.C#{i}#run()V", [on("subscribe", field), on("poll", field)])
        end

      SdmapTest.CallCount.total([Queues, Enum, Map, List], fn ->
        assert length(Queues.clients(methods, [], @client)) == n
      end)
    end

    assert count.(400) < 2.1 * count.(200)
  end
end
