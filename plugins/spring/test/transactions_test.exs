# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapSpring.TransactionsTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSpring.{Analyzer, Java, Transactions}

  # The links of a type that the analyzer gives for the callbacks app with
  # `persists`, as `Class#method`, or, of calls, both.
  defp unstored(type) do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ contribution.elements, &{&1.id, name(&1.key)})

    for %{type: ^type, attributes: %{"persists" => "possible"}} = l <- contribution.links,
        uniq: true,
        do: if(type == "calls", do: {keys[l.from], keys[l.to]}, else: keys[l.from])
  end

  defp name(key), do: key |> String.split("(") |> hd() |> String.split(".") |> List.last()

  test "a call of what writes may not be stored where it runs in a transaction that only reads" do
    assert Enum.sort(unstored("calls")) == [
             {"OrderKeeper#keep", "OrderRepository#save"},
             {"OrderKeeper#lambda$inTemplate$0", "OrderRepository#save"},
             {"ReadingService#bulk", "OrderRepository#closeAll"},
             {"ReadingService#export", "OrderExport#export"},
             {"ReadingService#save", "OrderRepository#save"}
           ]
  end

  test "a write may not be stored where its method only runs in such transactions" do
    assert unstored("writes") == ["ReadingService#persist"]
  end

  test "a call on a field runs the beans that are injected there" do
    artifact = element("artifact", "artifact", nil, %{})
    class = &element("unit", &1, "artifact", Map.merge(%{"kind" => "class", "access" => []}, &2))
    code = &%{"control_flow" => %{"nodes" => [&1]}}
    save = %{"kind" => "call", "method" => "Store#save()V", "dispatch" => true}
    on = %{"field" => "store", "of" => %{"this" => true}}

    elements = [
      artifact,
      class.("Store", %{"kind" => "interface", "access" => ["abstract", "interface"]}),
      element("function", "Store#save()V", "Store", %{"access" => ["abstract"]}),
      class.("A", %{"interfaces" => ["Store"]}),
      element("function", "A#save()V", "A", code.(%{"kind" => "initial"})),
      class.("B", %{"interfaces" => ["Store"]}),
      element("function", "B#save()V", "B", code.(%{"kind" => "initial"})),
      class.("Use", %{}),
      element("function", "Use#go()V", "Use", code.(Map.put(save, "on", on)))
    ]

    states = fn injected ->
      java = Java.of(Java.base(elements), artifact)
      links = [link("calls", "Use#go()V", "Store#save()V")]
      transactions = Transactions.new(java, links, %{}, %{}, MapSet.new(["Use#go()V"]), injected)

      for %{key: key} = m <- elements,
          key in ["A#save()V", "B#save()V"],
          do: Transactions.of(transactions, m)
    end

    assert states.(%{{"Use", "store"} => {["A"], true}}) == [[:request], [:none]]
    # Where not all are known, any may be there.
    assert states.(%{{"Use", "store"} => {["A"], false}}) == [[:request], [:request]]
    assert states.(%{}) == [[:request], [:request]]
  end

  # The methods whose writes may not be stored, and how many calls have the mark:
  # `calls` are those between methods, `undoing` those that roll back, `settings` those
  # that are transactional, and `writing` those that write.
  defp marked(
         calls,
         undoing,
         settings,
         writing,
         by \\ "org.springframework.transaction.TransactionStatus"
       ) do
    artifact = element("artifact", "artifact", nil, %{})
    undo = by <> "#setRollbackOnly()V"
    key = &"C#{&1}#m()V"

    called = Enum.group_by(calls, &elem(&1, 0), &key.(elem(&1, 1)))
    undoes = Map.new(undoing, &{&1, [undo]})

    names = Enum.uniq(Enum.flat_map(calls, &Tuple.to_list/1) ++ undoing ++ Map.keys(settings))

    elements =
      for name <- names,
          all = Map.get(called, name, []) ++ Map.get(undoes, name, []),
          nodes = for(m <- all, do: %{"kind" => "call", "method" => m}),
          class = %{"kind" => "class", "access" => []},
          e <- [
            element("unit", "C#{name}", "artifact", class),
            element("function", key.(name), "C#{name}", %{"control_flow" => %{"nodes" => nodes}})
          ],
          do: e

    java = Java.of(Java.base([artifact | elements]), artifact)
    transaction = Aspect.id(artifact, "spring", "transaction")

    aspects =
      for {name, setting} <- settings,
          do: link("intercepts", transaction, key.(name), %{"transaction" => setting})

    links = for {from, to} <- calls, do: link("calls", key.(from), key.(to))
    writes = for name <- writing, do: link("writes", key.(name), "t")
    table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})

    transactions =
      Transactions.new(
        java,
        links,
        Transactions.settings(java, aspects),
        Transactions.in_code(elements)
      )

    {writes, calls} = Transactions.unstored(transactions, writes, links, [table])
    {for(%{attributes: %{"persists" => _}} = w <- writes, do: w.from), length(calls)}
  end

  test "a write may not be stored where the code rolls its transaction back" do
    begins = %{"A" => %{}}
    assert marked([], [], begins, ["A"]) == {[], 0}
    assert marked([], ["A"], begins, ["A"]) == {["CA#m()V"], 0}
    # Also where a method that it calls does so, and in one that it calls.
    calls = [{"A", "Undo"}, {"A", "Store"}]
    assert marked(calls, ["Undo"], begins, ["A", "Store"]) == {["CA#m()V", "CStore#m()V"], 1}
    assert marked(calls, [], begins, ["A", "Store"]) == {[], 0}
    # Without a transaction, there is none to roll back.
    assert marked([], ["A"], %{}, ["A"]) == {[], 0}
  end

  test "Spring, JPA and JTA roll a transaction back" do
    marked = &marked([], ["A"], %{"A" => %{}}, ["A"], &1)

    for class <- ~w(org.springframework.transaction.TransactionExecution
                    org.springframework.transaction.support.AbstractTransactionStatus
                    org.springframework.transaction.support.DefaultTransactionStatus
                    jakarta.persistence.EntityTransaction javax.transaction.UserTransaction
                    jakarta.transaction.TransactionManager jakarta.transaction.Transaction),
        do: assert({class, marked.(class)} == {class, {["CA#m()V"], 0}})

    assert marked.("shop.Transaction") == {[], 0}
  end

  test "a transaction of its own that is rolled back leaves the one round it" do
    calls = [{"A", "Own"}]
    settings = %{"A" => %{}, "Own" => %{"propagation" => "requires_new"}}
    assert marked(calls, ["Own"], settings, ["A", "Own"]) == {["COwn#m()V"], 1}
    assert marked(calls, ["A"], settings, ["A", "Own"]) == {["CA#m()V"], 0}
  end

  @manager "org.springframework.transaction.PlatformTransactionManager"
  @begin @manager <> "#getTransaction()V"
  @commit @manager <> "#commit()V"
  @rollback @manager <> "#rollback()V"
  @template "org.springframework.transaction.support.TransactionTemplate#execute()V"
  @undo "org.springframework.transaction.TransactionStatus#setRollbackOnly()V"

  # The `persists` of what methods write and call, where each runs these calls in turn, the
  # last one returns, and `if` goes on or returns at once.
  defp stored(methods, settings \\ []) do
    artifact = element("artifact", "artifact", nil, %{})
    class = element("unit", "C", "artifact", %{"kind" => "class", "access" => []})

    functions =
      for {name, steps} <- methods,
          do: element("function", "C##{name}()V", "C", %{"control_flow" => flow(steps)})

    java = Java.of(Java.base([artifact, class | functions]), artifact)
    names = Keyword.keys(methods)

    links =
      for {name, steps} <- methods,
          to <- steps |> Enum.map(&with({:lambda, to} <- &1, do: to)) |> Enum.uniq(),
          to in names do
        link("calls", "C##{name}()V", "C##{to}()V")
      end

    writes =
      for {name, steps} <- methods, nodes = for({:save, i} <- Enum.with_index(steps), do: i) do
        link("writes", "C##{name}()V", "t", %{"nodes" => nodes})
      end

    aspects =
      for name <- settings do
        transaction = Aspect.id(artifact, "spring", "transaction")
        link("intercepts", transaction, "C##{name}()V", %{"transaction" => %{}})
      end

    settings = Transactions.settings(java, aspects)
    transactions = Transactions.new(java, links, settings, Transactions.in_code(functions))
    table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})
    writes = Enum.reject(writes, &(&1.attributes["nodes"] == []))
    {writes, calls} = Transactions.unstored(transactions, writes, links, [table])

    for %{attributes: %{"persists" => how}} = l <- writes ++ calls, into: %{} do
      from = short(l.from)
      {if(l.type == "calls", do: {from, short(l.to)}, else: from), how}
    end
  end

  defp short(id), do: id |> String.trim_leading("C#") |> String.trim_trailing("()V")

  defp flow(steps) do
    edges =
      for {step, i} <- Enum.with_index(steps),
          to <- if(step == :if, do: [i + 1, length(steps)], else: [i + 1]),
          step != :throw,
          do: %{"from" => i, "to" => to}

    nodes = for {step, i} <- Enum.with_index(steps), do: step |> call() |> given(i)
    %{"nodes" => nodes ++ [%{"kind" => "return"}], "edges" => edges}
  end

  # A template gets the lambda before it.
  defp given(%{"method" => @template} = call, i), do: Map.put(call, "from", [%{"node" => i - 1}])
  defp given(node, _i), do: node

  defp call({:lambda, name}), do: name |> call() |> Map.put("lambda", true)
  defp call(:if), do: %{"kind" => "decision"}
  defp call(:throw), do: %{"kind" => "throw"}
  defp call(:save), do: %{"kind" => "call", "method" => "Store#save()V"}
  defp call(key) when is_binary(key), do: %{"kind" => "call", "method" => key}
  defp call(name), do: %{"kind" => "call", "method" => "C##{name}()V"}

  test "each place in a transaction that the code begins itself counts for itself" do
    assert stored(a: [@begin, :save, @commit]) == %{}
    assert stored(a: [@begin, :save, @rollback]) == %{"a" => "possible"}
    # Before it begins and after it ends, a rollback undoes nothing.
    assert stored(a: [:save, @begin, @rollback]) == %{}
    assert stored(a: [@begin, @rollback, :save]) == %{}
    assert stored(a: [@begin, @commit, :save, @begin, @rollback]) == %{}
    # It returns without the end of the transaction.
    assert stored(a: [@begin, :save, :if, @commit]) == %{"a" => "unless_error"}
  end

  test "what a method calls in such a transaction is rolled back with it" do
    write = [b: [:save]]

    assert stored([a: [@begin, :b, @rollback]] ++ write) ==
             %{"b" => "possible", {"a", "b"} => "possible"}

    assert stored([a: [@begin, @commit, :b]] ++ write) == %{}
    # A method that other code calls elsewhere, too, stores what it writes there.
    assert stored([a: [@begin, :b, @rollback], c: [@begin, :b, @commit]] ++ write) ==
             %{{"a", "b"} => "possible", {"c", "b"} => "unless_error"}
  end

  test "what a template runs is undone by its rollback, or by an exception on the way" do
    template = [a: [{:lambda, :b}, @template]]
    # The template commits only once the lambda has returned.
    assert stored(template ++ [b: [:save]]) == %{"b" => "unless_error"}
    assert %{"b" => "possible"} = stored(template ++ [b: [:save, @undo]])

    assert stored(template ++ [b: [:c], c: [:save]]) == %{{"b", "c"} => "unless_error"}

    # Not what comes after it.
    assert stored([a: [{:lambda, :b}, @template, :save]] ++ [b: []]) == %{}
  end

  test "a rollback in a method that is called undoes what its caller wrote" do
    assert %{"a" => "possible"} = stored(a: [@begin, :save, :undo], undo: [@rollback])
    assert stored(a: [@begin, :save, @commit, :undo], undo: [@rollback]) == %{}
    # Code of the map may end with an exception before the commit.
    assert %{"a" => "unless_error"} =
             stored(a: [@begin, :save, :check, @commit], check: [:if, :throw])
  end

  test "the work grows with the methods that a rollback leads through" do
    calls = fn n ->
      chain = for i <- 1..n, do: {"#{i}", "#{i + 1}"}
      undoing = for i <- 1..n//2, do: "#{i}"

      SdmapTest.CallCount.total([Transactions, Enum, Map, MapSet, :lists, :maps], fn ->
        assert {_, ^n} = marked(chain, undoing, %{"1" => %{}}, for(i <- 1..(n + 1), do: "#{i}"))
      end)
    end

    assert calls.(400) / calls.(200) < 2.2
  end

  test "the work grows with the callers and the implementations of a method" do
    # Every caller may run every implementation; half of them only read.
    calls = fn n ->
      artifact = element("artifact", "artifact", nil, %{})

      class =
        &element("unit", &1, "artifact", Map.merge(%{"kind" => "class", "access" => []}, &2))

      call = %{"kind" => "call", "method" => "Store#save()V", "dispatch" => true}
      flow = %{"control_flow" => %{"nodes" => [call]}}

      elements =
        [
          artifact,
          class.("Store", %{"kind" => "interface", "access" => ["abstract", "interface"]}),
          element("function", "Store#save()V", "Store", %{"access" => ["abstract"]})
        ] ++
          for i <- 1..n,
              e <- [
                class.("Store#{i}", %{"interfaces" => ["Store"]}),
                element("function", "Store#{i}#save()V", "Store#{i}", %{}),
                class.("Use#{i}", %{}),
                element("function", "Use#{i}#go()V", "Use#{i}", flow)
              ],
              do: e

      java = Java.of(Java.base(elements), artifact)
      links = for i <- 1..n, do: link("calls", "Use#{i}#go()V", "Store#save()V")
      writes = for i <- 1..n, do: link("writes", "Store#{i}#save()V", "t")
      table = element("dataset", "t", nil, %{"contract" => %{"technology" => "sql"}})

      aspects =
        for i <- 1..n do
          setting = %{"transaction" => %{"read_only" => rem(i, 2) == 0}}

          link(
            "intercepts",
            Aspect.id(artifact, "spring", "transaction"),
            "Use#{i}#go()V",
            setting
          )
        end

      SdmapTest.CallCount.total(
        [Transactions, SdmapJavaFlow.Classes, Enum, Map, MapSet, :lists, :maps],
        fn ->
          transactions =
            Transactions.new(
              java,
              links,
              Transactions.settings(java, aspects),
              Transactions.in_code(elements)
            )

          assert {writes, calls} = Transactions.unstored(transactions, writes, links, [table])
          assert length(calls) == div(n, 2)
          refute Enum.any?(writes, &Map.has_key?(&1.attributes, "persists"))
        end
      )
    end

    assert calls.(400) / calls.(200) < 2.5
  end

  test "what leads to a transaction that writes is found once for all requests" do
    # Each method calls the next one, and requests run all of them.
    calls = fn n ->
      artifact = element("artifact", "artifact", nil, %{})
      class = element("unit", "C", "artifact", %{"kind" => "class", "access" => []})
      key = &"C#m#{&1}()V"
      methods = for i <- 0..n, do: element("function", key.(i), "C", %{})
      java = Java.of(Java.base([artifact, class | methods]), artifact)
      links = for i <- 1..n, do: link("calls", key.(i - 1), key.(i))
      requested = MapSet.new(1..n, &key.(&1 - 1))

      aspects = [link("intercepts", Aspect.id(artifact, "spring", "transaction"), key.(n))]

      SdmapTest.CallCount.total([Transactions, SdmapReach.CalleesFirst, Enum, Map, MapSet], fn ->
        transactions =
          Transactions.new(java, links, Transactions.settings(java, aspects), %{}, requested)

        assert Transactions.writing(transactions, hd(methods)) == [key.(1)]
        assert Transactions.of(transactions, List.last(methods)) == [:writes]

        assert Transactions.new(java, links, Transactions.settings(java, aspects), %{}).writing ==
                 MapSet.new()
      end)
    end

    assert calls.(400) / calls.(200) < 2.5
  end

  defp element(type, key, parent, attributes) do
    %Element{
      id: key,
      type: type,
      key: key,
      name: key,
      parent: parent,
      source: "s",
      attributes: attributes
    }
  end

  defp link(type, from, to, attributes \\ %{}),
    do: Link.new(type, from, to, attributes)
end
