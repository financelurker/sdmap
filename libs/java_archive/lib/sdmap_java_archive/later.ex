# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Later do
  @moduledoc """
  Which objects of the JDK only keep the functions that they get, and what
  runs these: a `Thread` runs its code when it is started, a `FutureTask`
  when it is run, a `CyclicBarrier` when it is awaited, and the callbacks of
  a `CompletableFuture` when it completes. Others run a function at once,
  but only if they have a value, or none, such as an `Optional`, or for each of
  their elements, such as a list or a stream.
  """

  alias SdmapJavaArchive.Descriptor

  @concurrent "java.util.concurrent."

  # The calls that never run the code, by the class of the object.
  @thread ~w(getId getName getPriority getState getThreadGroup interrupt isAlive isDaemon
             isInterrupted isVirtual join setDaemon setName setPriority
             setUncaughtExceptionHandler threadId)
  @still %{
    "java.lang.Thread" => @thread,
    "java.lang.ThreadLocal" => ~w(remove set),
    (@concurrent <> "FutureTask") => ~w(cancel isCancelled isDone state),
    (@concurrent <> "CyclicBarrier") => ~w(getNumberWaiting getParties isBroken reset),
    (@concurrent <> "atomic.LongAccumulator") => ~w(reset),
    (@concurrent <> "atomic.DoubleAccumulator") => ~w(reset)
  }

  # The calls that give such an object without its constructor.
  @makes %{
    (@concurrent <> "ThreadFactory#newThread") => "java.lang.Thread",
    "java.lang.Thread$Builder#unstarted" => "java.lang.Thread",
    "java.lang.Thread$Builder$OfPlatform#unstarted" => "java.lang.Thread",
    "java.lang.Thread$Builder$OfVirtual#unstarted" => "java.lang.Thread",
    "java.lang.ThreadLocal#withInitial" => "java.lang.ThreadLocal"
  }

  @future [@concurrent <> "CompletableFuture", @concurrent <> "CompletionStage"]
  @on_result ~r/^(then(Accept|Apply|Compose|Run|Combine|AcceptBoth)|runAfterBoth)(Async)?$/
  @on_error ~r/^exceptionally(Compose)?(Async)?$/
  # What does not complete a future: it reads it, or adds a callback.
  @reads ~w(copy get getNow getNumberOfDependents handle handleAsync isCancelled
            isCompletedExceptionally isDone join minimalCompletionStage state whenComplete
            whenCompleteAsync)
  # What completes it without a result.
  @fails ~w(cancel completeExceptionally)

  # What gives a future for the code that it gets.
  @starts [
    @concurrent <> "CompletableFuture#runAsync",
    @concurrent <> "CompletableFuture#supplyAsync",
    @concurrent <> "ExecutorService#submit",
    @concurrent <> "ForkJoinPool#submit",
    @concurrent <> "ScheduledExecutorService#submit",
    @concurrent <> "ThreadPoolExecutor#submit"
  ]
  # What waits for a future throws if this has no result.
  @cancelled @concurrent <> "CancellationException"
  @failing %{
    "get" => [@concurrent <> "ExecutionException", @cancelled, "java.lang.InterruptedException"],
    "join" => [@concurrent <> "CompletionException", @cancelled]
  }

  @optional ~w(java.util.Optional java.util.OptionalDouble java.util.OptionalInt
               java.util.OptionalLong)
  # What a collection, a map, an iterator or an array is given for its elements.
  @for_elements ~r/^(forEach|parallelSetAll$|reduce|removeIf$|replaceAll|search|setAll$|tryAdvance$)/
  # What a stream and a collector call in any case, next to a `Supplier`.
  @of_stream ~w(collectingAndThen teeing toArray)
  @collector "java.util.stream.Collector"
  @whole ["java.util.function.Supplier", @collector]

  @doc """
  The class of the object that keeps the functions which the call gets, and
  runs none of them itself; `nil` for any other call.

      iex> SdmapJavaArchive.Later.keeper("java.lang.Thread#<init>(Ljava/lang/Runnable;)V")
      "java.lang.Thread"
      iex> SdmapJavaArchive.Later.keeper("java.lang.Thread#startVirtualThread(Ljava/lang/Runnable;)Ljava/lang/Thread;")
      nil
  """
  @spec keeper(String.t()) :: String.t() | nil
  def keeper(key) do
    [call | _] = String.split(key, "(", parts: 2)

    case String.split(call, "#") do
      [class, "<init>"] when is_map_key(@still, class) -> class
      _ -> @makes[call]
    end
  end

  @doc "Whether a call of the method `name` on the object runs none of what it keeps."
  @spec still?(String.t(), String.t()) :: boolean()
  def still?(keeper, name), do: name in Map.get(@still, keeper, [])

  @doc """
  When a call runs the callback that is its argument `n`: `:result` or
  `:error` once a future has a result or fails, `:rejected` if an executor
  does not take a task, `:present` or `:absent` if the object that the call
  is made on, or for `Objects.requireNonNull…` its first argument, has a
  value or none, `:key` if a map has none, or one, for the key that the call
  names, `:elements` if there are elements, `:several` if there are at least
  two (to compare or to combine them), `:logged` if a logger logs at the level
  of the call; `nil` for any other call. A stream
  that gives no element to what ends it does not run it either.

      iex> SdmapJavaArchive.Later.only_on("java.util.Optional#orElseGet(Ljava/util/function/Supplier;)Ljava/lang/Object;", 0)
      :absent
      iex> SdmapJavaArchive.Later.only_on("java.util.List#forEach(Ljava/util/function/Consumer;)V", 0)
      :elements
  """
  @spec only_on(String.t(), non_neg_integer()) ::
          :result
          | :error
          | :rejected
          | :present
          | :absent
          | :key
          | :elements
          | :several
          | :logged
          | nil
  def only_on(key, n) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, descriptor] = String.split(rest, "(", parts: 2)

    cond do
      class in @future -> future(name)
      class in @optional -> optional(name, n)
      compares?(class, name, descriptor, n) -> :several
      class == "java.util.logging.Logger" -> :logged
      class == @concurrent <> "ThreadPoolExecutor" -> rejected(type_of(descriptor, n))
      String.starts_with?(class, "java.util.stream.") -> stream(name, n, type_of(descriptor, n))
      true -> keyed(class, name, n) || elements(class, name)
    end
  end

  defp future(name) do
    cond do
      name =~ @on_result -> :result
      name =~ @on_error -> :error
      true -> nil
    end
  end

  @doc "Whether the callback of a call on a future gets its result or its error."
  @spec either?(String.t()) :: boolean()
  def either?(key) do
    [class, name | _] = String.split(key, ["#", "("])
    class in @future and String.replace_suffix(name, "Async", "") in ~w(handle whenComplete)
  end

  defp rejected(@concurrent <> "RejectedExecutionHandler"), do: :rejected
  defp rejected(_type), do: nil

  defp keyed("java.util.Objects", "requireNonNull" <> _, 1), do: :absent
  defp keyed("java.util." <> _, "computeIfPresent", 1), do: :present
  defp keyed("java.util." <> _, "computeIfAbsent", 1), do: :key
  defp keyed("java.util." <> _, "merge", 2), do: :key
  defp keyed(_class, _name, _n), do: nil

  defp compares?(class, name, descriptor, n) do
    String.starts_with?(class, "java.util.") and
      (String.starts_with?(name, "thenComparing") or
         type_of(descriptor, n) == "java.util.Comparator")
  end

  # The third function of `reduce`, `collect` and `toMap`, and the only one
  # of `reduce`, combine two results. A collector is given what it does for its
  # elements, and `groupingBy` one for each group.
  defp stream(name, 2, _type) when name in ~w(collect reduce toMap), do: :several
  defp stream("reduce", 0, _type), do: :several
  defp stream("generate", _n, _type), do: :elements
  defp stream("groupingBy" <> _, _n, @collector), do: :elements
  defp stream(name, _n, type) when name in @of_stream or type in @whole, do: nil
  defp stream(_name, _n, _type), do: :elements

  defp elements(class, name) do
    if (class == "java.lang.Iterable" or String.starts_with?(class, "java.util.")) and
         name =~ @for_elements,
       do: :elements
  end

  defp optional("ifPresentOrElse", n), do: if(n == 0, do: :present, else: :absent)
  defp optional(name, _n) when name in ~w(or orElseGet orElseThrow), do: :absent
  defp optional(name, _n) when name in ~w(filter flatMap ifPresent map), do: :present
  defp optional(_name, _n), do: nil

  defp type_of(descriptor, n) do
    case Descriptor.method("(" <> descriptor) do
      {:ok, {types, _returns}} -> Enum.at(types, n)
      :error -> nil
    end
  end

  @doc "Whether the call gives a future for the code that is its first argument."
  @spec starts?(String.t()) :: boolean()
  def starts?(key), do: hd(String.split(key, "(", parts: 2)) in @starts

  @doc """
  What a call that waits for the result of a future throws if the code of this always
  throws; `nil` for any other call.

      iex> SdmapJavaArchive.Later.failing("java.util.concurrent.CompletableFuture#join()Ljava/lang/Object;")
      ["java.util.concurrent.CompletionException", "java.util.concurrent.CancellationException"]
  """
  @spec failing(String.t()) :: [String.t()] | nil
  def failing(key) do
    case String.split(key, ["#", "("]) do
      [@concurrent <> _, name, ")" <> _] -> @failing[name]
      [@concurrent <> _, "get", _limit] -> [@concurrent <> "TimeoutException" | @failing["get"]]
      _ -> nil
    end
  end

  @doc "Whether a method is one of a `CompletableFuture`, by its key."
  @spec future?(String.t()) :: boolean()
  def future?(key), do: key |> String.split("#") |> hd() |> then(&(&1 in @future))

  @doc "Whether the call makes a future that has no result yet, or never gets one."
  @spec open?(map()) :: boolean()
  def open?(%{"kind" => "create", "class" => "java.util.concurrent.CompletableFuture"}), do: true

  def open?(%{"method" => "java.util.concurrent.CompletableFuture#failed" <> _}), do: true
  def open?(_node), do: false

  @doc "Whether a call on a future never gives it a result."
  @spec resultless?(String.t()) :: boolean()
  def resultless?(key) do
    name = key |> String.split(["#", "("]) |> Enum.at(1)
    name in @reads or name in @fails or name =~ @on_result or name =~ @on_error
  end
end
