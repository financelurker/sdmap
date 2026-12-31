# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.ConditionalTest do
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.Conditional

  @lambda %{"kind" => "call", "lambda" => true, "method" => "shop.Code#lambda$0()V"}
  @function "Ljava/util/function/Function;"

  defp call(method, on \\ nil, from \\ []) do
    from = for value <- from, do: if(is_integer(value), do: %{"node" => value}, else: value)
    on = if on, do: %{"on" => %{"node" => on}}, else: %{}
    Map.merge(%{"kind" => "call", "method" => method, "from" => from}, on)
  end

  defp lambdas(nodes),
    do: Conditional.lambdas(flow(nodes), &String.starts_with?(&1["method"], "shop."))

  defp flow(nodes), do: %{"nodes" => nodes, "edges" => [], "truncated" => false}

  # Whether the lambda, node 0, may not run in the method with the nodes.
  defp conditional?(nodes), do: 0 in lambdas([@lambda | nodes])

  test "a value that may be missing" do
    given = "java.util.Optional#"
    maybe = call(given <> "ofNullable(LX;)Ljava/util/Optional;", nil, [%{"parameter" => 0}])
    some = call(given <> "of(LX;)Ljava/util/Optional;", nil, [%{"parameter" => 0}])
    present = call(given <> "ifPresent(Ljava/util/function/Consumer;)V", 1, [0])

    assert conditional?([maybe, present])
    refute conditional?([some, present])

    map = call(given <> "map(#{@function})Ljava/util/Optional;", 1, [%{"parameter" => 1}])
    # `Optional.of(order).map(Order::getCoupon)` is empty without a coupon.
    assert conditional?([some, map, %{present | "on" => %{"node" => 2}}])

    has = "java.util.Map#computeIfPresent(LX;Ljava/util/function/BiFunction;)L;"

    assert conditional?([
             %{"kind" => "create", "class" => "java.util.HashMap"},
             call(has, 1, [%{"parameter" => 0}, 0])
           ])

    assert conditional?([
             some,
             call(given <> "orElseGet(Ljava/util/function/Supplier;)L;", 1, [0])
           ])

    other = "java.util.Objects#requireNonNullElseGet(LX;Ljava/util/function/Supplier;)L;"
    assert conditional?([call(other, nil, [%{"parameter" => 0}, 0])])
    refute conditional?([call(other, nil, [%{"constant" => "null"}, 0])])
  end

  test "the elements of a collection, a map and a stream" do
    each = &call("java.util.List#forEach(Ljava/util/function/Consumer;)V", &1, [0])

    one =
      call("java.util.List#of(Ljava/lang/Object;)Ljava/util/List;", nil, [%{"parameter" => 0}])

    assert conditional?([call("shop.Orders#all()Ljava/util/List;"), each.(1)])
    assert conditional?([call("java.util.List#of()Ljava/util/List;"), each.(1)])

    assert conditional?([
             call("java.util.List#of([Ljava/lang/Object;)Ljava/util/List;"),
             each.(1)
           ])

    refute conditional?([one, each.(1)])

    stream = call("java.util.List#stream()Ljava/util/stream/Stream;", 1)
    type = "java.util.stream.Stream#"
    map = &call(type <> "map(#{@function})Ljava/util/stream/Stream;", &1, [0])
    filter = call(type <> "filter(Ljava/util/function/Predicate;)L;", 2, [%{"parameter" => 0}])
    last = call(type <> "forEach(Ljava/util/function/Consumer;)V", 3, [0])
    refute conditional?([one, stream, %{map.(2) | "from" => []}, last])
    # `count()` may leave out what comes before it.
    assert conditional?([one, stream, map.(2), call(type <> "count()J", 3)])

    reduce = &call(type <> "reduce(#{&1})L;", 2, &2)
    operator = "Ljava/util/function/BinaryOperator;"
    assert conditional?([one, stream, reduce.(operator, [0])])
    refute conditional?([one, stream, reduce.("Ljava/lang/Object;" <> operator, [9, 0])])
    assert conditional?([one, stream, filter, map.(3)])

    absent = "java.util.Map#computeIfAbsent(L;#{@function})L;"
    assert conditional?([call(absent, 9, [%{"parameter" => 0}, 0])])

    refute conditional?([
             call("java.util.Map#compute(LX;Ljava/util/function/BiFunction;)L;", 9, [9, 0])
           ])
  end

  test "what a collector and a comparator call" do
    to = call("java.util.stream.Collectors#toMap(#{@function}#{@function})L;", nil, [0, 9])

    set =
      "java.util.stream.Collectors#toCollection(Ljava/util/function/Supplier;)Ljava/util/stream/Collector;"

    collect = &call("java.util.stream.Stream#collect(Ljava/util/stream/Collector;)L;", 9, [&1])
    by = call("java.util.Comparator#comparing(#{@function})Ljava/util/Comparator;", nil, [0])
    sort = call("java.util.List#sort(Ljava/util/Comparator;)V", 9, [1])

    assert conditional?([to, collect.(1)])
    assert conditional?([by, sort])
    refute conditional?([by])
    refute conditional?([call(set, nil, [0])])
  end

  test "a lambda that something else runs too" do
    each = call("java.util.List#forEach(Ljava/util/function/Consumer;)V", 9, [0])

    assert conditional?([each])
    refute conditional?([each, call("java.lang.Runnable#run()V", 0)])
    refute conditional?([each, %{"kind" => "return", "value" => %{"node" => 0}}])
    refute conditional?([call("shop.Code#each(LX;)V", nil, [0])])
    refute conditional?([])
    assert lambdas([each]) == MapSet.new()
  end

  describe "what a library gets" do
    test "may not run, unless it is known to" do
      assert conditional?([call("com.example.Retry#call(Ljava/lang/Runnable;)V", nil, [0])])

      template = "org.springframework.transaction.support.TransactionTemplate#"
      refute conditional?([call(template <> "execute(LX;)L;", nil, [0])])

      jdbc = "org.springframework.jdbc.core.JdbcTemplate#query(Ljava/lang/String;Lorg/spring"
      sql = %{"constant" => "\"select 1\""}
      read = &call(jdbc <> "framework/jdbc/core/#{&1};)Ljava/lang/Object;", nil, [sql, 0])
      assert conditional?([read.("RowMapper")])
      refute conditional?([read.("ResultSetExtractor")])
    end

    @mono "reactor.core.publisher.Mono#"

    defp mono(name, on \\ nil, from \\ []),
      do: call(@mono <> name <> "(LX;)Lreactor/core/publisher/Mono;", on, from)

    test "a publisher runs what it gets once the method starts it" do
      made = mono("fromRunnable", nil, [0])
      assert conditional?([made])
      assert conditional?([made, %{"kind" => "return", "value" => %{"node" => 1}}])
      refute conditional?([made, mono("block", 1)])
      refute conditional?([made, mono("subscribe", 1)])
      refute conditional?([made, mono("map", 1), mono("onErrorResume", 2), mono("block", 3)])
      # It gets it, but nothing starts that either.
      assert conditional?([made, mono("then", 2, [1])])
    end

    test "a publisher that another one gets starts when that comes to it" do
      made = mono("fromRunnable", nil, [0])
      after_it = &[mono(&1), made, mono(&2, 1, [2]), mono(&3, 3)]
      refute conditional?(after_it.("just", "then", "block"))
      refute conditional?(after_it.("just", "then", "subscribe"))
      # The first may fail, which a call of `subscribe()` does not say.
      assert conditional?(after_it.("fromCallable", "then", "subscribe"))
      refute conditional?(after_it.("fromCallable", "then", "block"))
      assert conditional?(after_it.("just", "switchIfEmpty", "block"))
      refute conditional?(after_it.("empty", "switchIfEmpty", "block"))

      assert conditional?(
               after_it.("fromCallable", "then", "onErrorResume") ++ [mono("block", 4)]
             )
    end

    test "an operator runs for an element that the method shows" do
      each = &[&1, mono(&2, 1, [0]), mono("block", 2)]
      just = mono("just", nil, [%{"parameter" => 0}])
      refute conditional?(each.(just, "map"))
      refute conditional?(each.(just, "doOnSuccess"))
      assert conditional?(each.(mono("justOrEmpty", nil, [%{"parameter" => 0}]), "map"))
      assert conditional?(each.(just, "onErrorResume"))
      refute conditional?([just, mono("map", 1, [0]), mono("subscribe", 2)])
      again = [just, mono("map", 1), mono("map", 2, [0])]
      assert conditional?(again ++ [mono("subscribe", 3)])

      filter = mono("filter", 1, [%{"parameter" => 0}])
      assert conditional?([just, filter, mono("map", 2, [0]), mono("block", 3)])

      flux = "reactor.core.publisher.Flux#"
      count = &Map.put(call(flux <> "range(II)L;"), "arguments", ["0", &1])
      refute conditional?(each.(count.("2"), "map"))
      assert conditional?(each.(count.("0"), "map"))
      several = &call(flux <> "just([LX;)L;", nil, [&1])
      refute conditional?(each.(several.(%{"computed" => [%{"constant" => "1"}]}), "map"))
      assert conditional?(each.(several.(%{"parameter" => 0}), "map"))
    end

    test "what the method returns runs only if its caller uses that" do
      runs = fn nodes -> Conditional.read(flow(nodes), fn _node -> false end) end
      made = mono("fromCallable", nil, [0])
      return = %{"kind" => "return", "value" => %{"node" => 2}}
      read = runs.([@lambda, made, mono("map", 1), return])
      assert read.lambdas == %{0 => {:used, :first}}
      assert read.results == %{1 => {:none, :first, :all}, 2 => {:none, :first, :all}}

      # An error before it ends the chain.
      later = [mono("fromCallable"), @lambda, mono("then", 0, [1]), return]
      assert %{1 => how} = runs.(later).lambdas
      assert how == {:used, nil}

      read = "java.util.stream.Stream#"
      one = call(read <> "of(LX;)Ljava/util/stream/Stream;")
      peek = call(read <> "peek(LX;)Ljava/util/stream/Stream;", 1, [0])
      ended = call(read <> "toList()Ljava/util/List;", 2)
      assert %{0 => {:used, :first}} = runs.([@lambda, one, peek, return]).lambdas
      assert runs.([@lambda, one, peek, ended]).lambdas == %{0 => :sure}
      # The bytecode drops it.
      assert runs.([@lambda, one, Map.put(peek, "dropped", true)]).lambdas == %{0 => :never}
      # It may go where the control flow does not show it.
      assert runs.([@lambda, one, peek]).lambdas == %{0 => :possible}
    end

    test "the work grows with the length of a chain" do
      count = fn n ->
        operators = for i <- 1..n, do: mono("map", i, [0])
        nodes = [@lambda, mono("just")] ++ operators ++ [mono("block", n + 1)]

        SdmapTest.CallCount.total([Conditional, SdmapJavaArchive.Publishers], fn ->
          lambdas(nodes)
        end)
      end

      assert count.(400) <= 2.1 * count.(200)
    end
  end

  test "one of the values of a variable is possible" do
    either = %{"one_of" => [%{"node" => 0}, %{"node" => 1}]}
    run = Map.put(call("java.lang.Runnable#run()V"), "on", either)
    read = Conditional.read(flow([@lambda, @lambda, run]), fn _node -> false end)
    assert read.lambdas == %{0 => :possible, 1 => :possible}
  end

  test "the work grows with the size of the method" do
    count = fn n ->
      nodes =
        for i <- 0..(n - 1),
            node <-
              [@lambda, call("java.util.List#stream()L;", nil)] ++
                [call("java.util.stream.Stream#map(#{@function})L;", 4 * i + 1, [4 * i])] ++
                [call("java.util.stream.Stream#count()J", 4 * i + 2)],
            do: node

      assert MapSet.size(lambdas(nodes)) == n
      SdmapTest.CallCount.total([Conditional], fn -> lambdas(nodes) end)
    end

    assert count.(400) <= 2.1 * count.(200)
  end
end
