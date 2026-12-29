# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.SharedTest do
  use ExUnit.Case, async: false

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapWebmap.Activity.Shared

  defp action(extra, more \\ []), do: ["action", 1, "run()", 2, [], [], extra | more]
  defp steps(n), do: for(i <- 1..4, do: ["step #{n} of code that many classes have", i])

  # The activities of a file, read as the page reads them.
  defp read(activities, kept) do
    {texts, lists} = activities |> Enum.map(&Shared.written(&1, kept)) |> Shared.file()
    lists = Enum.map(lists, &decoded/1)
    {Enum.map(texts, &(&1 |> decoded() |> back(lists))), lists}
  end

  defp decoded(text), do: text |> IO.iodata_to_binary() |> JSON.decode!()

  defp back(%{"s" => n}, lists), do: lists |> Enum.at(n) |> back(lists)
  defp back(%{} = map, lists), do: Map.new(map, fn {k, v} -> {k, back(v, lists)} end)
  defp back(list, lists) when is_list(list), do: Enum.map(list, &back(&1, lists))
  defp back(other, _lists), do: other

  test "has what several nodes have behind them once, and each node has it when it is read" do
    activities = [
      %{
        "nodes" => [action(steps(1)), action(steps(1), ["note"]), action(["short"])],
        "edges" => []
      },
      %{"nodes" => [["start", 1], action(steps(1)), action(steps(2))], "edges" => [[0, 1, nil]]}
    ]

    Shared.keeping(fn kept ->
      assert {^activities, lists} = read(activities, kept)
      assert Enum.sort(lists) == [steps(1), steps(2)]
    end)
  end

  test "makes a list of effects once, and has it once inside of other lists" do
    Shared.keeping(fn kept ->
      effects = fn ->
        Shared.once(kept, :key, fn ->
          send(self(), :made)
          steps(1) ++ [{:listed, "all", [1, 2]}, [{:structure, "data"}]]
        end)
      end

      activity = %{"nodes" => for(i <- 1..3, do: action(["file #{i}", effects.()]))}
      assert_received :made
      refute_received :made

      assert List.first(Shared.list(effects.(), kept)) == hd(steps(1))

      written = Shared.written(activity, kept)
      assert written.listed == %{"all" => [1, 2]}
      assert written.named == %{"data" => true}

      all = steps(1) ++ ["all", ["data"]]
      assert {[%{"nodes" => nodes}], lists} = read([activity], kept)
      assert nodes == for(i <- 1..3, do: action(["file #{i}", all]))
      assert all in lists
    end)
  end

  test "forgets the lists at the end" do
    before = Process.get()
    Shared.keeping(&Shared.once(&1, :key, fn -> steps(1) end))
    assert Process.get() == before
  end

  test "code that has the mark of a list in it stays as it is" do
    mark = <<127>> <> String.duplicate("a", 22)

    activities = [
      %{"nodes" => [action([mark, "and enough text to be worth a number of its own"])]}
    ]

    Shared.keeping(fn kept -> assert {^activities, _lists} = read(activities, kept) end)
  end

  test "takes work that grows with the activities" do
    calls = fn n ->
      activities =
        for i <- 1..n, do: %{"nodes" => for(k <- 1..5, do: action([steps(i), steps(k)]))}

      SdmapTest.CallCount.total(Shared, fn ->
        Shared.keeping(fn kept ->
          activities |> Enum.map(&Shared.written(&1, kept)) |> Shared.file()
        end)
      end)
    end

    assert calls.(400) < 2.2 * calls.(200)
  end
end
