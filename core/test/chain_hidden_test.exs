# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.ChainHiddenTest do
  # A chain in a view that hides code (`SdmapCore.Query.Chain`).
  use ExUnit.Case, async: false

  Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapCore.Query
  alias SdmapCore.Query.{Dispatched, Index}
  alias SdmapReach.CallTargets
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp key(name), do: "o.Shop##{name}()V"
  defp call(name), do: %{"kind" => "call", "method" => key(name), "line" => 1}

  # A method with these nodes, one after the other, or with these `edges`.
  defp method(name, nodes, edges \\ nil) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    edges = edges || for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    Element.new("function", "app", key(name),
      name: name,
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    )
  end

  # One that makes the call `name` only if `ready`.
  defp only_if(method, name) do
    decision = %{"kind" => "decision", "condition" => "ready", "line" => 1}

    method(method, [decision, call(name)], [
      %{"from" => 0, "to" => 1},
      %{"from" => 1, "to" => 2, "guard" => "true"},
      %{"from" => 1, "to" => 3, "guard" => "false"},
      %{"from" => 2, "to" => 3}
    ])
  end

  defp contract(type, technology, name) do
    attribute = Contract.attribute(Contract.concept(type), technology, nil, name)

    Element.new(type, "app", Contract.key(technology, nil, name),
      name: name,
      attributes: %{"contract" => attribute}
    )
  end

  defp table(name), do: contract("dataset", "sql", name)
  defp calls(from, to, more \\ %{}), do: Link.new("calls", from.id, to.id, more)

  # The chain from `start` in a view that shows but what `kinds` has by the name, the same
  # from a list and from an index.
  defp chain(elements, links, start, kinds, opts \\ []) do
    marked = Dispatched.mark(links, CallTargets.find(elements, links))
    opts = [shown: &Map.get(kinds, &1.name, :yes)] ++ opts

    [one, one] =
      for {elements, links} <- [{elements, marked}, {Index.new(elements, marked), nil}] do
        {:ok, _, page} = Query.chain(elements, links, start.key, opts)
        page.items
      end

    one
  end

  defp lines(steps) do
    for s <- steps,
        do: {s.depth, s.via.name, s.link.type, s.element.name, s.hidden, s.condition}
  end

  test "what hidden code does stands where the shown code runs it, in its order" do
    [a, b, c] = for n <- ~w(a b c), do: table(n)
    go = method("go", [call("help"), call("next")])
    help = method("help", [call("lambda")])
    [lambda, next] = [method("lambda", []), method("next", [])]

    links = [
      calls(go, help),
      calls(help, lambda),
      calls(go, next),
      Link.new("writes", help.id, a.id),
      Link.new("reads", lambda.id, b.id),
      Link.new("writes", next.id, c.id)
    ]

    elements = [go, help, lambda, next, a, b, c]
    kinds = %{"help" => :hidden, "lambda" => :part}

    assert elements |> chain(links, go, kinds) |> lines() == [
             {1, "go", "reads", "b", true, :always},
             {1, "go", "writes", "a", true, :always},
             {1, "go", "calls", "next", false, :always},
             {2, "next", "writes", "c", false, :always}
           ]

    # What the compiler made of the shown code is no other code.
    steps = chain(elements, links, go, %{kinds | "help" => :part})
    assert for(s <- steps, do: s.hidden) == [false, false, false, false]

    # The place and the sender are those of the shown code: nothing names the hidden one.
    [read | _] = steps
    assert read.link.from == go.id
    assert %{"nodes" => [1], "lines" => [1]} = read.link.attributes
    assert read.ends

    # What is no part of the view ends the chain, without a word.
    steps = chain(elements, links, go, %{"help" => :no})
    assert for(s <- steps, do: s.element.name) == ["next", "c"]
  end

  test "a condition of hidden code is told, unless another way has none" do
    out = table("t")
    go = method("go", [call("maybe")])
    [maybe, save] = [only_if("maybe", "save"), method("save", [])]
    links = [calls(go, maybe), calls(maybe, save), Link.new("writes", save.id, out.id)]
    kinds = %{"maybe" => :hidden, "save" => :hidden}
    only = ["if hidden code gets there"]

    assert [{1, "go", "writes", "t", true, ^only}] =
             lines(chain([go, maybe, save, out], links, go, kinds))

    both = method("both", [call("maybe"), call("save")])
    links = [calls(both, maybe), calls(both, save) | tl(links)]
    elements = [both, maybe, save, out]
    assert [%{condition: :always} = step] = chain(elements, links, both, kinds)
    assert step.link.attributes["nodes"] == [1, 2]

    # Code that runs itself again is followed once.
    links = [calls(save, maybe) | links]

    assert [{1, "both", "writes", "t", true, :always}] =
             lines(chain(elements, links, both, kinds))

    # The same of the shown code itself is one step, and not hidden.
    links = [Link.new("writes", both.id, out.id) | links]
    assert [%{hidden: false}] = chain(elements, links, both, kinds)
  end

  test "what only possibly runs in hidden code is possible" do
    out = table("t")
    unit = &Element.new("unit", "app", "o.#{&1}", name: &1, attributes: &2)
    [one, two] = for n <- ~w(One Two), do: unit.(n, %{"interfaces" => ["o.Port"]})
    [port, shop] = [unit.("Port", %{"kind" => "interface"}), unit.("Shop", %{})]

    on = fn given ->
      Map.merge(call("x"), %{"method" => "o.Port#run()V", "dispatch" => true, "on" => given})
    end

    made = %{"kind" => "create", "class" => "o.One", "method" => "o.One#<init>()V"}

    run = fn unit, attributes ->
      Element.new("function", "app", unit.key <> "#run()V",
        name: unit.name <> ".run",
        parent: unit.id,
        attributes: attributes
      )
    end

    code = %{"control_flow" => %{"nodes" => [%{"kind" => "initial"}], "edges" => []}}
    declared = run.(port, %{"access" => ["public", "abstract"]})
    [first, second] = for u <- [one, two], do: run.(u, code)
    kinds = %{"One.run" => :hidden, "Two.run" => :hidden}

    possible? = fn of, given ->
      go = %{method("go", [made, on.(given)]) | parent: shop.id}

      links =
        [
          calls(go, declared, %{"dispatch" => true}),
          Link.new("writes", first.id, out.id)
        ] ++
          for(m <- of, do: Link.new("implements", m.id, declared.id))

      steps = chain([port, one, two, shop, go, declared, out | of], links, go, kinds)
      assert [_, %{element: %{name: "t"}, hidden: true, link: link}] = steps
      Link.possible?(link)
    end

    refute possible?.([first], %{"node" => 1})
    assert possible?.([first], %{"parameter" => 0})
    assert possible?.([first, second], %{"parameter" => 0})
  end

  test "hidden code on the way says when what it does runs" do
    [event, out] = [contract("channel", "spring_event", "E"), table("t")]
    [go, on] = [method("go", []), method("on", [])]

    links = [
      Link.new("publishes", go.id, event.id),
      Link.new("listens", on.id, event.id, %{"phase" => "after_commit"}),
      Link.new("writes", on.id, out.id)
    ]

    assert [_, write] = chain([go, on, event, out], links, go, %{"on" => :hidden})
    assert {write.depth, write.via.id, write.later} == {2, event.id, ["after_commit"]}
    assert [%{type: "listens"}] = write.through
    assert write.condition == nil

    # Where the hidden code does it only under a condition, that is told.
    maybe = only_if("on", "save")
    save = method("save", [])
    links = [calls(maybe, save) | List.replace_at(links, 2, Link.new("writes", save.id, out.id))]
    kinds = %{"on" => :hidden, "save" => :hidden}
    assert [_, write] = chain([go, maybe, save, event, out], links, go, kinds)
    assert write.condition == ["if hidden code gets there"]
  end

  test "where the chain is cut, it says so if the view shows something deeper" do
    out = table("t")
    go = method("go", [call("next")])
    [next, save] = [method("next", [call("save")]), method("save", [])]
    links = [calls(go, next), calls(next, save)]

    cut? = fn links ->
      [step] = chain([go, next, save, out], links, go, %{"save" => :hidden}, depth: 1)
      step.cut
    end

    refute cut?.(links)
    assert cut?.([Link.new("writes", save.id, out.id) | links])
  end

  test "the calls grow with the hidden code" do
    count = fn n ->
      names = for i <- 1..n, do: "h#{i}"
      go = method("go", for(name <- names, do: call(name)))

      hidden =
        for {a, b} <- Enum.zip(names, tl(names) ++ [nil]),
            do: method(a, if(b, do: [call(b)], else: []))

      tables = for name <- names, do: table(name)
      [_ | later] = hidden

      links =
        [calls(go, hd(hidden))] ++
          Enum.zip_with(hidden, later, &calls/2) ++
          Enum.zip_with(hidden, tables, &Link.new("writes", &1.id, &2.id))

      index = Index.new([go | hidden] ++ tables, links)
      shown = &if(&1.type == "function", do: :hidden, else: :yes)

      modules = [
        Query,
        Query.Chain,
        Query.Steps,
        Query.Aspects,
        Index,
        SdmapReach.Flow,
        SdmapReach.MethodRun
      ]

      SdmapTest.CallCount.total(modules, fn ->
        {:ok, _, page} = Query.chain(index, nil, go.key, shown: shown, limit: :all, depth: :all)
        assert page.total == n
      end)
    end

    {small, large} = {count.(100), count.(200)}
    assert large / small < 2.2, inspect({small, large})
  end
end
