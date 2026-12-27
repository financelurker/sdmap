# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ParallelTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias SdmapSdk.Parallel

  doctest Parallel

  test "the first item that fails is reported, whichever fails first" do
    fail = fn n ->
      Process.sleep(40 - 10 * n)
      raise ArgumentError, "item #{n}"
    end

    log =
      capture_log(fn ->
        assert_raise ArgumentError, "item 1", fn ->
          [1, 2, 3] |> Parallel.stream(fail, max_concurrency: 3) |> Stream.run()
        end
      end)

    assert log == ""
  end

  test "a throw and an exit reach the caller" do
    assert catch_throw([1] |> Parallel.stream(&throw/1) |> Stream.run()) == 1
    assert catch_exit([1] |> Parallel.stream(&exit/1) |> Stream.run()) == 1
    assert catch_throw(fn -> throw(1) end |> Parallel.async() |> Parallel.await()) == 1
  end

  test "workers are the same at every call, give the results in order and end" do
    slow_first = fn i, data ->
      Process.sleep(if(i == 1, do: 20, else: 0))
      {i + data, self()}
    end

    pids =
      Parallel.with_workers(10, fn map ->
        for _ <- 1..3 do
          assert Enum.to_list(map.([], slow_first)) == []
          {results, pids} = 1..50 |> map.(slow_first) |> Enum.unzip()
          assert results == Enum.to_list(11..60)
          pids
        end
      end)
      |> Enum.concat()
      |> Enum.uniq()

    assert length(pids) <= System.schedulers_online()
    refute self() in pids

    for pid <- pids,
        monitor = Process.monitor(pid),
        do: assert_receive({:DOWN, ^monitor, _, _, _})
  end

  test "of the items of workers, the first that fails is reported" do
    fail = fn n, _data ->
      Process.sleep(40 - 10 * n)
      raise ArgumentError, "item #{n}"
    end

    assert_raise ArgumentError, "item 1", fn ->
      Parallel.with_workers(nil, fn map -> [1, 2, 3] |> map.(fail) |> Stream.run() end)
    end
  end
end
