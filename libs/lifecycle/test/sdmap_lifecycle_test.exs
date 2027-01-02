# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycleTest do
  use ExUnit.Case, async: true

  alias SdmapLifecycle.TestMap
  alias SdmapSdk.{Element, Link}

  @entry "POST /main"
  @empty %{
    "nodes" => [%{"kind" => "initial"}, %{"kind" => "return"}],
    "edges" => [%{"from" => 0, "to" => 1}],
    "regions" => []
  }
  @pay [{:find, :a}, {:if, :a, :not_in, ["NEW"], [:throw], []}, {:set, :a, "PAID"}, {:save, :a}]

  defp usage(steps, opts \\ []), do: TestMap.usage(%{main: steps}, opts)
  defp status(name), do: TestMap.constant(name)
  defp access(kinds), do: %{"entry" => @entry, "operations" => kinds}

  defp possible(kinds, reason, function, line),
    do:
      Map.merge(access(kinds), %{
        "runs" => "possible",
        "reason" => reason,
        "at" => %{"function" => function, "line" => line}
      })

  test "an entry takes a status from one value to another, and needs the first" do
    {usage, needs} = usage(@pay)
    assert usage["accesses"] == [access(["read"]), access(["update"])]

    assert usage["fields"] == [
             %{
               "field" => "status",
               "changes" => [
                 %{"entry" => @entry, "from" => status("NEW"), "to" => status("PAID")}
               ],
               "needs" => [%{"entry" => @entry, "in" => [status("NEW")]}]
             }
           ]

    assert needs == [%{"dataset" => "orders", "field" => "status", "in" => [status("NEW")]}]
  end

  test "the same steps in functions of their own give the same" do
    split = %{
      main: [{:find, :a}, {:call, :check, :a}, {:call, :store, :a}],
      check: [{:if, :given, :not_in, ["NEW"], [:throw], []}],
      store: [{:set, :given, "PAID"}, {:save, :given}]
    }

    assert TestMap.usage(split) == usage(@pay)
  end

  describe "a call of a method without code" do
    @first [{:set, :given, "PAID"}, {:save, :given}]
    @second [{:set, :given, "SHIPPED"}, {:save, :given}]

    defp works(object, functions),
      do: Map.put(functions, :main, [{:find, :a}, {:work, object, :a}])

    test "says the same as a direct one if the map knows what runs" do
      direct = usage([{:find, :a}, {:set, :a, "PAID"}, {:save, :a}])

      for object <- [:first, :below],
          functions <- [%{first: @first}, %{first: @first, second: @second}],
          do: assert(TestMap.usage(works(object, functions)) == direct)
    end

    test "is only possible if the map does not know the object or several may run" do
      for {object, functions} <- [
            unknown: %{first: @first},
            either: %{first: @first, second: @second}
          ] do
        {usage, _} = TestMap.usage(works(object, functions))

        assert [%{"runs" => "possible", "reason" => "dispatch", "at" => %{"function" => "main"}}] =
                 for(a <- usage["accesses"], a["operations"] != ["read"], do: a)
      end
    end

    test "is only possible if that method does something in the map itself" do
      proxy = fn _find, table ->
        port = Element.new("unit", "app", "x.Port", name: "x.Port")
        work = Element.new("function", "app", "x.Port#work()", name: "work", parent: port.id)
        {[], [Link.new("writes", work.id, table.id)]}
      end

      {usage, _} = TestMap.usage(works(:first, %{first: @first}), more: proxy)
      assert Enum.any?(usage["accesses"], &(&1["reason"] == "dispatch"))
    end

    # Beside the classes of `functions`, x.O implements the called method: an
    # interface of which a framework makes the object, and which writes the log.
    defp framework(object, functions) do
      log = Element.new("dataset", "app", "sql - log", name: "log")

      {elements, links} = TestMap.map(works(object, functions))
      port = Enum.find(elements, &(&1.key == "x.Port#work()"))
      above = %{"kind" => "interface", "interfaces" => ["x.Port"]}
      unit = Element.new("unit", "app", "x.O", name: "O", attributes: above)
      bean = Element.new("component", "app", "x.O", name: "O")
      work = Element.new("function", "app", "x.O#work()", name: "work", parent: unit.id)

      more = [
        Link.new("represents", bean.id, unit.id),
        Link.new("implements", work.id, port.id),
        Link.new("writes", work.id, log.id)
      ]

      {elements, _} = TestMap.evaluate({[log, unit, bean, work | elements], more ++ links})

      for name <- ["log", "orders"] do
        usage = Enum.find(elements, &(&1.name == name)).attributes["usage"]
        for(%{"reason" => reason} <- usage["accesses"] || [], do: reason)
      end
    end

    test "leaves to the caller what a framework does through one of several interfaces" do
      assert framework(:unknown, %{first: @first}) == [[], ["dispatch"]]
    end

    test "says for each entry what the call runs for it" do
      functions = %{first: @first, second: @second}

      for {name, status} <- [first: "PAID", second: "SHIPPED"] do
        {elements, _} = TestMap.map(works(:unknown, functions))
        class = Enum.find(elements, &(&1.key == "x.#{String.capitalize("#{name}")}"))
        work = Enum.find(elements, &(&1.parent == class.id))

        direct = usage([{:find, :a}, {:set, :a, status}, {:save, :a}])
        find = Enum.find(elements, &(&1.key == "x.Orders#find()"))
        calls = {:main, [find.id, work.id]}
        assert TestMap.usage(works(:unknown, functions), calls: calls) == direct
      end
    end

    test "leaves out what a method does before it gets to the entry" do
      log = Element.new("dataset", "app", "sql - log", name: "log")
      steps = [{:find, :a}, {:set, :a, "PAID"}, {:save, :a}]
      {elements, links} = TestMap.map(%{main: [{:merge, :b} | steps]})
      [main, find, save] = for n <- ~w(main find save), do: Enum.find(elements, &(&1.name == n))
      links = [Link.new("writes", main.id, log.id, %{"nodes" => [0]}) | links]

      accesses = fn attributes ->
        links =
          for l <- links, do: if(l.type == "exposes", do: %{l | attributes: attributes}, else: l)

        {elements, _} = TestMap.evaluate({[log | elements], links})

        of =
          for %{type: "dataset"} = e <- elements, into: %{}, do: {e.name, e.attributes["usage"]}

        for name <- ["log", "orders"], do: length((of[name] || %{})["accesses"] || [])
      end

      assert accesses.(%{}) == [1, 3]
      named = %{"calls" => %{main.id => [find.id, save.id]}, "uses" => %{main.id => []}}
      assert accesses.(named) == [0, 2]
    end

    test "names what runs round the method that it reaches" do
      audit = Element.new("function", "app", "x.Audit#round()", name: "round")
      log = Element.new("dataset", "app", "sql - log", name: "log")

      {elements, links} =
        TestMap.map(works(:first, %{first: @first}))

      work = Enum.find(elements, &(&1.key == "x.First#work()"))
      flow = %{"nodes" => [%{"kind" => "initial"}, %{"kind" => "return"}], "edges" => []}
      flow = Map.merge(flow, %{"edges" => [%{"from" => 0, "to" => 1}], "regions" => []})
      audit = %{audit | attributes: %{"control_flow" => flow}}

      more = [
        Link.new("intercepts", audit.id, work.id, %{"phase" => "before"}),
        Link.new("writes", audit.id, log.id)
      ]

      {elements, _} = TestMap.evaluate({[audit, log | elements], more ++ links})

      accesses = fn name ->
        Enum.find(elements, &(&1.name == name)).attributes["usage"]["accesses"]
      end

      assert [%{"reason" => "calls"}] = accesses.("log")
      assert [nil, nil] = Enum.map(accesses.("orders"), & &1["reason"])
    end
  end

  test "a function that never returns limits what goes on like an exception in its place" do
    program = fn step ->
      [
        {:make, :b, "NEW"},
        {:find, :a},
        {:save, :b},
        {:find, :a},
        {:if, :a, :in, ["NEW"], [step], []}
      ]
    end

    changes = fn {usage, _} ->
      for c <- hd(usage["fields"])["changes"], do: Map.delete(c, "at")
    end

    assert [%{"runs" => "possible", "reason" => "condition"}] =
             direct = changes.(usage(program.(:throw)))

    called = %{main: program.({:call, :never, :a}), never: [:throw]}
    assert changes.(TestMap.usage(called)) == direct
  end

  test "names the function of the map for what it does for the constant of a call" do
    # What main() gives decides in mark(), which therefore counts for this call alone.
    paid = %{"constant" => "2"}

    program = %{
      main: [{:find, :a}, {:call, :mark, :a, paid}],
      mark: [{:if, :given, :in, [paid], [{:set_any, :given, "PAID"}, {:save, :given}], []}]
    }

    {elements, links} = TestMap.map(program)
    given = &if(&1["when"], do: put_in(&1["when"]["tests"], %{"parameter" => 2}), else: &1)

    elements =
      for e <- elements do
        if e.name == "mark",
          do:
            update_in(e.attributes["control_flow"]["edges"], fn all -> Enum.map(all, given) end),
          else: e
      end

    targets = SdmapReach.CallTargets.find(elements, links)
    assert map_size(SdmapReach.CallTargets.given(targets).variants) == 1

    {elements, _links} = TestMap.evaluate({elements, links})
    [mark, orders] = for name <- ~w(mark orders), do: Enum.find(elements, &(&1.name == name))
    assert %{"fields" => [%{"open" => [%{"at" => at}]}]} = orders.attributes["usage"]
    assert at["function"] == mark.id
  end

  test "any link of an entry counts, a call from inside does not" do
    for role <- ~w(listens handles offers),
        do: assert(usage(@pay, role: role) == usage(@pay))

    assert {nil, []} = usage(@pay, role: "requests")
  end

  test "what a value may be before, and which are left out" do
    steps = [{:find, :a}, {:if, :a, :in, ["PAID", "NEW"], [:throw], []}, {:delete, :a}]
    {%{"fields" => [field]}, needs} = usage(steps)
    but = [status("NEW"), status("PAID")]
    any = %{"any" => true, "except" => but}

    assert field["changes"] == [
             %{"entry" => @entry, "from" => any, "to" => %{"absent" => true}}
           ]

    assert field["needs"] == [%{"entry" => @entry, "not_in" => but}]
    assert [%{"not_in" => ^but}] = needs
  end

  describe "to save an object" do
    @both ["create", "update"]

    test "that is new creates a record, unless its key is set" do
      new = [{:make, :a, "NEW", :no_id}, {:save, :a}]
      {usage, []} = usage(new)
      assert usage["accesses"] == [access(["create"])]

      assert [%{"changes" => [%{"from" => %{"absent" => true}, "to" => to}]}] = usage["fields"]
      assert to == status("NEW")

      {usage, []} = usage([{:make, :a, "NEW"}, {:save, :a}])
      assert usage["accesses"] == [access(@both)]

      assert [%{"changes" => [%{"from" => %{"absent" => true}}, %{"from" => %{"any" => true}}]}] =
               usage["fields"]
    end

    test "creates a record if the version decides and is not set, with a key too" do
      steps = [{:make, :a, "NEW"}, {:save, :a}]
      {usage, _} = usage(steps, saved: %{"if_unset" => ["version"]})
      assert usage["accesses"] == [access(["create"])]
      assert [%{"changes" => [%{"from" => %{"absent" => true}}]}] = usage["fields"]
    end

    test "may delete records, that one only if code touches what it consists of" do
      changes = fn steps ->
        program = %{main: steps, taking: [{:take, :given}]}
        {usage, _} = TestMap.usage(program, cascades: true)
        delete = %{"entry" => @entry, "operations" => ["delete"], "runs" => "possible"}
        assert delete in usage["accesses"]
        [%{"changes" => changes}] = usage["fields"]
        for c <- changes, do: {c["from"], c["to"], c["runs"]}
      end

      [any, absent, paid] = [%{"any" => true}, %{"absent" => true}, status("PAID")]
      find = [{:find, :a}, {:set, :a, "PAID"}]
      assert changes.(find ++ [{:save, :a}]) == [{any, paid, nil}]
      assert changes.(find ++ [{:take, :a}, {:save, :a}]) == [{any, paid, "possible"}]

      assert changes.(find ++ [{:take, :a, :in_new}, {:save, :a}]) == [{any, paid, "possible"}]

      # A new object may have the key of a record, whose items it lacks.
      assert changes.([{:make, :a, "PAID", :no_id}, {:save, :a}]) == [{absent, paid, nil}]

      assert changes.([{:make, :a, "PAID"}, {:save, :a}]) ==
               [{absent, paid, "possible"}, {any, paid, "possible"}]
    end

    test "is not sure where the framework sets the key, or the map does not say what decides" do
      steps = [{:make, :a, "NEW"}, {:save, :a}]

      for opts <- [[id: %{"generated" => true}], [saved: %{"if_unset" => nil}]] do
        {%{"accesses" => accesses, "fields" => [%{"changes" => changes}]}, _} = usage(steps, opts)
        assert accesses == [access(@both)]
        assert [_, _] = changes
        assert Enum.all?(changes, &match?(%{"runs" => "possible", "reason" => "object"}, &1))
      end
    end

    test "that comes from the caller of the entry sets values that the map does not tell" do
      {usage, []} = usage([{:save, :given}])
      assert [%{"changes" => changes}] = usage["fields"]
      assert Enum.all?(changes, &(&1["to"] == %{"unknown" => true} and &1["reason"] == "object"))
    end
  end

  describe "a call in a transaction that only reads" do
    # The calls of a function that saves, by its name.
    defp reading(name),
      do: [
        order: fn list ->
          Enum.map(list, fn
            %{type: "calls", to: to} = l ->
              if to in name, do: put_in(l.attributes["persists"], "possible"), else: l

            other ->
              other
          end)
        end
      ]

    defp ids(names) do
      {elements, _} = TestMap.map(%{main: @pay, pay: @pay})
      for e <- elements, e.type == "function", e.name in names, do: e.id
    end

    test "may not store what the called function writes" do
      {usage, _} = usage(@pay, reading(ids(["save"])))
      assert access(["read"]) in usage["accesses"]

      assert [%{"operations" => ["update"], "runs" => "possible", "reason" => "transaction"}] =
               usage["accesses"] -- [access(["read"])]

      assert [%{"changes" => [change]}] = usage["fields"]
      assert %{"runs" => "possible", "reason" => "transaction", "to" => paid} = change
      assert paid == status("PAID")
    end

    test "does not say that it stays after an exception" do
      {usage, _} =
        usage([{:find, :a}, {:save, :a}, {:hidden, [:throw], []}], reading(ids(["save"])))

      assert [%{"reason" => "transaction"} = write] = usage["accesses"] -- [access(["read"])]
      refute write["stays"]
    end

    test "stores all but what goes to relational tables" do
      in_a_file = fn elements ->
        Enum.map(elements, fn
          %{name: "orders"} = e -> put_in(e.attributes["contract"]["technology"], "file")
          e -> e
        end)
      end

      order = fn
        [%{type: _, from: _} | _] = links -> reading(ids(["save"]))[:order].(links)
        elements -> in_a_file.(elements)
      end

      {usage, _} = usage(@pay, order: order)
      assert access(["update"]) in usage["accesses"]
    end

    test "loses nothing where the function runs in a loop" do
      steps = %{main: [{:loop, [{:call, :pay, :a}]}], pay: @pay}
      {usage, _} = TestMap.usage(steps)
      {marked, _} = TestMap.usage(steps, reading(ids(["save"])))
      kinds = fn usage -> for a <- usage["accesses"], do: a["operations"] end
      assert kinds.(marked) == kinds.(usage)
    end
  end

  test "does not write a column that is only written with a new record, or only later" do
    {usage, needs} = usage(@pay, status: %{"written_on" => ["create"]})
    assert access(["update"]) in usage["accesses"]
    assert [%{"in" => [new]}] = needs
    assert new == status("NEW")
    assert [%{"open" => [%{"reason" => "unsaved", "sets" => sets}]} = field] = usage["fields"]
    assert sets == [status("PAID")]
    refute field["changes"]

    make = [{:make, :a, "NEW", :no_id}, {:save, :a}]
    {usage, _} = usage(make, status: %{"written_on" => ["update"]})
    assert [%{"changes" => [%{"to" => %{"unknown" => true}}]}] = usage["fields"]
  end

  test "names a write of an object that the map does not tell, whatever comes before or after" do
    open = %{"entry" => @entry, "sets" => [%{"unknown" => true}], "reason" => "object"}
    {usage, _} = usage([{:make, :a, "PAID"}, {:merge, :a}])
    assert usage["accesses"] == [access(["create", "update"])]
    assert [%{"open" => [found]}] = usage["fields"]
    assert Map.delete(found, "at") == open

    # What is there when it is read later may come from it.
    {usage, needs} = usage([{:make, :b, "PAID"}, {:merge, :b} | @pay])
    assert needs == []
    refute Enum.any?(usage["fields"], & &1["needs"])
  end

  test "a value that is saved and then changed again was saved" do
    advance = [
      {:find, :a},
      {:if, :a, :in, ["NEW"], [{:call, :put, :a}],
       [{:if, :a, :in, ["PAID"], [{:set, :a, "SHIPPED"}, {:save, :a}], []}]}
    ]

    program = %{
      main: [{:make, :x, "NEW"}, {:call, :advance, :x}, {:call, :advance, :x}],
      advance: advance,
      put: [{:set, :given, "PAID"}, {:save, :given}]
    }

    {%{"fields" => [field]}, _} = TestMap.usage(program)

    assert Enum.map(field["changes"], &{&1["from"], &1["to"]}) == [
             {status("NEW"), status("SHIPPED")},
             {status("PAID"), status("SHIPPED")}
           ]

    refute field["open"]
  end

  test "names a value that is set, but not saved" do
    {usage, _} = usage(List.delete(@pay, {:save, :a}))
    assert usage["accesses"] == [access(["read"])]
    assert [%{"open" => [open]} = field] = usage["fields"]
    refute field["changes"]
    assert %{"sets" => [paid], "reason" => "unsaved", "at" => %{"function" => "main"}} = open
    assert paid == status("PAID")
  end

  test "names several values that the map does not tell once" do
    [one, other] = for i <- [2, 3], do: %{"parameter" => i}
    either = [{:find, :a}, {:hidden, [{:set, :a, one}], [{:set, :a, other}]}]
    any = [{:find, :a}, {:set_any, :a, one}, {:set_any, :a, other}, {:save, :a}]

    for {steps, reason} <- [{either, "unsaved"}, {any, "object"}] do
      {usage, _} = usage(steps)
      assert [%{"open" => [%{"reason" => ^reason, "sets" => sets}]}] = usage["fields"]
      assert sets == [%{"unknown" => true}]
    end
  end

  describe "a change of an object that the map does not know" do
    @set_any {:set_any, :a, "SHIPPED"}

    # The values that `NEW` surely or possibly becomes, and what is open.
    defp becomes(program, opts \\ []) do
      {usage, needs} = TestMap.usage(program, opts)
      assert [%{"in" => [new]}] = needs
      assert new == status("NEW")
      [%{"changes" => changes} = field] = usage["fields"]

      {for(%{"from" => ^new} = c <- changes, into: %{}, do: {c["to"], c["runs"]}),
       field["open"] || []}
    end

    defp surely(name), do: %{status(name) => nil}
    defp either, do: %{status("PAID") => "possible", status("SHIPPED") => "possible"}

    test "may be one of the object that is saved after it" do
      {before, [save]} = Enum.split(@pay, 3)
      {changes, open} = becomes(%{main: before ++ [@set_any, save]})
      assert changes == either()
      assert [%{"reason" => "object", "sets" => [_]}] = open

      # In a function of its own, too, whether the map can follow it or not.
      for steps <- [[@set_any], [{:loop, [@set_any]}]] do
        program = %{main: before ++ [{:call, :help, :a}, save], help: steps}
        assert {^changes, _} = becomes(program)
        help = [{:set, :given, "PAID"} | steps] ++ [{:save, :given}]

        assert {^changes, _} =
                 becomes(%{main: Enum.take(@pay, 2) ++ [{:call, :help, :a}], help: help})
      end

      # What the code sets after it on the object itself counts.
      {asked, set} = Enum.split(@pay, 2)
      assert {changes, _} = becomes(%{main: asked ++ [@set_any | set]})
      assert changes == surely("PAID")
    end

    test "may be stored later than an object that is saved before it, and is told once" do
      {changes, open} = becomes(%{main: @pay ++ [@set_any]})
      assert changes == either()
      assert [%{"reason" => "object", "sets" => [_]}] = open

      # In a function that saves the object of its caller before, too.
      help = [{:set, :given, "PAID"}, {:save, :given}, @set_any]

      assert {^changes, _} =
               becomes(%{main: Enum.take(@pay, 2) ++ [{:call, :help, :a}], help: help})

      # The caller knows which value the function gets.
      help = [{:set_any, :given, %{"parameter" => 2}}]
      calls = [{:call, :mark, :a, "SHIPPED"}]
      assert {^changes, _} = becomes(%{main: @pay ++ calls, mark: help})
      # In a function between them, too.
      calls = [{:call, :help, :a}]
      program = %{main: @pay ++ calls, help: [{:call, :mark, :given, "SHIPPED"}], mark: help}
      assert {^changes, _} = becomes(program)
    end

    test "does not matter to objects of a class without that field" do
      {before, [save]} = Enum.split(@pay, 3)
      steps = before ++ [{:set_any, :a, "SHIPPED", "x.Customer"}, save]
      assert becomes(%{main: steps}, more: customers(%{})) == {surely("PAID"), []}

      # Both have the field from one class.
      base = %{"declared_in" => "x.Base"}
      {changes, _} = becomes(%{main: steps}, more: customers(base), status: base)
      assert changes == either()
    end

    defp customers(of_field) do
      fn _find, _table ->
        customer = Element.new("unit", "app", "x.Customer", name: "x.Customer")
        field = Map.merge(%{"field" => "status", "column" => "status", "values" => []}, of_field)
        table = Element.new("dataset", "app", "customers", name: "customers")
        {[customer, table], [Link.new("maps", customer.id, table.id, %{"fields" => [field]})]}
      end
    end
  end

  describe "an answer with an error" do
    defp written(steps, more \\ %{}, opts \\ []) do
      {usage, needs} = TestMap.usage(Map.put(more, :main, [{:find, :a} | steps]), opts)
      {usage["accesses"] -- [access(["read"])], usage["fields"], needs}
    end

    defp in_a_transaction(find, _table) do
      attributes = %{"aspect" => %{"concerns" => ["transaction"]}}
      aspect = Element.new("component", "app", "x.Tx", name: "Tx", attributes: attributes)
      %{id: main} = TestMap.function(%{find | key: "x.App"}, "main")
      {[aspect], [Link.new("intercepts", aspect.id, main, %{"phase" => "around"})]}
    end

    test "is no end of the entry: what the other ways do is sure" do
      for refused <- [[:refuse], [:fail, :return], [{:call, :no, :a}, :return]] do
        no = %{no: [{:call, :more, :given}], more: [:fail]}
        steps = [{:hidden, refused, []}, {:save, :a}]
        assert {[write], _, _} = written(steps, no)
        assert write == access(["update"])
      end
    end

    test "is a value like any other for whoever calls a function that returns one" do
      {[write], _, _} = written([{:call, :no, :a}, {:save, :a}], %{no: [:refuse]})
      assert write == access(["update"])
    end

    test "is an end like any other for whoever calls the function, also where it catches" do
      {writes, _, _} =
        written([{:call, :try, :a}], %{try: [{:try, [{:save, :given}], [:refuse]}]})

      assert [%{"runs" => "possible"}] = writes

      # So it is of an entry that other code calls too.
      again = %{again: [{:call, :main, :given}]}
      {writes, _, _} = written([{:try, [{:save, :a}], [:refuse]}], again)
      assert [%{"runs" => "possible"}] = writes
    end

    test "may be all that a handler gives" do
      for handler <- [[:refuse], [:fail], [{:try, [:fail], []}]] do
        assert {[write], _, _} = written([{:try, [{:save, :a}], handler}])
        assert write == access(["update"])
      end

      # Another exception there is caught too, and the entry goes on.
      handler = [{:try, [{:hidden, [:throw], []}, :fail], []}]
      assert {[%{"runs" => "possible"}], _, _} = written([{:try, [{:save, :a}], handler}])
    end

    test "leaves what was written, also in a transaction" do
      for more <- [[], [more: &in_a_transaction/2]] do
        {writes, _, _} = written([{:save, :a}, {:hidden, [:fail, :return], []}], %{}, more)
        assert [%{"stays" => %{"function" => "main"}} = write] = writes
        refute write["runs"]
      end
    end

    test "does not end the function: what comes after it stays too" do
      {writes, _, _} = written([{:hidden, [:fail], []}, {:save, :a}])
      assert [%{"stays" => _} = write] = writes
      refute write["runs"]
    end

    test "shows what only runs with it as possible, with the change" do
      pay = [{:set, :a, "PAID"}, {:save, :a}]
      {writes, [field], needs} = written([{:if, :a, :in, ["NEW"], [:fail | pay], []}])
      assert [%{"runs" => "possible", "reason" => "rejected", "stays" => _}] = writes
      assert [%{"runs" => "possible", "reason" => "rejected", "to" => to}] = field["changes"]
      assert to == status("PAID")
      # Without an error, it was another one before.
      assert [%{"dataset" => "orders", "not_in" => [new]}] = needs
      assert new == status("NEW")
    end

    test "of an entry that gives no other leaves nothing sure" do
      for steps <- [[{:save, :a}, :refuse], [{:save, :a}, :fail]] do
        {accesses, _, _} = written(steps)
        assert [%{"operations" => ["read"]}, %{"reason" => "rejected", "stays" => _}] = accesses
        assert Enum.all?(accesses, &(&1["runs"] == "possible"))
      end
    end
  end

  describe "an exception after a write" do
    defp stays(kinds, function, line),
      do: Map.put(access(kinds), "stays", %{"function" => function, "line" => line})

    test "leaves the write sure, which stays" do
      {usage, _} = usage([{:find, :a}, {:save, :a}, {:hidden, [:throw], []}])
      assert usage["accesses"] == [access(["read"]), stays(["update"], "main", 5)]
    end

    test "also stays if a called function throws, with what it does to the object it gets" do
      store = [{:save, :given}, {:hidden, [:throw], []}]

      for {first, kind, line} <- [
            {{:make, :a, "NEW", :no_id}, "create", 3},
            {{:find, :a}, "update", 3}
          ] do
        {usage, _} = TestMap.usage(%{main: [first, {:call, :store, :a}], store: store})
        assert stays([kind], "store", line) in usage["accesses"]
        assert usage["accesses"] -- [access(["read"]), stays([kind], "store", line)] == []
      end
    end

    test "does not follow it if it only comes where the call that writes gives nothing" do
      store = [{:save, :given}]
      missing = {:if_null, [:store], [:throw], []}

      # Whether what the entry wrote stays after an exception.
      stays? = fn main, more ->
        {usage, _} = TestMap.usage(Map.merge(%{main: [{:find, :a} | main], store: store}, more))
        Enum.any?(usage["accesses"], & &1["stays"])
      end

      call = {:call, :store, :a}
      refute stays?.([call, missing], %{})
      # One of several calls, by a condition.
      either = {:hidden, [call], [{:call, :keep, :a}]}
      keep = %{keep: store}
      refute stays?.([either, {:if_null, [:store, :keep], [:throw], []}], keep)

      # The exception has another reason, too.
      assert stays?.([call, {:hidden, [:throw], [missing]}], %{})
      assert stays?.([call, {:if_null, [:store], [:throw], [{:hidden, [:throw], []}]}], %{})
      # Another call wrote before, or comes after and gives the result.
      assert stays?.([call, {:call, :look, :a}, {:if_null, [:look], [:throw], []}], %{look: []})
      looked = {:hidden, [{:call, :look, :a}], []}
      assert stays?.([call, looked, {:if_null, [:store, :look], [:throw], []}], %{look: []})
      # It writes where the result is missing.
      assert stays?.([call, {:if_null, [:store], [{:save, :a}, :throw], []}], %{})

      # The call wrote, and an exception that is caught kept its result back.
      caught = {:try, [call], []}
      throws = %{store: store ++ [{:hidden, [:throw], []}]}
      assert stays?.([caught, missing], throws)

      # The code of the call may give null after the write.
      for {last, more} <- [
            {[{:return, :null}], %{}},
            {[{:find, :b}, {:return, :find}], %{}},
            {[{:call, :look, :a}, {:return, :look}], %{look: [{:return, :null}]}}
          ] do
        assert stays?.([call, missing], Map.put(more, :store, store ++ last))
      end

      refute stays?.([call, missing], %{
               store: store ++ [{:call, :look, :a}, {:return, :look}],
               look: []
             })
    end

    test "may undo it where a handler calls something that may, such as a rollback" do
      tried = fn object, handler ->
        [{:try, [{:save, object}, {:hidden, [:throw], []}], handler}]
      end

      # Also where the exception goes on to a caller.
      programs = [
        &%{main: [{:find, :a} | tried.(:a, &1)], undo: []},
        &%{main: [{:find, :a}, {:call, :store, :a}], store: tried.(:given, &1), undo: []}
      ]

      for program <- programs do
        {usage, _} = TestMap.usage(program.([:throw]))
        assert [%{"stays" => _} = write] = usage["accesses"] -- [access(["read"])]
        refute write["runs"]

        # What the map has the code of tells whether it may; a log does not.
        for call <- [{:call, :log, :none}, :outside, {:call, :deeper, :none}] do
          more = %{log: [:outside], undo: [:undo], deeper: [{:call, :undo, :none}]}
          {usage, _} = TestMap.usage(Map.merge(program.([call, :throw]), more))
          undone? = match?({:call, :deeper, _}, call)
          assert Enum.any?(usage["accesses"], & &1["stays"]) != undone?
        end

        {usage, _} = TestMap.usage(program.([:undo, :throw]))
        assert usage["accesses"] == [access(["read"]), access(["update"])]
      end
    end

    test "tells what comes after a delete, also where an exception follows" do
      kinds = fn help ->
        {usage, _} = TestMap.usage(%{main: [{:find, :a}, {:call, :help, :a}], help: help})
        for %{"operations" => [_ | _] = kinds} <- usage["accesses"], do: kinds
      end

      save = [{:save, :given}, :throw]
      # The save creates what the delete before it took away, or updates what is still there.
      assert ["create", "update"] in kinds.([{:hidden, [:delete_id | save], []}])
      assert ["create", "update"] in kinds.([{:try, [{:delete, :given}], [{:hidden, save, []}]}])
    end

    test "undoes it in a transaction that the code began and did not commit yet" do
      main = Element.new("function", "app", "x.App#main()", name: "main").id

      # The calls of `main`, as the analyzer marks them.
      open =
        &Enum.map(&1, fn
          %{type: "calls", from: ^main} = l -> put_in(l.attributes["persists"], "unless_error")
          other -> other
        end)

      stays? = fn program, opts ->
        {usage, _} = TestMap.usage(program, opts)
        assert [%{"operations" => ["update"]} = write] = usage["accesses"] -- [access(["read"])]
        refute write["runs"]
        is_map_key(write, "stays")
      end

      throws = {:hidden, [:throw], []}

      for program <- [
            %{main: [{:find, :a}, {:save, :a}, throws]},
            %{main: [{:find, :a}, {:save, :a}, {:hidden, [:fail], []}]},
            %{main: [{:find, :a}, {:call, :store, :a}, throws], store: [{:save, :given}]},
            %{main: [{:find, :a}, {:call, :store, :a}], store: [{:save, :given}, throws]}
          ] do
        assert stays?.(program, [])
        refute stays?.(program, order: open)
      end
    end

    test "leaves it only if the exception that a handler gets came after it" do
      stays? = fn tried, more ->
        handler = [{:hidden, [:throw], []}]
        {usage, _} = TestMap.usage(Map.put(more, :main, [{:find, :a} | [{:try, tried, handler}]]))
        Enum.any?(usage["accesses"], & &1["stays"])
      end

      store = %{store: [{:save, :given}]}
      call = {:call, :store, :a}
      refute stays?.([{:save, :a}], %{})
      refute stays?.([call], store)
      assert stays?.([{:save, :a}, :outside], %{})
      assert stays?.([call, :outside], store)
      assert stays?.([call], %{store: [{:save, :given}, {:hidden, [:throw], []}]})

      # What the code wrote before counts anyway.
      {usage, _} =
        TestMap.usage(%{
          main: [{:find, :a}, {:save, :a}, {:try, [{:save, :a}], [{:hidden, [:throw], []}]}]
        })

      assert Enum.any?(usage["accesses"], & &1["stays"])
    end

    test "may undo it in the transaction of a sender that waits for the listener" do
      steps = [{:find, :a}, {:save, :a}, {:hidden, [:throw], []}]

      waiting =
        &Enum.map(&1, fn
          %{type: "listens"} = l -> put_in(l.attributes["synchronous"], true)
          other -> other
        end)

      {usage, _} = usage(steps, role: "listens", order: waiting)
      assert usage["accesses"] == [access(["read"]), access(["update"])]
      {usage, _} = usage(steps, role: "listens")
      assert stays(["update"], "main", 5) in usage["accesses"]
    end

    test "is all there is where every way with the write ends so" do
      {usage, _} = usage([{:find, :a}, {:hidden, [{:save, :a}, :throw], []}])
      only = Map.merge(possible(["update"], "rejected", "main", 5), stays(["update"], "main", 5))
      assert usage["accesses"] == [access(["read"]), only]
    end

    test "undoes it in a transaction" do
      aspect = %{"concerns" => ["transaction"], "mechanism" => "proxy", "phase" => "around"}

      transaction =
        Element.new("aspect", "app", "t", name: "t", attributes: %{"aspect" => aspect})

      written = fn steps, function ->
        {elements, links} = TestMap.map(%{main: [{:find, :a}, {:call, :store, :a}], store: steps})
        id = Enum.find(elements, &(&1.key == "x.App##{function}()")).id
        links = [Link.new("intercepts", transaction.id, id, %{"stage" => "invocation"}) | links]
        {elements, _} = TestMap.evaluate({[transaction | elements], links})
        orders = Enum.find(elements, &(&1.name == "orders"))
        for a <- orders.attributes["usage"]["accesses"], a["operations"] != ["read"], do: a
      end

      for function <- ["main", "store"] do
        assert [%{"operations" => ["update"]} = access] =
                 written.([{:save, :given}, {:hidden, [:throw], []}], function)

        refute access["runs"] || access["stays"]

        # The map still has what never gets stored.
        assert [%{"runs" => "possible", "reason" => "rejected"} = access] =
                 written.([{:hidden, [{:save, :given}, :throw], []}], function)

        refute access["stays"]
      end
    end
  end

  describe "a handler of exceptions" do
    defp tried(handler, more \\ %{}) do
      {usage, _} =
        TestMap.usage(Map.put(more, :main, [{:find, :a}, {:try, [{:save, :a}], handler}]))

      usage["accesses"]
    end

    test "that always throws leaves what comes before it sure" do
      sure = [access(["read"]), access(["update"])]
      assert tried([:throw]) == sure
      assert tried([{:hidden, [:throw], [{:call, :log, :a}, :throw]}], %{log: []}) == sure
    end

    test "that may go on makes it possible" do
      for handler <- [[], [{:hidden, [:throw], []}]] do
        writes = for a <- tried(handler), a["operations"] != ["read"], do: a
        assert [%{"runs" => "possible", "reason" => "catch"}] = writes
      end
    end

    test "that writes itself and then throws leaves what comes before it sure" do
      log = [{:make, :b, "NEW", :no_id}, {:save, :b}]

      for handler <- [
            [{:call, :log, :a}, :throw],
            [{:hidden, log, []}, :throw],
            log ++ [:throw]
          ] do
        assert [create, read, update] =
                 Enum.sort_by(tried(handler, %{log: log}), & &1["operations"])

        assert [read, update] == [access(["read"]), access(["update"])]
        assert %{"operations" => ["create"], "reason" => "rejected"} = create
      end

      # Another handler catches that: then nothing of it is sure.
      steps = [{:try, [{:try, [{:save, :a}], log ++ [:throw]}], []}]
      {usage, _} = usage([{:find, :a} | steps])
      writes = for a <- usage["accesses"], a["operations"] != ["read"], do: a
      assert writes != []
      for write <- writes, do: assert(%{"runs" => "possible", "reason" => "catch"} = write)
    end
  end

  test "a condition that the map does not tell makes a change possible, not wrong" do
    steps = [{:find, :a}, {:hidden, [:throw], []}, {:set, :a, "PAID"}, {:save, :a}]
    {usage, _} = usage(steps)
    assert usage["accesses"] == [access(["read"]), access(["update"])]
    assert [%{"changes" => [change]}] = usage["fields"]
    assert %{"from" => %{"any" => true}, "runs" => "possible", "reason" => "condition"} = change

    # The one value that it needs is still the one.
    {before, set} = Enum.split(@pay, 2)
    {usage, _} = usage(before ++ [{:hidden, [:throw], []}] ++ set)
    assert [%{"changes" => [change]}] = usage["fields"]
    refute change["runs"]
  end

  test "a field of an enum is followed, however it is stored and whether code asks for it or not" do
    steps = [{:find, :a}, {:set, :a, "PAID"}, {:save, :a}]

    fields = fn type ->
      {usage, _} = usage(steps, status: %{"values" => nil}, type: type)
      for f <- usage["fields"] || [], do: f["field"]
    end

    assert fields.("x.Status") == ["status"]
    assert fields.("x.Class") == []
  end

  describe "a status that is stored as a number or text" do
    @number [type: "int", status: %{"values" => nil}]

    defp code(status, class \\ "x.Status"),
      do: %{"field" => "code", "of" => %{"static" => "#{class}##{status}"}}

    test "is that of the constant" do
      pay = [
        {:find, :a},
        {:check, :whole, :a, [code("NEW")], [], [:throw]},
        {:call, :store, :a, code("PAID")}
      ]

      # Another function makes it NEW.
      store = [{:set, :given, %{"parameter" => 2}}, {:save, :given}]
      program = %{main: pay, store: store, other: [{:set, :given, code("NEW")}]}
      assert TestMap.usage(program, @number) == usage(@pay)
    end

    test "names all constants with the same number" do
      old = %{"name" => "OPEN", "holds" => %{"code" => %{"constant" => "1"}}}
      attributes = %{"kind" => "enum", "fields" => [old]}
      old = Element.new("unit", "app", "x.Old", name: "Old", attributes: attributes)

      steps = [
        {:find, :a},
        {:hidden, [{:set, :a, code("NEW")}], [{:set, :a, code("OPEN", "x.Old")}]},
        {:save, :a}
      ]

      {usage, _} = usage(steps, [more: fn _, _ -> {[old], []} end] ++ @number)
      assert [%{"changes" => [%{"to" => to}]}] = usage["fields"]
      assert to == %{"static" => "x.Old#OPEN", "same" => ["x.Status#NEW"]}
    end

    test "is only one if the code names two values" do
      set = &[{:find, :a} | for(v <- &1, do: {:set, :a, v})]
      names = &(usage(set.(&1) ++ [{:save, :a}], @number) |> elem(0) |> Map.get("fields"))
      text = &%{"constant" => inspect(&1)}

      assert names.([code("PAID")]) == nil
      assert names.([code("PAID"), code("PAID")]) == nil
      assert names.([text.("a")]) == nil
      assert names.([%{"constant" => "1"}, %{"constant" => "2"}]) == nil
      assert [_] = names.([code("NEW"), code("PAID")])
      assert [%{"changes" => [%{"to" => to}]}] = names.([text.("a"), text.("b")])
      assert to == text.("b")
      # A name with defaults.
      for unknown <- [%{"node" => 0}, :unknown],
          do: assert(names.([text.("a"), text.("b"), unknown]) == nil)
    end
  end

  test "a function that returns null or something that is not known may return either" do
    maybe = [{:hidden, [{:return, :null}], [{:return, :unknown}]}]

    on = fn yes, no ->
      [{:find, :a}, {:call, :maybe, :a}, {:if_null, :maybe, yes, no}, {:save, :a}]
    end

    set = [{:set, :a, "PAID"}]

    for steps <- [on.([:throw], set), on.(set, [:throw])] do
      {usage, _} = TestMap.usage(%{main: steps, maybe: maybe})
      assert [%{"changes" => [%{"to" => to}]}] = usage["fields"]
      assert to == status("PAID")
    end
  end

  test "a condition of which the map leaves out a part only makes possible, and says why" do
    changes = fn how ->
      check = {:check, how, :a, ["NEW"], [:throw], []}
      {usage, _} = usage([{:find, :a}, check, {:set, :a, "PAID"}, {:save, :a}])
      assert [%{"changes" => changes}] = usage["fields"]
      for c <- changes, do: {c["from"], c["runs"], c["reason"]}
    end

    assert changes.(:whole) == [{%{"any" => true, "except" => [status("NEW")]}, nil, nil}]

    # It is NEW where the method says so. That it is NEW does not tell that it says so.
    for {how, reason} <- [partly: "condition", cut: "size"] do
      assert [_ | _] = found = changes.(how)
      assert Enum.all?(found, &match?({_, "possible", ^reason}, &1))
    end
  end

  test "what cannot be followed names the values and why" do
    steps = [{:set, :a, "PAID"}, {:save, :a}]
    looped = [{:find, :a}, {:loop, steps}]

    itself = %{
      main: [{:find, :a}, {:call, :help, :a}],
      help: [{:set, :given, "PAID"}, {:save, :given}, {:hidden, [{:call, :help, :given}], []}]
    }

    for {program, reason, function} <- [
          {%{main: looped}, "loop", "main"},
          {itself, "recursion", "help"}
        ] do
      {%{"accesses" => accesses, "fields" => [field]}, _} = TestMap.usage(program)
      write = Enum.find(accesses, &("update" in &1["operations"]))
      assert %{"runs" => "possible", "reason" => ^reason} = write
      assert [%{"sets" => sets, "reason" => ^reason, "at" => at}] = field["open"]
      assert status("PAID") in sets and at["function"] == function
    end
  end

  test "a loop that does nothing with the data does not matter" do
    [find | rest] = @pay
    {usage, _} = usage([find, {:loop, []} | rest])
    assert usage["accesses"] == [access(["read"]), access(["update"])]
  end

  test "only what is in a loop, or where exceptions are caught, is possible" do
    save = [{:set, :a, "PAID"}, {:save, :a}]
    deleted = {:delete, :a}
    other = [{:make, :b, "NEW", :no_id}, {:save, :b}]

    for {step, reason} <- [{{:loop, other}, "loop"}, {{:try, other, []}, "catch"}] do
      {usage, _} = usage([{:find, :a}] ++ save ++ [step, deleted])

      assert [%{"operations" => made, "runs" => "possible", "reason" => ^reason, "at" => at}] =
               usage["accesses"] -- for(kind <- ~w(read update delete), do: access([kind]))

      assert "create" in made and at["function"] == "main" and at["line"]
    end
  end

  test "what a handler writes that goes on is possible, for the handler" do
    {usage, _} = usage([{:find, :a}, {:try, [{:call, :work, :a}], [{:save, :a}]}])
    assert [%{"runs" => "possible"} = write] = usage["accesses"] -- [access(["read"])]
    assert write["operations"] == ["update"]
  end

  test "what a block writes before an exception is in the map; only a loop tells the order" do
    steps = [{:save, :a}, {:hidden, [:throw], []}]

    for {block, stays?} <- [{{:loop, steps}, true}, {{:try, steps, []}, false}] do
      {usage, _} = usage([{:find, :a}, block])
      assert [%{"runs" => "possible"} = write] = usage["accesses"] -- [access(["read"])]
      assert is_map_key(write, "stays") == stays?
    end
  end

  test "an exception that is caught may follow what was written before" do
    {usage, _} = usage([{:find, :a}, {:save, :a}, {:try, [{:hidden, [:throw], []}], []}])
    assert [write] = usage["accesses"] -- [access(["read"])]
    assert %{"operations" => ["update"], "stays" => _} = write
    refute write["runs"]
  end

  test "a handler that throws on goes on where another one catches that" do
    {usage, _} = usage([{:find, :a}, {:try, [{:try, [{:save, :a}], [:throw]}], []}])
    assert [write] = usage["accesses"] -- [access(["read"])]
    assert %{"runs" => "possible", "reason" => "catch"} = write
  end

  test "what a handler saves of a record that it has deleted counts, also before it throws on" do
    main = [{:find, :a}, {:try, [{:set, :a, "NEW"}], [:delete_id, {:call, :store, :a}]}, :throw]
    {usage, _} = TestMap.usage(%{main: main, store: [{:set, :given, "NEW"}, {:save, :given}]})

    writes = usage["accesses"] -- [Map.put(access(["read"]), "runs", "possible")]
    assert [["create", "update"], ["delete"]] = for(w <- writes, do: w["operations"])
    assert Enum.all?(writes, &match?(%{"reason" => "rejected", "stays" => _}, &1))
  end

  test "an object that a called function may save has the values that its caller gave it" do
    save = [{:save, :given}]

    for block <- [{:loop, save}, {:try, save, []}] do
      main = [{:make, :a, "NEW", :no_id}, {:call, :store, :a}]
      {usage, _} = TestMap.usage(%{main: main, store: [block]})
      assert %{"fields" => [%{"open" => [%{"sets" => sets}]}]} = usage
      assert status("NEW") in sets
    end
  end

  test "an access that the map does not tell more of only counts as such" do
    {elements, links} = TestMap.map(%{main: @pay})
    links = for l <- links, do: %{l | attributes: Map.delete(l.attributes, "operations")}
    {elements, links} = TestMap.evaluate({elements, links})
    table = Enum.find(elements, &(&1.name == "orders"))

    assert [["read"], []] =
             for(a <- table.attributes["usage"]["accesses"], do: a["operations"])
             |> Enum.sort(:desc)

    refute Enum.any?(links, & &1.attributes["runs_after"])
  end

  describe "code that intercepts a call" do
    # Runs around `find`; it has no code in the map, or the given flow.
    defp around(attributes, more \\ %{}) do
      fn find, _table ->
        aspect =
          Element.new("function", "app", "x.Aspect#around()",
            name: "around",
            attributes: attributes
          )

        link =
          Link.new(
            "intercepts",
            aspect.id,
            find.id,
            Map.merge(%{"mechanism" => "proxy", "phase" => "around"}, more)
          )

        {[aspect], [link]}
      end
    end

    test "that surely goes on does not matter" do
      for concern <- ~w(transaction security caching),
          do:
            assert(
              usage(@pay, more: around(%{"aspect" => %{"concerns" => [concern]}})) == usage(@pay)
            )
    end

    test "that may catch exceptions or answer itself leaves the order open" do
      for {concern, more} <- [{"retry", %{}}, {"caching", %{"proceeds" => "possible"}}] do
        {usage, needs} =
          usage(@pay, more: around(%{"aspect" => %{"concerns" => [concern]}}, more))

        assert needs == []
        assert possible(["read"], "calls", "main", 1) in usage["accesses"]
        refute Enum.any?(List.wrap(usage["fields"]), & &1["changes"])
      end
    end
  end

  test "a field with more values than are told apart says less, but nothing wrong" do
    many = for i <- 1..40, do: "S#{i}"
    {usage, needs} = usage([{:find, :a}, {:if, :a, :not_in, many, [:throw], []}, {:delete, :a}])
    assert access(["delete"]) in usage["accesses"]
    assert needs == [%{"dataset" => "orders"}]
  end

  test "objects that no dataset stores do not make a function too large" do
    made = fn _find, _table ->
      function = &Element.new("function", "app", "x.#{&1}()", name: &1)
      new = %{function.("First#new") | attributes: %{"control_flow" => @empty}}
      {[new], [Link.new("calls", function.("App#main").id, new.id)]}
    end

    steps = [{:find, :a} | List.duplicate({:work, :first, :a}, 70)] ++ [{:save, :a}]
    {usage, _} = TestMap.usage(%{main: steps, first: []}, more: made)
    assert usage["accesses"] == [access(["read"]), access(["update"])]
  end

  test "a function that touches too many records says so" do
    calls = for i <- 1..40, do: {:make, :"o#{i}", "NEW"}
    saves = for i <- 1..40, do: {:save, :"o#{i}"}
    {usage, _} = usage(calls ++ saves)
    assert usage["accesses"] == [access(["create", "update"])]
    assert [%{"changes" => [_ | _] = changes}] = usage["fields"]
    for change <- changes, do: assert(%{"runs" => "possible", "reason" => "size"} = change)

    # Nor does it know whether it had found a record, which it tells its caller.
    help = [{:find, :b} | calls] ++ [{:return, {:there, :b}}]
    program = %{main: [{:find, :a}, {:call, :help, :a}, {:delete, :a}], help: help}
    {usage, _} = TestMap.usage(program)
    assert usage["accesses"] == [access(["delete"]), access(["read"])]

    # An exception before the first write leaves nothing of it.
    {usage, _} = usage(calls ++ [{:find, :a}, {:find, :c}] ++ saves)
    assert usage["accesses"] == [access(["create", "update"]), access(["read"])]
  end

  describe "an object of the caller" do
    # What a function does to the order that it gets, and what the entry then does.
    defp stored(steps, before \\ [{:make, :a, "NEW"}]) do
      {usage, _} = TestMap.usage(%{main: before ++ [{:call, :store, :a}], store: steps})
      usage["accesses"]
    end

    test "that is saved twice is surely saved" do
      assert stored([{:save, :given}, {:save, :given}]) == [access(["create", "update"])]

      assert stored([{:save, :given}, {:set, :given, "PAID"}, {:save, :given}]) == [
               access(["create", "update"])
             ]

      # Without an id, the first save is that of a new record.
      new = [{:make, :a, "NEW", :no_id}]
      assert access(["create"]) in stored([{:save, :given}, {:save, :given}], new)
    end

    test "that is saved before another access of the table is surely saved" do
      for next <- [{:find, :x}, {:loop, [{:find, :x}]}] do
        writes = for a <- stored([{:save, :given}, next]), a["operations"] != ["read"], do: a
        assert [%{"operations" => ["create", "update"]} = write] = writes
        refute write["runs"]
      end
    end

    test "that one way saves, and the other another one, is a sure write" do
      other = [{:make, :b, "NEW"}, {:save, :b}]
      assert stored([{:hidden, [{:save, :given}], other}]) == [access(["create", "update"])]
      assert [%{"runs" => "possible"}] = stored([{:hidden, [{:save, :given}], []}])
    end
  end

  describe "a lambda that a library gets" do
    defp ran(steps, more \\ %{}) do
      {usage, _} =
        TestMap.usage(Map.merge(%{main: [{:find, :a} | steps], work: [{:save, :given}]}, more))

      for a <- usage["accesses"], a["operations"] != ["read"], do: a
    end

    test "surely writes where the call returns after it has run, and else may" do
      assert ran([{:run, :work, :a}]) == [access(["update"])]
      assert [%{"runs" => "possible", "reason" => "calls"}] = ran([{:run, :work, :a, :maybe}])
    end

    test "tells which value leads to which" do
      program = %{
        main: [{:find, :a}, {:run, :work, :a}],
        work: [{:set, :given, "PAID"}, {:save, :given}]
      }

      called = %{program | main: [{:find, :a}, {:call, :work, :a}]}
      assert TestMap.usage(program) == TestMap.usage(called)
    end

    test "is possible in a loop and where its exceptions are caught" do
      assert [%{"runs" => "possible", "reason" => "loop"}] = ran([{:loop, [{:run, :work, :a}]}])

      assert [%{"runs" => "possible", "reason" => "catch"}] =
               ran([{:try, [{:run, :work, :a}], []}])
    end

    test "that always throws leaves nothing behind it" do
      assert [%{"reason" => "rejected"}] =
               ran([{:run, :work, :a}], %{work: [{:save, :given}, :throw]})
    end
  end

  describe "code that may run and reaches many datasets" do
    # The usage of each dataset that `find` reads, too, called in a loop.
    defp many(n, order \\ & &1) do
      logs = for i <- 1..n, do: Element.new("dataset", "app", "log#{i}", name: "log#{i}")
      more = fn find, _ -> {logs, for(l <- logs, do: Link.new("reads", find.id, l.id))} end
      {elements, links} = TestMap.map(%{main: [{:loop, [{:find, :a}]}]}, more: more)
      {elements, _} = TestMap.evaluate({elements, order.(links)})
      for %{type: "dataset"} = e <- elements, do: {e.name, e.attributes["usage"]}
    end

    test "names every one of them" do
      usages = many(300)
      assert length(usages) == 301
      for {_, u} <- usages, do: assert(%{"accesses" => [%{"runs" => "possible"}]} = u)
      refute Enum.any?(usages, fn {_, usage} -> usage["more"] end)
    end

    test "says at each one that it left out, and only there, that there is more" do
      usages = many(1_100)
      {cut, named} = Enum.split_with(usages, fn {_, usage} -> usage["more"] end)
      assert length(named) == 1_024
      assert length(cut) == 77
      for {_, usage} <- cut, do: assert(usage == %{"more" => true})
      for {_, usage} <- named, do: assert([_] = usage["accesses"])
      assert many(1_100, &Enum.reverse/1) == usages
    end

    test "says so where it left out values of a field" do
      field = &%{"field" => &1, "column" => &1, "values" => [%{"value" => status("NEW")}]}

      more = fn find, _ ->
        parts =
          for i <- 1..80 do
            unit = Element.new("unit", "app", "x.C#{i}", name: "C#{i}")
            table = Element.new("dataset", "app", "c#{i}", name: "c#{i}")

            maps = Link.new("maps", unit.id, table.id, %{"fields" => [field.("status")]})
            {[unit, table], [maps, Link.new("reads", find.id, table.id)]}
          end

        {Enum.flat_map(parts, &elem(&1, 0)), Enum.flat_map(parts, &elem(&1, 1))}
      end

      sets = for i <- 1..80, do: {:set_any, :a, "NEW", "x.C#{i}"}
      {elements, links} = TestMap.map(%{main: [{:loop, sets ++ [{:find, :a}]}]}, more: more)
      {elements, _} = TestMap.evaluate({elements, links})
      usages = for %{attributes: %{"usage" => usage}} <- elements, do: usage
      assert Enum.count(usages, &match?(%{"fields" => [%{"more" => true}]}, &1)) == 16
      refute Enum.any?(usages, & &1["more"])
    end
  end

  test "a map without entries or stored data stays as it is" do
    {elements, links} = TestMap.map(%{main: @pay})
    others = Enum.reject(links, &(&1.type == "exposes"))
    {^elements, evaluated} = TestMap.evaluate({elements, others})
    assert Enum.map(evaluated, &%{&1 | attributes: Map.delete(&1.attributes, "saves")}) == others
    others = Enum.reject(links, &(&1.type in ["reads", "writes"]))
    assert TestMap.evaluate({elements, others}) == {elements, others}
  end

  describe "a call that creates or updates" do
    # What each function saves by its calls of `save`, by the name of the function.
    defp saves(program, order \\ & &1) do
      {elements, links} = TestMap.map(program)
      {elements, links} = TestMap.evaluate({elements, order.(links)})
      by_id = Map.new(elements, &{&1.id, &1.name})

      for %{type: "calls", attributes: %{"saves" => saves}} = link <- links,
          do: {by_id[link.from], by_id[link.to], saves}
    end

    test "says which of the two if the object tells it" do
      new = {:make, :a, "NEW", :no_id}
      assert saves(%{main: [new, {:save, :a}]}) == [{"main", "save", "create"}]
      update = [{"main", "save", "update"}]
      assert saves(%{main: [{:find, :a}, {:save, :a}]}) == update
      # Whether it is stored or not.
      assert saves(%{main: [{:find, :a}, {:save, :a}]}, reading(ids(["save"]))[:order]) == update
    end

    test "says it for each caller, also for one that no entry leads to" do
      program = %{
        main: [{:find, :a}, {:save, :a}],
        other: [{:make, :a, "NEW", :no_id}, {:save, :a}]
      }

      assert Enum.sort(saves(program)) == [
               {"main", "save", "update"},
               {"other", "save", "create"}
             ]
    end

    test "says nothing if both can be" do
      new = {:make, :a, "NEW", :no_id}

      for steps <- [
            # The object has an id, and the record may exist.
            [{:make, :a, "NEW"}, {:save, :a}],
            [{:save, :given}],
            # Two calls of one function that differ.
            [new, {:save, :a}, {:find, :b}, {:save, :b}],
            [new, {:merge, :a}],
            # Steps that the evaluation does not follow.
            [new, {:loop, [{:save, :a}]}]
          ],
          do: assert(saves(%{main: [], other: steps}) == [])
    end
  end
end
