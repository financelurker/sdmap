# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Order do
  @moduledoc """
  The order of the analysis steps: the analyzers and SDMap's own
  `matches` links (`SdmapCore.Matches`), from what each analyzer
  `c:SdmapSdk.Analyzer.provides/0`, `c:SdmapSdk.Analyzer.reads/0` and
  `c:SdmapSdk.Analyzer.requires/0`, never from the content of the map.

  A kind may name a technology of contracts after a colon, such as
  `"requests:grpc"`: the requests of gRPC operations. Without one, it
  stands for every technology. A step runs after

    * the analyzers it requires,
    * every analyzer that provides a kind it fills
      (`c:SdmapSdk.Analyzer.fills/0`); such an analyzer never waits for
      it,
    * every step that provides a kind it reads, unless both provide and
      read that kind: each then adds only what the other has not found,
      so neither waits for the other on it.

  The `matches` step provides `matches` and reads the contract elements
  and the attributes it compares (`SdmapCore.Matches.reads/0`). Of
  the steps that may run, the first analyzer by type runs; `matches` only
  when no analyzer may, so that it comes as late as its readers allow.
  If every step left waits for another one, they wait for each other in
  a cycle: the first of them by type runs, and the cycle is reported.
  `matches` itself never runs before an analyzer that provides what it
  reads, so it sees every contract.

  The plan depends only on the declarations, so it costs nothing that
  grows with the map.
  """

  alias SdmapCore.Matches

  @typedoc "An analyzer as the plan sees it."
  @type analyzer :: %{
          type: String.t(),
          requires: [String.t()],
          provides: [String.t()],
          reads: [String.t()],
          fills: [String.t()]
        }

  @typedoc "A step of the plan: an analyzer's type, or `:matches`."
  @type step :: String.t() | :matches

  @doc """
  The steps in the order they run, and the cycles that had to be broken,
  each as the sorted types of the analyzers that waited for each other
  and the one that ran first.
  """
  @spec plan([analyzer()]) :: {[step()], [{[String.t()], String.t()}]}
  def plan(analyzers) do
    nodes = [matches() | analyzers]
    types = MapSet.new(analyzers, & &1.type)

    before =
      Map.new(nodes, fn b ->
        {b.type,
         for(a <- nodes, a.type != b.type, waits?(b, a, types), into: MapSet.new(), do: a.type)}
      end)

    order(before, [], [])
  end

  # Whether `b` runs after `a`.
  @doc """
  The steps of a plan in batches of consecutive analyzers that may run at
  the same time: none of them requires an earlier one of the batch or
  reads a kind that an earlier one provides, so each finds the same on
  the map as it was before the batch as it would after them. `matches` is
  a batch of its own.
  """
  @spec batches([step()], [analyzer()]) :: [[step()]]
  def batches(steps, analyzers) do
    by_type = Map.new(analyzers, &{&1.type, &1})

    steps
    |> Enum.reduce([], fn
      :matches, batches ->
        [[:matches] | batches]

      type, [batch | rest] = batches when is_binary(hd(batch)) ->
        b = by_type[type]

        if Enum.any?(batch, &depends?(b, by_type[&1])),
          do: [[type] | batches],
          else: [[type | batch] | rest]

      type, batches ->
        [[type] | batches]
    end)
    |> Enum.map(&Enum.reverse/1)
    |> Enum.reverse()
  end

  # Whether `b` depends on `a`: requires it or reads a kind it provides.
  defp depends?(b, a), do: a.type in b.requires or shares?(a.provides, b.reads)

  defp waits?(b, a, types) do
    cond do
      a.type in b.requires and MapSet.member?(types, a.type) -> true
      shares?(b.fills, a.provides) -> true
      shares?(a.fills, b.provides) -> false
      true -> Enum.any?(a.provides, &reads?(b, a, &1))
    end
  end

  # Whether `b` reads `kind`, which `a` provides, other than as a peer:
  # both provide and read it.
  defp reads?(b, a, kind) do
    Enum.any?(b.reads, &fits?(kind, &1)) and
      not (Enum.any?(a.reads, &fits?(kind, &1)) and Enum.any?(b.provides, &fits?(kind, &1)))
  end

  defp shares?(kinds, others), do: Enum.any?(kinds, fn k -> Enum.any?(others, &fits?(k, &1)) end)

  @doc """
  Whether two kinds meet: they are equal, or one is the other without
  its technology (`"requests"` and `"requests:grpc"`).
  """
  @spec fits?(String.t(), String.t()) :: boolean()
  def fits?(a, b), do: a == b or base(a) == b or base(b) == a

  defp base(kind), do: kind |> String.split(":", parts: 2) |> hd()

  defp order(before, done, cycles) when map_size(before) == 0,
    do: {Enum.reverse(done), Enum.reverse(cycles)}

  defp order(before, done, cycles) do
    ready = for {type, waits} <- before, MapSet.size(waits) == 0, do: type
    analyzers = Enum.filter(ready, &is_binary/1)

    {next, cycles} =
      cond do
        analyzers != [] -> {Enum.min(analyzers), cycles}
        ready != [] -> {:matches, cycles}
        true -> break(before, cycles)
      end

    before =
      before
      |> Map.delete(next)
      |> Map.new(fn {type, waits} -> {type, MapSet.delete(waits, next)} end)

    order(before, [next | done], cycles)
  end

  # Every step left waits for another: the first analyzer by type runs.
  defp break(before, cycles) do
    waiting = before |> Map.keys() |> Enum.filter(&is_binary/1) |> Enum.sort()
    first = hd(waiting)
    {first, [{waiting, first} | cycles]}
  end

  # The `matches` step (`SdmapCore.Matches.reads/0`).
  defp matches do
    %{type: :matches, requires: [], provides: ["matches"], reads: Matches.reads(), fills: []}
  end
end
