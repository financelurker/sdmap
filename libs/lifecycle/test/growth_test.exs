# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapLifecycle.GrowthTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapLifecycle.{
    Answer,
    Code,
    Coded,
    Loose,
    Model,
    Plan,
    Report,
    Saving,
    State,
    Table,
    TestMap,
    Value
  }

  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  @modules [SdmapLifecycle, CalleesFirst, Answer, Code, Coded, Loose, Model, Plan, Saving] ++
             [State, Table, Value]
  @steps [{:find, :a}, {:if, :a, :not_in, ["NEW"], [:throw], []}, {:set, :a, "PAID"}, {:save, :a}]

  test "the work grows with the steps of a function" do
    grows(fn n -> %{main: Enum.flat_map(1..n, fn _ -> @steps end)} end, [50, 100])
  end

  test "the work grows with the answers with an error, in the code and in what it calls" do
    grows(
      fn n ->
        steps = [{:hidden, [:fail], []}, {:hidden, [{:call, :no, :a}], []}, {:save, :a}]
        %{main: [{:find, :a} | Enum.flat_map(1..n, fn _ -> steps end)], no: [:fail]}
      end,
      [50, 100]
    )
  end

  test "the work grows with a chain of calls" do
    grows(
      fn n ->
        for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}]} do
          next = if i < n, do: [{:call, :"f#{i + 1}", :given}], else: [{:save, :given}]
          {:"f#{i}", [{:if, :given, :in, ["PAID"], [:throw], []} | next]}
        end
      end,
      [100, 200]
    )
  end

  test "the work grows with the methods that tell the status, each by the one before" do
    grows(
      fn n ->
        main = for i <- 1..n, do: {:check, :this, :a, ["NEW"], [{:call, :"f#{i}", :a}], []}

        for i <- 1..n, into: %{main: [{:find, :a} | main]} do
          {:"f#{i}", [{:check, :partly, :given, ["PAID"], [:throw], []}, {:save, :given}]}
        end
      end,
      [50, 100]
    )
  end

  test "the work grows with the parameters that a number is handed through" do
    number = &%{"field" => "code", "of" => TestMap.constant(&1)}
    handed = %{"parameter" => 2}

    grows(
      fn n ->
        main = [{:find, :a}, {:call, :f1, :a, number.("PAID")}, {:save, :a}]

        for i <- 1..n, into: %{main: main} do
          next = if i < n, do: {:call, :"f#{i + 1}", :given, handed}, else: {:set, :given, handed}
          {:"f#{i}", [next, {:call, :"f#{i}x", :given, number.("NEW")}]}
        end
        |> Map.merge(for i <- 1..n, into: %{}, do: {:"f#{i}x", [{:set, :given, handed}]})
      end,
      [50, 100],
      fn map, _n -> map end,
      type: "int",
      status: %{"values" => nil}
    )
  end

  test "the work grows with a chain in which some calls are in a transaction that only reads" do
    # Each function saves and is called in both kinds of transactions.
    program = fn n ->
      for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}, {:call, :"f#{n}", :a}]} do
        next = if i < n, do: [{:call, :"f#{i + 1}", :given}], else: []
        {:"f#{i}", [{:set, :given, "PAID"}, {:save, :given} | next]}
      end
    end

    reading = fn
      %{type: "calls"} = l, i when rem(i, 2) == 0 ->
        put_in(l.attributes["persists"], "possible")

      l, _i ->
        l
    end

    grows(program, [100, 200], fn {elements, links}, _n ->
      {elements, links |> Enum.with_index() |> Enum.map(fn {l, i} -> reading.(l, i) end)}
    end)
  end

  test "the work grows with what may stay after an exception" do
    # Each function saves its object, may throw then, and is followed by the next.
    grows(
      fn n ->
        for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}]} do
          next = if i < n, do: [{:call, :"f#{i + 1}", :given}], else: []
          {:"f#{i}", [{:save, :given}, {:hidden, [:throw], []} | next]}
        end
      end,
      [100, 200]
    )
  end

  test "the work grows with exceptions where calls give nothing" do
    calls = {:hidden, [{:call, :one, :a}], [{:call, :other, :a}]}
    steps = [calls, {:if_null, [:one, :other], [:throw], []}]
    store = [{:save, :given}]

    grows(
      fn n ->
        %{
          main: [{:find, :a} | steps |> List.duplicate(n) |> Enum.concat()],
          one: store,
          other: store
        }
      end,
      [50, 100]
    )
  end

  test "the work grows with the handlers of exceptions that throw on" do
    step = {:try, [{:set, :a, "PAID"}, {:save, :a}], [:throw]}
    grows(fn n -> %{main: [{:find, :a} | List.duplicate(step, n)]} end, [50, 100])
  end

  test "the work grows with loops and with handlers that go on" do
    write = [{:set, :a, "PAID"}, {:save, :a}]

    for step <- [{:loop, write}, {:try, write, [{:find, :b}]}, {:loop, [{:hidden, [:throw], []}]}],
        do: grows(fn n -> %{main: [{:find, :a} | List.duplicate(step, n)]} end, [50, 100])

    # With many objects that each of them may store.
    make = &for i <- 1..&1, do: {:make, :"o#{i}", "NEW", :no_id}
    grows(fn n -> %{main: make.(n) ++ List.duplicate({:loop, [{:save, :o1}]}, n)} end, [100, 200])

    # A single one that does much.
    for kind <- [&{:loop, &1}, &{:try, &1, []}],
        do:
          grows(
            fn n -> %{main: make.(n) ++ [kind.(for i <- 1..n, do: {:save, :"o#{i}"})]} end,
            [100, 200]
          )
  end

  test "the work grows with changes of objects that the map does not know" do
    pay = Enum.take(@steps, 3)
    changes = &List.duplicate({:set_any, :a, "SHIPPED"}, &1)
    grows(fn n -> %{main: pay ++ changes.(n) ++ [{:save, :a}]} end, [100, 200])

    grows(
      fn n ->
        calls = for i <- 1..n, do: {:call, :"f#{i}", :a}
        functions = for i <- 1..n, into: %{}, do: {:"f#{i}", [{:set_any, :given, "SHIPPED"}]}
        Map.put(functions, :main, pay ++ calls ++ [{:save, :a}])
      end,
      [100, 200]
    )
  end

  test "the work grows with objects and changes of others, both many" do
    any = &List.duplicate({:set_any, :a, "SHIPPED"}, &1)
    make = &for i <- 1..&1, do: {:make, :"o#{i}", "NEW", :no_id}
    find = &for i <- 1..&1, do: {:find, :"o#{i}", %{"constant" => "#{i}"}}
    save = &for i <- 1..&1, do: {:save, :"o#{i}"}

    # Past the fields that are told apart in a function, too.
    for objects <- [make, find],
        changes <- [any, save, &(any.(&1) ++ save.(&1))],
        do: grows(fn n -> %{main: objects.(n) ++ changes.(n)} end, [100, 200])

    # At most as many objects as are told apart, and ever more changes.
    changes = fn n ->
      for i <- 1..n, step <- [hd(any.(1)), {:save, :"o#{rem(i, 20) + 1}"}], do: step
    end

    for objects <- [make, find], do: grows(&%{main: objects.(20) ++ changes.(&1)}, [100, 200])
  end

  test "the work grows with branches that meet again" do
    either = {:hidden, [{:set, :a, "PAID"}], [{:set, :a, "SHIPPED"}]}
    grows(fn n -> %{main: [{:find, :a} | List.duplicate(either, n)]} end, [100, 200])
  end

  test "the work grows with functions that call each other" do
    grows(
      fn n ->
        for i <- 1..n, into: %{main: [{:find, :a}, {:call, :f1, :a}]} do
          {:"f#{i}", [{:save, :given}, {:hidden, [{:call, :"f#{rem(i, n) + 1}", :given}], []}]}
        end
      end,
      [100, 200]
    )
  end

  test "the work grows with entries that each run a method of their own through one call" do
    [small, large] =
      for n <- [100, 200] do
        map = services(n)
        {elements, _links} = TestMap.evaluate(map)
        accesses = Enum.find(elements, &(&1.name == "orders")).attributes["usage"]["accesses"]
        assert Enum.count(accesses, &(&1["operations"] == ["update"] and !&1["runs"])) == n

        CallCount.total(@modules, fn -> TestMap.evaluate(map) end)
      end

    assert large / small < 2.5
  end

  test "the work grows with entries that each run a method of their own from code in a circle" do
    [small, large] =
      for n <- [100, 200] do
        circle =
          for i <- 1..n, into: %{} do
            {:"f#{i}",
             [{:hidden, [{:call, if(i < n, do: :"f#{i + 1}", else: :base), :given}], []}]}
          end

        map = services(n, [{:call, :f1, :given}], circle)
        # Looking for the circle follows it for each entry; that is not what takes the time.
        CallCount.total(@modules -- [SdmapReach.CalleesFirst], fn -> TestMap.evaluate(map) end)
      end

    assert large / small < 2.5
  end

  test "a report on every element grows with the entries" do
    [small, large] =
      for n <- [100, 200] do
        {elements, links} = entries(n)
        by_id = Map.new(elements, &{&1.id, &1})

        CallCount.total([Report], fn ->
          access = Report.access(by_id, links)
          Enum.each(elements, &Report.sections(&1, access))
        end)
      end

    assert large / small < 2.5
  end

  # Entries that all call `base`, which runs the method of another class for each, and
  # then `steps` with other functions.
  defp services(n, steps \\ [], functions \\ %{}) do
    {elements, links} =
      TestMap.map(
        Map.merge(functions, %{
          main: [{:find, :a}, {:call, :base, :a}],
          base: [{:work, :unknown, :given} | steps],
          first: [{:set, :given, "PAID"}, {:save, :given}]
        })
      )

    [entry, main, base, class] =
      for key <- ["http - POST /main", "main", "base", "x.First"],
          do: Enum.find(elements, &(&1.key == key or &1.name == key))

    work = Enum.find(elements, &(&1.parent == class.id))
    next = for %{name: "f1", id: id} <- elements, do: id

    copies =
      for i <- 1..n do
        class = Element.new("unit", "app", "x.C#{i}", name: "C#{i}")
        [entry_i, main_i] = for e <- [entry, main], do: copy(e, i, e.parent)
        own = copy(work, i, class.id)
        ids = %{entry.id => entry_i.id, main.id => main_i.id, work.id => own.id}
        calls = %{"calls" => %{base.id => [own.id | next]}}
        attributes = &if(&1.to == entry.id, do: calls, else: &1.attributes)
        copied = Enum.filter(links, &is_map_key(ids, &1.from))

        {[class, entry_i, main_i, own],
         Enum.map(copied, &Link.new(&1.type, ids[&1.from], ids[&1.to] || &1.to, attributes.(&1)))}
      end

    {elements ++ Enum.flat_map(copies, &elem(&1, 0)),
     links ++ Enum.flat_map(copies, &elem(&1, 1))}
  end

  test "the work grows with the datasets that a function may access" do
    # Up to the bound and past it.
    for sizes <- [[250, 500], [1_500, 3_000]] do
      grows(fn _ -> %{main: [{:loop, [{:find, :a}]}]} end, sizes, fn {elements, links}, n ->
        find = Enum.find(elements, &(&1.key == "x.Orders#find()"))
        logs = for i <- 1..n, do: Element.new("dataset", "app", "log#{i}", name: "log#{i}")
        {elements ++ logs, links ++ for(l <- logs, do: Link.new("reads", find.id, l.id))}
      end)
    end
  end

  defp copy(e, i, parent) do
    options = [name: e.name, attributes: e.attributes, parent: parent]
    Element.new(e.type, e.source, "#{e.key}#{i}", options)
  end

  # Entries that each take the status from NEW to PAID or back.
  defp entries(n) do
    [new, paid] = for name <- ["NEW", "PAID"], do: TestMap.constant(name)
    code = Element.new("function", "app", "run", name: "run")
    entries = for i <- 1..n, do: Element.new("operation", "app", "e#{i}", name: "e#{i}")

    changes =
      for {e, i} <- Enum.with_index(entries) do
        {from, to} = if rem(i, 2) == 0, do: {new, paid}, else: {paid, new}
        %{"entry" => e.id, "from" => from, "to" => to}
      end

    usage = %{
      "accesses" => for(e <- entries, do: %{"entry" => e.id, "operations" => ["update"]}),
      "fields" => [%{"field" => "status", "changes" => changes}]
    }

    orders =
      Element.new("dataset", "app", "orders", name: "orders", attributes: %{"usage" => usage})

    links =
      for %{"entry" => entry, "from" => from} <- changes do
        needs = [%{"dataset" => orders.id, "field" => "status", "in" => [from]}]
        Link.new("exposes", code.id, entry, %{"runs_after" => needs})
      end

    {[orders, code | entries], links}
  end

  defp grows(program, sizes, change \\ fn map, _n -> map end, opts \\ []) do
    [small, large] =
      for n <- sizes do
        map = n |> program.() |> TestMap.map(opts) |> change.(n)
        {calls(map, false), calls(map, true)}
      end

    assert elem(large, 0) / elem(small, 0) < 2.5
    assert elem(large, 1) / elem(small, 1) < 2.5
  end

  defp calls(map, shared?),
    do: CallCount.total(@modules, fn -> TestMap.evaluate(map, shared?) end)
end
