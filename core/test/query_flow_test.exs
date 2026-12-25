# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.FlowTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query.Flow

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
    flow = nested()
    assert Flow.condition(flow, Flow.calls_to(flow, "X#check()V")) == :always
    assert Flow.condition(flow, Flow.calls_to(flow, "X#d()V")) == :always
    assert Flow.condition(flow, Flow.calls_to(flow, "X#a()V")) == ["if ok()"]
    assert Flow.condition(flow, Flow.calls_to(flow, "X#b()V")) == ["if ok()", "if more()"]
    assert Flow.condition(flow, Flow.calls_to(flow, "X#c()V")) == ["if not (ok())"]
    assert Flow.text(["if ok()", "if more()"]) == "if ok(), if more()"
    assert Flow.text(:always) == "always"
  end

  test "calls are found by method and by line" do
    flow = nested()
    assert Flow.calls_to(flow, "X#b()V") == [5]
    assert Flow.calls_at(flow, 13) == [5]
    assert Flow.calls_at(flow, 99) == []
    assert Flow.calls_at(nil, 13) == []
  end

  test "a node comes before another if it is on every path to it" do
    flow = nested()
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

    assert Flow.condition(flow, [4]) == ["if E is thrown"]
    assert Flow.condition(flow, [6]) == :always
    assert Flow.dependence(a, [3]) == [{1, "false"}]
    assert Flow.dependence(a, [4]) == [{:catch, "E"}]
    assert Flow.decision(a, 1).ends == %{"true" => nil, "false" => nil}
  end

  test "a step after a call that never returns depends on the check before it" do
    flow = thrown(call("java.lang.System#exit(I)V", 2), 8)
    assert Flow.dependence(Flow.analyze(flow), [3]) == [{1, "false"}]
    assert Flow.condition(flow, [6]) == :always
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

    assert Flow.condition(flow, [2]) == ["if ok()"]
    assert Flow.condition(flow, [3]) == :always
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

    assert Flow.condition(flow, [1]) == :always
    assert Flow.condition(flow, [3]) == ["if java.io.IOException is thrown"]
  end

  test "a missing or truncated flow tells nothing" do
    assert Flow.condition(nil, [1]) == nil
    assert Flow.condition(nested(), []) == nil
    assert Flow.condition(Map.put(nested(), "truncated", true), [3]) == nil
    assert Flow.condition(%{"nodes" => [%{"kind" => "initial"}], "edges" => []}, [0]) == nil
    refute Flow.before?(nil, 1, 2)
  end
end
