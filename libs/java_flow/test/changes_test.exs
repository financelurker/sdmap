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
  # `status` of each class, and `items` as a collection. `use` needs its object, and
  # `size` the collection in `lines`; `customer` and `lines` are loaded when needed.
  defp knowledge do
    %{
      source: fn key -> if key == @load, do: [{:result, nil, true}], else: [] end,
      field: fn class, field -> if field == "status", do: [{class, field}], else: [] end,
      collection: fn _class, field, kind -> if field == "items", do: [{kind, true}], else: [] end,
      settles: fn key -> if key == "p.Repo#keep(LObject;)V", do: 0 end,
      uses: fn key ->
        cond do
          key =~ "#use(" -> [{:on, :object}]
          key =~ "#size(" -> [{:on, :elements}]
          key =~ "#copy(" -> [{:given, :elements}]
          true -> []
        end
      end,
      loads: fn
        class, "customer", :object -> [{class, "customer"}]
        class, "lines", :elements -> [{class, "lines"}]
        _class, _field, _kind -> []
      end,
      built_in: &String.contains?(&1.key, "#_added_")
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

  test "what a method sets that a framework added is no change, but what it calls is loaded" do
    this = %{"this" => true}
    use = call("p.X#use()V", %{"on" => held("customer", this)})
    read = &method("p.Order#_#{&1}_text()V", [set(this), use])
    run = &method("p.A#run()V", [call(@load), call(&1.key, %{"on" => at(0)})])

    added = read.("added")

    assert changes([added, run.(added)]) == [
             {"p.A#run", 1, {:loads, {"p.Order", "customer"}}, false}
           ]

    own = read.("own")
    assert {"p.A#run", 1, @status, true} in changes([own, run.(own)])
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

  test "the work grows with the entities that go through the same generic classes" do
    count = fn n ->
      {methods, more} = generic(for i <- 1..n, do: "Order#{i}")
      java = classes(methods, more)
      types = Types.new(java)

      SdmapTest.CallCount.total([Changes, Classes, Types, SdmapReach.EveryWay], fn ->
        assert length(elem(Changes.find(java, types, knowledge()), 0)) == n
      end)
    end

    assert count.(200) < 2.2 * count.(100)
  end

  test "a method that many call is looked up once" do
    methods =
      for i <- 1..50, do: method("p.C#{i}#start()V", [call(@load), call(@load)])

    java = classes(methods, %{})
    types = Types.new(java)

    {_found, counts} =
      SdmapTest.CallCount.by_function(Changes, fn -> Changes.find(java, types, knowledge()) end)

    assert counts[{Changes, :facts, 3}] == 1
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

  defp held(field, of, class \\ "p.Order"), do: %{"field" => field, "of" => of, "in" => class}

  defp returned(key), do: [call(key), %{"kind" => "return", "value" => at(0)}]

  defp dispatched, do: %{"dispatch" => true, "from" => [@p0]}

  test "a call loads what a field of an object holds, at the place in the method that got it" do
    customer = {:loads, {"p.Order", "customer"}}
    lines = {:loads, {"p.Order", "lines"}}
    use = &call("p.Customer#use()V", %{"on" => &1})
    size = &call("java.util.List#size()I", %{"on" => &1})

    # What a method needs of its parameter counts where it is what a field holds.
    print = method("p.C#print(Lp/Customer;)V", [use.(@p0)], %{"parameters" => ["p.Customer"]})
    count = method("p.Order#count()V", [size.(held("lines", %{"this" => true}))])

    run =
      method("p.A#run()V", [
        call(@load),
        use.(held("customer", at(0))),
        call("p.C#print(Lp/Customer;)V", %{"from" => [at(0)]})
      ])

    given =
      method("p.A#given()V", [
        call(@load),
        call("p.C#print(Lp/Customer;)V", %{"from" => [held("customer", at(0))]}),
        call("p.Order#count()V", %{"on" => at(0)})
      ])

    copied =
      method("p.A#copied()V", [
        call(@load),
        call("p.X#copy(LList;)V", %{"from" => [held("lines", at(0))]})
      ])

    unknown = method("p.A#unknown(Lp/Order;)V", [use.(held("customer", @p0)), use.(@p0)])

    assert changes([print, count, run, given, copied, unknown]) == [
             {"p.A#copied", 1, lines, false},
             {"p.A#given", 1, customer, false},
             {"p.A#given", 2, lines, false},
             {"p.A#run", 1, customer, false}
           ]
  end

  test "the type of a generic service tells what it gives, and that what the call loads" do
    {methods, more} = generic(["Order", "Bill"])

    assert changes(methods, more) == [
             {"p.BillA#run", 1, {:loads, {"p.Bill", "customer"}}, false},
             {"p.OrderA#run", 1, {:loads, {"p.Order", "customer"}}, false}
           ]
  end

  # For each entity, `T Service.get()` of a service bound to it, and a printer that
  # `Base.print(Object)` calls among all others. A method gives one the result of the other.
  defp generic(entities) do
    get = method("p.Service#get()LObject;", returned(@load), %{"generic_returns" => "T"})
    base = method("p.Base#print(LObject;)V", [call("p.Printer#print(LObject;)V", dispatched())])

    methods =
      for name <- entities do
        use = call("p.Customer#use()V", %{"on" => held("customer", @p0, "p.#{name}")})
        key = "p.#{name}Printer#print(LObject;)V"
        service = call(get.key, %{"receiver" => "p.#{name}Service"})

        [
          method(key, [use], %{"parameters" => ["p.#{name}"]}),
          method("p.#{name}A#run()V", [service, call(base.key, %{"from" => [at(0)]})])
        ]
      end

    more =
      for name <- entities,
          class <- [
            {"p.#{name}", %{}},
            {"p.#{name}Printer", %{"interfaces" => ["p.Printer"]}},
            {"p.#{name}Service", %{"generic_interfaces" => ["p.Service<p.#{name}>"]}}
          ],
          into: %{
            "p.Service" => %{"type_parameters" => ["T"]},
            "p.Printer" => %{"kind" => "interface"}
          },
          do: class

    {[get, base | List.flatten(methods)], more}
  end

  test "only the first calls load what a field holds, one on each way" do
    size = call("java.util.List#size()I", %{"on" => held("lines", at(0))})
    after_it = method("p.A#twice()V", [call(@load), size, size])

    # if (…) lines.size(); else lines.size(); lines.size();
    edges = [{0, 1}, {1, 2}, {1, 3}, {2, 4}, {3, 4}, {4, 5}]
    either = [call(@load), %{"kind" => "decision"}, size, size, size]
    either = method("p.A#either()V", either, %{}, edges)

    assert for({name, at, _, _} <- changes([after_it, either]), do: {name, at}) ==
             [{"p.A#either", 2}, {"p.A#either", 3}, {"p.A#twice", 1}]
  end

  test "an object is new where a source is given it" do
    source = &if(&1 == "p.Repo#add(LObject;)V", do: [{{:argument, 0}, nil, true}], else: [])

    run =
      method("p.A#run()V", [
        %{"kind" => "create", "class" => "p.Order", "method" => "p.Order#<init>()V"},
        call("p.Repo#add(LObject;)V", %{"from" => [at(0)]}),
        set(at(0)),
        call("java.util.List#size()I", %{"on" => held("lines", at(0))})
      ])

    java = classes([run], %{})

    assert {[%{node: 2, meaning: @status}], []} =
             Changes.find(java, Types.new(java), %{knowledge() | source: source})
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
