# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.UnchangedTest do
  # Not async: calls of the module by other tests would count as well.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.{Classes, Unchanged}
  alias SdmapSdk.Element

  @e %{"parameter" => 0}
  @save %{"kind" => "call", "method" => "p.Repo#save(Lp/E;)V", "from" => [@e]}

  defp call(method, more), do: Map.merge(%{"kind" => "call", "method" => method}, more)
  defp set(on), do: call("p.E#set(I)V", %{"on" => on, "from" => [%{"constant" => "1"}]})

  # One node after the other, or along `edges`.
  defp method(nodes, edges \\ nil, key \\ "p.A#run(Lp/E;)V") do
    edges = edges || for i <- 1..(length(nodes) - 1)//1, do: {i - 1, i}
    edges = for {from, to} <- edges, do: %{"from" => from, "to" => to}

    Element.new("function", "s", key,
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    )
  end

  # Whether the parameter is unchanged at the save among the nodes.
  defp unchanged?(nodes, edges \\ nil, getters \\ []) do
    at = Enum.find_index(nodes, &(&1 == @save))
    nodes |> method(edges) |> Unchanged.index(MapSet.new(getters)) |> Unchanged.at?(@e, at)
  end

  test "an object that nothing else gets is unchanged" do
    assert unchanged?([@save])
    assert unchanged?([set(%{"parameter" => 1}), @save, set(%{"this" => true})])
  end

  test "one that a node before or after gets may be changed" do
    keeps = %{"kind" => "write", "field" => "last", "value" => @e}
    adds = call("java.util.List#add(Ljava/lang/Object;)Z", %{"on" => %{"node" => 0}})
    creates = %{"kind" => "create", "method" => "p.Box#<init>(Lp/E;)V", "from" => [@e]}
    stores = %{"kind" => "write", "field" => "status", "of" => @e}
    part = set(%{"field" => "audit", "of" => @e})
    captures = call("p.A#lambda$0(Lp/E;)V", %{"lambda" => true, "from" => [@e]})

    for node <- [set(@e), keeps, Map.put(adds, "from", [@e]), creates, stores, part, captures] do
      refute unchanged?([node, @save])
      refute unchanged?([@save, node])
    end
  end

  test "one that a collection holds may be changed as its element" do
    next = call("java.util.Iterator#next()Ljava/lang/Object;", %{"objects" => [@e]})
    refute unchanged?([Map.delete(next, "objects"), @save] ++ [next, set(%{"node" => 2})])
  end

  test "a change on another way does not count, one in a loop does" do
    nodes = [%{"kind" => "decision"}, set(@e), @save, %{"kind" => "return"}]
    assert unchanged?(nodes, [{0, 1}, {0, 2}, {1, 3}, {2, 3}])
    refute unchanged?(nodes, [{0, 1}, {0, 2}, {1, 0}, {2, 3}])
  end

  test "what only looks at an object does not change it" do
    checks = call("java.util.Objects#requireNonNull(LObject;)LObject;", %{"from" => [@e]})
    id = call("p.E#id()J", %{"on" => @e})

    assert unchanged?([checks, @save])
    assert unchanged?([id, @save], nil, ["p.E#id"])
    refute unchanged?([id, @save])
    refute unchanged?([Map.put(id, "lambda", true), @save], nil, ["p.E#id"])
  end

  test "the result of a node is unchanged if nothing changes it, also through an Optional" do
    find = call("p.Repo#find(J)Ljava/util/Optional;", %{})
    get = call("java.util.Optional#get()LObject;", %{"on" => %{"node" => 0}})
    get = Map.put(get, "same_as", %{"node" => 0})
    result? = &Unchanged.at?(Unchanged.index(method(&1), MapSet.new()), %{"node" => 0}, 0)

    assert result?.([find, get])
    refute result?.([find, get, set(%{"node" => 1})])
    assert Unchanged.origin(%{"node" => 1}, {find, get}) == %{"node" => 0}
  end

  describe "getters" do
    defp getters(classes, methods) do
      units =
        for {key, attributes} <- classes do
          base = %{"kind" => "class", "interfaces" => []}
          Element.new("unit", "s", key, attributes: Map.merge(base, attributes))
        end

      functions =
        for {key, kinds, access} <- methods do
          [owner, _] = String.split(key, "#")
          method = method(Enum.map(kinds, &%{"kind" => &1}), nil, key)
          attributes = Map.put(method.attributes, "access", access)
          parent = Enum.find(units, &(&1.key == owner)).id
          %{method | attributes: attributes, parent: parent}
        end

      units |> Classes.index(functions) |> Unchanged.getters(units) |> Enum.sort()
    end

    @port {"p.Port", %{"kind" => "interface"}}
    @entity {"p.E", %{"interfaces" => ["p.Port"]}}

    test "only read fields, and count for the interfaces of the class" do
      assert getters([@port, @entity], [
               {"p.Port#id()J", [], ["abstract"]},
               {"p.E#id()J", ~w(initial read return final), []},
               {"p.E#next()J", ~w(initial read write return final), []},
               {"p.E#id(I)J", ~w(initial return final), []}
             ]) == ["p.E#id", "p.Port#id"]
    end

    test "are none if one class below does more" do
      methods = [
        {"p.E#id()J", ~w(read return), []},
        {"p.F#id()J", ~w(read write return), []}
      ]

      assert getters([@port, @entity, {"p.F", %{"interfaces" => ["p.Port"]}}], methods) == [
               "p.E#id"
             ]
    end

    test "are none if they give an object of the application, but an enum is a value" do
      methods = [{"p.E#part()Lp/Part;", ~w(read return), []}]
      assert getters([@entity, {"p.Part", %{}}], methods) == []
      assert getters([@entity, {"p.Part", %{"kind" => "enum"}}], methods) == ["p.E#part"]
    end
  end

  test "the walk grows linearly with the nodes, also if each changes the object" do
    calls = fn n ->
      # Each changes the parameter and the result of the one before.
      method = method(for i <- 1..n, do: Map.put(set(@e), "from", [%{"node" => max(i - 2, 0)}]))

      SdmapTest.CallCount.total(Unchanged, fn ->
        index = Unchanged.index(method, MapSet.new())
        refute Enum.any?(0..(n - 1), &Unchanged.at?(index, @e, &1))
      end)
    end

    assert calls.(400) / calls.(200) < 2.2
  end
end
