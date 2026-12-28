# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.ConcurrentTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Concurrent, Hierarchy}

  @submit "(Ljava/lang/Runnable;)Ljava/util/concurrent/Future;"
  @join "java.util.concurrent.CompletableFuture#join()Ljava/lang/Object;"

  defp mark(nodes) do
    known = Concurrent.read([], Hierarchy.new([]))
    Concurrent.mark(%{"nodes" => nodes}, known)["nodes"]
  end

  defp call(method, more),
    do: Map.merge(%{"kind" => "call", "method" => method}, more)

  defp marks(nodes), do: nodes |> mark() |> Enum.map(&Map.take(&1, ["parallel", "waits_for"]))

  defp submit(class), do: call(class <> "#submit" <> @submit, %{"from" => [%{"parameter" => 0}]})

  test "an executor of any library starts what it gets, one that names itself direct does not" do
    starts = %{"parallel" => true}
    assert marks([submit("java.util.concurrent.ExecutorService")]) == [starts]
    assert marks([submit("org.lib.ThreadPoolTaskExecutor")]) == [starts]
    assert marks([submit("org.lib.SyncTaskExecutor")]) == [%{}]
    assert marks([submit("org.lib.Form")]) == [%{}]
  end

  test "a callback of a future that the method did not start stays in order" do
    accept = "java.util.concurrent.CompletableFuture#thenAccept"
    type = "(Ljava/util/function/Consumer;)Ljava/util/concurrent/CompletableFuture;"
    assert marks([call(accept <> type, %{"on" => %{"parameter" => 0}})]) == [%{}]

    assert marks([call(accept <> "Async" <> type, %{"on" => %{"parameter" => 0}})]) ==
             [%{"parallel" => true}]
  end

  test "the futures of Guava count like those of the JDK" do
    future = "Lcom/google/common/util/concurrent/ListenableFuture;"
    guava = "com.google.common.util.concurrent."
    stub = %{name: "o.Stub", super: "java.lang.Object", interfaces: [], access: ["public"]}
    known = Concurrent.read([Map.put(stub, :methods, [])], Hierarchy.new([]))
    lambda = call("o.A#lambda$0()V", %{"lambda" => true})
    ask = call("o.Stub#ask()" <> future, %{})
    get = call(guava <> "ListenableFuture#get()Ljava/lang/Object;", %{"on" => %{"node" => 0}})

    listens =
      guava <>
        "ListenableFuture#addListener(Ljava/lang/Runnable;Ljava/util/concurrent/Executor;)V"

    back =
      guava <>
        "Futures#addCallback(" <>
        future <>
        "Lcom/google/common/util/concurrent/FutureCallback;Ljava/util/concurrent/Executor;)V"

    marks = fn nodes ->
      %{"nodes" => nodes} = Concurrent.mark(%{"nodes" => nodes}, known)
      nodes |> Enum.map(&Map.take(&1, ["parallel", "waits_for"])) |> Enum.at(-1)
    end

    follows = %{"parallel" => true, "waits_for" => [0]}
    first = %{"on" => %{"node" => 0}, "from" => [%{"node" => 1}, %{"parameter" => 0}]}
    given = %{"from" => [%{"node" => 0}, %{"node" => 1}, %{"parameter" => 0}]}

    assert marks.([ask, get]) == %{"waits_for" => [0]}
    assert marks.([ask, lambda, call(listens, first)]) == follows
    assert marks.([ask, lambda, call(back, given)]) == follows
  end

  test "what a method starts for its callers is found in linear time" do
    # A chain of n methods that pass a task on; the last one starts it.
    chain = fn n ->
      passes = fn i ->
        call("o.A#m#{i + 1}(Ljava/lang/Runnable;)V", %{"from" => [%{"parameter" => 0}]})
      end

      methods =
        for i <- 1..n do
          node = if i == n, do: submit("java.util.concurrent.ExecutorService"), else: passes.(i)

          %{
            name: "m#{i}",
            descriptor: "(Ljava/lang/Runnable;)V",
            control_flow: %{"nodes" => [node]}
          }
        end

      [
        %{
          name: "o.A",
          super: "java.lang.Object",
          interfaces: [],
          access: ["public"],
          methods: methods
        }
      ]
    end

    known = Concurrent.read(chain.(50), Hierarchy.new([]))
    create = %{"kind" => "create", "class" => "o.Task", "method" => "o.Task#<init>()V"}
    first = call("o.A#m1(Ljava/lang/Runnable;)V", %{"from" => [%{"node" => 0}]})

    assert [_, %{"parallel" => true}] =
             Concurrent.mark(%{"nodes" => [create, first]}, known)["nodes"]

    count = fn n ->
      classes = chain.(n)

      SdmapTest.CallCount.total([Concurrent, SdmapJavaArchive.Passed], fn ->
        Concurrent.read(classes, Hierarchy.new([]))
      end)
    end

    assert count.(200) < 2.5 * count.(100)
  end

  test "a flow without nodes stays as it is" do
    assert Concurrent.mark(nil, Concurrent.read([], Hierarchy.new([]))) == nil
  end

  test "marking grows with the nodes" do
    # A list of n futures, each waited for on its own and all together.
    flow = fn n ->
      list = %{
        "kind" => "create",
        "class" => "java.util.ArrayList",
        "method" => "java.util.ArrayList#<init>()V"
      }

      adds =
        for i <- 0..(n - 1), node <- [submit("java.util.concurrent.ExecutorService"), :add] do
          with :add <- node do
            call("java.util.List#add(Ljava/lang/Object;)Z", %{
              "on" => %{"node" => 0},
              "from" => [%{"node" => 2 * i + 1}]
            })
          end
        end

      waits = for _ <- 1..n, do: call(@join, %{"on" => %{"node" => 0}})
      [list] ++ adds ++ waits
    end

    marked = mark(flow.(100))
    assert Enum.at(marked, 201)["waits_for"] == Enum.to_list(1..199//2)
    # Who waits again for all of them does not name them again.
    assert Enum.at(marked, 202)["waits_for"] == nil

    reductions = fn n ->
      nodes = flow.(n)
      {:reductions, before} = Process.info(self(), :reductions)
      mark(nodes)
      {:reductions, done} = Process.info(self(), :reductions)
      done - before
    end

    assert reductions.(2000) / reductions.(1000) < 2.5
  end
end
