# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Shared do
  @moduledoc """
  Terms that every process reads without a copy, as persistent terms of the
  VM: a garbage collection does not go through them, and a process that starts
  gets none.
  """

  # The words of the heap that a process of `apart/2` starts with. One that grows
  # from nothing copies what it has made again and again.
  @room 10_000_000

  @doc """
  Whether `term` fits as a persistent term into the VM's literal area
  (whose size the release sets), leaving room for what is shared while
  it is; a term that does not fit would abort the VM.
  """
  @spec fits?(term()) :: boolean()
  def fits?(term) do
    sizes = literal_area()
    bytes = :erts_debug.flat_size(term) * :erlang.system_info(:wordsize)
    bytes <= div(sizes[:total] - sizes[:used], 2)
  end

  defp literal_area do
    with {:literal_mmap, literal} <-
           List.keyfind(:erlang.system_info({:allocator, :erts_mmap}), :literal_mmap, 0),
         {:supercarrier, carrier} <- List.keyfind(literal, :supercarrier, 0),
         {:sizes, sizes} <- List.keyfind(carrier, :sizes, 0) do
      sizes
    else
      _ -> [total: 0, used: 0]
    end
  end

  @doc """
  Forgets what is shared under the `keys` once `owner` ends. Erasing what it
  still uses would make it copy that.
  """
  @spec forget_at_end([term()], pid()) :: pid()
  def forget_at_end(keys, owner) do
    spawn(fn ->
      ref = Process.monitor(owner)

      receive do
        {:DOWN, ^ref, _, _, _} -> Enum.each(keys, &:persistent_term.erase/1)
        :forget -> Enum.each(keys, &:persistent_term.erase/1)
      end
    end)
  end

  @doc """
  Calls `fun` in a process of its own, whose memory is free when it ends, and
  returns what it gives, shared if it fits, and a function that forgets it:
  see `apart` in `SdmapSdk.Analyzer.Input`. What is not forgotten is once `owner` ends.
  """
  @spec apart((-> result), pid()) :: {result, (-> :ok)} when result: term()
  def apart(fun, owner) do
    work = fn ->
      Process.flag(:min_heap_size, @room)
      result = fun.()

      if fits?(result) do
        key = {__MODULE__, make_ref()}
        keeper = forget_at_end([key], owner)
        :persistent_term.put(key, result)
        {:shared, key, keeper}
      else
        {:own, result}
      end
    end

    case work |> SdmapSdk.Parallel.async() |> SdmapSdk.Parallel.await() do
      {:shared, key, keeper} -> {:persistent_term.get(key), fn -> forget(keeper) end}
      {:own, result} -> {result, fn -> :ok end}
    end
  end

  defp forget(keeper) do
    send(keeper, :forget)
    :ok
  end
end
