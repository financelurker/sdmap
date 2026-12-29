# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.LaterTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Later

  doctest Later

  @future "java.util.concurrent.CompletableFuture"
  @pool "java.util.concurrent.ThreadPoolExecutor"
  @rejected "Ljava/util/concurrent/RejectedExecutionHandler;"

  test "what keeps code, and which calls leave it alone" do
    thread = Later.keeper("java.util.concurrent.ThreadFactory#newThread(Ljava/lang/Runnable;)V")
    assert Later.still?(thread, "setDaemon")
    refute Later.still?(thread, "start")
    refute Later.still?(nil, "setDaemon")
    assert Later.keeper("java.util.concurrent.FutureTask#run()V") == nil
  end

  test "what a callback waits for" do
    assert Later.only_on(@future <> "#thenRunAsync(Ljava/lang/Runnable;)V", 0) == :result
    assert Later.only_on(@future <> "#exceptionally(Ljava/util/function/Function;)V", 0) == :error
    assert Later.only_on(@future <> "#handle(Ljava/util/function/BiFunction;)V", 0) == nil
    assert Later.only_on(@pool <> "#<init>(I#{@rejected})V", 1) == :rejected
    assert Later.only_on(@pool <> "#<init>(I#{@rejected})V", 0) == nil
    assert Later.only_on("a.Own#thenRun(Ljava/lang/Runnable;)V", 0) == nil
  end

  test "what collections, maps and streams run only for an element" do
    supplier = "java.util.stream.Stream#collect(Ljava/util/function/Supplier;)Ljava/lang/Object;"
    assert Later.only_on("java.lang.Iterable#forEach(L;)V", 0) == :elements
    assert Later.only_on("java.util.ArrayList#removeIf(L;)Z", 0) == :elements
    assert Later.only_on("java.util.List#sort(Ljava/util/Comparator;)V", 0) == :several
    assert Later.only_on("java.util.Map#computeIfAbsent(L;L;)L;", 1) == :key
    assert Later.only_on("java.util.Map#merge(L;L;L;)L;", 2) == :key
    assert Later.only_on("java.util.Map#compute(L;L;)L;", 1) == nil
    assert Later.only_on("java.util.stream.Stream#toArray(L;)L;", 0) == nil
    assert Later.only_on(supplier, 0) == nil

    # Only the results of parts, or two elements, are combined.
    three =
      "(Ljava/lang/Object;Ljava/util/function/BiFunction;Ljava/util/function/BinaryOperator;)"

    reduce = "java.util.stream.Stream#reduce" <> three <> "Ljava/lang/Object;"
    assert for(n <- 1..2, do: Later.only_on(reduce, n)) == [:elements, :several]

    group =
      "(Ljava/util/function/Function;Ljava/util/stream/Collector;)Ljava/util/stream/Collector;"

    collectors = "java.util.stream.Collectors#"
    assert Later.only_on(collectors <> "groupingBy" <> group, 1) == :elements
    assert Later.only_on(collectors <> "mapping" <> group, 1) == nil
    tree = "java.util.TreeSet#<init>(Ljava/util/Comparator;)V"
    assert Later.only_on(tree, 0) == :several

    generate =
      "java.util.stream.Stream#generate(Ljava/util/function/Supplier;)Ljava/util/stream/Stream;"

    assert Later.only_on(generate, 0) == :elements
    log = "java.util.logging.Logger#fine(Ljava/util/function/Supplier;)V"
    assert Later.only_on(log, 0) == :logged
  end

  test "which futures have no result, and which calls give them none" do
    assert Later.open?(%{"kind" => "create", "class" => @future})
    assert Later.open?(%{"kind" => "call", "method" => @future <> "#failedFuture(L;)L;"})
    refute Later.open?(%{"kind" => "call", "method" => @future <> "#completedFuture(L;)L;"})
    assert Later.resultless?(@future <> "#cancel(Z)Z")
    refute Later.resultless?(@future <> "#complete(Ljava/lang/Object;)Z")
  end
end
