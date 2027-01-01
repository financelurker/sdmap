# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.FlowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.Flow
  alias SdmapSdk.{Element, Link}

  defp call(method, line), do: %{"kind" => "call", "method" => method, "line" => line}

  defp edge(from, to, guard \\ nil),
    do:
      if(guard,
        do: %{"from" => from, "to" => to, "guard" => guard},
        else: %{"from" => from, "to" => to}
      )

  # check(); if (ok()) { a(); if (more()) b(); } else { c(); } d();
  defp nested do
    %{
      "nodes" => [
        %{"kind" => "initial"},
        call("X#check()V", 10),
        %{"kind" => "decision", "condition" => "ok()", "line" => 11},
        call("X#a()V", 12),
        %{"kind" => "decision", "condition" => "more()", "line" => 13},
        call("X#b()V", 13),
        call("X#c()V", 15),
        %{"kind" => "merge"},
        call("X#d()V", 17),
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3, "true"),
        edge(2, 6, "false"),
        edge(3, 4),
        edge(4, 5, "true"),
        edge(4, 7, "false"),
        edge(5, 7),
        edge(6, 7),
        edge(7, 8),
        edge(8, 9)
      ],
      "regions" => [],
      "truncated" => false
    }
  end

  test "a call on every path runs always, others under the conditions before them" do
    flow = Flow.read(nested())
    assert Flow.condition(flow, Flow.calls_to(flow, "X#check()V")) == :always
    assert Flow.condition(flow, Flow.calls_to(flow, "X#d()V")) == :always
    assert Flow.condition(flow, Flow.calls_to(flow, "X#a()V")) == ["if ok()"]
    assert Flow.condition(flow, Flow.calls_to(flow, "X#b()V")) == ["if ok()", "if more()"]
    assert Flow.condition(flow, Flow.calls_to(flow, "X#c()V")) == ["if not (ok())"]
    assert Flow.text(["if ok()", "if more()"]) == "if ok(), if more()"
    assert Flow.text(:always) == "always"
  end

  # if (q()) { w(); switch (k) { case 1: w(); break; default: if (a() || b()) w(); else w(); } }
  # else o();
  defp either do
    decision = &%{"kind" => "decision", "condition" => &1, "line" => 1}
    w = call("X#w()V", 2)

    %{
      "nodes" => [
        %{"kind" => "initial"},
        decision.("q()"),
        call("X#p()V", 2),
        decision.("k"),
        w,
        decision.("a()"),
        decision.("b()"),
        w,
        w,
        %{"kind" => "merge"},
        call("X#o()V", 3),
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(1, 10, "false"),
        edge(2, 3),
        edge(3, 4, "1"),
        edge(3, 5, "default"),
        edge(4, 9),
        edge(5, 7, "true"),
        edge(5, 6, "false"),
        edge(6, 7, "true"),
        edge(6, 8, "false"),
        edge(7, 9),
        edge(8, 9),
        edge(9, 11),
        edge(10, 11)
      ],
      "regions" => [],
      "truncated" => false
    }
  end

  test "calls on each way of a decision run whatever it asks" do
    flow = Flow.read(either())
    assert Flow.condition(flow, [4, 7, 8, 10]) == :always
    assert Flow.condition(flow, [10, 8, 7, 4]) == :always
    assert Flow.condition(flow, [4, 7, 8]) == ["if q()"]
    assert Flow.condition(flow, [7, 8]) == ["if q()", "if k is none of the cases"]
    # Not where `k` is 1 and where `a()` and `b()` do not hold.
    assert Flow.condition(flow, [4, 7]) == ["if q()", "under a condition (line 1)"]
    assert Flow.condition(flow, [7, 7, 99]) == Flow.condition(flow, [7])

    whole = Flow.analyze(either())
    assert Flow.dependence(whole, [4, 7, 8, 10]) == []
    assert Flow.dependence(whole, [4, 7, 8]) == [{1, "true"}]
  end

  test "calls are found by method, and those of a use by its nodes or lines" do
    flow = Flow.read(nested())
    assert Flow.calls_to(flow, "X#b()V") == [5]

    # Making an object calls its constructor.
    made = put_in(nested(), ["nodes", Access.at(5), "kind"], "create") |> Flow.read()
    assert Flow.calls_to(made, "X#b()V") == [5]
    assert Flow.condition(made, [5]) == Flow.condition(flow, [5])

    uses = fn flow, attributes -> Flow.uses(flow, Link.new("reads", "a", "b", attributes)) end
    assert uses.(flow, %{"lines" => [13, 99]}) == [[5], []]
    assert uses.(flow, %{"lines" => [13], "nodes" => [3, 5]}) == [[3], [5]]
    assert uses.(flow, %{}) == []
    assert uses.(Flow.read(nil), %{"lines" => [13]}) == [[]]
  end

  test "a node comes before another if it is on every path to it" do
    flow = Flow.read(nested())
    assert Flow.before?(flow, 1, 8)
    assert Flow.before?(flow, 3, 5)
    refute Flow.before?(flow, 3, 8)
    refute Flow.before?(flow, 6, 3)
    refute Flow.before?(flow, 8, 1)
  end

  test "a condition that is not named is told by its line and branch" do
    flow =
      nested()
      |> put_in(
        ["nodes"],
        List.replace_at(nested()["nodes"], 2, %{
          "kind" => "decision",
          "computed" => true,
          "line" => 11
        })
      )

    flow = Flow.read(flow)
    assert Flow.condition(flow, [3]) == ["if the condition on line 11 holds"]
    assert Flow.condition(flow, [6]) == ["if the condition on line 11 fails"]
  end

  test "switch cases name their values" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "kind()", "line" => 3},
        call("X#a()V", 4),
        call("X#b()V", 5),
        %{"kind" => "merge"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "case 1, 2"),
        edge(1, 3, "default"),
        edge(2, 4),
        edge(3, 4),
        edge(4, 5)
      ]
    }

    flow = Flow.read(flow)
    assert Flow.condition(flow, [2]) == ["if kind() is 1, 2"]
    assert Flow.condition(flow, [3]) == ["if kind() is none of the cases"]
  end

  # `try { if (ok()) throw …; a(); } catch (E e) { b(); } c();`, and with
  # `exit()` in place of the throw.
  defp thrown(node, to) do
    %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "ok()", "line" => 1},
        node,
        call("X#a()V", 3),
        call("X#b()V", 5),
        %{"kind" => "merge"},
        call("X#c()V", 7),
        %{"kind" => "return"},
        %{"kind" => "final"}
      ],
      "edges" =>
        [edge(0, 1), edge(1, 2, "true"), edge(1, 3, "false")] ++
          [edge(2, to), edge(3, 5), edge(4, 5), edge(5, 6), edge(6, 7), edge(7, 8)],
      "regions" => [%{"nodes" => [1, 2, 3], "handler" => 4, "exception" => "E"}],
      "truncated" => false
    }
  end

  test "a throw that leads to its handler does not end the method, nor say when the handler runs" do
    flow = thrown(%{"kind" => "throw"}, 4)
    a = Flow.analyze(flow)
    flow = Flow.read(flow)

    assert Flow.condition(flow, [4]) == ["if E is thrown"]
    assert Flow.condition(flow, [6]) == :always
    assert Flow.dependence(a, [3]) == [{1, "false"}]
    assert Flow.dependence(a, [4]) == [{:catch, "E"}]
    assert Flow.decision(a, 1).ends == %{"true" => nil, "false" => nil}
  end

  test "a step after a call that never returns depends on the check before it" do
    flow = thrown(call("java.lang.System#exit(I)V", 2), 8)
    assert Flow.dependence(Flow.analyze(flow), [3]) == [{1, "false"}]
    assert Flow.condition(Flow.read(flow), [6]) == :always
  end

  test "a call that ends the program ends a method whose return nothing reaches" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "ok()", "line" => 1},
        call("X#a()V", 1),
        call("X#b()V", 2),
        call("java.lang.System#exit(I)V", 3),
        %{"kind" => "return"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(1, 3, "false"),
        edge(2, 3),
        edge(3, 4),
        edge(4, 6)
      ],
      "regions" => [],
      "truncated" => false
    }

    flow = Flow.read(flow)
    assert Flow.condition(flow, [2]) == ["if ok()"]
    assert Flow.condition(flow, [3]) == :always
  end

  # if (ok()) return a(); return b();
  defp returning do
    %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "ok()", "line" => 1},
        call("X#a()V", 2),
        %{"kind" => "return", "line" => 2},
        call("X#b()V", 3),
        %{"kind" => "return", "line" => 3},
        %{"kind" => "final"}
      ],
      "edges" =>
        [edge(0, 1), edge(1, 2, "true"), edge(1, 4, "false")] ++
          [edge(2, 3), edge(3, 6), edge(4, 5), edge(5, 6)],
      "regions" => [],
      "truncated" => false
    }
  end

  test "what the framework does after a method is behind it, or behind the returns it names" do
    method = Element.new("function", "app", "X#go()V", name: "go()")
    declared = put_in(method.attributes["access"], ["abstract"])
    flow = Flow.read(returning())
    use = fn type, attributes -> Link.new(type, method.id, "contract", attributes) end

    after_return = use.("publishes", %{"phase" => "after_returning"})
    assert Flow.use(flow, after_return, method) == {[6], :always}
    assert Flow.use(Flow.read(nil), after_return, method) == {[], :always}

    forward = use.("requests", %{"phase" => "after_returning", "lines" => [2]})
    assert Flow.use(flow, forward, method) == {[3], ["if ok()"]}

    # The nodes of the method have no part in what follows an exception.
    dead = use.("publishes", %{"phase" => "after_throwing"})
    assert Flow.use(flow, dead, method) == {[], ["if it fails"]}

    # The calls of the method itself, and what belongs to it as a whole.
    assert Flow.use(flow, use.("publishes", %{"lines" => [2]}), method) == {[2], ["if ok()"]}
    assert Flow.use(flow, use.("publishes", %{}), method) == {[], nil}
    assert Flow.use(flow, use.("writes", %{}), method) == {[], :always}
    assert Flow.use(flow, use.("requests", %{}), declared) == {[], :always}
  end

  # 1 if (express) { try { 2 check(); 3 if (paid) 4 save(); } catch (E) { 5 log(); } } 6
  defp tried do
    %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "decision", "condition" => "express", "line" => 1},
        call("X#check()V", 2),
        %{"kind" => "decision", "condition" => "paid", "line" => 3},
        call("X#save()V", 4),
        call("X#log()V", 5),
        %{"kind" => "merge"},
        %{"kind" => "final"}
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(1, 6, "false"),
        edge(2, 3),
        edge(3, 4, "true"),
        edge(3, 6, "false"),
        edge(4, 6),
        edge(5, 6),
        edge(6, 7)
      ],
      "regions" => [%{"nodes" => [2, 3, 4], "handler" => 5, "exception" => "E"}]
    }
  end

  test "a call that an exception before it skips runs unless that is thrown" do
    flow = Flow.read(tried())
    assert Flow.condition(flow, [2]) == ["if express"]
    assert Flow.condition(flow, [4]) == ["if express", "unless E is thrown", "if paid"]
    assert Flow.condition(flow, [5]) == ["if E is thrown"]
    assert Flow.condition(flow, [6]) == :always

    assert Flow.dependence(Flow.analyze(tried()), [4]) ==
             [{1, "true"}, {:unless, 2, ["E"]}, {3, "true"}]
  end

  test "exceptions with nothing between them are one condition, any one has no name" do
    regions = [
      %{"nodes" => [2, 3, 4], "handler" => 5, "exception" => "E"},
      %{"nodes" => [2, 3, 4], "handler" => 5, "exception" => "F"}
    ]

    flow = Flow.read(%{tried() | "regions" => regions})

    assert Flow.condition(flow, [4]) ==
             ["if express", "unless E or F is thrown", "if paid"]

    flow = Flow.read(%{tried() | "regions" => [%{"nodes" => [2], "handler" => 5}]})

    assert Flow.condition(flow, [4]) ==
             ["if express", "unless an exception is thrown", "if paid"]
  end

  test "what the handler of the exception does as well runs whether it is thrown or not" do
    nodes = [%{"kind" => "initial"}, call("X#check()V", 1), call("X#save()V", 2)]

    flow = %{
      "nodes" => nodes ++ [call("X#save()V", 3), %{"kind" => "final"}],
      "edges" => [edge(0, 1), edge(1, 2), edge(2, 4), edge(3, 4)],
      "regions" => [%{"nodes" => [1, 2], "handler" => 3, "exception" => "E"}]
    }

    read = Flow.read(flow)
    assert Flow.condition(read, [2]) == ["unless E is thrown"]
    assert Flow.condition(read, [2, 3]) == :always
    assert Flow.dependence(Flow.analyze(flow), [2, 3]) == []
  end

  test "a call reached only from an exception handler runs when that exception is thrown" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("X#risky()V", 3),
        %{"kind" => "return", "line" => 4},
        call("X#recover()V", 6),
        %{"kind" => "final"}
      ],
      "edges" => [edge(0, 1), edge(1, 2), edge(2, 4), edge(3, 4)],
      "regions" => [%{"nodes" => [1], "handler" => 3, "exception" => "java.io.IOException"}]
    }

    flow = Flow.read(flow)
    assert Flow.condition(flow, [1]) == :always
    assert Flow.condition(flow, [3]) == ["if java.io.IOException is thrown"]
  end

  # A flow of `nodes` between the initial and the final one, from node 1 on:
  # a name is a call, `name?` a decision, `throw` and `return` themselves.
  defp flow(nodes, edges) do
    nodes =
      for name <- nodes do
        cond do
          name in ["throw", "return"] -> %{"kind" => name}
          String.ends_with?(name, "?") -> %{"kind" => "decision", "condition" => name}
          true -> call(name, 1)
        end
      end

    %{
      "nodes" => [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}],
      "edges" => [edge(0, 1) | Enum.map(edges, fn {f, t, g} -> edge(f, t, g) end)]
    }
  end

  defp conditions(flow, names) do
    read = Flow.read(flow)
    for name <- names, do: Flow.condition(read, Flow.calls_to(read, name))
  end

  # if (low?) { log(); throw …; } if (some?) a(); if (high?) throw …; b();
  defp checked do
    flow(
      ["low?", "log", "throw", "some?", "a", "high?", "throw", "b", "return"],
      [{1, 2, "true"}, {1, 4, "false"}, {2, 3, nil}, {4, 5, "true"}, {4, 6, "false"}] ++
        [{5, 6, nil}, {6, 7, "true"}, {6, 8, "false"}, {8, 9, nil}, {9, 10, nil}]
    )
  end

  test "a check that throws is no condition of the steps around it" do
    assert conditions(checked(), ["log", "a", "b"]) == [["if low?"], ["if some?"], :always]
  end

  test "for the way to a step, a check that throws counts" do
    a = Flow.analyze(checked())
    assert Flow.dependence(a, [5]) == [{1, "false"}, {4, "true"}]
    assert Flow.dependence(a, [8]) == [{1, "false"}, {6, "false"}]
  end

  test "steps on the way to different throws have the conditions between them" do
    # if (low?) { if (some?) { a(); throw …; } b(); throw …; } c();
    flow =
      flow(
        ["low?", "some?", "a", "throw", "b", "throw", "c", "return"],
        [{1, 2, "true"}, {1, 7, "false"}, {2, 3, "true"}, {2, 5, "false"}] ++
          [{3, 4, nil}, {5, 6, nil}, {7, 8, nil}, {8, 9, nil}]
      )

    assert conditions(flow, ["a", "b", "c"]) ==
             [["if low?", "if some?"], ["if low?", "if not (some?)"], :always]
  end

  test "steps of a loop without an end have the conditions in it and before it" do
    # if (low?) while (true) { if (bad?) throw …; if (some?) a(); b(); } c();
    flow =
      flow(
        ["low?", "bad?", "throw", "some?", "a", "b", "c", "return"],
        [{1, 2, "true"}, {1, 7, "false"}, {2, 3, "true"}, {2, 4, "false"}] ++
          [{4, 5, "true"}, {4, 6, "false"}, {5, 6, nil}, {6, 2, nil}, {7, 8, nil}, {8, 9, nil}]
      )

    assert conditions(flow, ["a", "b", "c"]) ==
             [["if low?", "if some?"], ["if low?"], ["if not (low?)"]]

    assert Flow.dependence(Flow.analyze(flow), [5]) ==
             [{1, "true"}, {2, "false"}, {4, "true"}]
  end

  test "a condition of more than four parts says that outer ones are left out" do
    # if (1?) if (2?) … if (n?) a();
    deep = fn n ->
      ifs = for i <- 1..n, edge <- [{i, i + 1, "true"}, {i, n + 2, "false"}], do: edge

      flow(
        for(i <- 1..n, do: "#{i}?") ++ ["a", "return"],
        ifs ++ [{n + 1, n + 2, nil}, {n + 2, n + 3, nil}]
      )
    end

    assert conditions(deep.(4), ["a"]) == [["if 1?", "if 2?", "if 3?", "if 4?"]]
    assert conditions(deep.(5), ["a"]) == [["…", "if 2?", "if 3?", "if 4?", "if 5?"]]

    # For the way to a step, all of them count.
    assert Flow.dependence(Flow.analyze(deep.(40)), [41]) == for(i <- 1..40, do: {i, "true"})
  end

  test "a missing or truncated flow tells nothing" do
    assert Flow.condition(Flow.read(nil), [1]) == nil
    assert Flow.condition(Flow.read(nested()), []) == nil
    assert Flow.condition(Flow.read(Map.put(nested(), "truncated", true)), [3]) == nil

    assert Flow.condition(Flow.read(%{"nodes" => [%{"kind" => "initial"}], "edges" => []}), [0]) ==
             nil

    refute Flow.before?(Flow.read(nil), 1, 2)
  end

  # A graph of a method: edges mostly go a little forward, some anywhere, so
  # that there are loops, nodes that nothing reaches, and throws.
  defp graph do
    gen all(
          size <- integer(2..14),
          kinds <- list_of(member_of(~w(call call decision decision throw return)), length: size),
          jumps <- list_of({integer(1..3), integer(1..3), integer(0..size)}, length: size),
          guards <- list_of(member_of([["true", "false"], ["true"]]), length: size),
          handlers <- list_of({integer(1..size), member_of(["A", "B", nil])}, max_length: 2)
        ) do
      final = size + 1
      steps = Enum.zip([1..size, kinds, jumps, guards])

      nodes =
        for {i, kind, _, _} <- steps, do: %{"kind" => kind, "condition" => "c#{i}", "line" => i}

      edges =
        for {i, kind, {near, far, any}, guards} <- steps,
            far = if(rem(any, 4) == 0, do: any, else: min(i + far, final)),
            edge <- ways(kind, i, {min(i + near, final), far, far == any}, final, guards),
            do: edge

      %{
        "nodes" => [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}],
        "edges" => [edge(0, 1) | edges],
        "regions" =>
          for({h, e} <- handlers, do: %{"nodes" => [], "handler" => h, "exception" => e})
      }
    end
  end

  # The edges of a node; `jump?`: whether `far` is anywhere.
  defp ways("decision", i, {near, far, _jump?}, _final, guards),
    do: for({guard, to} <- Enum.zip(guards, [near, far]), do: edge(i, to, guard))

  defp ways("return", i, _to, final, _guards), do: [edge(i, final)]
  defp ways("throw", i, {_near, far, true}, _final, _guards), do: [edge(i, far)]
  defp ways("throw", _i, _to, _final, _guards), do: []

  defp ways("call", i, {near, far, jump?}, _final, _guards),
    do: [edge(i, if(jump?, do: far, else: near))]

  # What `next` reaches from `from` without passing `avoid`.
  defp reach(next, from, avoid \\ nil), do: reach(next, List.delete([from], avoid), avoid, [])

  defp reach(_next, [], _avoid, seen), do: seen

  defp reach(next, [x | rest], avoid, seen) do
    new = if x in seen, do: [], else: next |> Map.get(x, []) |> List.delete(avoid)
    reach(next, Enum.reject(new, &(&1 == avoid)) ++ rest, avoid, [x | seen])
  end

  # The guards of a node as the module describes them, by trying all ways.
  defp slow(%{"nodes" => nodes, "edges" => all, "regions" => regions}) do
    kind = fn i -> Enum.at(nodes, i)["kind"] end
    final = length(nodes) - 1
    returns? = Enum.any?(all, &(kind.(&1["from"]) == "return"))

    # A throw ends the flow, and so does a call that ends the program.
    edges =
      for %{"from" => f, "to" => t} = e <- all,
          kind.(f) != "throw" and not (returns? and kind.(f) == "call" and t == final),
          do: {f, t, e["guard"]}

    # A loop without an end is left where it begins again, outer ones first.
    edges =
      for({f, t, guard} <- edges, t <= f, do: {t, f, guard})
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.reduce(edges, fn {_start, back}, edges ->
        next = next(edges)
        edges ++ for {_, f, guard} <- back, final not in reach(next, f), do: {f, final, guard}
      end)

    stops =
      for i <- 1..(final - 1),
          kind.(i) in ["throw", "call"],
          not Enum.any?(edges, &(elem(&1, 0) == i)),
          do: {i, final, nil}

    g = %{n: length(nodes), edges: edges, next: next(edges), regions: regions}
    Map.put(g, :ends, %{g | edges: edges ++ stops, next: next(edges ++ stops)})
  end

  defp next(edges), do: Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))

  # The ways to look at for `t`: those that end in an exception count only
  # if it has no other.
  defp side(g, t), do: if((g.n - 1) in reach(g.next, t), do: g, else: Map.get(g, :ends, g))

  defp slow_before?(g, a, b),
    do: a != b and b in reach(g.next, 0) and b not in reach(g.next, 0, a)

  defp slow_postdominates?(g, a, b),
    do: (g.n - 1) in reach(g.next, b) and (a == b or (g.n - 1) not in reach(g.next, b, a))

  defp slow_condition(g, t) do
    cond do
      t not in reach(g.next, 0) ->
        region = Enum.find(g.regions, &(t in reach(g.next, &1["handler"])))
        region && ["if #{region["exception"] || "an exception"} is thrown"]

      slow_postdominates?(side(g, t), t, 0) ->
        :always

      true ->
        case slow_guards(g, t, [t]) do
          [] -> nil
          guards -> slow_innermost(Enum.uniq(guards))
        end
    end
  end

  defp slow_innermost([_, _, _, _, _ | _] = all), do: ["…" | Enum.take(all, -4)]
  defp slow_innermost(all), do: all

  defp slow_guards(all, t, seen) do
    g = side(all, t)

    first =
      for {d, s, guard} when guard != nil <- g.edges,
          d in reach(g.next, 0),
          slow_postdominates?(g, t, s),
          not slow_postdominates?(g, t, d),
          do: {d, guard}

    case Enum.min(first, fn -> nil end) do
      nil ->
        []

      {d, guard} ->
        if(d in seen, do: [], else: slow_guards(all, d, [d | seen])) ++ [said(d, guard)]
    end
  end

  defp said(d, "true"), do: "if c#{d}"
  defp said(d, "false"), do: "if not (c#{d})"

  property "conditions and the order are those that trying all ways gives" do
    check all(flow <- graph(), max_runs: 300) do
      read = Flow.read(flow)
      slow = slow(flow)
      last = length(flow["nodes"]) - 1

      for t <- 0..last do
        assert Flow.condition(read, [t]) == (slow_condition(slow, t) || nil), "node #{t}"
        for a <- 1..last, do: assert(Flow.before?(read, a, t) == slow_before?(slow, a, t))
      end
    end
  end

  # Code as it is written: calls, ifs, loops and throws within each other.
  defp code do
    tree(member_of([:call, :call, :throw]), fn inner ->
      block = list_of(inner, max_length: 3)
      one_of([{:if, block, block}, {:loop, block}])
    end)
    |> list_of(min_length: 1, max_length: 5)
    |> map(fn code ->
      {nodes, edges, open} =
        Enum.reduce(code, {[%{"kind" => "initial"}], [], [{0, nil}]}, &step/2)

      nodes = [%{"kind" => "final"} | nodes]
      %{"nodes" => Enum.reverse(nodes), "edges" => into(open, length(nodes) - 1) ++ edges}
    end)
  end

  # `open`: from where the next step is reached.
  defp step(_code, {_nodes, _edges, []} = ended), do: ended

  defp step(code, {nodes, edges, open}) do
    at = length(nodes)
    edges = into(open, at) ++ edges

    case code do
      {:if, yes, no} ->
        so_far = {[%{"kind" => "decision"} | nodes], edges, [{at, "true"}]}
        {nodes, edges, open} = Enum.reduce(yes, so_far, &step/2)
        {nodes, edges, other} = Enum.reduce(no, {nodes, edges, [{at, "false"}]}, &step/2)
        {nodes, edges, open ++ other}

      {:loop, body} ->
        so_far = {[%{"kind" => "decision"} | nodes], edges, [{at, "true"}]}
        {nodes, edges, back} = Enum.reduce(body, so_far, &step/2)
        {nodes, into(back, at) ++ edges, [{at, "false"}]}

      kind ->
        {[%{"kind" => "#{kind}"} | nodes], edges, if(kind == :call, do: [{at, nil}], else: [])}
    end
  end

  defp into(open, to), do: for({from, guard} <- open, do: edge(from, to, guard))

  property "of several nodes, one always runs if no way to the end goes past all of them" do
    check all(
            flow <- code(),
            last = length(flow["nodes"]) - 1,
            picked <- list_of(integer(0..last), min_length: 1, max_length: 6),
            max_runs: 1000
          ) do
      next = next(slow(Map.put(flow, "regions", [])).edges)
      # A flow that only throws has no such way.
      if last in reach(next, 0) do
        nodes = for i <- Enum.uniq(picked), last in reach(next, i), i in reach(next, 0), do: i
        always? = last not in reach(Map.drop(next, nodes), 0) or last in nodes
        assert Flow.condition(Flow.read(flow), nodes) == :always == always?
      end
    end
  end

  property "conditions do not depend on the order of the edges" do
    check all(flow <- graph(), edges <- constant(flow["edges"]) |> map(&Enum.shuffle/1)) do
      read = Flow.read(flow)
      other = Flow.read(%{flow | "edges" => edges})

      for t <- 0..(length(flow["nodes"]) - 1),
          do: assert(Flow.condition(read, [t]) == Flow.condition(other, [t]))
    end
  end
end
