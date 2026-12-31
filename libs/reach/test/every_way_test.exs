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

  test "of several calls, the first ones have no other before them" do
    # if (fresh) 2 else 3; 4; 5
    branches = flow(["decision", "call", "call", "call", "call"], [{1, 3}, {2, 4}])
    branches = Map.update!(branches, "edges", &List.delete(&1, %{"from" => 2, "to" => 3}))
    assert EveryWay.first(branches, [2, 3, 4, 5]) == [2, 3]
    assert EveryWay.first(branches, [2, 4, 5]) == [2, 4]
    assert EveryWay.first(branches, [5]) == [5]
    assert EveryWay.first(%{branches | "truncated" => true}, [2, 4, 5]) == [2, 4, 5]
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

  describe "put_operations/3" do
    # The operations that are only possible, of a link with accesses at 2, 3 and 5.
    defp left_out(found, more \\ %{}) do
      flow = flow(["decision", "call", "call", "merge", "call"], [{1, 3}, {2, 4}])
      flow = Map.update!(flow, "edges", &List.delete(&1, %{"from" => 2, "to" => 3}))
      method = Element.new("function", "app", "p.A#run()V", attributes: %{"control_flow" => flow})
      operations = found |> Enum.flat_map(& &1["operations"]) |> Enum.uniq()
      joined = Map.put(more, "operations", operations)
      %{"operations" => operations} = EveryWay.put_operations(joined, found, method)
      for %{"operation" => name, "runs" => "possible"} <- operations, do: name
    end

    defp does(names), do: %{"operations" => for(n <- names, do: %{"operation" => n})}

    test "an operation of a sure link is possible where not every way surely has it" do
      create = at(5, does(["create"]))
      # persist(a); if (cancelled) remove(b);
      assert left_out([create, at(2, does(["delete"]))]) == ["delete"]
      assert left_out([at(2, does(["delete"])), create]) == ["delete"]
      # A cascade of the same call that may not delete.
      cascade = Map.put(does(["create", "delete"]), "runs", "possible")
      assert left_out([create, at(5, cascade)]) == ["delete"]
      assert left_out([does(["create"]), cascade]) == ["delete"]
    end

    test "a link that is joined again keeps what is possible, and the sure one wins" do
      # persist(a); if (x) remove(b); as one link, and a change stored at the end.
      left_out = %{"operation" => "delete", "runs" => "possible"}
      stored = %{"operations" => [%{"operation" => "create"}, left_out], "nodes" => [2, 5]}

      for {other, possible} <- [
            {at(5, does(["update"])), ["delete"]},
            {at(5, does(["delete"])), []},
            {at(3, does(["delete"])), ["delete"]}
          ],
          found <- [[stored, other], [other, stored]] do
        assert left_out(found) == possible
      end
    end

    test "of several, each on some ways only, one surely happens" do
      # if (fresh) persist(a); else merge(a);
      either = [at(2, does(["create"])), at(3, does(["update"]))]
      assert left_out(either) == []
      cascade = Map.put(does(["delete"]), "runs", "possible")
      assert left_out([Map.put(cascade, "nodes", [2]) | either]) == ["delete"]
    end

    test "one in each branch is sure, and a possible link says it for all" do
      delete = does(["delete"])
      assert left_out([at(5, does(["create"])), at(2, delete), at(3, delete)]) == []
      possible = %{"runs" => "possible"}
      assert left_out([at(2, delete), at(3, does(["create"]))], possible) == []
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

  test "the work grows with the accesses of a link" do
    calls = fn n ->
      kinds = ["create", "update", "delete"]
      flow = flow(List.duplicate("call", n))
      method = Element.new("function", "app", "p.A#run()V", attributes: %{"control_flow" => flow})
      found = for i <- 1..n, do: at(i, does([Enum.at(kinds, rem(i, 3))]))
      joined = does(kinds)

      SdmapTest.CallCount.total(EveryWay, fn -> EveryWay.put_operations(joined, found, method) end)
    end

    assert calls.(2000) / calls.(1000) < 2.5
  end
end
