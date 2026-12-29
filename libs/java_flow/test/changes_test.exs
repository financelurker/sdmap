# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaFlow.ChangesTest do
  # Not async: calls of the modules by other tests would count as well.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.{Changes, Classes, Types}
  alias SdmapSdk.Element

  @load "p.Repo#load()Ljava/lang/Object;"
  @p0 %{"parameter" => 0}

  # `load` gives an object, `keep` takes one over; the fields that count are
  # `status` of each class, and `items` as a collection.
  defp knowledge do
    %{
      source: fn key -> if key == @load, do: [{:result, nil, true}], else: [] end,
      field: fn class, field -> if field == "status", do: [{class, field}], else: [] end,
      collection: fn _class, field, kind -> if field == "items", do: [{kind, true}], else: [] end,
      settles: fn key -> if key == "p.Repo#keep(LObject;)V", do: 0 end
    }
  end

  defp call(method, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method}, more)

  defp set(of, class \\ "p.Order"),
    do: %{"kind" => "write", "field" => "status", "class" => class, "of" => of}

  defp at(i), do: %{"node" => i}

  # A method with one node after the other, or along `edges`.
  defp method(key, nodes, more \\ %{}, edges \\ nil) do
    nodes = nodes ++ [%{"kind" => "final"}]
    edges = edges || for i <- 1..(length(nodes) - 1)//1, do: {i - 1, i}
    edges = for {from, to} <- edges, do: %{"from" => from, "to" => to}
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    [class, _] = String.split(key, "#")

    Element.new("function", "s", key,
      parent: class,
      attributes: Map.merge(%{"control_flow" => flow}, more)
    )
  end

  defp classes(methods, more) do
    keys = methods |> Enum.map(& &1.parent) |> Enum.uniq()

    units =
      for key <- Enum.uniq(keys ++ Map.keys(more)) do
        base = %{"kind" => "class", "interfaces" => [], "access" => []}
        unit = Element.new("unit", "s", key, attributes: Map.merge(base, more[key] || %{}))
        %{unit | id: key}
      end

    Classes.index(units, methods)
  end

  # The changes as {method, node, meaning, sure}.
  defp changes(methods, more \\ %{}) do
    java = classes(methods, more)

    for c <- elem(Changes.find(java, Types.new(java), knowledge()), 0) do
      {c.method.key |> String.split("(") |> hd(), c.node, c.meaning, c.sure}
    end
  end

  @status {"p.Order", "status"}

  test "a change of an object that a source gave, also in a method that gets it" do
    pay = method("p.Clerk#pay(Lp/Order;)V", [set(@p0)], %{"parameters" => ["p.Order"]})
    run = method("p.A#run()V", [call(@load), set(at(0)), call(pay.key, %{"from" => [at(0)]})])
    other = method("p.A#other(Lp/Order;)V", [set(@p0)])

    assert changes([pay, run, other]) == [
             {"p.A#run", 1, @status, true},
             {"p.A#run", 2, @status, true}
           ]
  end

  test "a change that the called method makes only sometimes is possible" do
    edges = [{0, 1}, {0, 2}, {1, 2}]
    pay = method("p.Clerk#pay(Lp/Order;)V", [%{"kind" => "decision"}, set(@p0)], %{}, edges)
    run = method("p.A#run()V", [call(@load), call(pay.key, %{"from" => [at(0)]})])

    assert changes([pay, run]) == [{"p.A#run", 1, @status, false}]
  end

  test "nodes keep their number if others before them never run" do
    edges = [{0, 2}, {2, 3}]
    run = method("p.A#run()V", [call(@load), call("p.X#x()V"), set(at(0))], %{}, edges)
    assert changes([run]) == [{"p.A#run", 2, @status, true}]
  end

  test "a change is part of a later call that takes the object over on every way" do
    keep = call("p.Repo#keep(LObject;)V", %{"from" => [at(0)]})
    assert changes([method("p.A#run()V", [call(@load), set(at(0)), keep])]) == []

    assert changes([method("p.A#run()V", [call(@load), keep, set(at(0))])]) ==
             [{"p.A#run", 2, @status, true}]

    maybe = [call(@load), set(at(0)), %{"kind" => "decision"}, keep]
    edges = [{0, 1}, {1, 2}, {2, 3}, {2, 4}, {3, 4}]

    assert changes([method("p.A#run()V", maybe, %{}, edges)]) ==
             [{"p.A#run", 1, @status, true}]
  end

  test "an element that a collection of the object gets or loses" do
    items = %{"field" => "items", "of" => at(0), "in" => "p.Order"}
    add = call("java.util.List#add(LObject;)Z", %{"on" => items})
    clear = call("java.util.List#clear()V", %{"on" => items})

    assert changes([method("p.A#run()V", [call(@load), add, clear])]) ==
             [{"p.A#run", 1, :add, true}, {"p.A#run", 2, :remove, true}]
  end

  test "of the methods a call may run, only those that take an object of the class count" do
    update = "p.Base#update(LObject;)V"
    base = %{"access" => ["abstract"]}
    more = %{"p.Base" => base, "p.Orders" => %{"super" => "p.Base"}}
    more = Map.put(more, "p.Tags", %{"super" => "p.Base"})

    updates =
      for {class, entity} <- [{"p.Orders", "p.Order"}, {"p.Tags", "p.Tag"}],
          do:
            method("#{class}#update(LObject;)V", [set(@p0, entity)], %{"parameters" => [entity]})

    get = call("p.Order#id()J", %{"on" => at(0)})
    sent = call(update, %{"on" => %{"parameter" => 0}, "from" => [at(0)], "dispatch" => true})
    run = method("p.A#run(Lp/Base;)V", [call(@load), get, sent])
    open = method("p.Base#update(LObject;)V", [], %{"access" => ["abstract"]})
    more = Map.merge(more, %{"p.Order" => %{}, "p.Tag" => %{}})

    assert changes([open, run | updates], more) == [{"p.A#run", 2, @status, false}]
  end

  # `n` methods that hand an object on, each to the next one and the last to
  # the first, and as many that load one.
  defp circle(n) do
    for i <- 1..n, node <- [:step, :start] do
      next = "p.C#{rem(i, n) + 1}#step(Lp/Order;)V"

      case node do
        :step ->
          nodes = [%{"kind" => "decision"}, call(next, %{"from" => [@p0]}), set(@p0)]
          edges = [{0, 1}, {0, 2}, {1, 2}, {2, 3}]
          method("p.C#{i}#step(Lp/Order;)V", nodes, %{"parameters" => ["p.Order"]}, edges)

        :start ->
          method("p.C#{i}#start()V", [call(@load), call(next, %{"from" => [at(0)]})])
      end
    end
  end

  test "methods that call each other in a circle, with work that grows with their number" do
    count = fn n ->
      java = classes(circle(n), %{})
      types = Types.new(java)
      modules = [Changes, SdmapReach.CalleesFirst, SdmapReach.EveryWay]

      SdmapTest.CallCount.total(modules, fn ->
        assert length(elem(Changes.find(java, types, knowledge()), 0)) == n
      end)
    end

    assert count.(400) < 2.1 * count.(200)
  end

  test "an object of one of many classes stays a possible change" do
    classes = for i <- 1..12, do: "p.E#{i}"

    knowledge = %{
      knowledge()
      | source: fn
          "p.Repo#" <> rest -> [{:result, "p." <> hd(String.split(rest, "(")), true}]
          _ -> []
        end
    }

    loads =
      for class <- classes,
          do:
            method("#{class}Dao#load()LObject;", [
              call("p.Repo#" <> String.replace_prefix(class, "p.", "") <> "()LObject;"),
              %{"kind" => "return", "value" => at(0)}
            ])

    open = method("p.Dao#load()LObject;", [], %{"access" => ["abstract"]})
    load = call("p.Dao#load()LObject;", %{"on" => %{"parameter" => 0}, "dispatch" => true})
    run = method("p.A#run(Lp/Dao;)V", [load, set(at(0))])
    more = Map.new(classes, &{&1 <> "Dao", %{"super" => "p.Dao"}})
    java = classes([open, run | loads], Map.put(more, "p.Dao", %{"access" => ["abstract"]}))

    assert {[%{node: 1, meaning: @status, sure: false} = change], []} =
             Changes.find(java, Types.new(java), knowledge)

    assert change.method.key == run.key
  end

  test "tells the methods calling each other that are not read to the end" do
    java = classes(circle(3), %{})
    assert {_, []} = Changes.find(java, Types.new(java), knowledge())

    # Each hands its object to the next one, and only the last changes it.
    chain = fn n ->
      for i <- 1..n do
        next = call("p.C#{rem(i, n) + 1}#step(Lp/Order;)V", %{"from" => [@p0]})
        nodes = [%{"kind" => "decision"}, if(i == 1, do: set(@p0), else: call(@load)), next]
        method("p.C#{i}#step(Lp/Order;)V", nodes, %{"parameters" => ["p.Order"]})
      end
    end

    java = classes(chain.(12), %{})
    {_, open} = Changes.find(java, Types.new(java), knowledge())
    assert length(open) == 12
  end
end
