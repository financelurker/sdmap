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

  # Whether the lambda, node 0, may not run in the method with the nodes.
  defp conditional?(nodes), do: 0 in Conditional.lambdas([@lambda | nodes])

  test "a value that may be missing" do
    given = "java.util.Optional#"
    maybe = call(given <> "ofNullable(L;)Ljava/util/Optional;", nil, [%{"parameter" => 0}])
    some = call(given <> "of(L;)Ljava/util/Optional;", nil, [%{"parameter" => 0}])
    present = call(given <> "ifPresent(Ljava/util/function/Consumer;)V", 1, [0])

    assert conditional?([maybe, present])
    refute conditional?([some, present])

    map = call(given <> "map(#{@function})Ljava/util/Optional;", 1, [%{"parameter" => 1}])
    # `Optional.of(order).map(Order::getCoupon)` is empty without a coupon.
    assert conditional?([some, map, %{present | "on" => %{"node" => 2}}])

    has = "java.util.Map#computeIfPresent(L;Ljava/util/function/BiFunction;)L;"

    assert conditional?([
             %{"kind" => "create", "class" => "java.util.HashMap"},
             call(has, 1, [%{"parameter" => 0}, 0])
           ])

    assert conditional?([
             some,
             call(given <> "orElseGet(Ljava/util/function/Supplier;)L;", 1, [0])
           ])

    other = "java.util.Objects#requireNonNullElseGet(L;Ljava/util/function/Supplier;)L;"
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
             call("java.util.Map#compute(L;Ljava/util/function/BiFunction;)L;", 9, [9, 0])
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
    refute conditional?([call("shop.Code#each(L;)V", nil, [0])])
    refute conditional?([])
    assert Conditional.lambdas([each]) == MapSet.new()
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

      assert MapSet.size(Conditional.lambdas(nodes)) == n
      SdmapTest.CallCount.total([Conditional], fn -> Conditional.lambdas(nodes) end)
    end

    assert count.(400) <= 2.1 * count.(200)
  end
end
