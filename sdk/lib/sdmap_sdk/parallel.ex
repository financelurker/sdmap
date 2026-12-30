# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Parallel do
  @moduledoc """
  Work of a plugin in processes of its own, with the result it would have
  in one: what the work raises, throws or exits with is raised, thrown or
  exited with in the calling process. If several items fail, it is always
  the first one in their order, whichever failed first.

  Use it instead of `Task`: a crash in a task ends the calling process
  too, and logs what the task was given.
  """

  @opaque task :: Task.t() | (-> term())

  @doc """
  Maps `fun` over `items` at the same time and returns a stream of the
  results in the order of the items. Option `max_concurrency` is the number
  of items worked on at once, by default the number of schedulers.

      iex> [1, 2, 3] |> SdmapSdk.Parallel.stream(&(&1 * 2)) |> Enum.to_list()
      [2, 4, 6]
  """
  @spec stream(Enumerable.t(item), (item -> result), max_concurrency: pos_integer()) ::
          Enumerable.t(result)
        when item: term(), result: term()
  def stream(items, fun, opts \\ []) do
    items
    |> Task.async_stream(&caught(fn -> fun.(&1) end), [ordered: true, timeout: :infinity] ++ opts)
    |> Stream.map(fn {:ok, result} -> unwrap(result) end)
  end

  @doc """
  Starts `fun` beside the calling process; `await/1` gives its result. Without
  `beside?`, for work whose data takes longer to copy than it saves,
  `await/1` does the work itself.

      iex> task = SdmapSdk.Parallel.async(fn -> 1 + 1 end)
      iex> SdmapSdk.Parallel.await(task)
      2
  """
  @spec async((-> term()), boolean()) :: task()
  def async(fun, beside? \\ true)
  def async(fun, true), do: Task.async(fn -> caught(fun) end)
  def async(fun, false), do: fun

  @doc "Waits for what `async/1` started and returns its result."
  @spec await(task()) :: term()
  def await(fun) when is_function(fun), do: fun.()
  def await(task), do: task |> Task.await(:infinity) |> unwrap()

  @doc """
  Calls `fun` with a function like `stream/2`, whose processes, one for
  each scheduler, are the same at every call and hold `data`: they copy it
  only once, and get it as a second argument. What the mapped function
  itself holds is copied at each call. Read a stream before the next call.

  Options: `workers` is the number of processes, by default the number of
  schedulers; `prepare` makes of `data` what the mapped function gets, once in
  each process that gets an item, for what is costly to make or to copy.

      iex> SdmapSdk.Parallel.with_workers(%{by: 2}, fn map ->
      ...>   Enum.sum(map.([1, 2, 3], fn i, data -> i * data.by end))
      ...> end)
      12
  """
  @spec with_workers(
          data,
          ((Enumerable.t(), (term(), prepared -> term()) -> Enumerable.t()) -> result),
          workers: pos_integer(),
          prepare: (data -> prepared)
        ) :: result
        when data: term(), prepared: term(), result: term()
  def with_workers(data, fun, opts \\ []) do
    data = {:raw, data, opts[:prepare] || (& &1)}
    number = opts[:workers] || System.schedulers_online()
    given = :atomics.new(number, [])

    # Linked, so that they end with this process, however it ends.
    workers =
      for i <- 1..number, into: %{} do
        {pid, monitor} =
          :erlang.spawn_opt(fn -> receive(do: ({:data, data} -> work(data))) end, [
            :link,
            :monitor
          ])

        {pid, {monitor, i}}
      end

    # A process gets the data with its first item: the others need not wait for the
    # copies, and one that gets no item needs none.
    first = fn pid ->
      {_monitor, i} = workers[pid]
      if :atomics.exchange(given, i, 1) == 0, do: send(pid, {:data, data})
    end

    try do
      fun.(&ask(workers, first, &1, &2))
    after
      for {pid, {monitor, _}} <- workers do
        Process.demonitor(monitor, [:flush])
        Process.unlink(pid)
        Process.exit(pid, :kill)
      end
    end
  end

  @doc """
  What `fun` gives for each item and `data`, in the order of the items, worked on in
  processes that get `data` and many items at once (see `with_workers/3`, also for
  the options). For work on each item that takes less than sending it does.

      iex> SdmapSdk.Parallel.map([1, 2, 3], 2, &(&1 * &2))
      [2, 4, 6]
  """
  @spec map([item], data, (item, data -> result), workers: pos_integer()) :: [result]
        when item: term(), data: term(), result: term()
  def map(items, data, fun, opts \\ []),
    do: with_workers(data, &map_with(items, &1, fun), opts)

  @doc """
  Like `map/4` with the function that `with_workers/3` gives, for several lists
  with the same data.
  """
  @spec map_with(
          [item],
          (Enumerable.t(), (term(), data -> term()) -> Enumerable.t()),
          (item, data -> result)
        ) :: [result]
        when item: term(), data: term(), result: term()
  def map_with(items, map, fun) do
    items
    |> chunks()
    |> map.(fn chunk, data -> Enum.map(chunk, &fun.(&1, data)) end)
    |> Enum.concat()
  end

  @doc """
  The items in chunks, about 64 for each scheduler: items that take long may
  stand side by side.
  """
  @spec chunks([item]) :: [[item]] when item: term()
  def chunks(items),
    do: Enum.chunk_every(items, max(div(length(items), 64 * System.schedulers_online()), 1))

  # Each worker gets an item, and the next one when it is done; the results
  # wait until it is their turn.
  defp ask(workers, give, items, fun) do
    ref = make_ref()
    items = Enum.with_index(items)
    {first, rest} = Enum.split(items, map_size(workers))

    for {{pid, _}, item} <- Enum.zip(workers, first) do
      give.(pid)
      send(pid, {self(), ref, item, fun})
    end

    items
    |> Stream.transform({rest, %{}}, fn {_, i}, {rest, done} ->
      {rest, done} = wait(i, rest, done, workers, ref, fun)
      {result, done} = Map.pop!(done, i)
      {[unwrap(result)], {rest, done}}
    end)
  end

  defp wait(i, rest, done, _workers, _ref, _fun) when is_map_key(done, i), do: {rest, done}

  defp wait(i, rest, done, workers, ref, fun) do
    receive do
      {^ref, pid, j, result} ->
        {next, rest} = Enum.split(rest, 1)
        for item <- next, do: send(pid, {self(), ref, item, fun})
        wait(i, rest, Map.put(done, j, result), workers, ref, fun)

      {:DOWN, _, :process, pid, reason} when is_map_key(workers, pid) ->
        exit(reason)
    end
  end

  defp work(data) do
    receive do
      {from, ref, {item, i}, fun} ->
        prepared = prepared(data)

        result =
          with {:done, data} <- prepared, do: caught(fn -> fun.(item, data) end)

        send(from, {ref, self(), i, result})
        work(prepared)
    end
  end

  # The data, made on the first item; if that fails, each item fails so.
  defp prepared({:raw, data, prepare}), do: caught(fn -> prepare.(data) end)
  defp prepared(prepared), do: prepared

  defp caught(fun) do
    {:done, fun.()}
  catch
    kind, reason -> {:failed, kind, reason, __STACKTRACE__}
  end

  defp unwrap({:done, result}), do: result
  defp unwrap({:failed, kind, reason, stacktrace}), do: :erlang.raise(kind, reason, stacktrace)
end
