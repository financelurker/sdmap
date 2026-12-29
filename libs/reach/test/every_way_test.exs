# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.EveryWayTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapReach.EveryWay
  alias SdmapSdk.{Element, Link}

  # A flow of nodes of these kinds, each going on to the next but for a
  # throw and the ends, with more edges `{from, to}`.
  defp flow(kinds, edges \\ [], regions \\ []) do
    kinds = ["initial" | kinds] ++ ["return", "final"]

    on =
      for {kind, i} <- Enum.with_index(kinds), kind not in ["throw", "final"], do: {i, i + 1}

    %{
      "nodes" => Enum.map(kinds, &%{"kind" => &1}),
      "edges" => for({from, to} <- on ++ edges, do: %{"from" => from, "to" => to}),
      "regions" => for({nodes, h} <- regions, do: %{"nodes" => nodes, "handler" => h}),
      "truncated" => false
    }
  end

  test "a call one after the other is on every way, one behind a condition is not" do
    assert EveryWay.passes?(flow(["call"]), [1])
    # if (on) save();
    refute EveryWay.passes?(flow(["decision", "call", "merge"], [{1, 3}]), [2])
  end

  test "several calls together may be on every way" do
    # if (fresh) persist(); else merge();
    branches = flow(["decision", "call", "call", "merge"], [{1, 3}, {2, 4}])
    branches = Map.update!(branches, "edges", &List.delete(&1, %{"from" => 2, "to" => 3}))
    assert EveryWay.passes?(branches, [2, 3])
    refute EveryWay.passes?(branches, [2])
  end

  describe "put_runs/3" do
    # if (a) { 2 } else { 3 } 5
    defp runs(found) do
      flow = flow(["decision", "call", "call", "merge", "call"], [{1, 3}, {2, 4}])
      flow = Map.update!(flow, "edges", &List.delete(&1, %{"from" => 2, "to" => 3}))
      method = Element.new("function", "app", "p.A#run()V", attributes: %{"control_flow" => flow})
      EveryWay.put_runs(Link.join_places(%{}, found), found, method)["runs"]
    end

    defp at(node, attributes \\ %{}), do: Map.put(attributes, "nodes", [node])
    defp possible(node), do: at(node, %{"runs" => "possible"})

    test "a link is sure if one of its places surely has it on every way" do
      assert runs([at(5), possible(2)]) == nil
      assert runs([at(2), at(3), possible(5)]) == nil
      assert runs([at(2), possible(2)]) == nil
    end

    test "it is possible where only some ways surely have it" do
      assert runs([at(2), possible(3)]) == "possible"
      assert runs([possible(2), possible(3)]) == "possible"
    end

    test "of places that tell the object, each says it for itself" do
      operation = %{"operations" => [%{"operation" => "insert"}]}
      assert runs([at(5, operation), possible(2)]) == "possible"
    end

    test "all texts of a choice together are sure, one of them is not" do
      chosen = fn text ->
        Link.put_places(%{}, [{7, 5, {"c0", [text], 2}}])
      end

      assert runs([chosen.(0), chosen.(1)]) == nil
      assert runs([chosen.(0), possible(2)]) == "possible"
    end
  end

  test "a way that ends with an exception does not count" do
    # if (order == null) throw …; save();
    assert EveryWay.passes?(flow(["decision", "throw", "call"], [{1, 3}]), [3])
  end

  test "a call whose exception is caught may not have run" do
    # try { save(); } catch (…) { log(); }
    caught = flow(["call", "call", "merge"], [{1, 3}], [{[1], 2}])
    caught = Map.update!(caught, "edges", &List.delete(&1, %{"from" => 1, "to" => 2}))
    refute EveryWay.passes?(caught, [1])
    assert EveryWay.passes?(caught, [1, 2])

    # try { save(); } finally { close(); } throws on.
    closed = flow(["call", "call", "throw", "merge"], [{1, 4}], [{[1], 2}])
    closed = Map.update!(closed, "edges", &List.delete(&1, %{"from" => 1, "to" => 2}))
    assert EveryWay.passes?(closed, [1])
  end

  test "a throw goes where its edges say" do
    # try { if (bad) throw new A(); } catch (B) {…} save();
    thrown = flow(["decision", "throw", "call", "call"], [{1, 4}], [{[2], 3}])
    assert EveryWay.passes?(thrown, [4])
    refute EveryWay.passes?(thrown, [3])
  end

  test "a method reference may not run" do
    # orders.forEach(em::persist);
    given = flow(["call"])
    lambda = %{"kind" => "call", "lambda" => true}
    refute EveryWay.passes?(%{given | "nodes" => List.replace_at(given["nodes"], 1, lambda)}, [1])
  end

  test "nothing is known without nodes, without a flow or if it was cut" do
    refute EveryWay.passes?(flow(["call"]), [])
    refute EveryWay.passes?(nil, [1])
    refute EveryWay.passes?(%{flow(["call"]) | "truncated" => true}, [1])
  end

  property "a flow passes nodes if no way round them reaches the end" do
    check all(
            n <- integer(1..8),
            edges <- list_of({integer(0..n), integer(1..(n + 2))}, max_length: 12),
            nodes <- list_of(integer(1..n), min_length: 1, max_length: 3),
            max_runs: 300
          ) do
      flow = flow(List.duplicate("call", n), edges)
      next = Enum.group_by(flow["edges"], & &1["from"], & &1["to"])
      assert EveryWay.passes?(flow, nodes) == not reaches?(next, 0, n + 2, nodes, [])
    end
  end

  defp reaches?(_next, at, at, _avoid, _seen), do: true

  defp reaches?(next, at, to, avoid, seen) do
    at not in avoid and at not in seen and
      Enum.any?(Map.get(next, at, []), &reaches?(next, &1, to, avoid, [at | seen]))
  end

  test "the work grows with the flow" do
    calls = fn n ->
      flow = flow(List.duplicate("call", n), for(i <- 1..n, do: {i, n + 1}), [{1..n, n}])
      SdmapTest.CallCount.total(EveryWay, fn -> EveryWay.passes?(flow, [n + 1]) end)
    end

    assert calls.(2000) / calls.(1000) < 2.5
  end
end
