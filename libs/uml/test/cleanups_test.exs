# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.CleanupsTest do
  use ExUnit.Case, async: true

  alias SdmapUml.Cleanups

  defp edge(from, to), do: %{"from" => from, "to" => to}
  defp edge(from, to, guard), do: %{"from" => from, "to" => to, "guard" => guard}
  defp call(name), do: %{"kind" => "call", "method" => "X##{name}()V"}
  defp kind(kind), do: %{"kind" => kind}

  # try { if (p()) return; a(); } finally { b(); } c();
  defp flow do
    %{
      "nodes" => [
        kind("initial"),
        %{"kind" => "decision", "condition" => "p()"},
        call("b"),
        kind("return"),
        call("a"),
        call("b"),
        call("b"),
        kind("throw"),
        call("c"),
        kind("return"),
        kind("final")
      ],
      "edges" => [
        edge(0, 1),
        edge(1, 2, "true"),
        edge(1, 4, "false"),
        edge(2, 3),
        edge(3, 10),
        edge(4, 5),
        edge(5, 8),
        edge(6, 7),
        edge(8, 9),
        edge(9, 10)
      ],
      "regions" => [%{"nodes" => [1, 4], "handler" => 6, "exception" => "any"}],
      "cleanups" => [%{"copies" => [[2], [5], [6]]}],
      "truncated" => false
    }
  end

  test "leads all ways into one copy, and each on with its guard" do
    once = Cleanups.once(flow())

    assert Enum.drop(once["nodes"], 11) == [
             %{"kind" => "decision", "condition" => ""},
             kind("merge")
           ]

    assert once["edges"] == [
             edge(0, 1),
             edge(1, 4, "false"),
             edge(1, 12, "true"),
             edge(2, 11),
             edge(3, 10),
             edge(4, 12),
             edge(8, 9),
             edge(9, 10),
             edge(11, 3, "return"),
             edge(11, 7, "exception"),
             edge(11, 8, "next"),
             edge(12, 2)
           ]

    assert once["regions"] == [%{"nodes" => [1, 4], "handler" => 2, "exception" => "any"}]
    refute is_map_key(once, "cleanups")
  end

  test "a copy that nothing reaches is none" do
    # The try always ends the program: only the handler's copy is left.
    flow = %{flow() | "edges" => [edge(0, 1), edge(1, 4), edge(6, 7)]}
    assert Cleanups.once(flow) == Map.delete(flow, "cleanups")
  end

  test "a cleanup within another one goes with its copy" do
    nodes = [kind("initial")] ++ Enum.map(~w(a b c b c b c b c), &call/1) ++ [kind("final")]

    # try { a(); } finally { try { b(); } finally { c(); } }
    flow = %{
      "nodes" => nodes,
      "edges" => [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3),
        edge(3, 10),
        edge(6, 7),
        edge(7, 10)
      ],
      "regions" => [
        %{"nodes" => [1], "handler" => 6, "exception" => "any"},
        %{"nodes" => [2], "handler" => 5, "exception" => "any"},
        %{"nodes" => [6], "handler" => 9, "exception" => "any"}
      ],
      "cleanups" => [
        %{"copies" => [[2, 3, 5], [6, 7, 9]]},
        %{"copies" => [[3], [5]]},
        %{"copies" => [[7], [9]]}
      ],
      "truncated" => false
    }

    once = Cleanups.once(flow)
    linked = Enum.flat_map(once["edges"], &[&1["from"], &1["to"]])
    assert Enum.filter(1..9, &(&1 in linked)) == [1, 2, 3]
    assert Enum.map(once["regions"], & &1["handler"]) == [2, 3]
  end

  test "a close() that fails after an exception goes on with that exception" do
    # try (r) { a(); } b();
    flow = %{
      "nodes" =>
        [kind("initial"), call("a"), kind("merge"), call("close"), call("close")] ++
          [call("addSuppressed"), kind("merge"), kind("throw"), call("b"), kind("final")],
      "edges" => [
        edge(0, 1),
        edge(1, 2),
        edge(2, 3),
        edge(3, 8),
        edge(4, 6),
        edge(5, 6),
        edge(6, 7),
        edge(8, 9)
      ],
      "regions" => [
        %{"nodes" => [1], "handler" => 4, "exception" => "java.lang.Throwable"},
        %{"nodes" => [4], "handler" => 5, "exception" => "java.lang.Throwable"}
      ],
      "cleanups" => [%{"copies" => [[2, 3], [4, 5, 6]]}],
      "truncated" => false
    }

    assert [failing, thrown] = Cleanups.once(flow)["regions"]
    assert failing == %{"nodes" => [3], "handler" => 7, "exception" => "java.lang.Throwable"}
    assert thrown["nodes"] == [1]
  end

  test "a control flow without copies stays as it is" do
    flow = Map.delete(flow(), "cleanups")
    assert Cleanups.once(flow) == flow
  end
end
